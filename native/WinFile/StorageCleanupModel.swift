import AppKit
import Combine
import Foundation

struct StorageCleanupHistoryEntry: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let count: Int
    let bytes: Int64
    let failures: Int
    let cancelled: Bool
    var softwareName: String?
}

/// Menus, the footer and cleanup confirmation share the current page's selection.
struct CleanupSelection<File: Identifiable> where File.ID == String {
    let ids: Set<String>
    let files: [File]
    let bytes: Int64

    init() {
        ids = []; files = []; bytes = 0
    }

    init(in candidates: [File], matching ids: Set<String>, size: KeyPath<File, Int64>) {
        files = ids.isEmpty ? [] : candidates.filter { ids.contains($0.id) }
        self.ids = Set(files.lazy.map(\.id))
        bytes = files.reduce(0) { $0 + $1[keyPath: size] }
    }
}

struct SoftwareCleanupApp: Identifiable {
    static let otherSourceID = "__winfile_other_apps__"
    let id: String
    let name: String
    var title: String {
        switch id {
        case "wechat": return L("software.wechat", "微信")
        case StorageCleanupService.baiduBundleID: return L("software.baidu", "百度网盘")
        default: return name
        }
    }

    /// Returns a display name or the stable key for unidentified applications.
    /// Presentation only: keep the original bundle ID and scan rule intact for
    /// app isolation, running-process checks and trash revalidation.
    static func sourceName(id: String, fallback: String, resolve: (String) -> String? = AppDataService.resolvedName) -> String {
        if isVisible(id: id, name: fallback) { return fallback }
        if let name = resolve(id), isVisible(id: id, name: name) { return name }
        // A helper can belong to a known app even when LaunchServices cannot
        // resolve the helper itself. Only use an ancestor with a resolved name.
        var parts = id.split(separator: ".").map(String.init)
        while parts.count > 3 {
            parts.removeLast()
            let parent = parts.joined(separator: ".")
            if let name = resolve(parent), isVisible(id: parent, name: name) { return name }
        }
        return otherSourceID
    }

    static func isVisible(id: String, name: String) -> Bool {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.lowercased() != id.lowercased(),
              !AppDataService.looksLikeBundleID(title) else { return false }
        let components = id.lowercased().split(separator: ".").map(String.init)
        let helperTerms = ["helper", "updater", "installer", "findersync", "quicklook", "shipit",
                           "loginitem", "widget", "extension", "mountprovider", "thumbnail"]
        guard !components.contains(where: { part in helperTerms.contains { part.contains($0) } }),
              !["agent", "daemon", "xpc", "preview", "share", "settings", "preferences"].contains(components.last ?? "") else { return false }
        let lower = title.lowercased()
        return !helperTerms.contains(where: { lower.contains($0) })
            && !["settings", "preference", "preferences"].contains(where: { lower.hasSuffix($0) })
            && !["辅助程序", "更新程序", "安装程序", "登录项", "扩展程序"].contains(where: { title.contains($0) })
            && !lower.hasPrefix("winfile-install-")
    }
}

@MainActor
final class SoftwareAnalysisModel: ObservableObject {
    @Published private(set) var apps: [SoftwareDataApp] = []
    @Published private(set) var usage: [String: [SoftwareDataUsage]] = [:]
    @Published private(set) var downloads = DownloadInventory()
    @Published private(set) var loading = false
    private var worker: Task<Void, Never>?

    deinit { worker?.cancel() }

    func beginDiscovery() {
        cancel()
        apps = []; usage = [:]; downloads = DownloadInventory()
        loading = true
    }

    func analyze(_ catalog: [SoftwareDataApp], home: URL) {
        worker = Task.detached(priority: .utility) { [weak self] in
            let inventory = DownloadAttribution.scan(home: home, apps: catalog, cancelled: { Task.isCancelled })
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard !Task.isCancelled else { return }
                self?.downloads = inventory
                self?.apps = catalog
            }
            for app in catalog {
                guard !Task.isCancelled else { return }
                let measured = SoftwareDataService.measure(app.locations, cancelled: { Task.isCancelled })
                await MainActor.run { [weak self] in
                    guard !Task.isCancelled else { return }
                    self?.usage[app.id] = measured
                }
            }
            await MainActor.run { [weak self] in
                guard !Task.isCancelled else { return }
                self?.loading = false
                self?.worker = nil
            }
        }
    }

    func cancel() {
        worker?.cancel()
        worker = nil
        if loading { loading = false }
    }
}

