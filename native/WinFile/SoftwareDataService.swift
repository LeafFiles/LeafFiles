import Darwin
import Foundation

enum SoftwareDataKind: String, Hashable {
    case container, support, cache, log

    var title: String {
        switch self {
        case .container: return L("software.data.container", "沙盒容器")
        case .support: return L("software.data.support", "应用支持数据")
        case .cache: return StorageCleanupKind.cache.title
        case .log: return StorageCleanupKind.log.title
        }
    }
}

struct SoftwareDataLocation: Identifiable, Hashable {
    let url: URL
    let kind: SoftwareDataKind
    var id: String { url.path }
}

struct SoftwareDataApp: Identifiable {
    let id: String
    let name: String
    let locations: [SoftwareDataLocation]
    var sourceNames: Set<String> = []
}

struct SoftwareDataUsage: Identifiable {
    let location: SoftwareDataLocation
    var bytes: Int64 = 0
    var fileCount = 0
    var isPartial = false
    var isReadable = true
    var id: String { location.id }
}

/// Read-only attribution of data directories to installed applications. These
/// roots may hold documents or account databases and are never cleanup rules.
enum SoftwareDataService {
    private struct InstalledApp {
        let name: String
        var sourceNames = Set<String>()
        var aliases: Set<String>
    }

    private static func isDirectory(_ url: URL) -> Bool {
        guard let info = StorageCleanupService.metadata(url) else { return false }
        return (info.st_mode & S_IFMT) == S_IFDIR
    }

