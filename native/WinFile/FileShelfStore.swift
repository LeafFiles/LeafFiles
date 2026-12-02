import Combine
import Foundation
import Darwin

struct FileShelfEntry: Codable, Hashable, Identifiable {
    let path: String
    let inode: UInt64
    let device: UInt64
    let volumeUUID: String?
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }

    init?(_ url: URL) {
        guard url.isFileURL, url.path != "/" else { return nil }
        let url = url.standardizedFileURL
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        path = url.path
        inode = info.st_ino
        device = UInt64(truncatingIfNeeded: info.st_dev)
        volumeUUID = Self.volumeID(at: url, info: info)
    }

    enum Status { case current, expired, unavailable }

    private static func volumeID(at url: URL, info: stat) -> String? {
        // The shelf references a symbolic link itself, even if its target is on another disk.
        let location = (info.st_mode & S_IFMT) == S_IFLNK ? url.deletingLastPathComponent() : url
        return try? location.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }

    private func sameVolume(at location: URL, info: stat) -> Bool {
        if let volumeUUID {
            return Self.volumeID(at: location, info: info) == volumeUUID
        }
        // References saved before volume UUIDs were recorded only have the device number.
        return UInt64(truncatingIfNeeded: info.st_dev) == device
    }

    var status: Status {
        var info = stat()
        if lstat(path, &info) == 0 {
            guard sameVolume(at: url, info: info) else { return .unavailable }
            return info.st_ino == inode ? .current : .expired
        }
        var error = errno
        var location = url
        // ENOENT can also mean a volume is offline. Only expire an absent path
        // when an accessible ancestor still belongs to the original volume.
        while error == ENOENT || error == ENOTDIR {
            guard location.path != "/" else { break }
            location.deleteLastPathComponent()
            if stat(location.path, &info) == 0 {
                return sameVolume(at: location, info: info) ? .expired : .unavailable
            }
            error = errno
        }
        return .unavailable
    }

    // Older releases only saved st_dev, which macOS can renumber between boots.
    // Recover a renumbered reference only inside the user's startup-disk home,
    // when the original path and inode still match. Never guess on external volumes.
    func upgradedLegacyReference() -> FileShelfEntry? {
        guard volumeUUID == nil, let current = FileShelfEntry(url),
              current.path == path, current.inode == inode, let uuid = current.volumeUUID else { return nil }
        if current.device == device { return current }

        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let startupData = URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true)
        guard parent == home || parent.path.hasPrefix(home.path + "/"),
              uuid == (try? startupData.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
        else { return nil }
        return current
    }

    var isCurrent: Bool { status == .current }

    static func compress(_ entries: [FileShelfEntry], to directory: URL, name: String,
                         cancellation: ScanCancellation) throws -> URL {
        let references = Dictionary(entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        return try ArchiveService.compress(checkedSources: entries.map(\.url), to: directory, name: name,
                                           cancellation: cancellation, validateSource: { url in
            guard references[url.standardizedFileURL.path]?.isCurrent == true else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        })
    }
}

@MainActor
final class FileShelfStore: ObservableObject {
    struct AddResult: Equatable {
        let added: Int
        let skipped: Int
        var cancelled = false

        var message: String {
            if added > 0 && skipped > 0 {
                return L("shelf.notch.addedPartial", "已加入 %d 项，跳过 %d 项", added, skipped)
            } else if skipped > 0 {
                return L("shelf.skipped", "有 %d 项无法读取或超出中转区上限。", skipped)
            } else if added > 0 {
                return L("shelf.notch.added", "已加入中转区 · %d 项", added)
            } else {
                return L("shelf.notch.alreadyAdded", "文件已在中转区")
            }
        }
    }

