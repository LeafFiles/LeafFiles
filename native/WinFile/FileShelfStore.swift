import Combine
import Foundation

struct FileShelfEntry: Codable, Hashable, Identifiable {
    let path: String
    let inode: UInt64
    let device: UInt64
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }

    init?(_ url: URL) {
        guard url.isFileURL, url.path != "/" else { return nil }
        let url = url.standardizedFileURL
        guard let identity = FileMoveRecord(original: url, current: url) else { return nil }
        path = url.path
        inode = identity.inode
        device = identity.device
    }

    var isCurrent: Bool { FileShelfEntry(url) == self }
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
    static let limit = 200
    private static let storageKey = "FileShelf.References.v1"
    private let defaults: UserDefaults
    @Published private(set) var entries: [FileShelfEntry]
    @Published private(set) var unavailable: Set<String> = []
    @Published private(set) var isRefreshing = false
    @Published var message: String?
    private var refreshTask: Task<Void, Never>?
    private var clearGeneration = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let data = defaults.data(forKey: Self.storageKey) ?? Data()
        let restored = (try? JSONDecoder().decode([FileShelfEntry].self, from: data)) ?? []
        var paths = Set<String>()
        entries = Array(restored.filter { $0.path.hasPrefix("/") && paths.insert($0.path).inserted }.prefix(Self.limit))
        unavailable = Set(entries.map(\.id))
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
                    if accepted[index] != entry {
                        accepted[index] = entry
                        added.insert(entry.id)
                    }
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
        refreshTask?.cancel()
        let snapshot = entries
        guard !snapshot.isEmpty else { unavailable = []; isRefreshing = false; return }
        isRefreshing = true
        refreshTask = Task { [weak self] in
            let missing = await Task.detached(priority: .utility) {
                snapshot.filter { !$0.isCurrent }
            }.value
            guard let self, !Task.isCancelled else { return }
            self.unavailable = Set(missing.filter { self.entries.contains($0) }.map(\.id))
            self.isRefreshing = false
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.storageKey) }
    }
}
