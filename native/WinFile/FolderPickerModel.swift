import AppKit
import Combine
import Darwin
import Foundation

struct PathSuggestion: Identifiable, Hashable {
    let path: String
    let name: String
    let isDirectory: Bool
    var id: String { path }

    static func matches(for text: String, relativeTo directory: URL, foldersOnly: Bool = false,
                        showHidden: Bool = false) -> [Self] {
        guard let url = FolderPickerModel.resolvePath(text, relativeTo: directory) else { return [] }
        let parent = text.hasSuffix("/") ? url : url.deletingLastPathComponent()
        let fragment = text.hasSuffix("/") ? "" : url.lastPathComponent
        let options: FileManager.DirectoryEnumerationOptions = showHidden || (foldersOnly && fragment.hasPrefix(".")) ? [] : [.skipsHiddenFiles]
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: parent.resolvingSymlinksInPath(),
                                                        includingPropertiesForKeys: [.isDirectoryKey], options: options) else { return [] }
        var matches: [(url: URL, rank: Int)] = []
        for entry in entries {
            if Task.isCancelled { return [] }
            let name = entry.lastPathComponent
            if fragment.isEmpty || name.localizedStandardCompare(fragment) == .orderedSame {
                matches.append((entry, 0))
            } else if name.range(of: fragment, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil {
                matches.append((entry, 1))
            } else if foldersOnly && name.localizedStandardContains(fragment) {
                matches.append((entry, 2))
            }
        }
        matches.sort { left, right in
            if left.rank != right.rank { return left.rank < right.rank }
            return left.url.lastPathComponent.localizedStandardCompare(right.url.lastPathComponent) == .orderedAscending
        }
        var result: [Self] = []
        for (entry, _) in matches {
            if Task.isCancelled { return [] }
            if foldersOnly && !FSEngine.isSidebarFolder(entry) { continue }
            let name = entry.lastPathComponent
            let isDirectory = foldersOnly || (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            result.append(Self(path: parent.appendingPathComponent(name, isDirectory: isDirectory).path, name: name, isDirectory: isDirectory))
            if result.count == 10 { break }
        }
        return result
    }
}

/// A separate browser for the picker; navigating here never changes an open tab.
@MainActor
final class FolderPickerModel: ObservableObject {
    @Published private(set) var directory: URL
    @Published private(set) var folders: [URL] = []
    @Published var selectedPaths: Set<String> = []
    @Published var pathText = ""
    @Published private(set) var pathSuggestions: [PathSuggestion] = []
    @Published var search = ""
    @Published var showHidden = false { didSet { if oldValue != showHidden { navigate(to: directory) } } }
    @Published private(set) var isLoading = false
    @Published private(set) var isCreating = false
    @Published private(set) var canChooseDirectory = false
    @Published var errorMessage: String?
    private var generation = UUID()
    private var loadTask: Task<Void, Never>?
    private var suggestionTask: Task<Void, Never>?

    var isWorking: Bool { isLoading || isCreating }
    var canUseDisplayedDirectory: Bool { canChooseDirectory && !isWorking && pathText == directory.path }
    var canCreateFolder: Bool { canUseDisplayedDirectory && FileManager.default.isWritableFile(atPath: directory.path) }

    init(initialDirectory: URL?) {
        let home = FileSystemService.realHomeDirectory()
        directory = initialDirectory.flatMap { $0.isFileURL ? $0 : nil } ?? home
        pathText = directory.path
    }

    var visibleFolders: [URL] {
        folders.filter { search.isEmpty || $0.lastPathComponent.localizedStandardContains(search) }
    }

    var candidates: [URL] {
        if selectedPaths.isEmpty { return [directory] }
        return visibleFolders.filter { selectedPaths.contains($0.path) }
    }

    nonisolated static func resolvePath(_ text: String, relativeTo directory: URL) -> URL? {
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("file:") { return URL(string: text).flatMap { $0.isFileURL ? $0.standardizedFileURL : nil } }
        if text.contains("://") { return nil }
        let home = FileSystemService.realHomeDirectory().path
        let path = text == "~" ? home : text.hasPrefix("~/") ? home + String(text.dropFirst()) : text
        return (path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appendingPathComponent(path)).standardizedFileURL
    }

