import Combine
import Foundation
import Darwin

/// Resolve by path and identity. An offline volume must never fall back to the home folder.
struct WorkflowDirectory: Codable, Equatable {
    var path: String
    var inode: UInt64
    var device: Int32
    var volume: String?
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    init?(_ folder: URL) {
        guard folder.isFileURL else { return nil }
        let canonical = folder.standardizedFileURL.resolvingSymlinksInPath()
        var info = stat()
        guard lstat(canonical.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        path = canonical.path
        inode = info.st_ino
        device = info.st_dev
        volume = try? canonical.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }

    var available: Bool {
        guard let current = Self(url), current.path == path, current.inode == inode else { return false }
        if let volume { return volume == current.volume }
        return device == current.device
    }
}

struct SavedPanePair: Codable, Identifiable {
    var id = UUID()
    var name: String
    var first: WorkflowDirectory
    var second: WorkflowDirectory
    var stacked: Bool
    var focusSecond: Bool
}

struct SavedSearch: Codable, Identifiable {
    var id = UUID()
    var name: String
    var directory: WorkflowDirectory
    var request: FileSearchRequest
}

@MainActor
final class SavedWorkflows: ObservableObject {
    static let shared = SavedWorkflows()
    private let defaults: UserDefaults
    @Published private(set) var pairs: [SavedPanePair]
    @Published private(set) var searches: [SavedSearch]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pairs = defaults.data(forKey: "Workflows.pairs.v1").flatMap { try? JSONDecoder().decode([SavedPanePair].self, from: $0) } ?? []
        searches = defaults.data(forKey: "Workflows.searches.v1").flatMap { try? JSONDecoder().decode([SavedSearch].self, from: $0) } ?? []
    }

    func save(_ pair: SavedPanePair) {
        if let i = pairs.firstIndex(where: { $0.id == pair.id }) { pairs[i] = pair }
        else { pairs.append(pair) }
        persist()
    }

    func save(_ search: SavedSearch) {
        if let i = searches.firstIndex(where: { $0.id == search.id }) { searches[i] = search }
        else { searches.append(search) }
        persist()
    }

    func remove(_ id: UUID) {
        pairs.removeAll { $0.id == id }
        searches.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(pairs), forKey: "Workflows.pairs.v1")
        defaults.set(try? JSONEncoder().encode(searches), forKey: "Workflows.searches.v1")
    }
}