    static let shared = FileShelfStore()
    nonisolated static let limit = 200
    private static let storageKey = "FileShelf.References.v1"
    private let defaults: UserDefaults
    @Published private(set) var entries: [FileShelfEntry]
    @Published private(set) var unavailable: Set<String> = []
    @Published private(set) var isRefreshing = false
    @Published var message: String?
    private var refreshTask: Task<Void, Never>?
    private(set) var clearGeneration = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let data = defaults.data(forKey: Self.storageKey) ?? Data()
        let restored = (try? JSONDecoder().decode([FileShelfEntry].self, from: data)) ?? []
        var paths = Set<String>()
        entries = Array(restored.filter { $0.path.hasPrefix("/") && paths.insert($0.path).inserted }.prefix(Self.limit))
        unavailable = Set(entries.map(\.id))
        refresh()
    }

    func matchingEntries(_ query: String) -> [FileShelfEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return entries }
        return entries.filter { $0.url.lastPathComponent.localizedStandardContains(term) }
    }

    func dragEntries(startingWith entry: FileShelfEntry, selection: Set<String>) -> [FileShelfEntry] {
        guard entries.contains(entry), !unavailable.contains(entry.id) else { return [] }
        guard selection.contains(entry.id) else { return [entry] }
        return [entry] + entries.filter {
            $0.id != entry.id && selection.contains($0.id) && !unavailable.contains($0.id)
        }
    }

    func add(_ urls: [URL], unreadable: Int = 0, completion: ((AddResult) -> Void)? = nil) {
        guard !urls.isEmpty || unreadable > 0 else {
            completion?(AddResult(added: 0, skipped: 0))
            return
        }
        let bounded = Array(urls.prefix(Self.limit))
        let generation = clearGeneration
        Task {
            let resolved = await Task.detached(priority: .utility) { bounded.compactMap(FileShelfEntry.init) }.value
            guard generation == clearGeneration else {
                completion?(AddResult(added: 0, skipped: 0, cancelled: true))
                return
            }
            var accepted = entries
            var rejected = unreadable + urls.count - resolved.count
            var added = Set<String>()
            for entry in resolved {
                if let index = accepted.firstIndex(where: { $0.id == entry.id }) {
                    let previous = accepted[index]
                    let sameVolume: Bool
                    if let oldID = previous.volumeUUID, let newID = entry.volumeUUID {
                        sameVolume = oldID == newID
                    } else {
                        sameVolume = previous.device == entry.device
                    }
                    accepted[index] = entry
                    if previous.inode != entry.inode || !sameVolume { added.insert(entry.id) }
                } else if accepted.count < Self.limit {
                    accepted.append(entry)
                    added.insert(entry.id)
                } else {
                    rejected += 1
                }
            }
            entries = accepted
            unavailable.subtract(resolved.map(\.id))
            message = rejected > 0 ? L("shelf.skipped", "有 %d 项无法读取或超出中转区上限。", rejected) : nil
            persist()
            refresh()
            completion?(AddResult(added: added.count, skipped: rejected))
        }
    }

    func remove(_ removed: Set<FileShelfEntry>) {
        entries.removeAll { removed.contains($0) }
        unavailable.formIntersection(entries.map(\.id))
        persist()
    }

    func clear() {
        clearGeneration += 1
        refreshTask?.cancel()
        refreshTask = nil
        entries = []
        unavailable = []
        message = nil
        isRefreshing = false
        persist()
    }

    func refresh() {
        validateEntries(showProgress: true)
    }

    private func validateEntries(showProgress: Bool) {
        refreshTask?.cancel()
        let snapshot = entries
        guard !snapshot.isEmpty else {
            if isRefreshing { isRefreshing = false }
            return
        }
        if showProgress && !isRefreshing { isRefreshing = true }
        refreshTask = Task { [weak self] in
            let check = Task.detached(priority: .utility) {
                var expired = Set<FileShelfEntry>()
                var offline = Set<FileShelfEntry>()
                var upgraded = [FileShelfEntry: FileShelfEntry]()
                for entry in snapshot {
                    if Task.isCancelled { break }
                    if let current = entry.upgradedLegacyReference() {
                        upgraded[entry] = current
                        continue
                    }
                    switch entry.status {
                    case .expired: expired.insert(entry)
                    case .unavailable: offline.insert(entry)
                    case .current: break
                    }
                }
                return (expired, offline, upgraded)
            }
            let (expired, offline, upgraded) = await withTaskCancellationHandler {
                await check.value
            } onCancel: {
                check.cancel()
            }
            guard !Task.isCancelled else { return }
            self?.applyValidation(expired: expired, offline: offline, upgraded: upgraded)
            guard self?.entries.isEmpty == false else { return }
            // Also catch Finder changes while the shelf remains open or collapsed.
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            self?.validateEntries(showProgress: false)
        }
    }

    private func applyValidation(expired: Set<FileShelfEntry>, offline: Set<FileShelfEntry>,
                                 upgraded: [FileShelfEntry: FileShelfEntry]) {
        if !expired.isEmpty || !upgraded.isEmpty {
            let updated = entries.compactMap { entry in expired.contains(entry) ? nil : (upgraded[entry] ?? entry) }
            if updated != entries {
                entries = updated
                persist()
            }
        }
        let unavailableIDs = Set(entries.filter { offline.contains($0) }.map(\.id))
        if unavailable != unavailableIDs { unavailable = unavailableIDs }
        if isRefreshing { isRefreshing = false }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.storageKey) }
    }
}