    nonisolated static func listFolders(_ directory: URL, showHidden: Bool) throws -> [URL] {
        let fm = FileManager.default
        return try fm.contentsOfDirectory(at: directory.standardizedFileURL.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isDirectoryKey],
                                          options: showHidden ? [] : [.skipsHiddenFiles])
            .filter { url in
                var isDirectory: ObjCBool = false
                return url.pathExtension.lowercased() != "app"
                    && url.resolvingSymlinksInPath().pathExtension.lowercased() != "app"
                    && fm.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
                    && fm.isReadableFile(atPath: url.path)
            }
            // Foundation may resolve the parent (/tmp -> /private/tmp) while listing.
            // Keep the user's browsed path, including intentional directory symlinks.
            .map { directory.appendingPathComponent($0.lastPathComponent, isDirectory: true) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func editPath(_ text: String) {
        dismissSuggestions()
        pathText = text
        errorMessage = nil
        guard !text.isEmpty else { return }
        let base = directory
        let hidden = showHidden
        suggestionTask = Task.detached(priority: .userInitiated) { [weak self] in
            do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return }
            let matches = PathSuggestion.matches(for: text, relativeTo: base, foldersOnly: true, showHidden: hidden)
            await self?.showSuggestions(matches, for: text, relativeTo: base)
        }
    }

    private func showSuggestions(_ matches: [PathSuggestion], for text: String, relativeTo base: URL) {
        guard !Task.isCancelled, pathText == text, directory == base else { return }
        pathSuggestions = matches
    }

    func dismissSuggestions() {
        suggestionTask?.cancel()
        pathSuggestions = []
    }

    func openPath() {
        dismissSuggestions()
        guard let target = Self.resolvePath(pathText, relativeTo: directory) else {
            errorMessage = L("folderPicker.invalid", "请选择可读取的本地文件夹。")
            return
        }
        navigate(to: target)
    }

    /// mkdir is atomic: an existing directory, file or link is a conflict, never
    /// a successful creation. Names cannot escape the currently browsed folder.
    nonisolated static func createFolder(in directory: URL, named rawName: String) throws -> URL {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard directory.isFileURL, !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains(":"), !name.contains("\0"),
              (name as NSString).pathExtension.lowercased() != "app" else { throw FSError.invalidName }
        let target = directory.appendingPathComponent(name, isDirectory: true)
        let failure = target.withUnsafeFileSystemRepresentation { path -> Int32? in
            guard let path else { return EINVAL }
            return Darwin.mkdir(path, 0o755) == 0 ? nil : errno
        }
        if let code = failure {
            if code == EEXIST { throw FSError.nameExists(name) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: target.path])
        }
        return target
    }

    /// Only navigate after a successful creation for the same browsing request.
    /// Dismissing or navigating while a worker finishes cannot reopen the picker.
    func createFolder(named name: String) async -> Bool {
        guard canUseDisplayedDirectory else { return false }
        let parent = directory
        let request = generation
        isCreating = true
        errorMessage = nil
        defer { isCreating = false }
        let result = await Task.detached(priority: .userInitiated) {
            Result { try Self.createFolder(in: parent, named: name) }
        }.value
        guard generation == request else { return false }
        switch result {
        case .success(let created):
            navigate(to: created)
            return true
        case .failure(let error):
            errorMessage = error.localizedDescription
            return false
        }
    }

    func navigate(to target: URL) {
        let target = target.standardizedFileURL
        dismissSuggestions()
        pathText = target.path
        guard target.isFileURL, target.pathExtension.lowercased() != "app" else {
            errorMessage = L("folderPicker.invalid", "请选择可读取的本地文件夹。")
            return
        }
        loadTask?.cancel()
        let request = UUID()
        generation = request
        let hidden = showHidden
        isLoading = true
        errorMessage = nil
        loadTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    guard FSEngine.isSidebarFolder(target) else { throw FSError.notAuthorized(target) }
                    let resolved = target.resolvingSymlinksInPath()
                    let browsing = resolved.path == target.path ? target : resolved
                    return (browsing, try Self.listFolders(browsing, showHidden: hidden))
                }
            }.value
            guard let self, !Task.isCancelled, self.generation == request else { return }
            self.isLoading = false
            switch result {
            case .success(let listing):
                self.canChooseDirectory = true
                self.directory = listing.0
                if self.pathText == target.path { self.pathText = listing.0.path }
                else { self.editPath(self.pathText) }
                self.folders = listing.1
                self.selectedPaths = []
                self.search = ""
            case .failure(let error):
                if target.path == self.directory.path { self.canChooseDirectory = false }
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func cancelLoading() { dismissSuggestions(); loadTask?.cancel(); generation = UUID() }
}

/// A folder-only request owned by the initiating model/window.
struct FolderPickerRequest: Identifiable {
    let id = UUID()
    let title: String
    let initialDirectory: URL?
    var actionTitle: String? = nil
    let onSelect: (URL) -> Void
}
