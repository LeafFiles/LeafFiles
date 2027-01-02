// 浏览状态：导航历史、排序、选择、剪贴板、视图模式
import AppKit
import Combine
import Foundation
import SwiftUI

enum SidebarSelection: Hashable {
    case home
    case thisPC
    case folder(URL)
    case applications
    case appData
    case fileShelf
    case weChatCleanup
    case storageCleanup
    /// 安卓设备页（显示该设备的存储位置）
    case androidDevice(serial: String)
    case category(FileCategory)
    case finderTag(FinderTagColor)
}

enum CleanupSection: String, Codable {
    case general, software
}

enum ViewLayout: String, CaseIterable {
    case details, icons, cards, columns

    var title: String {
        switch self {
        case .details: return L("layout.details", "详细信息")
        case .columns: return L("layout.columns", "分栏")
        case .icons: return L("layout.icons", "大图标")
        case .cards: return L("layout.cards", "卡片")
        }
    }

    var symbol: String {
        switch self {
        case .details: return "list.bullet"
        case .columns: return "rectangle.split.3x1"
        case .icons: return "square.grid.2x2"
        case .cards: return "rectangle.grid.2x2"
        }
    }
}

enum SortField: String, CaseIterable {
    case name, modified, type, size

    var localizedTitle: String {
        switch self {
        case .name: return WLocalizedString("sort.name", comment: "按名称")
        case .modified: return WLocalizedString("sort.modified", comment: "按修改日期")
        case .type: return WLocalizedString("sort.type", comment: "按类型")
        case .size: return WLocalizedString("sort.size", comment: "按大小")
        }
    }
}

enum IconPositionStorage {
    static let key = "IconPositions.v1"
    static let didReset = Notification.Name("LeafFiles.IconPositionsDidReset")
}

struct ClipboardPayload {
    enum Mode { case copy, cut }
    var mode: Mode
    var urls: [URL]

    var localizedVerb: String {
        mode == .copy
            ? WLocalizedString("clipboard.copied", comment: "已复制")
            : WLocalizedString("clipboard.cut", comment: "已剪切")
    }
}

@MainActor
final class BrowserModel: ObservableObject {
    /// Route new-tab navigation through the window that owns this model.
    weak var tabManager: TabManager?

    // 导航
    @Published var selection: SidebarSelection? {
        didSet { if oldValue != selection { updateDirectoryDisplay() } }
    }
    @Published private(set) var currentDirectory: URL?
    @Published private(set) var items: [FileItem] = []
    @Published private var fileSelectedIDs: Set<String> = []
    var selectedIDs: Set<String> {
        get {
            if let store = activeStorageCleanup { return store.selection }
            if isQQReceivedFilesView { return [] }
            return isWeChatAttachmentsView ? weChatCleanup.selection : fileSelectedIDs
        }
        set {
            if let store = activeStorageCleanup { store.selection = newValue }
            else if isWeChatAttachmentsView { weChatCleanup.selection = newValue }
            else if !isQQReceivedFilesView { fileSelectedIDs = newValue }
        }
    }
    @Published private(set) var isSearching = false
    @Published private(set) var searchResults: [FileItem] = []
    @Published private(set) var searchQuery = ""
    @Published var searchCriteria = FileSearchCriteria()
    @Published private(set) var scanReport = FileScanReport()
    private var searchLimit = 400
    private var categoryLimit = 800
    private var categoryDepth = 4
    private var scanEntryLimit = 100_000
    private var searchCancellation: ScanCancellation?
    private var categoryCancellation: ScanCancellation?
    private var searchID = UUID()
    private var categoryID = UUID()
    /// 分类视图结果（在整个可浏览范围内按类型收集）
    @Published private(set) var categoryResults: [FileItem] = []
    @Published private(set) var isLoadingCategory = false

    // 主页（Home）
    @Published private(set) var quickAccess: [SidebarPlace] = []
    @Published private(set) var pinnedFolders: [URL] = []
    @Published private(set) var recentEntries: [RecentEntry] = []
    @Published private(set) var isLoadingHome = false
    @Published var showAllRecent = false

    // 此电脑（This PC）
    @Published private(set) var drives: [DriveInfo] = []
    @Published private(set) var isLoadingDrives = false
    /// 应用数据目录列表与加载状态
    @Published private(set) var appDataItems: [AppDataItem] = []
    @Published private(set) var isLoadingAppData = false
    @Published private(set) var needsFullDiskAccess = false
    /// 安卓目录条目（保留原始信息用于 MTP 操作）
    @Published private(set) var androidEntries: [AndroidEntry] = []
    @Published private(set) var isLoadingAndroid = false
    /// 传输进度（上传/下载时非空）
    @Published var transferProgress: AndroidTransferProgress?
    /// 压缩/解压进度
    @Published var archiveProgress: ArchiveProgress?
    @Published var archivePreviewRequest: ArchivePreviewRequest?
    @Published var openWithRequest: OpenWithRequest?
    private var pendingOpenWith: [OpenWithRequest] = []
    private var archiveCancellation: ScanCancellation?
    private var archiveID = UUID()
    private var transferTask: Task<Void, Never>?
    private var transferCancellation: ScanCancellation?
    private var transferSerial: String?
    @Published private(set) var isOpeningAndroidFile = false
    private var androidOpenTask: Task<Void, Never>?
    private var androidOpenCancellation: ScanCancellation?
    private var androidOpenID = UUID()
    private var androidOpenSerial: String?
    private var androidConnectionIdentity: String?
    private var androidDevicesSubscription: AnyCancellable?
    private var volumesSubscription: AnyCancellable?
    private var browsingNetworkLocation: MountedNetworkLocation?
    private let androidRegistry: AndroidDeviceRegistry
    private let androidOpenService: AndroidOpenService
    private let androidOpenHandler: (([URL], Bool) -> Void)?
    private let androidVideoHandler: ((AndroidEntry, Bool, ScanCancellation) async throws -> Void)?
    @Published private(set) var fileTransferProgress: FileTransferProgress?
    @Published private(set) var deletionProgress: FileDeletionProgress?
    private var deletionCancellation: ScanCancellation?
    private var deletionID = UUID()
    @Published var lastTransferOutcome: FileTransferOutcome?
    private(set) var fileTransferJob: TransferJob?
    private var directoryWatcher: DirectoryWatcher?
    private var watchedDirectory: URL?
    private var watchesChanges = false
    private var directoryRefreshTask: Task<Void, Never>?
    private var isNaming = false
    private var deferredNamingRefresh: URL?
    private var filesChangedSubscription: AnyCancellable?

    private static let folderDisplaysKey = "FolderDisplays.v1"
    private static let displayChanged = Notification.Name("LeafFiles.folderDisplayChanged")
    private var displaySubscription: AnyCancellable?
    var documentTreeRoot: URL?
    var expandedDocumentFolders: Set<URL> = []
    var selectedDocument: URL?
    private var displayPath: String?
    private(set) var underlyingDisplay: FolderDisplay?

    // 视图选项
    @Published var layoutRaw: String = UserDefaults.standard.string(forKey: "ViewLayout") ?? ViewLayout.details.rawValue
    @Published private(set) var gridDensity = GridDensity.preferred
    @Published var showHidden = UserDefaults.standard.bool(forKey: "ShowHiddenFiles")
    @Published private var sortFieldRaw: String = UserDefaults.standard.string(forKey: "SortField") ?? SortField.name.rawValue
    static let foldersFirstKey = "SortFoldersFirst"
    @Published var foldersFirst = (UserDefaults.standard.object(forKey: BrowserModel.foldersFirstKey) as? Bool) ?? true
    @Published private var sortAscending: Bool = (UserDefaults.standard.object(forKey: "SortAscending") as? Bool) ?? true

    // 剪贴板
    let clipboardStore: FileClipboard
    var clipboard: ClipboardPayload? { clipboardStore.localPayload }
    var cutItemIDs: Set<String> {
        if let payload = clipboardStore.localPayload, payload.mode == .cut {
            return Set(payload.urls.map { FileItem.canonicalID(for: $0) })
        }
        if let payload = clipboardStore.androidPayload, payload.isCut {
            return Set(payload.entries.map { FileItem.canonicalID(for: $0.url) })
        }
        return []
    }

    var canPaste: Bool {
        guard !isAggregatedView, let currentDirectory else { return false }
        return canPaste(into: currentDirectory)
    }

    func canPaste(into directory: URL) -> Bool {
        guard canMutateFiles else { return false }
        if AndroidURL.isAndroid(directory) { return clipboard != nil || androidClipboard != nil }
        return directory.isFileURL && clipboard != nil
    }

    func pasteTitle(into directory: URL?) -> String {
        guard let directory else { return L("action.paste", "粘贴") }
        let folder = directory.lastPathComponent.isEmpty ? "/" : directory.lastPathComponent
        if AndroidURL.isAndroid(directory), clipboard != nil { return L("transfer.uploadInto", "上传到「%@」", folder) }
        let moving = AndroidURL.isAndroid(directory) ? androidClipboard?.isCut == true : clipboard?.mode == .cut
        return moving ? L("transfer.moveInto", "移动到「%@」", folder) : L("transfer.copyInto", "复制到「%@」", folder)
    }
    var canMutateFiles: Bool {
        !isBusy && directoryReadError == nil && !FileOperationHistory.shared.isBusy && fileTransferProgress == nil && archiveProgress == nil && transferProgress == nil && deletionProgress == nil
            && (!isWeChatAttachmentsView || (!weChatCleanup.isScanning && !weChatCleanup.isCleaning))
            && (activeStorageCleanup?.busy != true) && !isQQReceivedFilesView
    }
    var deleteActionTitle: String { isAndroidPath ? L("android.deletePermanent", "永久删除…") : L("action.moveToTrash", "移到废纸篓") }
    var confirmAndroidDeletion: (([AndroidEntry]) -> Bool)?
    @Published var statusMessage: String = ""
    @Published var folderPickerRequest: FolderPickerRequest?
    @Published var errorMessage: String?
    @Published private(set) var directoryReadError: String?
    @Published var isBusy = false
    @Published var categoryFilter: FileCategory?

    let engine: FSEngine
    private var cleanupBacking: WeChatCleanupModel?
    private var storageBacking: StorageCleanupModel?
    private var softwareBacking: StorageCleanupModel?
    var initializedCleanupCount: Int { [cleanupBacking != nil, storageBacking != nil, softwareBacking != nil].filter { $0 }.count }
    var cleanupIsCleaning: Bool { cleanupBacking?.isCleaning == true || storageBacking?.isCleaning == true || softwareBacking?.isCleaning == true }
    var weChatCleanup: WeChatCleanupModel {
        if let cleanupBacking { return cleanupBacking }
        let value = WeChatCleanupModel()
        cleanupBacking = value
        cleanupSubscription = value.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return value
    }
    var storageCleanup: StorageCleanupModel {
        if let storageBacking { return storageBacking }
        let value = StorageCleanupModel()
        storageBacking = value
        storageCleanupSubscription = value.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return value
    }
    var softwareCleanup: StorageCleanupModel {
        if let softwareBacking { return softwareBacking }
        let value = StorageCleanupModel(softwareMode: true)
        softwareBacking = value
        softwareCleanupSubscription = value.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return value
    }
    private var softwareCleanupSubscription: AnyCancellable?
    private var storageCleanupSubscription: AnyCancellable?
    private var backStack: [SidebarSelection] = []
    private var forwardStack: [SidebarSelection] = []
    private var listingTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var categoryTask: Task<Void, Never>?
    private var homeTask: Task<Void, Never>?
    private var navigationID = UUID()
    private var languageSubscription: AnyCancellable?
    private var cleanupSubscription: AnyCancellable?
    private var clipboardSubscription: AnyCancellable?
    private var categorySettingsSubscription: AnyCancellable?
    private var activeCategoryRule: CategoryScanRule?