@MainActor
final class StorageCleanupModel: ObservableObject {
    struct Display {
        var filtered: [StorageCleanupFile] = []
        var rows: [StorageCleanupFile] = []
        var page = 0
        var pages = 1
        var bytes: Int64 = 0
        var kindBytes: [String: Int64] = [:]
        var kindCounts: [String: Int] = [:]
    }
    static let pageSize = 200
    @Published private(set) var result = StorageCleanupScanResult() {
        didSet { cachedOwners = nil }
    }
    @Published private(set) var display = Display() {
        didSet {
            if !selection.isEmpty { updateSelection(oldValue.page == display.page ? selection : []) }
            clearTrashConfirmation()
        }
    }
    @Published private(set) var isScanning = false
    @Published private(set) var isCleaning = false
    @Published private(set) var hasScanned = false
    @Published private(set) var scanNeedsRefresh = false
    @Published private(set) var progress = StorageCleanupProgress()
    @Published private(set) var cleaningIndex = 0
    @Published private(set) var cleaningTotal = 0
    @Published private(set) var isStoppingCleanup = false
    @Published private var selected = CleanupSelection<StorageCleanupFile>()
    var selection: Set<String> {
        get { selected.ids }
        set {
            guard newValue != selected.ids else { return }
            updateSelection(newValue)
            clearTrashConfirmation()
        }
    }
    @Published var search = "" { didSet { if search != oldValue { filtersChanged() } } }
    @Published var category = "all" { didSet { if category != oldValue { filtersChanged() } } }
    @Published var owner = "all" { didSet { if owner != oldValue { filtersChanged() } } }
    @Published var sort = "size" { didSet { rebuild() } }
    @Published var confirmsTrash = false
    @Published var scanScope = "all" { didSet { if scanScope != oldValue { invalidateScanSettings() } } }
    @Published var minimumAgeDays = 7 { didSet { if minimumAgeDays != oldValue { invalidateScanSettings() } } }
    @Published var minimumLargeMB = 100 { didSet { if minimumLargeMB != oldValue { invalidateScanSettings() } } }
    @Published private(set) var largeFolder: URL?
    @Published private(set) var downloadFolder: URL?
    @Published private(set) var ignored: [URL]
    @Published private(set) var history: [StorageCleanupHistoryEntry]
    @Published private(set) var message: String?
    let analysis = SoftwareAnalysisModel()
    private var softwarePageActive = false
    let softwareMode: Bool
    @Published private(set) var softwareChoices = [SoftwareCleanupApp(id: "wechat", name: "WeChat")] {
        didSet { cachedOwners = nil }
    }
    @Published private(set) var selectedSoftwareID = "wechat"
    @Published private(set) var softwareDataLocations: [SoftwareDataLocation] = []
    @Published private(set) var softwareDataUsage: [SoftwareDataUsage] = []
    @Published private(set) var isMeasuringSoftwareData = false
    @Published private(set) var isDiscoveringSoftware = false
    @Published private(set) var softwareDataScanIncomplete = false
    @Published private var qqInboxSelected = true
    @Published private(set) var qqReceivedFiles = QQReceivedFilesResult()
    @Published private(set) var isScanningQQReceivedFiles = false
    @Published private(set) var hasScannedQQReceivedFiles = false
    @Published private(set) var qqReceivedCustomFolder: URL?
    @Published var qqReceivedSearch = ""
    @Published private var pendingSoftwareID: String?
    var isRestoringSoftware: Bool { pendingSoftwareID != nil }
    var softwareIDForSession: String { pendingSoftwareID ?? selectedSoftwareID }
    private var softwareCatalog: [String: SoftwareDataApp]?
    private var discoveryTask: Task<Void, Never>?
    private var measurementTask: Task<Void, Never>?
    private var qqScanTask: Task<Void, Never>?
    let applicationRoots: [URL]?
    private(set) var pendingFiles: [StorageCleanupFile] = []
    private let home: URL
    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var configurationAtScan: StorageCleanupConfiguration?
    private var sourceNames: [String: String] = [:]
    private var sourceLanguage = ""
    private var cachedOwners: [String]?
    private static let ignoreKey = "StorageCleanup.ignored.v1"
    private static let historyKey = "StorageCleanup.history.v1"
    private static let downloadFolderKey = "StorageCleanup.baiduDownloadFolder.v1"
    private static let qqFolderKey = "StorageCleanup.qqReceivedFolder.v1"

