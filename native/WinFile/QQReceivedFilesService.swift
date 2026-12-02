import Darwin
import Foundation

struct QQReceivedFile: Identifiable {
    let url: URL
    let size: Int64
    let modified: Date
    var id: String { url.path }
}

struct QQReceivedFilesResult {
    var files: [QQReceivedFile] = []
    var roots: [URL] = []
    var inaccessible: [URL] = []
    var isPartial = false
}

/// QQNT keeps previews alongside original attachments and can save originals
/// in the shared Downloads folder. The latter requires per-file attribution.
enum QQReceivedFilesService {
    static let bundleID = "com.tencent.qq"
    private static let internalDirectories: Set<String> = [
        "thumb", "thumbs", "thumbtemp", "thumbnail", "thumbnails", "preview", "previews",
        "cache", "caches", "temp", "tmp"
    ]
    private static let unfinishedExtensions: Set<String> = [
        "tmp", "temp", "part", "partial", "download", "crdownload", "filepart", "td", "qqdl"
    ]

    static func isValidCustomFolder(_ url: URL, home: URL) -> Bool {
        let root = url.standardizedFileURL
        let home = home.standardizedFileURL
        guard url.isFileURL, StorageCleanupService.physical(root), root.path != home.path,
              root.path != home.appendingPathComponent("Library").path,
              let info = StorageCleanupService.metadata(root), info.st_mode & S_IFMT == S_IFDIR,
              let parent = StorageCleanupService.metadata(root.deletingLastPathComponent()), parent.st_dev == info.st_dev,
              root.pathComponents.count > 2 else { return false }
        // Permit a user's own Library subfolders and ordinary external folders.
        if !StorageCleanupService.contains(root, in: home),
           ["System", "Library", "Applications", "bin", "sbin", "usr", "etc", "dev", "private", "var", "cores"]
            .contains(root.pathComponents[1]) { return false }
        if root.pathComponents[1] == "Volumes", root.pathComponents.count <= 3 { return false }
        var ancestor = root
        while ancestor.path != "/" {
            if (try? ancestor.resourceValues(forKeys: [.isPackageKey]).isPackage) == true { return false }
            ancestor.deleteLastPathComponent()
        }
        return true
    }

    private static func isAccount(_ name: String) -> Bool {
        let bytes = name.utf8
        return (!bytes.isEmpty && bytes.allSatisfy { (48...57).contains($0) }) ||
            (name.hasPrefix("nt_qq_") && bytes.count > "nt_qq_".utf8.count)
    }

    private static func isQQDownload(_ url: URL) -> Bool {
        var partial = false
        let agent = DownloadAttribution.agent(for: url, partial: &partial)
        return agent == "qq" || agent == bundleID
    }

    static func scan(home: URL, containerData: [URL], customFolder: URL? = nil,
                     entryLimit: Int = 100_000, cancelled: () -> Bool = { false }) -> QQReceivedFilesResult {
        let home = home.standardizedFileURL
        let downloads = home.appendingPathComponent("Downloads", isDirectory: true)
        let fm = FileManager.default
        var result = QQReceivedFilesResult()
        var unreadable = Set<String>()
        func report(_ url: URL) {
            let path = url.standardizedFileURL.path
            if unreadable.insert(path).inserted { result.inaccessible.append(url) }
            result.isPartial = true
        }
        func directory(_ url: URL) -> Bool {
            guard let info = StorageCleanupService.metadata(url) else {
                if errno == EACCES || errno == EPERM { report(url) }
                return false
            }
            return info.st_mode & S_IFMT == S_IFDIR && StorageCleanupService.physical(url)
        }

        var candidates: [URL] = []
        func add(_ url: URL) {
            if directory(url) { candidates.append(url.standardizedFileURL) }
        }
        func accountFolders(_ parent: URL) {
            guard !cancelled(), directory(parent) else { return }
            let children: [URL]
            do { children = try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) }
            catch { report(parent); return }
            for child in children where isAccount(child.lastPathComponent) {
                if cancelled() { return }
                guard directory(child) else { continue }
                add(child.appendingPathComponent("nt_data/File"))
                add(child.appendingPathComponent("FileRecv"))
            }
        }

        var checkedSupport = Set<String>()
        func support(_ root: URL) {
            guard checkedSupport.insert(root.standardizedFileURL.path).inserted else { return }
            accountFolders(root.appendingPathComponent("QQ"))
            accountFolders(root.appendingPathComponent("com.tencent.qq"))
            accountFolders(root.appendingPathComponent("com.tencent.qq/Documents"))
        }
        let defaultData = home.appendingPathComponent("Library/Containers/com.tencent.qq/Data")
        for data in containerData + [defaultData] {
            support(data.appendingPathComponent("Library/Application Support"))
            accountFolders(data.appendingPathComponent("Documents/Tencent Files"))
        }
        support(home.appendingPathComponent("Library/Application Support"))
        accountFolders(home.appendingPathComponent("Documents/Tencent Files"))
        for name in ["QQ", "QQ接收的文件", "QQfile_recv", "QQ Files"] { add(downloads.appendingPathComponent(name)) }
        if let customFolder {
            if isValidCustomFolder(customFolder, home: home) {
                if customFolder.standardizedFileURL.path != downloads.path { add(customFolder) }
            } else {
                report(customFolder)
            }
        }
        for url in candidates.sorted(by: { $0.path.count < $1.path.count }) {
            if !result.roots.contains(where: { StorageCleanupService.contains(url, in: $0) }) { result.roots.append(url) }
        }
        var remaining = max(0, entryLimit)
        var seenFiles = Set<String>()
        func visit(_ root: URL, shared: Bool) {
            guard directory(root) else { return }
            var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            if shared { options.insert(.skipsSubdirectoryDescendants) }
            guard let rootInfo = StorageCleanupService.metadata(root),
                  let walker = fm.enumerator(at: root, includingPropertiesForKeys: [], options: options,
                      errorHandler: { url, _ in report(url); return true }) else { report(root); return }
            for case let entry as URL in walker {
                if cancelled() || remaining == 0 { result.isPartial = true; break }
                remaining -= 1
                guard let info = StorageCleanupService.metadata(entry) else {
                    if errno == EPERM || errno == EACCES { report(entry) }
                    continue
                }
                let name = entry.lastPathComponent.lowercased()
                let type = info.st_mode & S_IFMT
                if type == S_IFDIR {
                    if info.st_dev != rootInfo.st_dev || internalDirectories.contains(name) { walker.skipDescendants() }
                    continue
                }
                guard type == S_IFREG, info.st_dev == rootInfo.st_dev,
                      !unfinishedExtensions.contains(entry.pathExtension.lowercased()),
                      name != "thumbs.db", name != "desktop.ini",
                      !shared || isQQDownload(entry) else { continue }
                let url = entry.standardizedFileURL
                guard seenFiles.insert(url.path).inserted else { continue }
                let timestamp = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
                result.files.append(QQReceivedFile(url: url, size: info.st_size, modified: Date(timeIntervalSince1970: timestamp)))
                if shared && !result.roots.contains(where: { $0.path == root.path }) { result.roots.append(root) }
            }
        }
        let dedicated = result.roots
        // Inspect the short shared download listing before potentially large archive folders.
        if !cancelled() { visit(downloads, shared: true) }
        for root in dedicated {
            if cancelled() || remaining == 0 { result.isPartial = true; break }
            visit(root, shared: false)
        }
        if cancelled() { result.isPartial = true }
        result.files.sort { $0.modified == $1.modified ? $0.id < $1.id : $0.modified > $1.modified }
        result.roots.sort { $0.path < $1.path }
        return result
    }
}
