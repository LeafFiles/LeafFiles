import Darwin
import Foundation

struct AttributedDownload: Identifiable {
    let url: URL
    let bytes: Int64
    var id: String { url.path }
}

struct DownloadInventory {
    var byApp: [String: [AttributedDownload]] = [:]
    var unassigned = 0
    var partial = false
}

enum DownloadAttribution {
    static func agent(for file: URL, partial: inout Bool) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = file.withUnsafeFileSystemRepresentation { path -> Int in
            guard let path else { return -1 }
            return buffer.withUnsafeMutableBytes {
                getxattr(path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
            }
        }
        guard count > 0 else {
            if count < 0 && (errno == EPERM || errno == EACCES || errno == ERANGE) { partial = true }
            return nil
        }
        let fields = String(decoding: buffer.prefix(count), as: UTF8.self)
            .split(separator: ";", maxSplits: 3, omittingEmptySubsequences: false)
        guard fields.count >= 3, !fields[2].isEmpty else { return nil }
        return fields[2].lowercased()
    }

    static func scan(home: URL, apps: [SoftwareDataApp], limit: Int = 100_000,
                     cancelled: () -> Bool = { false }) -> DownloadInventory {
        var result = DownloadInventory()
        let ids = Set(apps.map(\.id))
        var names: [String: Set<String>] = [:]
        for app in apps {
            for name in app.sourceNames.union([app.name]) {
                names[name.lowercased(), default: []].insert(app.id)
            }
        }
        let root = home.appendingPathComponent("Downloads")
        guard let rootInfo = StorageCleanupService.metadata(root) else {
            result.partial = errno != ENOENT
            return result
        }
        guard rootInfo.st_mode & S_IFMT == S_IFDIR, StorageCleanupService.physical(root),
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in result.partial = true; return true })
        else { result.partial = true; return result }
        let unfinished: Set<String> = ["part", "partial", "crdownload", "download", "tmp", "filepart", "qqdl"]
        for (offset, item) in walker.enumerated() {
            if cancelled() || offset >= limit { result.partial = true; break }
            guard let url = item as? URL, let info = StorageCleanupService.metadata(url) else { result.partial = true; continue }
            if info.st_dev != rootInfo.st_dev { walker.skipDescendants(); continue }
            guard info.st_mode & S_IFMT == S_IFREG, !unfinished.contains(url.pathExtension.lowercased()) else { continue }
            if let source = agent(for: url, partial: &result.partial),
               let owner = ids.contains(source) ? source : (names[source]?.count == 1 ? names[source]?.first : nil) {
                result.byApp[owner, default: []].append(AttributedDownload(url: url, bytes: info.st_size))
            } else { result.unassigned += 1 }
        }
        for id in Array(result.byApp.keys) {
            result.byApp[id]?.sort { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        }
        return result
    }
}