    init(home: URL = FileSystemService.realHomeDirectory(), defaults: UserDefaults = .standard, softwareMode: Bool = false,
         applicationRoots: [URL]? = nil) {
        self.applicationRoots = applicationRoots
        self.home = home.resolvingSymlinksInPath(); self.defaults = defaults; self.softwareMode = softwareMode
        ignored = (defaults.stringArray(forKey: Self.ignoreKey) ?? []).map { URL(fileURLWithPath: $0) }
        downloadFolder = defaults.string(forKey: Self.downloadFolderKey).map { URL(fileURLWithPath: $0) }
        qqReceivedCustomFolder = defaults.string(forKey: Self.qqFolderKey).map { URL(fileURLWithPath: $0) }
        if let data = defaults.data(forKey: Self.historyKey), let value = try? JSONDecoder().decode([StorageCleanupHistoryEntry].self, from: data) {
            history = Array(value.prefix(30))
        } else { history = [] }
    }
    deinit { task?.cancel(); discoveryTask?.cancel(); measurementTask?.cancel(); qqScanTask?.cancel() }
    var busy: Bool { isScanning || isCleaning }
    var isBaidu: Bool { softwareMode && selectedSoftwareID == StorageCleanupService.baiduBundleID }
    var isQQ: Bool { softwareMode && selectedSoftwareID == QQReceivedFilesService.bundleID }
    var showsQQReceivedFiles: Bool { isQQ && qqInboxSelected }
    var availableKinds: [StorageCleanupKind] { softwareMode ? (isBaidu ? [.download, .cache, .log] : [.cache, .log]) : StorageCleanupKind.allCases }
    var folderPickerTitle: String { isBaidu ? L("software.baiduChooseFolder", "选择百度网盘下载目录…") : L("cleanup.chooseFolder", "选择大文件扫描目录…") }
    var downloadScopeDescription: String {
        let roots = StorageCleanupService.baiduDownloadRoots(configuration)
        return roots.isEmpty ? L("software.baiduMissing", "未找到常见下载目录，请选择百度网盘实际使用的下载文件夹。") : roots.map(\.path).joined(separator: "\n")
    }
    var softwareTitle: String { softwareChoices.first { $0.id == selectedSoftwareID }?.title ?? selectedSoftwareID }
    private nonisolated static func cleanupCatalog(installed: [SoftwareDataApp], home: URL, downloadFolder: URL?, applicationRoots: [URL]?) -> [String: SoftwareDataApp] {
        let discovered = installed.filter { !$0.locations.isEmpty || $0.id == QQReceivedFilesService.bundleID }
        guard !Task.isCancelled else { return [:] }
        var catalog = Dictionary(uniqueKeysWithValues: discovered.map { ($0.id, $0) })
        let names = ["com.google.chrome": "Google Chrome", "com.microsoft.edgemac": "Microsoft Edge",
                     "com.brave.browser": "Brave", "com.microsoft.vscode": "Visual Studio Code",
                     "com.tinyspeck.slackmacgap": "Slack", "com.hnc.discord": "Discord",
                     "com.microsoft.teams2": "Microsoft Teams", "com.baidu.netdisk": L("software.baidu", "百度网盘")]
        var ruleLocations: [String: [SoftwareDataLocation]] = [:]
        var ruleNames: [String: String] = [:]
        let config = StorageCleanupConfiguration(home: home, downloadFolder: downloadFolder, kinds: [.cache, .log, .download])
        for rule in StorageCleanupService.rules(config) {
            guard let rawID = rule.bundleID else { continue }
            let id = rawID.lowercased()
            guard catalog[id] == nil else { continue }
            let name = names[id] ?? rule.owner
            guard SoftwareCleanupApp.isVisible(id: id, name: name) else { continue }
            ruleNames[id] = name
            if rule.kind == .cache || rule.kind == .log {
                ruleLocations[id, default: []].append(SoftwareDataLocation(url: rule.root, kind: rule.kind == .cache ? .cache : .log))
            }
        }
        for (id, name) in ruleNames {
            let roots = (ruleLocations[id] ?? []).sorted { $0.id < $1.id }
            catalog[id] = SoftwareDataApp(id: id, name: name, locations: roots)
        }
        let baidu = StorageCleanupService.baiduBundleID
        if catalog[baidu] == nil, applicationRoots == nil, NSWorkspace.shared.urlForApplication(withBundleIdentifier: baidu) != nil {
            catalog[baidu] = SoftwareDataApp(id: baidu, name: L("software.baidu", "百度网盘"), locations: [])
        }
        return catalog
    }