    init(engine: FSEngine, startDirectory: URL?, cleanupModel: WeChatCleanupModel? = nil, storageCleanupModel: StorageCleanupModel? = nil, softwareCleanupModel: StorageCleanupModel? = nil, clipboardStore: FileClipboard? = nil, androidRegistry: AndroidDeviceRegistry? = nil, androidOpenService: AndroidOpenService? = nil, androidOpenHandler: (([URL], Bool) -> Void)? = nil, androidVideoHandler: ((AndroidEntry, Bool, ScanCancellation) async throws -> Void)? = nil) {
        self.engine = engine
        self.androidRegistry = androidRegistry ?? .shared
        self.androidOpenService = androidOpenService ?? .shared
        self.androidOpenHandler = androidOpenHandler
        self.androidVideoHandler = androidVideoHandler
        self.clipboardStore = clipboardStore ?? .shared
        self.cleanupBacking = cleanupModel
        self.storageBacking = storageCleanupModel
        self.softwareBacking = softwareCleanupModel
        categorySettingsSubscription = engine.categoryScan.$configuration.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] configuration in
                guard let self, !self.isSuspended, let category = self.categoryFilter else { return }
                guard configuration.rule(for: category) != self.activeCategoryRule else { return }
                self.loadCategory(category)
            }
        androidDevicesSubscription = self.androidRegistry.$devices.dropFirst().sink { [weak self] devices in
            self?.androidConnectionsChanged(devices)
        }
        volumesSubscription = NotificationCenter.default.publisher(for: .winFileVolumesChanged)
            .receive(on: RunLoop.main).sink { [weak self, weak engine] note in
                guard let self, let engine, (note.object as? FSEngine) === engine,
                      !self.isSuspended else { return }
                if let category = self.categoryFilter { self.loadCategory(category) }
                else if self.isThisPCView { self.reload() }
                else if let directory = self.currentDirectory,
                        let location = self.browsingNetworkLocation, location.contains(directory),
                        self.fileTransferProgress == nil, self.archiveProgress == nil, self.deletionProgress == nil,
                        !engine.networkLocations.contains(location) || self.directoryReadError != nil {
                    self.load(directory: directory, resetCategory: false)
                }
            }
        filesChangedSubscription = NotificationCenter.default.publisher(for: .winFileFilesChanged)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                guard let self, !self.isSuspended, !self.isBusy, self.showsFileList || self.isCleanupView else { return }
                self.reload()
            }
        clipboardSubscription = self.clipboardStore.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        softwareCleanupSubscription = softwareCleanupModel?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        storageCleanupSubscription = storageCleanupModel?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        cleanupSubscription = cleanupModel?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        languageSubscription = Localization.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshLocalizedContent() }
        displaySubscription = NotificationCenter.default.publisher(for: Self.displayChanged).sink { [weak self] note in
            guard let self, let path = note.object as? String, path == self.displayPath else { return }
            self.updateDirectoryDisplay()
            self.applySort()
        }
        if let start = startDirectory {
            currentDirectory = start
            selection = .folder(start)
            updateDirectoryDisplay()
            reload()
        }
    }

    deinit {
        transferCancellation?.cancel()
        transferTask?.cancel()
        androidOpenCancellation?.cancel()
        androidOpenTask?.cancel()
        archiveCancellation?.cancel()
        searchCancellation?.cancel()
        categoryCancellation?.cancel()
        deletionCancellation?.cancel()
        pathTask?.cancel()
        directoryRefreshTask?.cancel()
        listingTask?.cancel()
        searchTask?.cancel()
        categoryTask?.cancel()
        homeTask?.cancel()
    }

    private func refreshLocalizedContent() {
        quickAccess = PlacesService.quickAccessFolders()
        if isHomeView {
            statusMessage = recentEntries.isEmpty ? L("status.homeEmpty", "最近没有修改或打开过文件")
                : L("status.homeCount", "最近使用 %d 项", recentEntries.count)
        } else if isAppDataView {
            statusMessage = L("status.appDataCount", "共 %d 个应用数据目录（%d 个可浏览）", appDataItems.count, appDataItems.filter(\.isReadable).count)
        } else if showsFileList && !isBusy {
            updateStatus()
        } else {
            statusMessage = ""
        }
        objectWillChange.send()
    }

    var layout: ViewLayout {
        get {
            let preferred = ViewLayout(rawValue: layoutRaw) ?? .details
            return preferred == .columns && !supportsColumns ? .details : preferred
        }
        set { layoutRaw = newValue.rawValue }
    }

    /// Keep the visited hierarchy visible. A jump outside it starts at the new parent.
    static func columnPath(from anchor: URL, to directory: URL) -> [URL] {
        var path = [directory]
        var cursor = directory
        while cursor.path != anchor.path, cursor.path != "/" {
            let parent = cursor.deletingLastPathComponent()
            guard parent.path != cursor.path, !parent.path.isEmpty else { break }
            path.append(parent)
            cursor = parent
        }
        if cursor.path == anchor.path { return path.reversed() }
        return path.prefix(2).reversed()
    }

    private var supportsColumns: Bool {
        guard case .folder(let url) = selection else { return false }
        return url.isFileURL && !isAggregatedView
    }

    var availableLayouts: [ViewLayout] {
        ViewLayout.allCases.filter { $0 != .columns || supportsColumns }
    }

    var sortField: SortField {
        get { SortField(rawValue: sortFieldRaw) ?? .name }
        set { sortFieldRaw = newValue.rawValue; applySort() }
    }

    var sortAscendingFlag: Bool {
        get { sortAscending }
        set { sortAscending = newValue; applySort() }
    }

    // MARK: - 数据源

    /// 当前展示的条目：分类视图 > 搜索结果 > 当前目录
    /// （主页与此电脑有自己的专用视图，不使用列表）
    var displayedItems: [FileItem] {
        if categoryFilter != nil { return categoryResults }
        if isSearching { return searchResults }
        return items
    }

    /// 是否处于分类视图
    var isCategoryView: Bool { categoryFilter != nil }

    /// 是否处于「应用数据」视图
    var isAppDataView: Bool {
        if case .appData = selection { return true }
        return false
    }

    var isStorageCleanupView: Bool { selection == .storageCleanup }
    var isFileShelfView: Bool { selection == .fileShelf }

    // Keep the destination case for existing saved sessions and navigation history.
    var isWeChatCleanupView: Bool { selection == .weChatCleanup }
    var isCleanupView: Bool { isStorageCleanupView || isWeChatCleanupView }
    var cleanupSection: CleanupSection { isWeChatCleanupView ? .software : .general }
    var sidebarSelection: SidebarSelection? { isCleanupView ? .storageCleanup : selection }
    var isCleaningStorage: Bool { cleanupIsCleaning }
    func selectSidebarDestination(_ destination: SidebarSelection) {
        if destination == .storageCleanup && isCleanupView { return }
        if destination == .fileShelf && isFileShelfView { return }
        navigate(to: destination)
    }
    @discardableResult
    func selectCleanupSection(_ section: CleanupSection) -> Bool {
        guard !isCleaningStorage else { return false }
        guard !isCleanupView || section != cleanupSection else { return true }
        storageCleanup.cancel(); softwareCleanup.cancel(); weChatCleanup.cancelScan()
        storageCleanup.discardPendingTrash(); softwareCleanup.discardPendingTrash(); weChatCleanup.discardPendingTrash()
        navigate(to: section == .general ? .storageCleanup : .weChatCleanup)
        return true
    }
    var isWeChatAttachmentsView: Bool { isWeChatCleanupView && softwareCleanup.selectedSoftwareID == "wechat" }
    var isQQReceivedFilesView: Bool { isWeChatCleanupView && softwareCleanup.showsQQReceivedFiles }
    var activeStorageCleanup: StorageCleanupModel? {
        isStorageCleanupView ? storageCleanup : (isWeChatCleanupView && !isWeChatAttachmentsView && !isQQReceivedFilesView ? softwareCleanup : nil)
    }
    func selectCleanupSoftware(_ id: String) {
        guard !weChatCleanup.isCleaning, !softwareCleanup.isCleaning else { return }
        guard id != softwareCleanup.selectedSoftwareID || softwareCleanup.isRestoringSoftware else { return }
        guard softwareCleanup.selectSoftware(id) else { return }
        weChatCleanup.cancelScan(); weChatCleanup.discardPendingTrash()
        softwareCleanup.prepareSelectedSoftware()
    }

    /// 是否处于「安卓设备」视图
    var isAndroidDeviceView: Bool {
        if case .androidDevice = selection { return true }
        return false
    }

    /// 是否处于「应用程序」视图（同样不使用文件列表）
    var isApplicationsView: Bool {
        if case .applications = selection { return true }
        return false
    }

    /// 当前视图是否由文件列表承载。
    ///
    /// 主页、此电脑、应用数据、安卓设备、应用程序这些页面各自渲染自定义内容，
    /// `displayedItems` 对它们恒为空 —— 若不排除，空状态提示会叠在页面上。
    var showsFileList: Bool {
        !isHomeView && !isThisPCView && !isAppDataView
            && !isAndroidDeviceView && !isApplicationsView && !isCleanupView && !isFileShelfView
    }

    var supportsDirectorySearch: Bool {
        showsFileList && currentDirectory != nil && !isCategoryView && !isAndroidPath
    }

    var supportsDirectoryCreation: Bool {
        showsFileList && currentDirectory != nil && !isCategoryView
    }

    /// 当前是否为安卓路径（安卓目录浏览由 MTP 提供，与本地文件区分处理）
    var isAndroidPath: Bool {
        guard let dir = currentDirectory else { return false }
        return AndroidURL.isAndroid(dir)
    }

    /// 是否处于主页
    var isHomeView: Bool {
        if case .home = selection { return true }
        return false
    }

    /// 是否处于「此电脑」
    var isThisPCView: Bool {
        if case .thisPC = selection { return true }
        return false
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    /// 分类视图是否为空（用于提示文案）
    var categoryIsEmpty: Bool { categoryFilter != nil && !isLoadingCategory && categoryResults.isEmpty }

    var canGoUp: Bool {
        guard let dir = currentDirectory else { return false }
        return dir.path != "/" && !dir.path.isEmpty
    }

    var selectedItems: [FileItem] {
        if let store = activeStorageCleanup { return store.selectedFiles.compactMap { FileItem(url: $0.url, resourceKeys: FileSystemService.resourceKeys, showHidden: true) } }
        if isWeChatAttachmentsView { return weChatCleanup.selectedFiles.map { FileItem(weChatFile: $0) } }
        guard !isQQReceivedFilesView, !fileSelectedIDs.isEmpty else { return [] }
        return displayedItems.filter { fileSelectedIDs.contains($0.id) }
    }

    var shareableSelection: [URL] {
        guard showsFileList, !isAndroidPath else { return [] }
        let urls = selectedItems.map(\.url)
        return urls.allSatisfy(\.isFileURL) ? urls : []
    }

    /// Use the cleanup page's selection snapshot without reading live file metadata.
    var selectedCount: Int {
        if let store = activeStorageCleanup { return store.selectedCount }
        if isWeChatAttachmentsView { return weChatCleanup.selectedCount }
        return selectedItems.count
    }

    var canShowFinderInfoForSelection: Bool {
        if isCleanupView { return selectedCount > 0 }
        guard !fileSelectedIDs.isEmpty else { return false }
        return displayedItems.first { fileSelectedIDs.contains($0.id) }?.url.isFileURL == true
    }

    var effectiveDirectory: URL? {
        currentDirectory ?? engine.authorizedRoots.first
    }

    var windowSubtitle: String {
        switch selection {
        case .home:
            return L("view.home", "主页")
        case .thisPC:
            return L("view.thisPC", "此电脑")
        case .applications:
            return L("view.applications", "应用程序")
        case .appData:
            return L("view.appData", "应用数据")
        case .fileShelf: return L("shelf.title", "文件中转区")
        case .storageCleanup: return L("cleanup.title", "空间清理")
        case .weChatCleanup:
            return L("cleanup.title", "空间清理")
        case .androidDevice(let serial):
            return AndroidDeviceRegistry.shared.device(serial: serial)?.displayName
                ?? L("view.androidDevice", "安卓设备")
        case .category(let category):
            return category.localizedName
        case .finderTag(let color): return color.title
        case .folder(let url):
            if let (serial, path) = AndroidURL.split(url) {
                if path == "/" { return androidRegistry.device(serial: serial)?.displayName ?? L("view.androidDevice", "安卓设备") }
                if let root = androidRegistry.roots(for: serial).first(where: { $0.path == path }) { return root.label }
                return url.lastPathComponent
            }
            // 根目录的 lastPathComponent 为空，直接显示磁盘名
            return url.path == "/"
                ? WLocalizedString("place.macintoshHD", comment: "启动磁盘")
                : url.lastPathComponent
        case nil:
            return ""
        }
    }

    // MARK: - 导航

    private func beginPageLoad() {
        isSuspended = false
        directoryReadError = nil
        navigationID = UUID()
        listingTask?.cancel(); homeTask?.cancel()
        isLoadingHome = false; isLoadingDrives = false; isLoadingAppData = false; isLoadingAndroid = false
    }

    func navigate(to target: SidebarSelection, recordHistory: Bool = true) {
        isSuspended = false
        if target != .weChatCleanup { softwareBacking?.leaveSoftwarePage() }
        if recordHistory, let current = selection, current != target {
            backStack.append(current)
            forwardStack.removeAll()
        }
        TabDiagnostics.shared.record("navigate", detail: "目标=\(describe(target)) 旧=\(describe(selection))")
        navigationID = UUID()
        listingTask?.cancel()
        homeTask?.cancel()
        isLoadingHome = false; isLoadingDrives = false; isLoadingAppData = false; isLoadingAndroid = false
        isLoadingCategory = false
        directoryWatcher = nil
        watchedDirectory = nil
        directoryRefreshTask?.cancel()
        searchCancellation?.cancel()
        searchTask?.cancel()
        categoryCancellation?.cancel()
        categoryTask?.cancel()
        searchID = UUID()
        categoryID = UUID()
        scanReport = FileScanReport()
        selection = target
        switch target {
        case .home:
            loadHome()
        case .thisPC:
            loadThisPC()
        case .folder(let url):
            load(directory: url)
        case .applications:
            loadApplications()
        case .appData:
            loadAppData()
        case .weChatCleanup:
            loadUtilityPage()
            softwareCleanup.prepareSoftwarePage()
        case .storageCleanup:
            loadUtilityPage()
        case .fileShelf:
            loadUtilityPage()
            FileShelfStore.shared.refresh()
        case .androidDevice(let serial):
            loadAndroidDevice(serial: serial)
        case .category(let category):
            categoryFilter = category
            loadCategory(category)
        case .finderTag(let color):
            loadTaggedFiles(color)
        }
    }

    func selectFolder(_ url: URL) {
        categoryFilter = nil
        navigate(to: .folder(url))
        TabDiagnostics.shared.record("selectFolder.done",
                                     detail: "目录=\(currentDirectory?.lastPathComponent ?? "-") 选择=\(describe(selection))")
    }

    /// 便于诊断：把选中项描述成短字符串
    private func describe(_ value: SidebarSelection?) -> String {
        switch value {
        case .home: return "主页"
        case .thisPC: return "此电脑"
        case .applications: return "应用程序"
        case .appData: return "应用数据"
        case .fileShelf: return "文件中转区"
        case .weChatCleanup: return "软件清理"
        case .storageCleanup: return "空间清理"
        case .androidDevice(let serial): return "安卓设备:\(serial)"
        case .category(let c): return "分类:\(c.rawValue)"
        case .finderTag(let color): return color.title
        case .folder(let url): return "文件夹:\(url.lastPathComponent)"
        case nil: return "无"
        }
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        if let current = selection { forwardStack.append(current) }
        selection = nil
        navigate(to: previous, recordHistory: false)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        if let current = selection { backStack.append(current) }
        selection = nil
        navigate(to: next, recordHistory: false)
    }

    func goUp() {
        guard let dir = currentDirectory, canGoUp else { return }
        selectFolder(dir.deletingLastPathComponent())
    }

    // MARK: - 加载

    func reload() {
        if case .finderTag(let color) = selection { loadTaggedFiles(color); return }
        if isFileShelfView { FileShelfStore.shared.refresh(); return }
        if let store = activeStorageCleanup {
            if store.softwareMode { store.refreshSelectedSoftware() } else { store.scan() }
            return
        }
        if isQQReceivedFilesView { softwareCleanup.refreshSelectedSoftware(); return }
        if isWeChatAttachmentsView { weChatCleanup.scan(); return }
        if let category = categoryFilter { loadCategory(category, expanding: true); return }
        if isSearching { search(searchQuery, expanding: true); return }
        if isHomeView { loadHome(); return }
        if isThisPCView { loadThisPC(); return }
        if isAppDataView { loadAppData(); return }
        if case .androidDevice(let serial) = selection { loadAndroidDevice(serial: serial); return }
        guard let dir = currentDirectory else {
            if case .applications = selection { loadApplications() }
            return
        }
        load(directory: dir, resetCategory: false)
    }

    var canExpandScan: Bool { (isSearching || isCategoryView) && !isBusy && !isLoadingCategory && (scanReport.limitReached || scanReport.depthLimited || scanReport.visitLimitReached) }
    func expandScan() {
        if scanEntryLimit != Int.max { scanEntryLimit = min(scanEntryLimit * 2, 2_000_000) }
        if let category = categoryFilter {
            if categoryLimit != Int.max { categoryLimit += 800 }
            if categoryDepth != Int.max { categoryDepth += 4 }
            loadCategory(category, expanding: true)
        } else if isSearching {
            searchLimit += 800
            search(searchQuery, expanding: true)
        }
    }
    func cancelScan() {
        if isSearching { clearSearch() }
        else if isLoadingCategory {
            categoryCancellation?.cancel()
            categoryTask?.cancel()
            categoryID = UUID()
            scanReport.cancelled = true
            isLoadingCategory = false
            isBusy = false
        }
    }

    var scanCompletenessMessage: String? {
        guard isSearching || isCategoryView, scanReport.isPartial else { return nil }
        var parts: [String] = []
        if scanReport.limitReached { parts.append(L("scan.resultLimit", "已达到当前显示数量，可继续加载")) }
        if scanReport.depthLimited { parts.append(L("scan.depthLimit", "还有更深层目录未扫描")) }
        if scanReport.visitLimitReached { parts.append(L("scan.visitLimit", "已达到本次遍历上限")) }
        if scanReport.inaccessibleCount > 0 { parts.append(L("scan.unreadable", "%d 个位置无法读取", scanReport.inaccessibleCount)) }
        return parts.joined(separator: "；")
    }

    private func load(directory: URL, resetCategory: Bool = true) {
        directoryReadError = nil
        beginPageLoad()
        // 安卓路径走 MTP 列目录（本地 FileManager 无法访问设备文件）
        if AndroidURL.isAndroid(directory) {
            loadAndroidDirectory(directory)
            return
        }
        let network = engine.networkLocations.filter { $0.contains(directory) }.max { $0.id.count < $1.id.count }
            ?? browsingNetworkLocation.flatMap { $0.contains(directory) ? $0 : nil }
        browsingNetworkLocation = network
        let unmounted = network.map { !engine.networkLocations.contains($0) } ?? false
        homeTask?.cancel()
        listingTask?.cancel()
        searchTask?.cancel()
        searchCancellation?.cancel()
        categoryTask?.cancel()
        categoryCancellation?.cancel()
        currentDirectory = directory
        isSearching = false
        searchResults = []
        if resetCategory {
            categoryFilter = nil
            categoryResults = []
            isLoadingCategory = false
        }
        isLoadingHome = false
        isLoadingDrives = false
        isBusy = true
        let showHidden = showHidden
        let navigation = navigationID
        listingTask = Task { [weak self] in
            var loaded: [FileItem] = []
            var browsingDirectory: URL?
            var failure: NSError?
            do {
                let listing = try await Task.detached(priority: .userInitiated) {
                    if unmounted { throw FSError.volumeUnavailable(directory) }
                    return try FileSystemService.directoryListing(directory, showHidden: showHidden)
                }.value
                loaded = listing.items
                browsingDirectory = listing.directory
            } catch {
                failure = error as NSError
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.navigationID == navigation else { return }
                self.items = self.sortedItems(loaded)
                if let pendingID = self.pendingSelectionID,
                   loaded.contains(where: { $0.id == pendingID }) {
                    self.selectedIDs = [pendingID]
                } else {
                    let selected = self.selectedIDs
                    if !selected.isEmpty {
                        let retained = selected.intersection(loaded.lazy.map(\.id))
                        if retained.count != selected.count { self.selectedIDs = retained }
                    }
                    self.pendingSelectionID = nil
                }
                self.isBusy = false
                if let failure {
                    self.directoryWatcher = nil
                    self.watchedDirectory = nil
                    TabDiagnostics.shared.recordFileError(failure, operation: "listDirectory", url: directory)
                    let disconnected = network != nil && (unmounted || MountedNetworkLocation.isConnectionError(failure))
                    let message = disconnected
                        ? L("network.disconnected", "网络位置「%@」已断开或暂时无法访问。重新连接后可重试。", network?.name ?? directory.lastPathComponent)
                        : failure.localizedDescription
                    self.directoryReadError = message
                    self.errorMessage = disconnected ? nil : message
                    self.statusMessage = message
                } else {
                    if let browsingDirectory {
                        self.currentDirectory = browsingDirectory
                        if case .folder = self.selection { self.selection = .folder(browsingDirectory) }
                    }
                    self.errorMessage = nil
                    self.updateStatus()
                    self.installDirectoryWatcher()
                }
            }
        }
    }

    /// Resolve typed paths off the main thread. Invalid paths never navigate to an unrelated parent.
    private var pathTask: Task<Void, Never>?
    func openPath(_ text: String) {
        pathTask?.cancel()
        let base = currentDirectory?.isFileURL == true ? currentDirectory! : FileSystemService.realHomeDirectory()
        let navigation = navigationID
        pathTask = Task { [weak self] in
            do {
                let target = try await Task.detached(priority: .userInitiated) { () throws -> (URL, Bool) in
                    guard let url = FolderPickerModel.resolvePath(text, relativeTo: base) else { throw FSError.notFound(base) }
                    let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                    return (url, values.isDirectory == true || FSEngine.isSidebarFolder(url))
                }.value
                guard !Task.isCancelled, let self, self.navigationID == navigation else { return }
                if target.1 { self.selectFolder(target.0) }
                else {
                    self.selectFolder(target.0.deletingLastPathComponent())
                    self.pendingSelectionID = target.0.path
                }
            } catch {
                guard !Task.isCancelled, let self, self.navigationID == navigation else { return }
                TabDiagnostics.shared.recordFileError(error as NSError, operation: "openPath", url: base)
                self.errorMessage = error.localizedDescription
            }
        }
    }

    @Published private(set) var isSuspended = false
    func stopWatchingDirectory() {
        watchesChanges = false
        directoryWatcher = nil; watchedDirectory = nil
        directoryRefreshTask?.cancel()
    }
    /// Release only reproducible browser results. Cleanup selections, pending trash,
    /// transfers, navigation history, filters and clipboard state remain intact.
    @discardableResult
    func reclaimReadOnlyResults() -> Bool {
        guard !isSuspended, !isBusy, !isLoadingCategory, !isCleanupView, !isAndroidPath,
              archiveProgress == nil, fileTransferProgress == nil, transferProgress == nil, deletionProgress == nil,
              !cleanupIsCleaning, showsFileList, currentDirectory?.isFileURL == true || isCategoryView,
              !items.isEmpty || !searchResults.isEmpty || !categoryResults.isEmpty else { return false }
        stopWatchingDirectory()
        isSuspended = true
        items = []; searchResults = []; categoryResults = []
        return true
    }
    func resumeReadOnlyResults() {
        guard isSuspended else { beginWatchingDirectory(); return }
        isSuspended = false
        reload()
        beginWatchingDirectory()
    }

    func beginWatchingDirectory() {
        guard tabManager == nil || tabManager?.isVisible(self) == true else { return }
        watchesChanges = true
        installDirectoryWatcher()
    }
    private func installDirectoryWatcher() {
        guard watchesChanges, let directory = currentDirectory, directory.isFileURL, !isCategoryView else { return }
        guard browsingNetworkLocation?.contains(directory) != true else { return }
        guard watchedDirectory?.path != directory.path else { return }
        watchedDirectory = directory
        directoryWatcher = DirectoryWatcher(directory: directory) { [weak self] in
            Task { @MainActor [weak self] in self?.scheduleDirectoryRefresh(directory) }
        }
    }
    func beginNaming() { isNaming = true }

    func endNaming() {
        isNaming = false
        guard let directory = deferredNamingRefresh else { return }
        deferredNamingRefresh = nil
        guard watchesChanges, currentDirectory?.path == directory.path, canMutateFiles else { return }
        reload()
    }

    private func scheduleDirectoryRefresh(_ directory: URL) {
        directoryRefreshTask?.cancel()
        directoryRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self, self.currentDirectory?.path == directory.path,
                  !self.isBusy, self.archiveProgress == nil, self.fileTransferProgress == nil else { return }
            // A creation also triggers the watcher. Don't start a second listing
            // while the user is submitting a name, which would block the rename.
            if self.isNaming {
                self.deferredNamingRefresh = directory
                return
            }
            // Read on the listing worker; a disconnected volume remains visible with Retry.
            self.reload()
        }
    }

    // MARK: - 主页（Home）

    func loadHome() {
        beginPageLoad()
        homeTask?.cancel()
        if case .home = selection {} else { selection = .home }
        categoryFilter = nil
        categoryResults = []
        isSearching = false
        searchResults = []
        currentDirectory = nil
        items = []
        selectedIDs = []
        isLoadingHome = true
        isBusy = true
        statusMessage = L("status.loadingHome", "正在整理主页…")
        refreshFavorites()
        let roots = engine.browsableRoots
        let navigation = navigationID
        homeTask = Task { [weak self] in
            let entries = await Task.detached(priority: .userInitiated) {
                PlacesService.recentEntries(under: roots, limit: 40)
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.navigationID == navigation else { return }
                self.recentEntries = entries
                self.isLoadingHome = false
                self.isBusy = false
                self.quickAccess = PlacesService.quickAccessFolders()
                self.statusMessage = entries.isEmpty
                    ? L("status.homeEmpty", "最近没有修改或打开过文件")
                    : L("status.homeCount", "最近使用 %d 项", entries.count)
            }
        }
    }

    /// 刷新收藏夹与快速访问（固定/取消固定后调用）
    func refreshFavorites() {
        pinnedFolders = FavoritesStore.shared.pinnedFolders
        quickAccess = PlacesService.quickAccessFolders()
    }

    func togglePin(_ url: URL) {
        FavoritesStore.shared.togglePin(url)
        refreshFavorites()
    }

    func isPinned(_ url: URL) -> Bool {
        pinnedFolders.contains { $0.path == url.standardizedFileURL.path }
    }

    /// Table 提供的菜单目标优先于旧选中项；图标右键未选中的项目只操作该项目。
    func sidebarContextItems(item: FileItem?, ids: Set<String>? = nil) -> [FileItem] {
        if let ids { return displayedItems.filter { ids.contains($0.id) } }
        guard let item else { return [] }
        return selectedIDs.contains(item.id) ? selectedItems : [item]
    }

    var currentSidebarFolder: URL? {
        guard showsFileList, !isAggregatedView, let directory = currentDirectory,
              FSEngine.isSidebarFolder(directory) else { return nil }
        return directory
    }

    /// 添加快捷入口不触发导航，也不改变当前选中项或主页收藏。
    @discardableResult
    func addFoldersToSidebar(_ urls: [URL], unresolvedCount: Int = 0) -> SidebarFolderAddition {
        var result = engine.addFolders(urls)
        result.rejectedCount += unresolvedCount
        statusMessage = result.statusMessage
        return result
    }

    /// 打开主页里的条目（会记录到「最近打开」）
    func openRecent(_ entry: RecentEntry) {
        activate(entry.item)
    }

    func clearRecentHistory() {
        FavoritesStore.shared.clearOpened()
        loadHome()
    }

    // MARK: - 此电脑（This PC）

    private func loadUtilityPage() {
        listingTask?.cancel()
        searchTask?.cancel()
        categoryTask?.cancel()
        homeTask?.cancel()
        categoryFilter = nil
        categoryResults = []
        isLoadingCategory = false
        isSearching = false
        searchResults = []
        currentDirectory = nil
        items = []
        fileSelectedIDs = []
        isBusy = false
        statusMessage = ""
    }

    /// 载入「应用数据」列表。
    ///
    /// 说明：读取其它应用的容器需要「完整磁盘访问权限」，
    /// 该权限只能由用户在系统设置中手动授予。未授权时相关目录不可读，
    /// 这里会置起 needsFullDiskAccess 以便界面给出明确指引。
    func loadAppData() {
        beginPageLoad()
        homeTask?.cancel()
        if case .appData = selection {} else { selection = .appData }
        categoryFilter = nil
        categoryResults = []
        isSearching = false
        searchResults = []
        currentDirectory = nil
        items = []
        selectedIDs = []
        isLoadingAppData = true
        isBusy = true
        statusMessage = L("status.scanningAppData", "正在扫描应用数据目录…")

        let navigation = navigationID
        homeTask = Task { [weak self] in
            let scanned = await Task.detached(priority: .userInitiated) {
                AppDataService.scan()
            }.value
            let sufficient = await Task.detached(priority: .userInitiated) {
                AppDataService.hasSufficientAccess(scanned)
            }.value
            guard let self, !Task.isCancelled, self.navigationID == navigation else { return }
            self.needsFullDiskAccess = !sufficient
            self.appDataItems = scanned
            self.isLoadingAppData = false
            self.isBusy = false
            let readable = scanned.filter { $0.isReadable }.count
            self.statusMessage = sufficient
                ? L("status.appDataCount", "共 %d 个应用数据目录（%d 个可浏览）", scanned.count, readable)
                : L("status.appDataNoAccess", "共 %d 个应用数据目录（其中 %d 个需要完整磁盘访问权限）",
                    scanned.count, scanned.count - readable)
        }
    }

    /// 载入「安卓设备」页：列出该设备的存储位置
    // MARK: - 安卓文件浏览

    /// 载入安卓目录（经 MTP 列目录）
    func loadAndroidDirectory(_ url: URL, completionStatus: String? = nil) {
        beginPageLoad()
        guard let (serial, path) = AndroidURL.split(url) else {
            errorMessage = L("android.error.badURL", "无法解析设备路径：%@", url.absoluteString)
            return
        }
        homeTask?.cancel()
        androidConnectionIdentity = androidRegistry.device(serial: serial).flatMap { $0.isReady ? $0.serial + "|" + $0.transportID : nil }
        categoryFilter = nil
        categoryResults = []
        isSearching = false
        searchResults = []
        currentDirectory = url
        selectedIDs = []
        isLoadingAndroid = true
        isBusy = true
        statusMessage = L("status.androidLoading", "正在读取设备目录…")
        let showHidden = self.showHidden

        let navigation = navigationID
        homeTask = Task { [weak self] in
            let result: Result<[AndroidEntry], Error> = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let service = AndroidFileService(serial: serial)
                    do {
                        var entries = try service.list(path)
                        if !showHidden {
                            entries = entries.filter { !$0.name.hasPrefix(".") }
                        }
                        continuation.resume(returning: .success(entries))
                    } catch {
                        continuation.resume(returning: .failure(error))
                    }
                }
            }
            guard let self, !Task.isCancelled, self.navigationID == navigation else { return }
            switch result {
            case .success(let entries):
                self.androidEntries = entries
                self.items = entries.map { $0.asFileItem() }
                self.applySort()
                self.isLoadingAndroid = false
                self.isBusy = false
                self.statusMessage = completionStatus ?? L("status.androidCount", "%d 个项目", entries.count)
            case .failure(let error):
                self.androidEntries = []
                self.items = []
                self.isLoadingAndroid = false
                self.isBusy = false
                TabDiagnostics.shared.recordFileError(error, operation: "MTP.list", url: url)
                self.errorMessage = error.localizedDescription
                self.directoryReadError = error.localizedDescription
                self.statusMessage = L("status.androidFailed", "读取失败")
            }
        }
    }

    // MARK: - 跳转到文件所在目录

    /// 当前视图是否为「跨目录聚合」：分类与搜索结果来自多个目录，
    /// 因此需要「打开所在文件夹」才能回到文件的真实位置。
    var isAggregatedView: Bool { isCategoryView || isSearching || isWeChatCleanupView || tagFilter != nil }

    var tagFilter: FinderTagColor? {
        if case .finderTag(let color) = selection { return color }
        return nil
    }
    private func loadTaggedFiles(_ color: FinderTagColor) {
        beginPageLoad()
        currentDirectory = nil
        items = []
        categoryFilter = nil
        categoryResults = []
        isSearching = false
        searchResults = []
        isBusy = true
        statusMessage = color.title
        let navigation = navigationID
        let recent = engine.recentlyTagged
        listingTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                FinderTags.matches(color, recent: recent, cancelled: { Task.isCancelled })
            }
            let results = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, !Task.isCancelled, self.navigationID == navigation else { return }
            self.items = self.sortedItems(results)
            self.selectedIDs.formIntersection(Set(results.map(\.id)))
            self.isBusy = false
            self.statusMessage = L("tags.count", "%@ · %d 项", color.title, results.count)
        }
    }
    func editTag(_ tag: String, urls: [URL], add: Bool) {
        Task {
            let error = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    for url in urls { try FinderTags.change(tag, on: url, add: add) }
                    return nil
                } catch { return error.localizedDescription }
            }.value
            engine.noteTagEdits(urls)
            if let error { errorMessage = error }
            NotificationCenter.default.post(name: .winFileFilesChanged, object: nil)
        }
    }

    /// 跳到指定文件所在的文件夹，并把它选中。
    ///
    /// 用途：分类视图与搜索结果里的文件不在当前目录下，
    /// 用户需要一键回到它的真实位置（Windows 的「打开文件位置」）。
    func openContainingFolder(of item: FileItem) {
        openContainingFolder(of: item.url)
    }

    /// Opens a foreground tab while preserving this page's filters and selection.
    /// Standalone models can also be used to perform the destination navigation.
    func openContainingFolder(of url: URL, inNewTab: Bool = true) {
        guard url.isFileURL || AndroidURL.isAndroid(url) else {
            errorMessage = L("error.notAccessible", "无法访问该位置")
            return
        }
        if inNewTab, let tabManager {
            let tab = tabManager.newTab(startDirectory: url.deletingLastPathComponent())
            tab.model.pendingSelectionID = FileItem.canonicalID(for: url)
            return
        }
        let directory = url.deletingLastPathComponent()
        pendingSelectionID = FileItem.canonicalID(for: url)
        selectFolder(directory)
    }

    /// 待选中项：跳到目录后由列表/网格读取并滚动定位，用完即清
    @Published var pendingSelectionID: String?

    /// 取出并清空待选中项
    func consumePendingSelection() -> String? {
        defer { pendingSelectionID = nil }
        return pendingSelectionID
    }

    /// 打开安卓设备上的项目（文件夹进入，文件用系统默认方式打开不支持 → 提示）
    /// 安卓端删除选中项
    func deleteAndroidSelection() {
        let entries = selectedAndroidEntries
        guard !entries.isEmpty else { return }
        guard AndroidURL.split(currentDirectory ?? entries[0].url) != nil else { return }
        let confirmed: Bool
        if let confirmAndroidDeletion { confirmed = confirmAndroidDeletion(entries) }
        else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("android.deleteTitle", "永久删除设备上的 %d 项？", entries.count)
            alert.informativeText = L("android.deleteMessage", "这些项目会从安卓设备永久删除，不会移到废纸篓，无法通过 LeafFiles 撤销。")
            alert.addButton(withTitle: L("android.deleteConfirm", "永久删除"))
            alert.addButton(withTitle: L("button.cancel", "取消"))
            confirmed = alert.runModal() == .alertFirstButtonReturn
        }
        guard confirmed else { return }
        guard let (serial, _) = AndroidURL.split(currentDirectory ?? entries[0].url) else { return }
        startDeletion(entries.map(\.url), androidSerial: serial, permanently: true)
    }

    /// 安卓端重命名
    func renameAndroid(_ entry: AndroidEntry, to newName: String) {
        guard AndroidURL.split(entry.url) != nil else { return }
        runAndroidOperation(L("status.renaming", "正在重命名…")) { service in
            try service.rename(entry.path, to: newName)
        }
    }

    /// 安卓端新建文件夹 / 空文件
    func createAndroidFolder(named name: String) {
        guard let directory = currentDirectory,
              let (_, path) = AndroidURL.split(directory) else { return }
        let target = path.hasSuffix("/") ? path + name : path + "/" + name
        runAndroidOperation(L("status.creating", "正在创建…")) { service in
            try service.createFolder(at: target)
        }
    }

    func createAndroidFile(named name: String) {
        guard let directory = currentDirectory,
              let (_, path) = AndroidURL.split(directory) else { return }
        let target = path.hasSuffix("/") ? path + name : path + "/" + name
        runAndroidOperation(L("status.creating", "正在创建…")) { service in
            try service.createEmptyFile(at: target)
        }
    }

    // MARK: - 压缩与解压

    /// 选中的压缩包（用于「解压到当前文件夹」菜单项）
    var selectedArchives: [FileItem] {
        selectedItems.filter { !$0.isDirectory && ArchiveService.isArchive($0.url) }
    }

    var canExtract: Bool { canMutateFiles && !selectedArchives.isEmpty && !isAndroidPath }

    var canPreviewArchive: Bool { !isAndroidPath && selectedItems.count == 1 && selectedArchives.count == 1 }

    func previewArchiveSelection() {
        guard canPreviewArchive, let url = selectedArchives.first?.url else { return }
        previewArchive(url)
    }

    func previewArchive(_ url: URL) {
        guard url.isFileURL, ArchiveService.isArchive(url) else { return }
        archivePreviewRequest = ArchivePreviewRequest(archive: url, destination: currentDirectory ?? url.deletingLastPathComponent())
    }

    var canCompress: Bool { canCompress(selectedItems) }

    func canCompress(_ items: [FileItem]) -> Bool {
        canMutateFiles && !items.isEmpty && items.allSatisfy { $0.url.isFileURL } &&
            !isAndroidPath && (currentDirectory != nil || isWeChatCleanupView)
    }

    /// Aggregated cleanup results can span folders; ask where to save a combined archive.
    private func archiveDestination(for items: [FileItem], checkWindowsNames: Bool) -> URL? {
        if let currentDirectory { return currentDirectory }
        guard isWeChatCleanupView else { return nil }
        let parents = Set(items.map { $0.url.deletingLastPathComponent() })
        if parents.count == 1 { return parents.first }
        folderPickerRequest = FolderPickerRequest(title: L("wechat.archiveDestination", "选择压缩文件的保存位置"), initialDirectory: parents.first) { [weak self] url in
            self?.compressSelection(items, to: url, checkWindowsNames: checkWindowsNames)
        }
        return nil
    }

    /// 压缩选中项到当前目录
    func compressSelection(_ contextItems: [FileItem]? = nil, to requestedDirectory: URL? = nil, checkWindowsNames: Bool = false) {
        let items = contextItems ?? selectedItems
        guard canCompress(items),
              let directory = requestedDirectory ?? archiveDestination(for: items, checkWindowsNames: checkWindowsNames) else { return }
        let urls = items.map(\.url)
        let name = ArchiveService.defaultArchiveName(for: urls)
        let token = ScanCancellation()
        archiveCancellation = token; archiveID = UUID()
        let operationID = archiveID
        archiveProgress = ArchiveProgress(name: name, isCompressing: true)
        Task { [weak self] in
            var failure: String?
            var cancelled = false
            do {
                let target = try await Task.detached(priority: .userInitiated) {
                    try ArchiveService.compress(urls, to: directory, name: name, checkWindowsNames: checkWindowsNames, cancellation: token, onProgress: { fraction in
                        Task { @MainActor [weak self] in
                            guard let self, self.archiveID == operationID, self.archiveProgress != nil, !token.isCancelled else { return }
                            self.archiveProgress?.fraction = fraction
                        }
                    })
                }.value
                await MainActor.run { [weak self] in
                    guard let self, self.archiveID == operationID else { return }
                    self.statusMessage = L("status.compressed", "已压缩为 %@", target.lastPathComponent)
                }
            } catch ArchiveError.cancelled {
                cancelled = true
            } catch {
                failure = error.localizedDescription
            }
            await MainActor.run { [weak self] in
                guard let self, self.archiveID == operationID else { return }
                self.archiveProgress = nil; self.archiveCancellation = nil
                if let failure { self.errorMessage = failure }
                else if cancelled { self.statusMessage = L("archive.compressCancelled", "已停止压缩。") }
                else { self.reload() }
            }
        }
    }

    /// Process every selected archive; a volume set is extracted only once.
    func extractSelection(to chosenDirectory: URL? = nil, createFolder: Bool = false) {
        guard canExtract else { return }
        extractArchives(selectedArchives.map(\.url), to: chosenDirectory, createFolder: createFolder)
    }

    /// Preview actions retain their source even when the main listing selection changes.
    func extractArchives(_ archives: [URL], to chosenDirectory: URL? = nil, createFolder: Bool = false) {
        guard canMutateFiles, !archives.isEmpty, archives.allSatisfy({ $0.isFileURL && ArchiveService.isArchive($0) }) else { return }
        let currentDestination = chosenDirectory ?? currentDirectory
        let token = ScanCancellation()
        archiveCancellation = token
        archiveID = UUID()
        let operationID = archiveID
        lastTransferOutcome = nil
        archiveProgress = ArchiveProgress(name: archives[0].lastPathComponent, isCompressing: false, total: archives.count)
        Task { [weak self] in
            var outcome = FileTransferOutcome()
            var processed = Set<String>()
            for (index, selected) in archives.enumerated() {
                if token.isCancelled { break }
                let archive: URL
                do { archive = try ArchiveService.firstVolume(for: selected) }
                catch { outcome.failures.append("\(selected.lastPathComponent): \(error.localizedDescription)"); continue }
                guard processed.insert(FileItem.canonicalID(for: archive)).inserted else { continue }
                let destination = currentDestination ?? archive.deletingLastPathComponent()
                var password: String?
                var retry = false
                while !token.isCancelled {
                    do {
                        let attemptPassword = password
                        let created = try await Task.detached(priority: .userInitiated) {
                            try ArchiveService.extract(archive, to: destination, password: attemptPassword,
                                createFolder: createFolder, cancellation: token) { fraction in
                                Task { @MainActor [weak self] in
                                    guard let self, self.archiveID == operationID, self.archiveProgress != nil, !token.isCancelled else { return }
                                    self.archiveProgress = ArchiveProgress(name: archive.lastPathComponent, isCompressing: false,
                                        fraction: fraction, index: index + 1, total: archives.count)
                                }
                            }
                        }.value
                        outcome.completed.append(contentsOf: created)
                        break
                    } catch ArchiveError.passwordRequired, ArchiveError.wrongPassword {
                        guard !token.isCancelled,
                              let entered = self?.askArchivePassword(for: archive, retry: retry) else { token.cancel(); break }
                        password = entered
                        retry = true
                    } catch ArchiveError.cancelled {
                        token.cancel(); break
                    } catch {
                        outcome.failures.append("\(archive.lastPathComponent): \(error.localizedDescription)")
                        break
                    }
                }
                password = nil
            }
            outcome.cancelled = token.isCancelled
            guard let self, self.archiveID == operationID else { return }
            self.archiveProgress = nil
            self.archiveCancellation = nil
            self.lastTransferOutcome = outcome
            self.reload()
        }
    }

    func chooseExtractionDestination(for requestedArchives: [URL]? = nil) {
        let archives = requestedArchives ?? selectedArchives.map(\.url)
        guard canMutateFiles, !archives.isEmpty, archives.allSatisfy({ $0.isFileURL && ArchiveService.isArchive($0) }) else { return }
        folderPickerRequest = FolderPickerRequest(title: L("archive.chooseDestination", "选择解压文件的保存位置"), initialDirectory: currentDirectory) { [weak self] directory in
            self?.extractArchives(archives, to: directory)
        }
    }

    func cancelArchiveExtraction() { archiveCancellation?.cancel() }

    private func askArchivePassword(for archive: URL, retry: Bool) -> String? {
        let alert = NSAlert()
        alert.messageText = L("archive.password.title", "输入解压密码")
        alert.informativeText = (retry ? L("archive.error.wrongPassword", "密码错误或加密数据损坏，请检查后重试。") + "\n" : "") + archive.lastPathComponent
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = L("archive.password.placeholder", "密码（仅用于本次解压）")
        alert.accessoryView = field
        alert.addButton(withTitle: L("action.extract", "解压"))
        alert.addButton(withTitle: L("button.cancel", "取消"))
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    /// 把选中的安卓条目下载到本机（弹出目录选择）
    func downloadSelectedToLocalFolder() {
        let entries = selectedAndroidEntries
        guard !entries.isEmpty else { return }
        folderPickerRequest = FolderPickerRequest(
            title: L("android.chooseSaveFolder", "下载到此文件夹"),
            initialDirectory: FileSystemService.realHomeDirectory().appendingPathComponent("Downloads")
        ) { [weak self] target in
            guard let self else { return }
            self.downloadFromAndroid(entries, to: target)
        }
    }

    /// 把剪贴板内容粘贴到指定的安卓目录，默认使用当前目录
    ///
    /// - 剪贴板是本机文件 → 上传
    /// - 剪贴板是安卓文件 → 设备内复制/移动
    func pasteIntoAndroid(destination: URL? = nil) {
        guard transferProgress == nil, let directory = destination ?? currentDirectory,
            let (serial, remotePath) = AndroidURL.split(directory)
        else { return }

        // 情况一：本机文件 → 上传
        let localURLs = (clipboard?.urls ?? []).filter { !AndroidURL.isAndroid($0) }
        if !localURLs.isEmpty {
            uploadToAndroid(localURLs, to: directory)
            return
        }

        // 情况二：安卓文件 → 设备内复制/移动
        guard let payload = androidClipboard, let first = payload.entries.first else { return }
        guard payload.entries.allSatisfy({ $0.serial == serial }) else {
            errorMessage = L("android.crossDevicePaste", "跨设备粘贴请先下载到本机，再上传到目标设备。")
            return
        }
        let store = clipboardStore
        let generation = store.changeCount
        if payload.isCut, !store.beginAndroidMove(ifGeneration: generation) {
            statusMessage = L("android.clipboard.moveInProgress", "正在移动这些文件")
            return
        }
        let navigation = navigationID
        let direction: AndroidTransferDirection = payload.isCut ? .move : .copy
        transferProgress = AndroidTransferProgress(name: first.name, direction: direction)
        let token = ScanCancellation()
        transferCancellation = token
        transferSerial = serial
        transferTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { [weak self] in
                let service = AndroidFileService(serial: serial)
                return payload.transfer(token: token) { index, entry in
                    Task { @MainActor [weak self] in
                        guard let self, self.transferCancellation === token else { return }
                        let name = "\(index + 1)/\(payload.entries.count) · \(entry.name)"
                        self.transferProgress = AndroidTransferProgress(name: name, direction: direction)
                    }
                    if payload.isCut { try service.move(entry.path, to: remotePath) }
                    else { try service.copy(entry.path, to: remotePath, cancellation: token) }
                }
            }.value
            if payload.isCut { store.finishAndroidMove(completed: result.completed, ifGeneration: generation) }
            guard let self, self.transferCancellation === token else { return }
            self.transferProgress = nil
            self.transferCancellation = nil
            self.transferSerial = nil
            let total = payload.entries.count
            var summary = payload.isCut
                ? L("android.clipboard.moved", "已移动 %d/%d 项", result.completed, total)
                : L("android.clipboard.copied", "已复制 %d/%d 项", result.completed, total)
            if result.completed < total {
                if token.isCancelled { summary += L("operation.cancelledSuffix", "（已取消）") }
                else if let error = result.failure {
                    let entry = payload.entries[result.completed]
                    self.errorMessage = "\(summary)\n\(entry.name): \(error.localizedDescription)"
                }
            }
            self.statusMessage = summary
            if self.navigationID == navigation, let current = self.currentDirectory,
               AndroidURL.split(current)?.serial == serial, result.completed > 0 {
                self.loadAndroidDirectory(current, completionStatus: summary)
            }
        }
    }

    /// 在后台执行一次安卓操作，完成后刷新目录
    private func runAndroidOperation(
        _ title: String,
        _ body: @escaping (AndroidFileService) throws -> Void
    ) {
        guard let directory = currentDirectory,
            let (serial, _) = AndroidURL.split(directory)
        else { return }
        statusMessage = title
        transferTask?.cancel()
        transferTask = Task { [weak self] in
            let error: Error? = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try body(AndroidFileService(serial: serial))
                        continuation.resume(returning: nil)
                    } catch {
                        continuation.resume(returning: error)
                    }
                }
            }
            guard let self else { return }
            if let error {
                self.errorMessage = error.localizedDescription
            } else if let dir = self.currentDirectory {
                self.loadAndroidDirectory(dir)
            }
        }
    }

    /// 安卓内部的剪贴板（与本机剪贴板分开，避免混淆）
    struct AndroidClipboardPayload {
        let entries: [AndroidEntry]
        let isCut: Bool

        func transfer(token: ScanCancellation, operation: (Int, AndroidEntry) throws -> Void)
            -> (completed: Int, failure: Error?) {
            for (index, entry) in entries.enumerated() {
                if token.isCancelled { return (index, nil) }
                do { try operation(index, entry) }
                catch { return (index, error) }
            }
            return (entries.count, nil)
        }
    }
    var androidClipboard: AndroidClipboardPayload? { clipboardStore.androidPayload }

    /// 当前选中的安卓条目
    var selectedAndroidEntries: [AndroidEntry] {
        let paths = Set(selectedItems.map { $0.url.path })
        return androidEntries.filter { paths.contains($0.path) }
    }

    private func androidConnectionsChanged(_ devices: [AndroidDevice]) {
        // An initially busy USB device has no MTP serial yet. Upgrade only its
        // empty device page; never redirect another phone's directory or transfer.
        if case .androidDevice(let serial) = selection,
           let previous = androidRegistry.device(serial: serial), previous.hasTemporaryIdentity,
           let resolved = devices.first(where: { $0.transportID == previous.transportID && $0.isReady }),
           resolved.serial != serial {
            TabDiagnostics.shared.record("mtp.page.identityResolved", detail: resolved.diagnosticSummary)
            loadAndroidDevice(serial: resolved.serial)
        }
        if case .androidDevice(let serial) = selection {
            statusMessage = Self.androidDeviceStatus(devices.first { $0.serial == serial })
        }
        if let serial = transferSerial, !devices.contains(where: { $0.serial == serial && $0.isReady }) {
            transferCancellation?.cancel()
        }
        if let serial = androidOpenSerial, !devices.contains(where: { $0.serial == serial && $0.isReady }) {
            cancelAndroidOpen()
        }
        guard let directory = currentDirectory, let (serial, _) = AndroidURL.split(directory) else { return }
        let device = devices.first { $0.serial == serial }
        let identity = device.flatMap { $0.isReady ? $0.serial + "|" + $0.transportID : nil }
        if let identity {
            if androidConnectionIdentity != identity {
                loadAndroidDirectory(directory)
                androidConnectionIdentity = identity
            }
        } else if androidConnectionIdentity != nil || directoryReadError == nil {
            androidConnectionIdentity = nil
            homeTask?.cancel()
            navigationID = UUID()
            androidEntries = []
            items = []
            selectedIDs = []
            isLoadingAndroid = false
            isBusy = false
            let message = Self.androidConnectionMessage(device)
            directoryReadError = message
            errorMessage = nil
            statusMessage = message
        }
    }

    static func androidDeviceStatus(_ device: AndroidDevice?) -> String {
        device?.isReady == true
            ? L("android.connection.ready", "设备已连接，请选择存储位置。")
            : androidConnectionMessage(device)
    }

    static func androidConnectionMessage(_ device: AndroidDevice?) -> String {
        if device?.state == "unavailable" {
            return L("android.connection.busy", "无法建立 MTP 会话。设备可能被「预览」「照片」「图像捕捉」或其他传输软件占用；请完全退出占用的应用，仅关闭窗口可能不会释放设备。若刚切换 USB 模式，请稍候，LeafFiles 会自动重试。")
        }
        if device?.needsFileTransfer == true {
            return L("android.connection.notReady", "请解锁安卓设备，选择 USB「文件传输」，并关闭其他占用设备的传输软件；就绪后将自动恢复。")
        }
        return L("android.connection.disconnected", "安卓设备已断开。重新连接并选择「文件传输」后，将自动恢复此目录。")
    }

    func activateAndroid(_ entry: AndroidEntry) {
        if entry.isDirectory { selectFolder(entry.url) } else { openAndroidFiles([entry]) }
    }

    /// Videos use MTP/RAM playback; external document applications need verified local copies.
    func openAndroidFiles(_ entries: [AndroidEntry], preview: Bool = false) {
        guard transferProgress == nil else { return }
        let files = entries.filter { !$0.isDirectory }
        guard let first = files.first, files.allSatisfy(AndroidOpenService.valid) else {
            errorMessage = AndroidOpenError.invalidFile.localizedDescription
            return
        }
        let streaming = files.contains(where: AndroidVideoPlayer.handles)
        if streaming && files.count != 1 {
            errorMessage = L("android.stream.single", "请选择一个视频进行流式播放。批量保存请使用「下载」。")
            return
        }
        let id = UUID(), token = ScanCancellation(), service = androidOpenService
        androidOpenID = id
        androidOpenCancellation = token
        androidOpenSerial = first.serial
        isOpeningAndroidFile = true
        transferProgress = AndroidTransferProgress(name: first.name, direction: streaming ? .stream : .open)
        errorMessage = nil
        androidOpenTask = Task { [weak self] in
            defer {
                if let self, self.androidOpenID == id {
                    self.transferProgress = nil
                    self.isOpeningAndroidFile = false
                    self.androidOpenCancellation = nil
                    self.androidOpenSerial = nil
                    self.androidOpenTask = nil
                }
            }
            var urls: [URL] = []
            do {
                if streaming {
                    if let handler = self?.androidVideoHandler { try await handler(first, preview, token) }
                    else { try await AndroidVideoPlayer.shared.open(first, preview: preview, cancellation: token) }
                    guard let self, self.androidOpenID == id, !token.isCancelled else { throw CancellationError() }
                    self.statusMessage = L("android.stream.opened", "视频已通过 MTP 在内存中打开，未创建完整本机副本。")
                    return
                }
                for entry in files {
                    if token.isCancelled { throw CancellationError() }
                    self?.transferProgress = AndroidTransferProgress(name: entry.name, direction: .open)
                    let url = try await Task.detached(priority: .userInitiated) {
                        try service.prepare(entry, cancellation: token) { fraction in
                            Task { @MainActor [weak self] in
                                guard let self, self.androidOpenID == id, !token.isCancelled,
                                    self.transferProgress?.name == entry.name
                                else { return }
                                if let fraction {
                                    self.transferProgress?.fraction = max(
                                        self.transferProgress?.fraction ?? 0, fraction)
                                }
                            }
                        }
                    }.value
                    urls.append(url)
                }
                guard let self, self.androidOpenID == id, !token.isCancelled, !Task.isCancelled else {
                    throw CancellationError()
                }
                // Closing Preview.app's document window leaves its camera browser alive.
                // Route Android pictures/PDFs to our Quick Look panel to avoid claiming USB.
                let inAppURLs = zip(files, urls).filter { preview || AndroidOpenService.prefersInAppPreview($0.0) }.map { $0.1 }
                let externalURLs = zip(files, urls).filter { !preview && !AndroidOpenService.prefersInAppPreview($0.0) }.map { $0.1 }
                TabDiagnostics.shared.record("android.open.route", detail: "inApp=\(inAppURLs.count) external=\(externalURLs.count)")
                if !inAppURLs.isEmpty {
                    if let handler = self.androidOpenHandler { handler(inAppURLs, true) }
                    else { QuickLookService.shared.show(inAppURLs) }
                }
                if let handler = self.androidOpenHandler {
                    if !externalURLs.isEmpty { handler(externalURLs, false) }
                } else {
                    for url in externalURLs {
                        if let application = FileAssociations.shared.application(for: url) {
                            self.open([url], with: application)
                        } else if !NSWorkspace.shared.open(url) {
                            self.errorMessage = L("error.openFailed", "无法打开")
                        }
                    }
                }
                self.statusMessage = L("android.open.complete", "已打开 %d 个本机缓存副本；修改不会回传到安卓设备。", urls.count)
            } catch {
                guard let self, self.androidOpenID == id else { return }
                if token.isCancelled || error is CancellationError {
                    self.statusMessage = streaming ? L("android.stream.cancelled", "已取消流式播放。") : L("android.open.cancelled", "已取消下载并打开。")
                } else {
                    self.errorMessage = error.localizedDescription
                    self.statusMessage = streaming ? L("android.stream.stopped", "流式播放未完成，未自动下载视频。") : L("status.downloadFailed", "下载失败")
                }
            }
        }
    }

    func cancelAndroidOpen() {
        androidOpenCancellation?.cancel()
        androidOpenTask?.cancel()
    }

    func cancelAndroidTransfer() {
        if isOpeningAndroidFile { cancelAndroidOpen() } else { transferCancellation?.cancel() }
    }

    /// Download all selected items in order; do not silently skip later items while the first runs.
    func downloadFromAndroid(_ entries: [AndroidEntry], to localDirectory: URL) {
        guard transferProgress == nil, let first = entries.first else { return }
        let token = ScanCancellation()
        transferCancellation = token
        transferSerial = first.serial
        transferProgress = AndroidTransferProgress(name: first.name, direction: .download)
        transferTask = Task { [weak self] in
            var completed = 0
            do {
                for entry in entries {
                    if token.isCancelled { throw CancellationError() }
                    self?.transferProgress = AndroidTransferProgress(name: entry.name, direction: .download)
                    try await Task.detached(priority: .userInitiated) {
                        try AndroidFileService(serial: entry.serial).pull(
                            remote: entry.path, to: localDirectory, cancellation: token
                        ) { fraction in
                            Task { @MainActor [weak self] in
                                if let self, self.transferCancellation === token, !token.isCancelled {
                                    self.transferProgress?.fraction = fraction
                                }
                            }
                        }
                    }.value
                    completed += 1
                }
                self?.statusMessage = L("android.mtp.downloaded", "已下载 %d 项", completed)
            } catch {
                if !token.isCancelled { self?.errorMessage = error.localizedDescription }
                self?.statusMessage = L("android.mtp.finished", "已完成 %d 项；其余项目未完成。", completed)
            }
            self?.transferProgress = nil
            self?.transferCancellation = nil
            self?.transferSerial = nil
        }
    }

    func uploadToAndroid(_ urls: [URL], to androidDirectory: URL) {
        guard transferProgress == nil, let (serial, remotePath) = AndroidURL.split(androidDirectory) else { return }
        let token = ScanCancellation()
        transferCancellation = token
        transferSerial = serial
        transferProgress = AndroidTransferProgress(
            name: urls.map(\.lastPathComponent).joined(separator: "、"), direction: .upload)
        transferTask = Task { [weak self] in
            var completed = 0
            do {
                for url in urls {
                    if token.isCancelled { throw CancellationError() }
                    self?.transferProgress = AndroidTransferProgress(name: url.lastPathComponent, direction: .upload)
                    try await Task.detached(priority: .userInitiated) {
                        try AndroidFileService(serial: serial).push(local: url, to: remotePath, cancellation: token) {
                            fraction in
                            Task { @MainActor [weak self] in
                                if let self, self.transferCancellation === token, !token.isCancelled {
                                    self.transferProgress?.fraction = fraction
                                }
                            }
                        }
                    }.value
                    completed += 1
                }
                self?.statusMessage = L("status.uploaded", "已上传 %d 项", completed)
            } catch {
                if !token.isCancelled { self?.errorMessage = error.localizedDescription }
                self?.statusMessage = L("android.mtp.finished", "已完成 %d 项；其余项目未完成。", completed)
            }
            self?.transferProgress = nil
            self?.transferCancellation = nil
            self?.transferSerial = nil
            if self?.currentDirectory == androidDirectory { self?.loadAndroidDirectory(androidDirectory) }
        }
    }

    func loadAndroidDevice(serial: String) {
        beginPageLoad()
        homeTask?.cancel()
        let destination = SidebarSelection.androidDevice(serial: serial)
        if selection != destination { selection = destination }
        categoryFilter = nil
        categoryResults = []
        isSearching = false
        searchResults = []
        currentDirectory = nil
        items = []
        selectedIDs = []
        isBusy = false
        statusMessage = Self.androidDeviceStatus(androidRegistry.device(serial: serial))
    }

    func loadThisPC() {
        beginPageLoad()
        homeTask?.cancel()
        if case .thisPC = selection {} else { selection = .thisPC }
        categoryFilter = nil
        categoryResults = []
        isSearching = false
        searchResults = []
        currentDirectory = nil
        items = []
        selectedIDs = []
        isLoadingDrives = true
        isBusy = true
        statusMessage = L("status.loadingDrives", "正在读取磁盘信息…")
        let navigation = navigationID
        homeTask = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                PlacesService.drives()
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.navigationID == navigation else { return }
                self.drives = found
                self.isLoadingDrives = false
                self.isBusy = false
                self.statusMessage = L("status.driveCount", "%d 个驱动器", found.count)
            }
        }
    }

    func ejectVolume(at url: URL, name: String) {
        Task { [weak self, engine] in
            do {
                if try await engine.ejectVolume(at: url) {
                    self?.statusMessage = L("status.ejected", "已弹出「%@」", name)
                }
            } catch {
                self?.errorMessage = L("error.ejectFailed", "无法弹出「%@」", name)
                TabDiagnostics.shared.recordFileError(error, operation: "ejectVolume", url: url)
            }
        }
    }

    /// 记录「最近打开」——由打开动作调用
    func noteOpened(_ url: URL) {
        FavoritesStore.shared.recordOpened(url)
    }

    func loadCategory(_ category: FileCategory, expanding: Bool = false) {
        categoryTask?.cancel()
        categoryCancellation?.cancel()
        listingTask?.cancel()
        searchCancellation?.cancel()
        searchTask?.cancel()
        let rule = engine.categoryScan.configuration.rule(for: category)
        activeCategoryRule = rule
        if !expanding {
            let configured = engine.scopeOverrideForTesting == nil ? rule.resultLimit : 800
            categoryLimit = configured == 0 ? Int.max : configured
            categoryDepth = configured == 0 ? Int.max : 4
            scanEntryLimit = configured == 0 ? Int.max : 100_000
        }
        let token = ScanCancellation()
        categoryCancellation = token
        let id = UUID()
        categoryID = id
        let budget = categoryLimit
        let depth = categoryDepth
        let entryLimit = scanEntryLimit
        let roots = engine.categoryRoots(for: category)
        let scope = FSEngine.ScanScope(roots: roots, limit: budget, depth: depth, entryLimit: entryLimit)
        let snapshot = engine.snapshot(for: category, scope: scope)
        let showSnapshot = snapshot != nil
        categoryFilter = category
        isSearching = false
        searchResults = []
        categoryResults = snapshot.map { sortedItems($0.items) } ?? []
        scanReport = snapshot ?? FileScanReport()
        isLoadingCategory = true
        isBusy = !showSnapshot
        statusMessage = showSnapshot ? L("category.refresh", "正在后台更新「%@」…", category.localizedName)
            : L("status.categoryLoading", "正在归类「%@」…", category.localizedName)
        categoryTask = Task { [weak self] in
            let report = await Task.detached(priority: .userInitiated) {
                FileSystemService.categoryReport(category, under: roots, depth: depth, budget: budget,
                    entryLimit: entryLimit,
                    cancelled: { token.isCancelled }, partial: { items in
                        guard !showSnapshot else { return }
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.categoryID == id, self.categoryFilter == category,
                                  self.isLoadingCategory, !token.isCancelled else { return }
                            self.categoryResults = self.sortedItems(items)
                        }
                    })
            }.value
            let found = report.items
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.categoryID == id, self.categoryFilter == category else { return }
                self.engine.remember(report, for: category, scope: scope)
                self.scanReport = report
                self.categoryResults = self.sortedItems(found)
                self.isLoadingCategory = false
                self.isBusy = false
                self.selectedIDs.formIntersection(Set(found.map(\.id)))
                if found.isEmpty {
                    self.statusMessage = L("status.categoryEmpty", "%@：没有找到文件", category.localizedName)
                } else {
                    let truncated = report.limitReached
                    let key = truncated ? "status.categoryCount.truncated" : "status.categoryCount"
                    let fallback = truncated
                        ? "%@：显示前 %d 个（已达上限，可在文件夹中查看更精确的结果）"
                        : "%@：%d 个文件（来自整个浏览范围）"
                    self.statusMessage = L(key, fallback, category.localizedName, found.count)
                    if rule.usesCustomRoots && !truncated {
                        self.statusMessage = L("category.scopedCount", "%@：%d 个文件（来自所选扫描范围）", category.localizedName, found.count)
                    }
                }
            }
        }
    }

    func loadApplications() {
        beginPageLoad()
        listingTask?.cancel()
        categoryTask?.cancel()
        currentDirectory = nil
        isSearching = false
        categoryFilter = nil
        categoryResults = []
        isLoadingCategory = false
        isBusy = true
        let navigation = navigationID
        listingTask = Task { [weak self] in
            let apps = await Task.detached(priority: .userInitiated) {
                FileSystemService.listApplications()
            }.value
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.navigationID == navigation else { return }
                self.items = apps
                self.selectedIDs = []
                self.isBusy = false
                self.statusMessage = String(format: WLocalizedString("status.appCount", comment: "应用数量"), apps.count)
            }
        }
    }

    func toggleHiddenFiles() {
        showHidden.toggle()
        UserDefaults.standard.set(showHidden, forKey: "ShowHiddenFiles")
        reload()
    }

    private var displaySnapshot: FolderDisplay {
        FolderDisplay(layout: layoutRaw, sort: sortFieldRaw, ascending: sortAscending, foldersFirst: foldersFirst,
                      density: gridDensity)
    }

    func restoreTabDisplay(_ display: FolderDisplay) {
        layoutRaw = ViewLayout(rawValue: display.layout)?.rawValue ?? ViewLayout.details.rawValue
        gridDensity = display.density ?? .preferred
        sortFieldRaw = SortField(rawValue: display.sort)?.rawValue ?? SortField.name.rawValue
        sortAscending = display.ascending
        foldersFirst = display.foldersFirst
    }

    private func updateDirectoryDisplay() {
        if let previous = underlyingDisplay { restoreTabDisplay(previous) }
        underlyingDisplay = nil
        displayPath = nil
        showsFolderCovers = false
        guard case .folder(let url) = selection, url.isFileURL,
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true else { return }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        displayPath = path
        showsFolderCovers = UserDefaults.standard.stringArray(forKey: Self.coversKey)?.contains(path) == true
        if let data = UserDefaults.standard.dictionary(forKey: Self.folderDisplaysKey)?[path] as? Data,
           let saved = try? JSONDecoder().decode(FolderDisplay.self, from: data) {
            underlyingDisplay = displaySnapshot
            restoreTabDisplay(saved)
        }
    }

    var canRememberFolderDisplay: Bool { displayPath != nil && !isSearching && !isCategoryView }
    private static let coversKey = "PhotoFolderCoverPaths.v1"
    @Published private(set) var showsFolderCovers = false
    func toggleFolderCovers() {
        guard let path = displayPath else { return }
        var paths = Set(UserDefaults.standard.stringArray(forKey: Self.coversKey) ?? [])
        if paths.contains(path) { paths.remove(path) } else { paths.insert(path) }
        UserDefaults.standard.set(Array(paths), forKey: Self.coversKey)
        NotificationCenter.default.post(name: Self.displayChanged, object: path)
    }

    var remembersFolderDisplay: Bool { underlyingDisplay != nil }
    var folderDisplayActionTitle: String {
        remembersFolderDisplay ? L("folderDisplay.reset", "恢复此文件夹的默认显示方式") : L("folderDisplay.remember", "记住此文件夹的显示方式")
    }

    private func writeFolderDisplay(_ display: FolderDisplay?) {
        guard let path = displayPath else { return }
        var saved = UserDefaults.standard.dictionary(forKey: Self.folderDisplaysKey) ?? [:]
        saved[path] = display.flatMap { try? JSONEncoder().encode($0) }
        UserDefaults.standard.set(saved, forKey: Self.folderDisplaysKey)
        NotificationCenter.default.post(name: Self.displayChanged, object: path)
    }

    func toggleFolderDisplay() {
        guard canRememberFolderDisplay else { return }
        if remembersFolderDisplay {
            underlyingDisplay = FolderDisplay.defaults
            writeFolderDisplay(nil)
        } else {
            writeFolderDisplay(displaySnapshot)
        }
    }

    func setLayout(_ newLayout: ViewLayout) {
        layout = newLayout
        if remembersFolderDisplay { writeFolderDisplay(displaySnapshot) }
        else { UserDefaults.standard.set(layoutRaw, forKey: "ViewLayout") }
    }

    func setGridDensity(_ density: GridDensity) {
        gridDensity = density
        if remembersFolderDisplay { writeFolderDisplay(displaySnapshot) }
        else { UserDefaults.standard.set(density.rawValue, forKey: GridDensity.defaultsKey) }
    }

    func setCategoryFilter(_ category: FileCategory?) {
        if let category {
            selection = .category(category)
            loadCategory(category)
        } else {
            categoryFilter = nil
            categoryResults = []
            isLoadingCategory = false
            if let dir = currentDirectory {
                selection = .folder(dir)
                load(directory: dir)
            }
        }
    }

    // MARK: - 排序

    /// Only explicit user sorting resets manual positions. Session restoration
    /// and background refreshes continue to preserve the saved arrangement.
    func sortByUser(field: SortField? = nil, ascending: Bool? = nil, foldersFirst: Bool? = nil) {
        resetIconPositions()
        if let field { sortFieldRaw = field.rawValue }
        if let ascending { sortAscending = ascending }
        if let foldersFirst { self.foldersFirst = foldersFirst }
        if remembersFolderDisplay { writeFolderDisplay(displaySnapshot) }
        else {
            if let field { UserDefaults.standard.set(field.rawValue, forKey: "SortField") }
            if let ascending { UserDefaults.standard.set(ascending, forKey: "SortAscending") }
            if let foldersFirst { UserDefaults.standard.set(foldersFirst, forKey: Self.foldersFirstKey) }
        }
        applySort()
    }

    func resetIconPositions() {
        guard !isCategoryView, !isSearching, let directory = currentDirectory,
              directory.isFileURL else { return }
        let directoryID = FileItem.canonicalID(for: directory)
        var all = UserDefaults.standard.dictionary(forKey: IconPositionStorage.key) as? [String: [String: [Double]]] ?? [:]
        all.removeValue(forKey: directoryID)
        UserDefaults.standard.set(all, forKey: IconPositionStorage.key)
        NotificationCenter.default.post(name: IconPositionStorage.didReset, object: directoryID)
    }

    private func sortedItems(_ items: [FileItem]) -> [FileItem] {
        FileSystemService.sort(items, field: sortField, ascending: sortAscending, foldersFirst: foldersFirst)
    }

    private func applySort() {
        items = sortedItems(items)
        searchResults = sortedItems(searchResults)
        categoryResults = sortedItems(categoryResults)
    }

    // MARK: - 选择

    func select(_ item: FileItem, extend: Bool = false, toggle: Bool = false) {
        if toggle {
            if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
        } else if extend {
            selectedIDs.insert(item.id)
        } else {
            selectedIDs = [item.id]
        }
    }

    func selectAll() {
        if let store = activeStorageCleanup { store.selectAll(); return }
        if isWeChatAttachmentsView { weChatCleanup.selectAll(); return }
        guard !isQQReceivedFilesView else { return }
        selectedIDs = Set(displayedItems.map(\.id))
    }

    func clearSelection() {
        selectedIDs.removeAll()
    }

    // MARK: - 操作

    func activate(_ original: FileItem) {
        let item = original
        TabDiagnostics.shared.record("activate", detail: "项目=\(item.name) 目录=\(item.isDirectory)")
        // 安卓条目不能交给 NSWorkspace（android:// 不是本机可打开的地址）
        if AndroidURL.isAndroid(item.url) {
            if let entry = androidEntries.first(where: { $0.path == item.url.path }) {
                activateAndroid(entry)
            }
            return
        }
        activateLocal(original)
    }

    private func activateLocal(_ original: FileItem) {
        let item: FileItem
        do { item = try original.resolvedForOpening() }
        catch {
            TabDiagnostics.shared.recordFileError(error, operation: "resolveForOpening", url: original.url)
            errorMessage = error.localizedDescription
            return
        }
        // .app 包双击启动；普通文件夹进入浏览
        if item.isBundle && item.url.pathExtension.lowercased() == "app" {
            noteOpened(item.url)
            if !engine.open(item) { errorMessage = engine.lastError ?? L("error.openFailed", "无法打开") }
            return
        }
        if item.isDirectory {
            selectFolder(item.url)
            return
        }
        // WinFile 内的默认打开方式优先于系统默认。
        // 注意：这只影响本应用，不会改动 macOS 的关联设置。
        if let app = FileAssociations.shared.application(for: original.url) ?? FileAssociations.shared.application(for: item.url) {
            noteOpened(item.url)
            open([item.url], with: app)
            return
        }
        if ArchiveService.isArchive(item.url), selectedItems.count <= 1 {
            archivePreviewRequest = ArchivePreviewRequest(archive: item.url, destination: currentDirectory ?? item.url.deletingLastPathComponent())
            return
        }
        // Giving an unhandled document to the generic Workspace open API invokes Finder's chooser.
        if let app = NSWorkspace.shared.urlForApplication(toOpen: item.url) {
            noteOpened(item.url)
            open([item.url], with: app)
        } else {
            requestOpenWith(original, needsApplication: true)
        }
    }

    /// 用指定应用打开若干文件
    func open(_ urls: [URL], with app: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.promptsUserIfNeeded = false
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: config) { [weak self] _, error in
            if let error {
                Task { @MainActor in self?.errorMessage = error.localizedDescription }
            }
        }
    }

    func requestOpenWith(_ item: FileItem, needsApplication: Bool = false, remember: Bool = false) {
        guard openWithRequest?.item.id != item.id, !pendingOpenWith.contains(where: { $0.item.id == item.id }) else { return }
        let request = OpenWithRequest(item: item, needsApplication: needsApplication,
                                      rememberInitially: needsApplication || remember)
        if openWithRequest == nil { openWithRequest = request }
        else { pendingOpenWith.append(request) }
    }

    func showNextOpenWithRequest() {
        guard openWithRequest == nil else { return }
        while !pendingOpenWith.isEmpty {
            let next = pendingOpenWith.removeFirst()
            if next.needsApplication, let app = FileAssociations.shared.application(for: next.item.url) {
                openDocument(next.item, with: app)
            } else {
                openWithRequest = next
                return
            }
        }
    }

    func openDocument(_ original: FileItem, with app: URL, remember: Bool = false) {
        do {
            let item = try original.resolvedForOpening()
            if remember, FileAssociations.key(for: original.url) != nil { setDefaultApplication(app, for: original) }
            noteOpened(item.url)
            open([item.url], with: app)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 为当前选中文件的类型设置 WinFile 内的默认打开方式
    func setDefaultApplication(_ app: URL, for item: FileItem) {
        guard let ext = FileAssociations.key(for: item.url) else {
            errorMessage = L("assoc.error.noExtension", "该文件没有扩展名，无法按类型设置。")
            return
        }
        FileAssociations.shared.setApplication(app, forExtension: ext)
        statusMessage = L("assoc.saved", "已将 .%@ 的默认打开方式设为「%@」（仅在本应用内生效）",
                          ext, app.deletingPathExtension().lastPathComponent)
    }

    /// 清除当前选中文件类型的自定义打开方式（恢复跟随系统）
    func clearDefaultApplication(for item: FileItem) {
        guard let ext = FileAssociations.key(for: item.url) else { return }
        FileAssociations.shared.clear(extension: ext)
        statusMessage = L("assoc.cleared", "已恢复跟随系统打开 .%@", ext)
    }

    func previewSelection() {
        if isAndroidPath {
            openAndroidFiles(selectedAndroidEntries, preview: true)
            return
        }
        if canPreviewArchive { previewArchiveSelection(); return }
        QuickLookService.shared.show(selectedItems.map(\.url))
    }

    func openSelection() {
        if isAndroidPath {
            let entries = selectedAndroidEntries
            if entries.count == 1, let entry = entries.first { activateAndroid(entry) }
            else { openAndroidFiles(entries) }
        } else { for item in selectedItems { activate(item) } }
    }

    func showFinderInfo(for items: [FileItem]) {
        guard !items.isEmpty, items.allSatisfy({ $0.url.isFileURL }) else { return }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setPropertyList(items.map { $0.url.path }, forType: .init("NSFilenamesPboardType"))
        if !NSPerformService("Finder/Show Info", board) {
            errorMessage = L("finder.info.failed", "无法打开访达简介。")
        }
    }

    func revealSelection() {
        // 安卓条目在访达里没有对应位置，只能提示（或定位到本机下载目录）
        if isAndroidPath {
            errorMessage = L("android.hint.revealUnsupported",
                             "设备上的文件无法在访达中显示。如需在本机处理，请先复制到本地文件夹。")
            return
        }
        engine.revealInFinder(selectedItems)
    }

    func copySelectionToClipboard() {
        if isAndroidPath { writeAndroidSelection(isCut: false); return }
        let urls = selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        clipboardStore.write(ClipboardPayload(mode: .copy, urls: urls))
        statusMessage = String(format: WLocalizedString("status.copied", comment: "已复制到剪贴板"), urls.count)
    }

    func cutSelectionToClipboard() {
        if isAndroidPath { writeAndroidSelection(isCut: true); return }
        let urls = selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        clipboardStore.write(ClipboardPayload(mode: .cut, urls: urls))
        statusMessage = String(format: WLocalizedString("status.cut", comment: "已剪切到剪贴板"), urls.count)
    }

    private func writeAndroidSelection(isCut: Bool) {
        let entries = selectedAndroidEntries
        guard !entries.isEmpty else { return }
        clipboardStore.writeAndroid(AndroidClipboardPayload(entries: entries, isCut: isCut))
        statusMessage = isCut
            ? L("status.cut", "已剪切 %d 项到剪贴板", entries.count)
            : L("status.copied", "已复制 %d 项到剪贴板", entries.count)
    }

    /// 复制选中的文件路径文本到剪贴板
    func copyPathToClipboard(includeDirectory: Bool = false) {
        let urls = selectedItems.map { includeDirectory ? $0.url.deletingLastPathComponent() : $0.url }
        guard !urls.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
        statusMessage = WLocalizedString("status.pathCopied", comment: "路径已复制")
    }

    func copyNameToClipboard() {
        let names = selectedItems.map(\.name)
        guard !names.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(names.joined(separator: "\n"), forType: .string)
        statusMessage = WLocalizedString("status.nameCopied", comment: "名称已复制")
    }

    func paste() {
        guard !isAggregatedView, let currentDirectory else { return }
        paste(into: currentDirectory)
    }

    func paste(into directory: URL) {
        guard canMutateFiles else { return }
        if AndroidURL.isAndroid(directory) {
            pasteIntoAndroid(destination: directory)
            return
        }
        guard directory.isFileURL else { return }
        guard let clipboard else {
            statusMessage = L("operation.pasteNoFiles", "剪贴板中没有可用文件；跨设备复制时，请确认文件已传输到本机。")
            return
        }
        startFileTransfer(clipboard.urls, to: directory, mode: clipboard.mode == .copy ? .copy : .move,
                          clipboardGeneration: clipboardStore.changeCount)
    }

    /// Finder's Option-Command-V moves items previously copied in Finder or LeafFiles.
    var canMoveClipboardHere: Bool {
        canMutateFiles && !isAggregatedView && !isAndroidPath && currentDirectory?.isFileURL == true
            && !(clipboard?.urls.isEmpty ?? true)
    }

    func pasteMoving() {
        guard canMoveClipboardHere, let clipboard, let directory = currentDirectory else { return }
        startFileTransfer(clipboard.urls, to: directory, mode: .move,
                          clipboardGeneration: clipboardStore.changeCount)
    }

    func retryFileTransfer() {
        guard canMutateFiles, let id = lastTransferOutcome?.jobID,
              let job = fileTransferJob, job.id == id, !job.retried else { return }
        observeTransfer(job.work, retrying: job)
    }

    func copyFiles(_ urls: [URL], to directory: URL) {
        guard directory.isFileURL else { return }
        startFileTransfer(urls.filter(\.isFileURL), to: directory, mode: .copy)
    }

    /// Both panes must currently represent file-system directories. Virtual pages can retain
    /// their previous directory for navigation; it must never become a transfer destination.
    var transferDirectory: URL? {
        guard case .folder = selection, !isAggregatedView, let directory = currentDirectory,
              directory.isFileURL, directoryReadError == nil else { return nil }
        return directory
    }

    func canTransferSelection(to other: BrowserModel) -> Bool {
        guard canMutateFiles, other.canMutateFiles, !selectedIDs.isEmpty,
              let source = transferDirectory, let target = other.transferDirectory else { return false }
        return source.standardizedFileURL.path != target.standardizedFileURL.path
    }

    func transferSelection(to other: BrowserModel, mode: FSEngine.TransferMode) {
        guard canTransferSelection(to: other), let target = other.transferDirectory else { return }
        startFileTransfer(selectedItems.map(\.url), to: target, mode: mode)
    }

    func chooseMoveDestination(for items: [FileItem]) {
        guard canMutateFiles, !items.isEmpty, items.allSatisfy({ $0.url.isFileURL }) else { return }
        let urls = items.map(\.url)
        let title = items.count == 1 ? L("transfer.chooseMoveOne", "移动「%@」", items[0].name)
            : L("transfer.chooseMoveMany", "移动 %d 个项目", items.count)
        folderPickerRequest = FolderPickerRequest(title: title, initialDirectory: urls[0].deletingLastPathComponent(),
            actionTitle: L("action.moveHere", "将项目移到此处")) { [weak self] directory in
            self?.startFileTransfer(urls, to: directory, mode: .move)
        }
    }

    @discardableResult
    func transferShelfEntries(_ entries: [FileShelfEntry], to directory: URL, mode: FSEngine.TransferMode) -> String? {
        guard let target = WorkflowDirectory(directory) else { return ShelfDestinationUnavailable(path: directory.path).localizedDescription }
        return FileShelfDestinations.send(entries, to: target, mode: mode, model: self)
    }

    func observeShelfTransfer(_ request: LocalFileTransfer) { observeTransfer(.files(request)) }

    func dropFiles(_ urls: [URL], from current: URL, to destination: URL, failed: Int = 0,
                   intent: FileDropIntent = FileDropIntent()) {
        guard failed == 0 else {
            statusMessage = L("operation.dropReadFailed", "无法读取拖入的部分文件，请重试。")
            return
        }
        let files = urls.filter(\.isFileURL)
        switch FileDropPolicy.action(for: files, currentDirectory: current, destination: destination, intent: intent) {
        case .move:
            startFileTransfer(files, to: destination, mode: .move, quietSuccess: !intent.otherPanes.isEmpty,
                              resolveMoveConflict: { target in
                // LocalTransferCenter runs transfers serially on a detached worker.
                DispatchQueue.main.sync { Self.confirmMoveConflict(at: target) }
            })
        case .copy:
            startFileTransfer(files, to: destination, mode: .copy, quietSuccess: !intent.otherPanes.isEmpty)
        case .mixed:
            statusMessage = L("operation.dropMixedSources", "请分别拖放当前目录和其他目录的文件。")
        case .ignore:
            break
        }
    }

    private static func confirmMoveConflict(at target: URL) -> FileTransferService.MoveConflictChoice {
        let alert = NSAlert()
        alert.messageText = L("drop.conflict.title", "目标位置已存在“%@”。", target.lastPathComponent)
        alert.informativeText = L("drop.conflict.detail", "替换会将“%@”中的原项目和它包含的所有内容移到废纸篓。", target.deletingLastPathComponent().path)
        alert.addButton(withTitle: L("drop.conflict.keepBoth", "保留两者"))
        alert.addButton(withTitle: L("drop.conflict.stop", "停止")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L("drop.conflict.replace", "替换")).hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .keepBoth
        case .alertThirdButtonReturn: return .replace
        default: return .stop
        }
    }

    func openTransferResult() {
        guard let directory = lastTransferOutcome?.destination else { return }
        if let manager = tabManager { manager.newTab(startDirectory: directory) }
        else { selectFolder(directory) }
    }

    private func startFileTransfer(_ urls: [URL], to directory: URL, mode: FSEngine.TransferMode,
                                   clipboardGeneration: Int? = nil, quietSuccess: Bool = false,
                                   resolveMoveConflict: FileTransferService.MoveConflictResolver? = nil) {
        guard canMutateFiles, !urls.isEmpty else { return }
        let request = LocalFileTransfer(urls: urls, destination: directory, mode: mode,
                                        clipboardGeneration: clipboardGeneration, resolveMoveConflict: resolveMoveConflict)
        observeTransfer(.files(request), quietSuccess: quietSuccess)
    }

    private func observeTransfer(_ work: TransferWork, retrying previous: TransferJob? = nil, quietSuccess: Bool = false) {
        let navigation = navigationID
        let progress: (FileTransferProgress) -> Void = { [weak self] value in self?.fileTransferProgress = value }
        let finish: (FileTransferOutcome) -> Void = { [weak self] outcome in
            guard let self else { return }
            var summary = outcome
            if case .files(let request) = work, request.shelf != nil { summary.retryURLs = [] }
            let clean = !summary.cancelled && summary.failures.isEmpty && summary.conflicts.isEmpty
                && summary.alreadyAtDestination == 0 && summary.delegatedRemoteTransfers == 0 && !summary.completed.isEmpty
            self.lastTransferOutcome = quietSuccess && clean ? nil : summary
            self.fileTransferProgress = nil
            if self.navigationID == navigation {
                self.isBusy = false
                self.statusMessage = outcome.summary
                self.reload()
            }
        }
        let center = LocalTransferCenter.shared
        let job: TransferJob?
        if let previous { job = center.retry(previous, onProgress: progress, onFinish: finish) }
        else { job = center.submit(work, clipboard: clipboardStore, onProgress: progress, onFinish: finish) }
        guard let job else { return }
        isBusy = true
        lastTransferOutcome = nil
        fileTransferJob = job
        fileTransferProgress = job.progress
    }

    func cancelFileTransfer() {
        if let job = fileTransferJob { LocalTransferCenter.shared.cancel(job) }
    }

    func deleteSelection(permanently: Bool = false) {
        guard canMutateFiles else { return }
        if let store = activeStorageCleanup { store.requestTrash(); return }
        if isWeChatAttachmentsView {
            guard !isBusy, archiveProgress == nil else { return }
            weChatCleanup.requestTrash()
            return
        }
        let items = selectedItems
        guard !items.isEmpty else { return }
        // 安卓条目走 MTP 删除（本地 FileManager 不适用）
        if isAndroidPath {
            deleteAndroidSelection()
            return
        }
        startDeletion(items.map(\.url), permanently: permanently)
    }

    private func startDeletion(_ urls: [URL], androidSerial: String? = nil, permanently: Bool) {
        guard canMutateFiles, !urls.isEmpty else { return }
        let token = ScanCancellation(), id = UUID(), navigation = navigationID
        deletionCancellation = token; deletionID = id
        lastTransferOutcome = nil
        deletionProgress = FileDeletionProgress(total: urls.count)
        statusMessage = L("status.deleting", "正在删除…")
        isBusy = true
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { [weak self] in
                let android = androidSerial.map { AndroidFileService(serial: $0) }
                return FileDeletionService.delete(urls, token: token, remove: { url in
                    if let android {
                        guard let (serial, path) = AndroidURL.split(url), serial == androidSerial else { throw MTPError.noDevice }
                        try android.remove(path)
                    } else if permanently {
                        try FileManager.default.removeItem(at: url)
                    } else {
                        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    }
                }, onProgress: { progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.deletionID == id, !token.isCancelled else { return }
                        self.deletionProgress = progress
                    }
                })
            }.value
            guard let self, self.deletionID == id else { return }
            self.deletionID = UUID(); self.deletionProgress = nil; self.deletionCancellation = nil
            self.selectedIDs.subtract(Set(outcome.completed.map { FileItem.canonicalID(for: $0) }))
            if outcome.cancelled || !outcome.failures.isEmpty {
                var summary = FileTransferOutcome()
                summary.completed = outcome.completed; summary.failures = outcome.failures
                summary.cancelled = outcome.cancelled; summary.isMoving = true
                self.lastTransferOutcome = summary
            }
            if self.navigationID == navigation {
                self.isBusy = false
                self.statusMessage = outcome.cancelled
                    ? L("delete.cancelled", "已停止：完成 %d 项，失败 %d 项。", outcome.completed.count, outcome.failures.count)
                    : L("delete.finished", "已删除 %d 项，失败 %d 项。", outcome.completed.count, outcome.failures.count)
                if !outcome.failures.isEmpty {
                    self.errorMessage = outcome.failures.prefix(30).joined(separator: "\n")
                        + (outcome.failures.count > 30 ? "\n" + L("cleanup.failuresOmitted", "另有 %d 项跳过或失败，未在此列出。", outcome.failures.count - 30) : "")
                }
                self.reload()
            }
            NotificationCenter.default.post(name: .winFileFilesChanged, object: nil)
        }
    }

    func cancelDeletion() {
        guard let deletionCancellation, !deletionCancellation.isCancelled else { return }
        deletionCancellation.cancel()
        deletionProgress?.isStopping = true
    }

    func duplicateSelection() {
        guard canMutateFiles else { return }
        let items = selectedItems
        guard !items.isEmpty else { return }
        if !isAndroidPath, Set(items.map { $0.url.deletingLastPathComponent() }).count == 1,
           let directory = items.first?.url.deletingLastPathComponent() {
            copyFiles(items.map(\.url), to: directory)
            return
        }
        isBusy = true
        Task { [weak self] in
            var failure: String?
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try FSEngine.duplicate(items)
                }.value
            } catch {
                failure = error.localizedDescription
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isBusy = false
                if let failure { self.errorMessage = failure } else {
                    self.statusMessage = String(format: WLocalizedString("status.duplicated", comment: "已生成副本"), items.count)
                }
                self.reload()
            }
        }
    }

    func rename(_ item: FileItem, to newName: String) throws {
        guard canMutateFiles else { throw FSError.operationInProgress }
        let newName = try item.renameTarget(newName)
        // 安卓条目走 MTP 重命名
        if AndroidURL.isAndroid(item.url),
           let entry = androidEntries.first(where: { $0.path == item.url.path }) {
            renameAndroid(entry, to: newName)
            return
        }
        let target = try FSEngine.rename(item, to: newName)
        if target.path != item.url.path, let move = FileMoveRecord(original: item.url, current: target) {
            FileOperationHistory.shared.record(title: L("action.rename", "重命名"), moves: [move])
        }
        statusMessage = WLocalizedString("status.renamed", comment: "已重命名")
        refreshAfterNaming(target)
    }

    func createFolder(named name: String) throws {
        guard canMutateFiles else { throw FSError.operationInProgress }
        guard let directory = currentDirectory, supportsDirectoryCreation else { throw FSError.invalidName }
        if isAndroidPath {
            createAndroidFolder(named: name)
            return
        }
        let url = try FSEngine.createFolder(in: directory, named: name)
        statusMessage = String(format: WLocalizedString("status.created", comment: "已创建"), url.lastPathComponent)
        refreshAfterNaming(url)
    }

    private func refreshAfterNaming(_ url: URL) {
        deferredNamingRefresh = nil
        if case .folder = selection, !isSearching, url.isFileURL {
            // Clear the old target before the async listing arrives. The actual
            // URL may carry a numeric suffix when the requested name was taken.
            selectedIDs = []
            pendingSelectionID = FileItem.canonicalID(for: url)
        }
        reload()
    }

    func createTextFile(named name: String, contents: String = "") {
        guard let directory = currentDirectory else { return }
        do {
            let url = try FSEngine.createTextFile(in: directory, named: name, contents: contents)
            statusMessage = String(format: WLocalizedString("status.created", comment: "已创建"), url.lastPathComponent)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 把系统剪贴板里的文字保存成文件
    func saveClipboardTextAsFile() -> String? {
        guard let directory = currentDirectory else { return nil }
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return nil }
        let firstLine = text.split(separator: "\n").first.map(String.init)
            ?? L("clipboard.defaultName", "剪贴板文本")
        let safe = firstLine.replacingOccurrences(of: "/", with: "_").prefix(40)
        do {
            let url = try FSEngine.createTextFile(in: directory, named: "\(safe).txt", contents: text)
            statusMessage = String(format: WLocalizedString("status.created", comment: "已创建"), url.lastPathComponent)
            reload()
            return url.lastPathComponent
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    var clipboardHasText: Bool {
        NSPasteboard.general.string(forType: .string)?.isEmpty == false
    }

    // MARK: - 搜索

    func search(_ text: String, expanding: Bool = false) {
        if let store = activeStorageCleanup { store.search = text; return }
        if isQQReceivedFilesView { softwareCleanup.qqReceivedSearch = text; return }
        if isWeChatAttachmentsView { weChatCleanup.search = text; return }
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty || searchCriteria.isActive else { clearSearch(); return }
        guard searchCriteria.isValid else { return }
        guard let root = currentDirectory, !isAndroidPath else { return }
        searchTask?.cancel()
        searchCancellation?.cancel()
        categoryTask?.cancel()
        categoryCancellation?.cancel()
        listingTask?.cancel()
        let oldSelection = selectedIDs
        categoryFilter = nil
        categoryResults = []
        isLoadingCategory = false
        if !expanding { searchLimit = 400; scanEntryLimit = 100_000 }
        let limit = searchLimit
        let entryLimit = scanEntryLimit
        let hidden = showHidden
        let criteria = searchCriteria
        let token = ScanCancellation()
        searchCancellation = token
        let id = UUID()
        searchID = id
        searchQuery = needle
        isSearching = true
        isBusy = true
        searchTask = Task { [weak self] in
            let report = await Task.detached(priority: .userInitiated) {
                FileSystemService.searchReport(under: root, matching: needle, limit: limit,
                    entryLimit: entryLimit, showHidden: hidden, criteria: criteria, cancelled: { token.isCancelled })
            }.value
            guard let self, !Task.isCancelled, self.searchID == id, self.isSearching else { return }
            self.scanReport = report
            self.searchResults = self.sortedItems(report.items)
            self.selectedIDs = oldSelection.intersection(Set(report.items.map(\.id)))
            self.isBusy = false
            self.statusMessage = needle.isEmpty
                ? L("status.filteredSearch", "找到 %d 项符合条件的结果", report.items.count)
                : L("status.searchResult", "找到 %d 项匹配「%@」的结果", report.items.count, needle)
        }
    }

    func clearSearch() {
        let wasSearching = isSearching
        searchTask?.cancel()
        searchCancellation?.cancel()
        searchID = UUID()
        isSearching = false
        searchQuery = ""
        searchCriteria = FileSearchCriteria()
        searchResults = []
        if wasSearching { isBusy = false; scanReport = FileScanReport(); updateStatus() }
        if wasSearching, items.isEmpty, let directory = currentDirectory { load(directory: directory, resetCategory: false) }
    }

    // MARK: - 状态

    private func updateStatus() {
        let folders = items.filter(\.isContainer).count
        let files = items.count - folders
        statusMessage = String(format: WLocalizedString("status.itemCount", comment: "项目统计"), items.count, folders, files)
    }

    var selectionSummary: String {
        if let store = activeStorageCleanup { return store.selectedCount == 0 ? "" : FileItem.formatSize(store.selectedBytes) }
        if isWeChatAttachmentsView { return weChatCleanup.selectedCount == 0 ? "" : FileItem.formatSize(weChatCleanup.selectedSize) }
        return selectionSummary(for: selectedItems)
    }

    func selectionSummary(for selected: [FileItem]) -> String {
        guard !selected.isEmpty else { return "" }
        let bytes = selected.compactMap(\.size).reduce(Int64(0), +)
        if selected.count == 1 {
            return selected[0].sizeText
        }
        return FileItem.formatSize(bytes)
    }

    /// 当前文件夹的磁盘信息
    func volumeInfo(for url: URL) -> (free: String, total: String)? {
        guard let capacity = VolumeCapacity.read(url) else { return nil }
        return (FileItem.formatSize(capacity.free), FileItem.formatSize(capacity.total))
    }
}