    private static func children(_ url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                       options: .skipsHiddenFiles)) ?? []
    }

    // Some products use a data folder name different from their display name.
    // Slash-separated aliases are exact paths under a standard Library root.
    private static let dataAliases: [String: [String]] = [
        "com.microsoft.vscode": ["Code"],
        "com.google.chrome": ["Google/Chrome"],
        "com.brave.browser": ["BraveSoftware/Brave-Browser"],
        "com.tencent.xinwechat": ["WeChat", "WeChatApp"],
        "com.baidu.netdisk": ["baidunetdisk"]
    ]

    private static func installedApps(in roots: [URL], cancelled: () -> Bool) -> [String: InstalledApp] {
        var apps: [String: InstalledApp] = [:]
        func visit(_ root: URL, remainingDepth: Int) {
            for url in children(root) {
                if cancelled() { return }
                guard url.pathExtension.lowercased() == "app" else {
                    if remainingDepth > 0, isDirectory(url), url.pathExtension.isEmpty { visit(url, remainingDepth: remainingDepth - 1) }
                    continue
                }
                guard let bundle = Bundle(url: url.resolvingSymlinksInPath()), let bundleID = bundle.bundleIdentifier, !bundleID.isEmpty else { continue }
                let id = bundleID.lowercased()
                let fileName = url.deletingPathExtension().lastPathComponent
                let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                let rawName = bundle.infoDictionary?["CFBundleName"] as? String
                let rawDisplayName = bundle.infoDictionary?["CFBundleDisplayName"] as? String
                let names = [displayName, bundleName, fileName, rawDisplayName, rawName].compactMap { value -> String? in
                    guard let name = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !name.isEmpty, !name.hasPrefix("."), !name.contains("/"),
                          !["electron", "launcher", "main"].contains(name.lowercased()) else { return nil }
                    return name
                }
                guard let name = names.first else { continue }
                var aliases = Set(names)
                aliases.formUnion(dataAliases[id] ?? [])
                // JetBrains publishes the exact version-specific storage name
                // in each IDE bundle. Other releases can use different paths.
                if id.hasPrefix("com.jetbrains."),
                   let data = smallMetadataFile(url.appendingPathComponent("Contents/Resources/product-info.json")),
                   let product = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                   let folder = product["dataDirectoryName"] as? String,
                   !folder.isEmpty, !folder.hasPrefix("."), !folder.contains("/") {
                    aliases.insert("JetBrains/" + folder)
                }
                if apps[id] == nil { apps[id] = InstalledApp(name: name, aliases: []) }
                apps[id]?.aliases.formUnion(aliases)
                apps[id]?.sourceNames.formUnion(names)
            }
        }
        for root in roots {
            if cancelled() { break }
            visit(root, remainingDepth: 3)
        }
        return apps
    }

    static func discover(home: URL, applicationRoots: [URL]? = nil, includeAllInstalled: Bool = false,
                         cancelled: () -> Bool = { false }) -> [SoftwareDataApp] {
        let home = home.standardizedFileURL
        let roots = applicationRoots ?? [home.appendingPathComponent("Applications"),
                                          URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                                          URL(fileURLWithPath: "/System/Library/CoreServices/Applications")]
        let apps = installedApps(in: roots, cancelled: cancelled)
        let library = home.appendingPathComponent("Library")
        guard !apps.isEmpty, !cancelled(), StorageCleanupService.physical(library) else { return [] }

        var owners: [String: Set<String>] = [:]
        var vendorFolders = Set<String>()
        for (id, app) in apps {
            for alias in app.aliases {
                let key = alias.lowercased()
                owners[key, default: []].insert(id)
                if let split = key.firstIndex(of: "/") { vendorFolders.insert(String(key[..<split])) }
            }
        }

        var locations: [String: [SoftwareDataLocation]] = [:]
        func addNamed(_ url: URL, path: String, kind: SoftwareDataKind) {
            let key = path.lowercased()
            // A bundle ID is authoritative. A display name is usable only if
            // exactly one installed product claims it.
            let id: String
            if apps[key] != nil { id = key }
            else if let candidates = owners[key], candidates.count == 1, let only = candidates.first { id = only }
            else { return }
            guard isDirectory(url) else { return }
            locations[id, default: []].append(SoftwareDataLocation(url: url, kind: kind))
        }

        let standardFolders: [(String, SoftwareDataKind)] = [("Application Support", .support), ("Caches", .cache), ("Logs", .log)]
        for (directory, kind) in standardFolders {
            let root = library.appendingPathComponent(directory)
            guard isDirectory(root) else { continue }
            for entry in children(root) {
                if cancelled() { return [] }
                let name = entry.lastPathComponent
                if vendorFolders.contains(name.lowercased()), isDirectory(entry) {
                    for child in children(entry) {
                        if cancelled() { return [] }
                        addNamed(child, path: name + "/" + child.lastPathComponent, kind: kind)
                    }
                } else {
                    addNamed(entry, path: name, kind: kind)
                }
            }
        }

        let containers = library.appendingPathComponent("Containers")
        if isDirectory(containers) {
            for entry in children(containers) {
                if cancelled() { return [] }
                let key = entry.lastPathComponent.lowercased()
                let owner: String
                if apps[key] != nil { owner = key }
                else if AppDataService.isUUID(key), isDirectory(entry),
                        let identifier = containerIdentifier(entry), apps[identifier] != nil { owner = identifier }
                else { continue }
                guard isDirectory(entry) else { continue }
                let data = entry.appendingPathComponent("Data")
                // Keep a known protected container visible if macOS refuses to
                // look inside it; measure() can report the access state.
                if let info = StorageCleanupService.metadata(data) {
                    guard info.st_mode & S_IFMT == S_IFDIR else { continue }
                } else if errno != EACCES && errno != EPERM { continue }
                locations[owner, default: []].append(SoftwareDataLocation(url: data, kind: .container))
            }
        }

        // QQ can save directly to the shared Downloads folder before creating a sandbox data folder.
        if apps[QQReceivedFilesService.bundleID] != nil, locations[QQReceivedFilesService.bundleID] == nil {
            locations[QQReceivedFilesService.bundleID] = []
        }
        if includeAllInstalled {
            for id in apps.keys where locations[id] == nil { locations[id] = [] }
        }
        return locations.compactMap { id, items in
            guard let app = apps[id] else { return nil }
            return SoftwareDataApp(id: id, name: app.name, locations: items.sorted { $0.id < $1.id }, sourceNames: app.sourceNames)
        }.sorted { $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func containerIdentifier(_ url: URL) -> String? {
        let plist = url.appendingPathComponent(".com.apple.containermanagerd.metadata.plist")
        guard let data = smallMetadataFile(plist),
              let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return nil }
        return (dict["MCMMetadataIdentifier"] as? String)?.lowercased()
    }

    private static func smallMetadataFile(_ url: URL) -> Data? {
        guard let info = StorageCleanupService.metadata(url), info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= 512 * 1024 else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Count logical bytes of regular files. FileManager enumerates physically
    /// (without following symlinks); a single budget applies to all locations.
    static func measure(_ locations: [SoftwareDataLocation], entryLimit: Int = 100_000,
                        cancelled: () -> Bool = { false }) -> [SoftwareDataUsage] {
        var remaining = max(0, entryLimit)
        return locations.map { location in
            var usage = SoftwareDataUsage(location: location)
            guard !cancelled(), remaining > 0 else { usage.isPartial = true; return usage }
            let root = location.url.standardizedFileURL
            guard StorageCleanupService.physical(root), let rootInfo = StorageCleanupService.metadata(root),
                  rootInfo.st_mode & S_IFMT == S_IFDIR, FileManager.default.isReadableFile(atPath: root.path),
                  let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [], options: [],
                    errorHandler: { url, _ in
                        usage.isPartial = true
                        if url.standardizedFileURL.path == root.path { usage.isReadable = false }
                        return true
                    }) else {
                usage.isReadable = false
                usage.isPartial = true
                return usage
            }
            for case let file as URL in walker {
                if remaining == 0 || cancelled() { usage.isPartial = true; break }
                remaining -= 1
                guard let info = StorageCleanupService.metadata(file) else { usage.isPartial = true; continue }
                if info.st_dev != rootInfo.st_dev {
                    if info.st_mode & S_IFMT == S_IFDIR { walker.skipDescendants() }
                    continue
                }
                if info.st_mode & S_IFMT == S_IFREG {
                    usage.fileCount += 1
                    usage.bytes += info.st_size
                }
            }
            return usage
        }
    }
}