    func prepareSoftwarePage() {
        guard softwareMode else { return }
        if !softwarePageActive {
            softwarePageActive = true
            refreshSoftwareChoices()
        }
        prepareSelectedSoftware()
    }

    func restoreSoftwareSelection(_ id: String) {
        if softwareChoices.contains(where: { $0.id == id }) {
            selectSoftware(id)
        } else if softwareCatalog == nil {
            pendingSoftwareID = id
        } else {
            selectSoftware("wechat")
        }
    }

    func refreshSoftwareChoices() {
        guard softwareMode, !isCleaning, !isDiscoveringSoftware else { return }
        let home = home, roots = applicationRoots, downloads = downloadFolder
        analysis.beginDiscovery()
        isDiscoveringSoftware = true
        discoveryTask = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                let installed = SoftwareDataService.discover(home: home, applicationRoots: roots, includeAllInstalled: true, cancelled: { Task.isCancelled })
                return (installed, Self.cleanupCatalog(installed: installed, home: home, downloadFolder: downloads, applicationRoots: roots))
            }
            let (installed, catalog) = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, !Task.isCancelled else { return }
            self.analysis.analyze(installed, home: home)
            self.applySoftwareCatalog(catalog)
            self.isDiscoveringSoftware = false
            self.discoveryTask = nil
        }
    }

    private func applySoftwareCatalog(_ catalog: [String: SoftwareDataApp]) {
        softwareCatalog = catalog
        var apps: [String: SoftwareCleanupApp] = [:]
        for app in catalog.values where !app.id.hasPrefix("com.tencent.xinwechat") && !app.id.hasPrefix("com.tencent.wechat") {
            guard SoftwareCleanupApp.isVisible(id: app.id, name: app.name) else { continue }
            apps[app.id] = SoftwareCleanupApp(id: app.id, name: app.name)
        }
        // Keep the selection stable if its last data directory disappears during refresh.
        if selectedSoftwareID != "wechat", apps[selectedSoftwareID] == nil,
           let selected = softwareChoices.first(where: { $0.id == selectedSoftwareID }),
           SoftwareCleanupApp.isVisible(id: selected.id, name: selected.name) { apps[selectedSoftwareID] = selected }
        softwareChoices = [SoftwareCleanupApp(id: "wechat", name: "WeChat")] + apps.values.sorted {
            $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if let requested = pendingSoftwareID {
            selectSoftware(apps[requested] == nil ? "wechat" : requested)
            prepareSelectedSoftware()
        }
        measureSelectedLocations()
    }

    func prepareSelectedSoftware() {
        guard softwareMode, selectedSoftwareID != "wechat", !isBaidu, !isRestoringSoftware, !isCleaning else { return }
        if showsQQReceivedFiles {
            if !hasScannedQQReceivedFiles && !isScanningQQReceivedFiles { refreshQQReceivedFiles() }
        } else if !hasScanned && !isScanning { scan() }
        if !isDiscoveringSoftware, softwareDataUsage.isEmpty, !isMeasuringSoftwareData { measureSelectedLocations() }
    }

    func refreshSelectedSoftware() {
        guard softwareMode, !isCleaning else { return }
        softwareDataScanIncomplete = false
        refreshSoftwareChoices()
        if showsQQReceivedFiles { refreshQQReceivedFiles() }
        else if selectedSoftwareID != "wechat", !isScanning { scan() }
    }

    func setShowsQQReceivedFiles(_ value: Bool) {
        guard isQQ, !isCleaning, qqInboxSelected != value else { return }
        discardPendingTrash()
        qqInboxSelected = value
        if value { stopCandidateScanForNavigation() }
        else { stopQQScan() }
        prepareSelectedSoftware()
    }

    func refreshQQReceivedFiles() {
        guard showsQQReceivedFiles else { return }
        qqScanTask?.cancel()
        let home = home, folder = qqReceivedCustomFolder
        let containers = softwareCatalog?[selectedSoftwareID]?.locations.filter { $0.kind == .container }.map(\.url) ?? []
        isScanningQQReceivedFiles = true
        qqScanTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                QQReceivedFilesService.scan(home: home, containerData: containers, customFolder: folder, cancelled: { Task.isCancelled })
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, !Task.isCancelled else { return }
            self.qqReceivedFiles = result
            self.hasScannedQQReceivedFiles = true
            self.isScanningQQReceivedFiles = false
            self.qqScanTask = nil
        }
    }

    @discardableResult
    func chooseQQReceivedFolder(_ url: URL) -> Bool {
        guard showsQQReceivedFiles, QQReceivedFilesService.isValidCustomFolder(url, home: home) else { return false }
        qqReceivedCustomFolder = url.standardizedFileURL
        defaults.set(qqReceivedCustomFolder?.path, forKey: Self.qqFolderKey)
        refreshQQReceivedFiles()
        return true
    }

    func resetQQReceivedFolder() {
        guard showsQQReceivedFiles, qqReceivedCustomFolder != nil else { return }
        qqReceivedCustomFolder = nil
        defaults.removeObject(forKey: Self.qqFolderKey)
        refreshQQReceivedFiles()
    }

    private func stopQQScan() {
        guard isScanningQQReceivedFiles else { return }
        qqScanTask?.cancel()
        qqScanTask = nil
        isScanningQQReceivedFiles = false
        hasScannedQQReceivedFiles = false
    }

    private func measureSelectedLocations() {
        guard selectedSoftwareID != "wechat", !isBaidu else { return }
        measurementTask?.cancel()
        let locations = softwareCatalog?[selectedSoftwareID]?.locations ?? []
        softwareDataLocations = locations
        softwareDataUsage = []
        isMeasuringSoftwareData = !locations.isEmpty && !softwareDataScanIncomplete
        guard isMeasuringSoftwareData else { measurementTask = nil; return }
        measurementTask = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                SoftwareDataService.measure(locations, cancelled: { Task.isCancelled })
            }
            let usage = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, !Task.isCancelled else { return }
            self.softwareDataUsage = usage
            self.isMeasuringSoftwareData = false
            self.measurementTask = nil
        }
    }

    func leaveSoftwarePage() {
        softwarePageActive = false
        analysis.cancel()
        stopQQScan()
        guard isDiscoveringSoftware || isMeasuringSoftwareData || isScanning || softwareDataScanIncomplete else { return }
        discoveryTask?.cancel()
        discoveryTask = nil
        isDiscoveringSoftware = false
        if isMeasuringSoftwareData { stopMeasurement() }
        softwareDataScanIncomplete = false
        stopCandidateScanForNavigation()
    }

    private func stopCandidateScanForNavigation() {
        guard isScanning else { return }
        task?.cancel(); task = nil; generation = UUID()
        isScanning = false; hasScanned = false; scanNeedsRefresh = true
        discardPendingTrash()
    }

    private func stopMeasurement() {
        measurementTask?.cancel()
        measurementTask = nil
        isMeasuringSoftwareData = false
    }

    func cancelSoftwareDataMeasurement() {
        stopMeasurement()
        softwareDataScanIncomplete = true
    }

    @discardableResult
    func selectSoftware(_ id: String) -> Bool {
        guard softwareMode, !isCleaning, softwareChoices.contains(where: { $0.id == id }) else { return false }
        pendingSoftwareID = nil
        guard id != selectedSoftwareID else { return true }
        stopQQScan()
        qqReceivedFiles = QQReceivedFilesResult(); hasScannedQQReceivedFiles = false
        qqInboxSelected = true; qqReceivedSearch = ""
        task?.cancel(); task = nil; generation = UUID(); isScanning = false
        stopMeasurement()
        softwareDataUsage = []; softwareDataLocations = []; softwareDataScanIncomplete = false
        selectedSoftwareID = id
        result = StorageCleanupScanResult(); display = Display(); progress = StorageCleanupProgress()
        selection = []; pendingFiles = []; confirmsTrash = false; configurationAtScan = nil
        hasScanned = false; message = nil; search = ""; category = "all"; owner = "all"; scanScope = "all"
        scanNeedsRefresh = false
        return true
    }
    var configuration: StorageCleanupConfiguration {
        StorageCleanupConfiguration(home: home, largeFolder: largeFolder, downloadFolder: downloadFolder,
                                    weChatFolders: (defaults.stringArray(forKey: WeChatCleanupService.customRootsPreferenceKey) ?? []).map { URL(fileURLWithPath: $0) }, ignored: ignored,
                                    kinds: (StorageCleanupKind(rawValue: scanScope).map { Set([$0]) } ?? Set(availableKinds)).intersection(availableKinds),
                                    bundleIDs: softwareMode ? (selectedSoftwareID == "wechat" ? [] : [selectedSoftwareID]) : nil,
                                    minimumAgeDays: minimumAgeDays, minimumLargeBytes: Int64(minimumLargeMB) * 1024 * 1024)
    }
    var owners: [String] {
        refreshSourceLanguage()
        let names: [String]
        if let cachedOwners { names = cachedOwners }
        else {
            names = Set(result.files.lazy.map { self.sourceOwner(for: $0) })
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            cachedOwners = names
        }
        guard owner != "all", !names.contains(owner) else { return names }
        return (names + [owner]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    private func updateSelection(_ ids: Set<String>) {
        selected = CleanupSelection(in: display.rows, matching: ids, size: \.size)
    }
    var selectedFiles: [StorageCleanupFile] { selected.files }
    var selectedCount: Int { selected.files.count }
    var selectedBytes: Int64 { selected.bytes }
    var totalBytes: Int64 { display.kindBytes.values.reduce(0, +) }

    private func refreshSourceLanguage() {
        let language = Localization.languageCode
        if sourceLanguage != language { sourceNames = [:]; cachedOwners = nil; sourceLanguage = language }
    }
    private func sourceOwner(for file: StorageCleanupFile) -> String {
        guard let id = file.rule.bundleID else { return file.rule.owner }
        if softwareMode && id.lowercased() == selectedSoftwareID { return softwareTitle }
        let key = id + "\n" + file.rule.owner
        if let name = sourceNames[key] { return name }
        let name = SoftwareCleanupApp.sourceName(id: id, fallback: file.rule.owner)
        sourceNames[key] = name
        return name
    }
    func displayOwner(for file: StorageCleanupFile) -> String {
        guard file.rule.bundleID != nil else { return file.rule.owner }
        refreshSourceLanguage()
        return ownerTitle(sourceOwner(for: file))
    }
    func ownerTitle(_ value: String) -> String {
        if value == SoftwareCleanupApp.otherSourceID { return L("cleanup.otherApps", "其他应用") }
        // Also cover an existing filter whose source disappeared after a scan.
        if AppDataService.looksLikeBundleID(value) {
            let name = SoftwareCleanupApp.sourceName(id: value, fallback: value)
            return name == SoftwareCleanupApp.otherSourceID ? L("cleanup.otherApps", "其他应用") : name
        }
        return value
    }
    func accept(_ result: StorageCleanupScanResult) {
        self.result = result; sourceNames = [:]; hasScanned = true
        rebuild()
    }
    private func filtersChanged() {
        discardPendingTrash()
        rebuild()
    }
    func rebuild() {
        if owner != "all" { refreshSourceLanguage() }
        var filtered = result.files.filter {
            (category == "all" || $0.rule.kind.rawValue == category) && (owner == "all" || sourceOwner(for: $0) == owner)
                && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.url.path.localizedCaseInsensitiveContains(search))
        }
        filtered.sort {
            switch sort {
            case "name": return $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case "date": return $0.modified == $1.modified ? $0.id < $1.id : $0.modified < $1.modified
            default: return $0.size == $1.size ? $0.id < $1.id : $0.size > $1.size
            }
        }
        let pages = max(1, (filtered.count + Self.pageSize - 1) / Self.pageSize)
        var kindBytes: [String: Int64] = [:]
        var kindCounts: [String: Int] = [:]
        for file in result.files {
            kindBytes[file.rule.kind.rawValue, default: 0] += file.size
            kindCounts[file.rule.kind.rawValue, default: 0] += 1
        }
        display = Display(filtered: filtered, rows: Array(filtered.prefix(Self.pageSize)),
                          pages: pages, bytes: filtered.reduce(0) { $0 + $1.size },
                          kindBytes: kindBytes, kindCounts: kindCounts)
    }
    func goToPage(_ target: Int) {
        let page = min(max(0, target), display.pages - 1)
        guard page != display.page else { return }
        var next = display
        next.page = page
        next.rows = Array(next.filtered.dropFirst(page * Self.pageSize).prefix(Self.pageSize))
        display = next
    }
    func selectAll() {
        guard !busy, !scanNeedsRefresh, !showsQQReceivedFiles else { return }
        selection = Set(display.rows.lazy.map(\.id))
    }
    private func invalidateScanSettings() {
        guard hasScanned || isScanning else { return }
        scanNeedsRefresh = true
        discardPendingTrash()
    }
    @discardableResult
    func chooseFolder(_ url: URL) -> Bool {
        guard !busy else { return false }
        let target = url.resolvingSymlinksInPath()
        guard StorageCleanupService.allowedLargeFolder(target, home: home) else {
            message = L("cleanup.invalidFolder", "请选择个人文件夹内的普通子目录；不支持个人文件夹根目录、Library、隐藏目录或应用包。")
            return false
        }
        if isBaidu {
            downloadFolder = target
            defaults.set(target.path, forKey: Self.downloadFolderKey)
            resetDownloadScan()
        } else if largeFolder != target { largeFolder = target; invalidateScanSettings() }
        return true
    }
    func useDefaultDownloadFolders() {
        guard !busy else { return }
        downloadFolder = nil; defaults.removeObject(forKey: Self.downloadFolderKey)
        resetDownloadScan()
    }
    private func resetDownloadScan() {
        result = StorageCleanupScanResult(); display = Display(); progress = StorageCleanupProgress()
        selection = []; pendingFiles = []; confirmsTrash = false; configurationAtScan = nil; hasScanned = false
        search = ""; category = "all"; owner = "all"; scanScope = "all"; message = nil
        scanNeedsRefresh = false
    }
    func useDefaultFolders() {
        guard !busy, largeFolder != nil else { return }
        largeFolder = nil; invalidateScanSettings()
    }
    func ignore(_ url: URL) {
        guard !busy else { return }
        let url = url.standardizedFileURL
        if !ignored.contains(url) { ignored.append(url) }
        defaults.set(ignored.map(\.path), forKey: Self.ignoreKey)
        result.files.removeAll { StorageCleanupService.contains($0.url, in: url) }
        rebuild()
    }
    func removeIgnore(_ url: URL) {
        guard !busy else { return }
        ignored.removeAll { $0 == url }; defaults.set(ignored.map(\.path), forKey: Self.ignoreKey)
        invalidateScanSettings()
    }
    func cancel() {
        if isCleaning { isStoppingCleanup = true }
        if isMeasuringSoftwareData || (isDiscoveringSoftware && selectedSoftwareID != "wechat" && !isBaidu) {
            cancelSoftwareDataMeasurement()
        }
        task?.cancel()
    }
    func scan() {
        guard !busy, !showsQQReceivedFiles else { return }
        let id = UUID(); generation = id
        let config = configuration; configurationAtScan = config
        let running = StorageCleanupService.runningBundleIDs()
        discardPendingTrash()
        isScanning = true; scanNeedsRefresh = false; message = nil; progress = StorageCleanupProgress()
        task = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                StorageCleanupService.scan(config, running: running, cancelled: { Task.isCancelled }) { value in
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == id, self.isScanning else { return }
                        self.progress = value
                    }
                }
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, self.generation == id else { return }
            self.accept(result); self.isScanning = false; self.task = nil
        }
    }
    func requestTrash(_ ids: Set<String>? = nil) {
        guard !busy, !scanNeedsRefresh, !showsQQReceivedFiles else { return }
        if let ids { selection = ids }
        pendingFiles = selectedFiles
        confirmsTrash = !pendingFiles.isEmpty
    }
    func discardPendingTrash() {
        guard !isCleaning else { return }
        selection = []
        clearTrashConfirmation()
    }
    private func clearTrashConfirmation() {
        pendingFiles = []
        if confirmsTrash { confirmsTrash = false }
    }
    func dismissMessage() { message = nil }
    static func outcomeMessage(_ outcome: StorageCleanupOutcome) -> String {
        let limit = 30
        let details = outcome.failures.prefix(limit)
        let omitted = outcome.failures.count - details.count
        return L("cleanup.outcome", "已移到废纸篓 %d 项（%@），跳过或失败 %d 项。", outcome.removed.count,
                 FileItem.formatSize(outcome.bytes), outcome.failures.count)
            + (outcome.cancelled ? "\n" + L("cleanup.cancelled", "已取消，结果不完整。") : "")
            + (details.isEmpty ? "" : "\n" + details.joined(separator: "\n"))
            + (omitted == 0 ? "" : "\n" + L("cleanup.failuresOmitted", "另有 %d 项跳过或失败，未在此列出。", omitted))
    }
    func clean() {
        guard !busy, !showsQQReceivedFiles, !scanNeedsRefresh, !FileOperationHistory.shared.isBusy, !pendingFiles.isEmpty, var config = configurationAtScan else { return }
        let files = pendingFiles; pendingFiles = []
        let previousResult = result
        // The confirmed scan fixes the eligibility settings; the current ignore
        // list can only further restrict that plan.
        config.ignored = ignored; config.now = Date()
        isCleaning = true; message = nil; cleaningIndex = 0; cleaningTotal = files.count; isStoppingCleanup = false
        TabDiagnostics.shared.record("cleanup.started", detail: "count=\(files.count) software=\(softwareMode)")
        task = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                var lastProgress = 0.0
                let outcome = StorageCleanupService.trash(files, config: config, cancelled: { Task.isCancelled }) { index in
                    let now = ProcessInfo.processInfo.systemUptime
                    guard index == 1 || now - lastProgress >= 0.2 else { return }
                    lastProgress = now
                    Task { @MainActor [weak self] in
                        guard let self, self.isCleaning else { return }
                        self.cleaningIndex = index
                    }
                }
                var updatedResult = previousResult
                updatedResult.removeTrashedFiles(outcome.removed)
                return (outcome, updatedResult)
            }
            let (outcome, updatedResult) = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self else { return }
            self.result = updatedResult
            self.rebuild()
            FileOperationHistory.shared.record(title: self.softwareMode ? self.softwareTitle : L("cleanup.title", "空间清理"), moves: outcome.moves)
            let entry = StorageCleanupHistoryEntry(date: Date(), count: outcome.removed.count, bytes: outcome.bytes,
                                                   failures: outcome.failures.count, cancelled: outcome.cancelled,
                                                   softwareName: self.softwareMode ? self.softwareTitle : nil)
            self.history.insert(entry, at: 0); self.history = Array(self.history.prefix(30))
            if let data = try? JSONEncoder().encode(self.history) { self.defaults.set(data, forKey: Self.historyKey) }
            self.message = Self.outcomeMessage(outcome)
            self.isCleaning = false; self.isStoppingCleanup = false; self.task = nil
            if self.softwareMode && !outcome.removed.isEmpty { self.refreshSoftwareChoices() }
            TabDiagnostics.shared.record("cleanup.finished", detail: "moved=\(outcome.removed.count) skipped=\(outcome.failures.count) cancelled=\(outcome.cancelled)")
        }
    }
}

/// Limit native table updates and context-menu actions to rows on the current page.
struct CleanupPageSelection {
    private let pageIDs: Set<String>

    init<Rows: Collection>(_ rows: Rows) where Rows.Element: Identifiable, Rows.Element.ID == String {
        pageIDs = Set(rows.lazy.map(\.id))
    }

    func visible(in selection: Set<String>) -> Set<String> {
        pageIDs.filter(selection.contains)
    }

    func updating(_ selection: Set<String>, to newPageSelection: Set<String>) -> Set<String>? {
        guard newPageSelection.isSubset(of: pageIDs) else { return nil }
        guard selection != newPageSelection else { return nil }
        return newPageSelection
    }

    func contextTargets(_ ids: Set<String>, in selection: Set<String>) -> Set<String> {
        guard !ids.isEmpty, ids.isSubset(of: pageIDs) else { return [] }
        return ids.isSubset(of: selection) ? visible(in: selection) : ids
    }
}
