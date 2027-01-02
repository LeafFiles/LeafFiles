// 主界面：侧边栏 + 命令栏 + 地址栏（面包屑/补全）+ 文件列表 + 详细信息窗格
import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    /// 自动化渲染（截图/测试）时置为 true，跳过 onAppear 的自动导航，避免覆盖预设状态
    var skipAutoNavigation: Bool = false
    private var initialSplit: Bool = false
    /// A window keeps its manager and reader together for the lifetime of the view.
    @StateObject private var reader: ActiveTabReader
    private var tabManager: TabManager { reader.manager }
    @AppStorage("Layout.ShowSidebar") private var showSidebar = true
    @AppStorage("Layout.ShowSplitTransferBar") private var showSplitTransferBar = false
    @AppStorage("Layout.ShowInspector") private var showInspector = true
    @AppStorage(PaneLayout.sidebarKey) private var sidebarWidth = 216.0
    @AppStorage(PaneLayout.inspectorKey) private var inspectorWidth = 264.0
    @State private var dialog: DialogKind?
    @ObservedObject private var operationHistory = FileOperationHistory.shared
    @State private var pathText = ""
    @State private var suggestions: [PathSuggestion] = []
    @State private var suggestionTask: Task<Void, Never>?
    @State private var editingPath = false
    @State private var compactToolbar = false
    @Environment(\.openWindow) private var openWindow
    @State private var tabFrames: [UUID: CGRect] = [:]
    @State private var draggingTabID: UUID?
    @State private var dragTargetID: UUID?
    private var splitAxis: BrowserSplitAxis { tabManager.activeSplitGroup?.axis ?? .sideBySide }

    /// 兼容旧测试入口
    static var currentTabManager: TabManager? { WindowBridge.shared.tabManager }
    /// 外层视图（承载标题/命令栏/地址栏）的求值次数，供验证刷新是否发生
    static var outerBodyEvaluations = 0

    init(engine: FSEngine, skipAutoNavigation: Bool = false, existingManager: TabManager? = nil, initialSplit: Bool = false) {
        self.engine = engine
        self.skipAutoNavigation = skipAutoNavigation
        self.initialSplit = initialSplit
        let isSelfTest = CommandLine.arguments.contains { $0 == "--run-tests" || $0.hasPrefix("--selftest-") }
        let start: URL? = isSelfTest ? nil : UserDefaults.standard.string(forKey: "StartFolderPath").flatMap { path in
            guard !path.isEmpty else { return nil }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
            return URL(fileURLWithPath: path)
        }
        _reader = StateObject(wrappedValue: ActiveTabReader(
            manager: existingManager ?? TabManager(engine: engine, startDirectory: start,
                                                   restoreSession: !skipAutoNavigation && !isSelfTest)
        ))
    }

    /// 当前活动页签与模型
    private var activeTab: WinFileTab { reader.tab }
    private var model: BrowserModel { reader.model }
    private var tabs: [WinFileTab] { reader.tabs }
    private var isSplitDisplayed: Bool { tabManager.isSplitDisplayed }

    /// 页签切换后无需手工同步：reader 会自行重新绑定
    private func adopt(_ tab: WinFileTab) { _ = tab }

    /// 三栏布局：侧边栏 / 内容（含页签栏）/ 详细信息
    private var splitLayout: some View {
        ZStack {
            browsingLayout
                .opacity(tabManager.isShowingSettings ? 0 : 1)
                .allowsHitTesting(!tabManager.isShowingSettings)
                .accessibilityHidden(tabManager.isShowingSettings)
            if tabManager.isShowingSettings {
                settingsPage
            }
        }
    }

    private var browsingLayout: some View {
        GeometryReader { geometry in
            let inspectorAvailable = !model.isCleanupView && !model.isFileShelfView
            let inspectorVisible = showInspector && inspectorAvailable
            let collapsedRails = (showSidebar ? 0 : 1) + (inspectorAvailable && !showInspector ? 1 : 0)
            let paneBudget = max(0, geometry.size.width - CGFloat(collapsedRails) * PaneLayout.divider)
            let widths = PaneLayout.widths(total: paneBudget, sidebar: sidebarWidth,
                                           inspector: inspectorWidth, showsInspector: inspectorVisible,
                                           showsSidebar: showSidebar)
            HStack(spacing: 0) {
                if showSidebar {
                    SidebarView(engine: engine, model: model, isShowingSettings: tabManager.isShowingSettings,
                                openSettings: { tabManager.isShowingSettings = true },
                                openPair: openWorkspace, showDialog: { dialog = $0 })
                        .frame(width: widths.sidebar)
                    PaneResizeHandle(preferredWidth: $sidebarWidth, actualWidth: widths.sidebar, range: 160...360,
                                     expandsToRight: true, title: L("layout.sidebarWidth", "侧边栏宽度"), defaultWidth: 216,
                                     collapseTitle: L("action.hideSidebar", "隐藏侧边栏"), collapse: { showSidebar = false })
                } else {
                    CollapsedPaneHandle(expandsToRight: true, title: L("action.showSidebar", "显示侧边栏"),
                                        expand: { showSidebar = true })
                }
                let handles = (showSidebar ? 1 : 0) + (inspectorVisible ? 1 : 0)
                let contentWidth = max(0, paneBudget - widths.sidebar - widths.inspector - CGFloat(handles) * PaneLayout.divider)
                contentPane(width: contentWidth)
                if inspectorVisible {
                    PaneResizeHandle(preferredWidth: $inspectorWidth, actualWidth: widths.inspector, range: 200...420,
                                     expandsToRight: false, title: L("layout.inspectorWidth", "详细信息宽度"), defaultWidth: 264,
                                     collapseTitle: L("action.hideInspector", "隐藏详细信息"), collapse: { showInspector = false })
                    InspectorView(engine: engine, model: model).frame(width: widths.inspector)
                } else if inspectorAvailable {
                    CollapsedPaneHandle(expandsToRight: false, title: L("action.toggleInspector", "显示详细信息"),
                                        expand: { showInspector = true })
                }
            }
            // The title bar spans the whole window, independent of the sidebar and inspector.
            .onAppear { compactToolbar = geometry.size.width < 1000 }
            .onChange(of: geometry.size.width < 1000) { compactToolbar = $0 }
        }
    }

    private func contentPane(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                tabStrip(width: width)
                addressBar(compact: width < 560)
            }
            .background(WorkspaceChrome(material: .bar))
            .zIndex(1)
            Divider().opacity(0.6)
            contentArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var settingsPage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { tabManager.isShowingSettings = false } label: {
                    Label(L("settings.back", "返回"), systemImage: "chevron.left")
                }
                .buttonStyle(LeafToolbarButtonStyle())
                .leafButtonHelp(L("settings.back", "返回"), detail: L("toolbar.settingsBack.detail", "关闭设置，返回之前的浏览位置（⌘W）。"))
                .accessibilityIdentifier("settings.back")
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(InterfaceStyle.chrome)
            Divider().opacity(0.6)
            SettingsView(engine: engine)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 启动时的初始位置（可在设置中指定）
    private var defaultStartDirectory: URL? {
        UserDefaults.standard.string(forKey: "StartFolderPath").flatMap { path in
            path.isEmpty ? nil : URL(fileURLWithPath: path)
        }
    }

    /// 窗口副标题（搜索态显示提示）
    private var windowSubtitleSuffix: String {
        model.isSearching ? L("search.inFolder", "搜索结果") : ""
    }

    var body: some View {
        MainView.outerBodyEvaluations += 1
        return dialogContent.applyHoverHelpPreference()
    }

    /// 窗口装饰（工具栏、标题、焦点值）
    private var decoratedContent: some View {
        // 读取刷新令牌建立观察依赖：当前模型变化时这一层才会重绘（含窗口标题）
        let _ = reader.refreshToken
        return splitLayout
            .safeAreaInset(edge: .top, spacing: 0) {
                if tabManager.showsShelfGuide {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "tray").foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("shelf.guide.title", "用文件中转区暂存文件")).font(.headline)
                            Text(L("shelf.guide.body", "右键文件，选择「加入文件中转区」。从侧栏打开中转区，就能一起复制、移动或分享。"))
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(L("shelf.guide.open", "打开中转区")) {
                            tabManager.showsShelfGuide = false
                            tabManager.isShowingSettings = false
                            model.selectSidebarDestination(.fileShelf)
                        }
                        Button(L("shelf.guide.dismiss", "知道了")) { tabManager.showsShelfGuide = false }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("shelf.guide")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: tabManager.isShowingSettings) { showing in
                if showing {
                    editingPath = false
                    suggestionTask?.cancel()
                    suggestions = []
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            }
            .toolbar { toolbarContent }
            .navigationTitle(tabManager.isShowingSettings ? L("nativeMenu.settingsTitle", "设置") : model.windowSubtitle)
            .navigationSubtitle(tabManager.isShowingSettings ? "" : windowSubtitleSuffix)
            .focusedSceneValue(\.browserModel, model)
            .focusedSceneValue(\.tabCount, tabManager.count)
            .focusedSceneValue(\.canRestoreTab, !tabManager.closedTabs.isEmpty)
    }

    /// 生命周期与通知（单独修饰器，避免主表达式过长导致编译超时）
    private var startupContent: some View {
        decoratedContent
        .onAppear {
            let open = openWindow
            BrowserWindowCommands.shared.openNewWindow = {
                let id = BrowserWindowCommands.shared.prepareNewWindow(engine: engine, startDirectory: defaultStartDirectory)
                open(value: id)
                NSApp.activate(ignoringOtherApps: true)
            }
            engine.scheduleCategoryCount()
            adopt(tabManager.activeTab)
            if initialSplit && tabManager.splitTabIDs.isEmpty,
               let other = tabs.first(where: { $0.id != tabManager.activeTab.id }) {
                startSplit(with: other)
            }
            WindowBridge.shared.tabManager = tabManager
            TabDiagnostics.shared.record("startup.view",
                                         detail: "选择=\(String(describing: model.selection)) 布局=\(model.layout.rawValue)")
            // 注意：闭包不能捕获 `model`（那是本次求值的副本），
            // 必须每次从 TabManager 取当前模型，否则会写到过期的模型上。
            WindowBridge.shared.navigate = { target in
                WindowBridge.shared.tabManager?.activeModel.navigate(to: target)
            }

            // 后台扫描安卓设备（不阻塞界面，检测到后侧边栏自动出现入口）
            if !CommandLine.arguments.contains("--skip-device-tests") {
                AndroidDeviceRegistry.shared.startMonitoring()
            }

            guard !skipAutoNavigation else { return }
            let current = model
            if current.currentDirectory == nil, case .none = current.selection {
                current.navigate(to: .home)   // 与 Windows 一致：启动进入主页
            }
        }
    }

    private var fileCommandContent: some View {
        startupContent
        .onReceive(operationHistory.$errorMessage.compactMap { $0 }) { error in
            model.errorMessage = error
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileNewFolder)) { notification in
            guard (notification.object as? TabManager) === tabManager, dialog == nil,
                  model.supportsDirectoryCreation, model.canMutateFiles else { return }
            dialog = .newFolder
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileBeginRename)) { notification in
            guard (notification.object as? TabManager ?? BrowserWindowCommands.shared.manager) === tabManager else { return }
            if model.selectedCount > 1, !model.isAndroidPath { dialog = .batchRename(model.selectedItems) }
            else if let item = model.selectedItems.first, !InlineRenameHost.begin(item, in: model) { dialog = .rename(item) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileOpenFolder)) { notification in
            guard (notification.object as? TabManager ?? BrowserWindowCommands.shared.manager) === tabManager else { return }
            openFolderPanel()
        }
    }

    private var lifecycleContent: some View {
        fileCommandContent
        .onReceive(NotificationCenter.default.publisher(for: .winFileEditPath)) { notification in
            guard (notification.object as? TabManager) === tabManager else { return }
            beginEditingPath()
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileBrowseDocuments)) { note in
            guard (note.object as? TabManager) === tabManager, model.canRememberFolderDisplay, dialog == nil else { return }
            dialog = .documentBrowser
        }
        .onReceive(NotificationCenter.default.publisher(for: GlobalFileSearch.requested)) { note in
            guard (note.object as? TabManager) === tabManager, dialog == nil else { return }
            dialog = .globalSearch
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileSearch)) { notification in
            guard let manager = notification.object as? TabManager, manager === tabManager else { return }
            dialog = .advancedSearch
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileGetInfo)) { notification in
            guard (notification.object as? TabManager ?? BrowserWindowCommands.shared.manager) === tabManager else { return }
            if model.isWeChatCleanupView { dialog = .getInfo } else { showInspector = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileShowHelp)) { notification in
            guard (notification.object as? TabManager ?? BrowserWindowCommands.shared.manager) === tabManager else { return }
            dialog = .help
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileNewTab)) { notification in
            guard (notification.object as? TabManager ?? BrowserWindowCommands.shared.manager) === tabManager else { return }
            TabDiagnostics.shared.record("MainView 收到新建页签通知")
            newTab()
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileDeleteSelection)) { notification in
            guard (notification.object as? TabManager) === tabManager else { return }
            confirmDelete()
        }
        .onReceive(NotificationCenter.default.publisher(for: .winFileCloseTab)) { notification in
            guard (notification.object as? TabManager ?? BrowserWindowCommands.shared.manager) === tabManager else { return }
            TabDiagnostics.shared.record("MainView 收到关闭页签通知")
            closeCurrentTab()
        }

    }

    private var dialogContent: some View {
        lifecycleContent
        .sheet(item: $dialog, onDismiss: { GlobalFileSearch.shared.didDismiss(in: tabManager) }) { kind in
            switch kind {
            case .batchRename(let items):
                BatchRenameSheet(model: model, items: items)
            case .openFolder:
                FolderPickerSheet(initialDirectory: model.currentDirectory?.isFileURL == true ? model.currentDirectory : nil, onOpen: { urls in
                    DispatchQueue.main.async {
                        for (index, url) in urls.enumerated() {
                            newTab(startDirectory: url, activate: index == 0)
                        }
                    }
                })
            case .namePair(let pair):
                TextInputSheet(titleKey: "workspace.save", defaultText: pair.name, commitTitle: L("workflow.save", "保存")) { name in
                    var updated = pair
                    updated.name = name
                    SavedWorkflows.shared.save(updated)
                }
            case .repairPair(let pair):
                WorkspaceRepairSheet(pair: pair, openPair: openWorkspace)
            case .compare(let first, let second):
                ComparisonSheet(left: first, right: second)
            case .savedSearch(let search):
                AdvancedSearchSheet(model: model, preset: search)
            case .transfers:
                TransferCenterSheet()
            case .globalSearch:
                AdvancedSearchSheet(model: model, initialQuery: "", globallyInvoked: true)
            case .documentBrowser:
                if let folder = model.currentDirectory { DocumentBrowser(root: folder, model: model) }
            case .advancedSearch:
                AdvancedSearchSheet(model: model)
            case .duplicates:
                DuplicateFilesSheet(model: model)
            case .rename(let item):
                TextInputSheet(titleKey: "dialog.rename.title", defaultText: item.name,
                               commitTitle: L("button.ok", "好"),
                               hint: item.isDirectory ? nil : L("dialog.rename.hint", "扩展名不会被自动修改")) { name in
                    try model.rename(item, to: name)
                }
                .onAppear(perform: model.beginNaming)
                .onDisappear(perform: model.endNaming)
            case .newFolder:
                TextInputSheet(titleKey: "dialog.newFolder.title", defaultText: WLocalizedString("default.newFolderName", comment: "新建文件夹")) { name in
                    try model.createFolder(named: name)
                }
                .onAppear(perform: model.beginNaming)
                .onDisappear(perform: model.endNaming)
            case .newFile:
                if let directory = model.currentDirectory, directory.isFileURL {
                    NewTextFileSheet(directory: directory)
                }
            case .processFiles(let request):
                FileProcessingSheet(request: request)
            case .editText(let url):
                TextFileEditorSheet(url: url)
            case .getInfo:
                VStack(spacing: 0) {
                    InspectorView(engine: engine, model: model)
                    HStack {
                        Spacer()
                        Button(L("button.ok", "好")) { dialog = nil }.keyboardShortcut(.defaultAction)
                    }.padding()
                }.frame(width: 360, height: 500)
            case .help:
                HelpSheet()
            }
        }
        .sheet(item: Binding(get: { model.archivePreviewRequest }, set: { model.archivePreviewRequest = $0 })) { request in
            ArchivePreviewSheet(request: request, browser: model)
        }
        .sheet(item: Binding(get: { model.folderPickerRequest }, set: { model.folderPickerRequest = $0 })) { request in
            FolderPickerSheet(initialDirectory: request.initialDirectory, title: request.title, actionTitle: request.actionTitle) { url in
                DispatchQueue.main.async { request.onSelect(url) }
                return nil
            }
        }
        .alert(WLocalizedString("alert.error.title", comment: "操作未完成"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button(WLocalizedString("button.ok", comment: "好"), role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }


    // MARK: - 页签管理

    private func newTab(startDirectory: URL? = nil, activate: Bool = true) {
        tabManager.newTab(startDirectory: startDirectory, activate: activate)
        adopt(tabManager.activeTab)
    }

    private func closeTab(_ tab: WinFileTab) {
        tabManager.close(tab)
        adopt(tabManager.activeTab)
    }
    private func closeOtherTabs(keeping tab: WinFileTab) {
        tabManager.closeOthers(keeping: tab)
        adopt(tab)
    }
    private func selectTab(_ tab: WinFileTab) {
        TabDiagnostics.shared.record("selectTab", detail: "请求=\(tab.id.uuidString.prefix(4)) 当前=\(tabManager.activeTab.id.uuidString.prefix(4))")
        guard tab.id != tabManager.activeTab.id else {
            TabDiagnostics.shared.record("selectTab.skipped", detail: "已是活动页签")
            return
        }
        resetTransientState()
        tabManager.select(tab)
        adopt(tabManager.activeTab)
        TabDiagnostics.shared.record("selectTab.done", detail: "现在=\(tabManager.activeTab.id.uuidString.prefix(4)) 数量=\(tabManager.count)")
    }

    /// 页签点击诊断（仅在 --selftest-tabs / 调试时输出）
    static func writeTabDiagnostics(to path: String) {
        TabDiagnostics.shared.write(to: path)
    }

    /// 切换页签时清理与上一页签有关的临时界面状态
    private func resetTransientState() {
        dialog = nil
        editingPath = false
        suggestions = []
        pathText = ""
    }

    private func closeCurrentTab() { tabManager.closeActive() }
    var tabCount: Int { tabManager.count }

    private func tabStrip(width: CGFloat) -> some View {
        let controlsWidth: CGFloat = tabManager.splitTabIDs.isEmpty ? 86 : 110
        let rows = tabManager.tabStripRows(width: width - 20, controlsWidth: controlsWidth)
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 5) {
                    ForEach(tabStripSections(in: rows[index])) { section in
                        if let group = section.group {
                            splitTabStripGroup(group, tabs: section.tabs)
                        } else if let tab = section.tabs.first {
                            tabChip(tab)
                        }
                    }
                    Spacer(minLength: 0)
                    if index == rows.startIndex {
                        tabStripControls.frame(width: controlsWidth, alignment: .trailing)
                    }
                }
                .frame(height: 28)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .coordinateSpace(name: "tabStrip")
        .onPreferenceChange(TabFramePreferenceKey.self) { tabFrames = $0 }
        .background(BrowserInteractionBoundary())
    }

    private func tabStripSections(in row: [WinFileTab]) -> [TabStripSection] {
        var sections: [TabStripSection] = []
        for tab in row {
            let group = tabManager.splitGroup(containing: tab.id)
            if let group, let last = sections.indices.last, sections[last].group?.id == group.id {
                sections[last].tabs.append(tab)
            } else {
                sections.append(TabStripSection(group: group, tabs: [tab]))
            }
        }
        return sections
    }

    private func splitTabStripGroup(_ group: BrowserSplitGroup, tabs: [WinFileTab]) -> some View {
        let marker = Color(nsColor: group.color.swatch)
        let neutral = group.color == .standard
        let title = L("split.group", "分屏组")
        return HStack(spacing: 2) {
            Button {
                if tabManager.activeSplitGroup?.id != group.id, let first = tabs.first { selectTab(first) }
            } label: {
                Image(systemName: group.axis.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(neutral ? .secondary : marker)
                    .frame(width: 22, height: 20)
                    .background(marker.opacity(neutral ? 0.10 : 0.17), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .leafButtonHelp(title, detail: L("split.group.help", "点击切换到此分屏组，右键更改颜色。"))
            .accessibilityLabel(title)
            .accessibilityValue(group.color.title)
            .accessibilityIdentifier("tabs.split.group")
            .contextMenu { SplitGroupColorMenu(manager: tabManager, group: group) }
            ForEach(tabs) { tab in tabChip(tab, group: group) }
        }
        .padding(.horizontal, 2)
        .background(neutral ? InterfaceStyle.softAccent : marker.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
        .overlay(alignment: .bottom) {
            Capsule()
                .fill(marker.opacity(neutral ? 0.55 : 0.9))
                .frame(height: 2)
                .padding(.horizontal, 5)
                .allowsHitTesting(false)
        }
    }

    private var tabStripControls: some View {
        HStack(spacing: 4) {
            Button { newTab() } label: { Image(systemName: "plus") }
                .buttonStyle(LeafToolbarButtonStyle())
                .leafButtonHelp(L("tab.new", "新标签页"), detail: L("tabs.new.detail", "在新标签页打开主页（⌘T）。"))
            splitMenu
            if !tabManager.splitTabIDs.isEmpty {
                Button { tabManager.setSplitTabs([]) } label: {
                    Image(systemName: "rectangle").frame(width: 22, height: 24)
                }
                .buttonStyle(.plain)
                .leafButtonHelp(L("split.close", "退出分屏"), detail: L("tabs.split.close.detail", "回到单栏浏览，保留已打开的标签页。"))
                .accessibilityIdentifier("tabs.split.close")
            }
            Menu {
                ForEach(tabs) { tab in
                    Button { selectTab(tab) } label: {
                        Label((tab.isPinned ? "📌 " : "") + tab.title, systemImage: tab.id == activeTab.id ? "checkmark" : tab.symbol)
                    }
                }
                Divider()
                Button(activeTab.isPinned ? L("tab.unpin", "取消固定标签页") : L("tab.pin", "固定标签页")) { tabManager.togglePin(activeTab) }
                Button(L("tab.restore", "恢复关闭的标签页")) { tabManager.restoreClosedTab() }
                    .disabled(tabManager.closedTabs.isEmpty)
            } label: { Image(systemName: "chevron.down").frame(width: 20, height: 22) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .leafButtonHelp(L("tab.all", "所有标签页（%d）", tabs.count),
                            detail: L("tabs.all.detail", "切换标签页，或管理固定和最近关闭的标签页。"))
        }
    }

    private var splitMenu: some View {
        let panes = tabManager.splitTabs
        let available = tabs.filter { $0.id != activeTab.id && tabManager.splitGroup(containing: $0.id) == nil }
        let otherGroups = tabManager.splitGroups.filter { $0 != tabManager.activeSplitGroup }
        return Menu {
            if panes.isEmpty {
                ForEach(BrowserSplitAxis.allCases, id: \.self) { axis in
                    Button {
                        startSplit(with: tabManager.newTab(activate: false), axis: axis)
                    } label: { Label(axis.newTabTitle, systemImage: axis.symbol) }
                }
                if !available.isEmpty {
                    Menu(L("split.existingTab", "与已有标签页分屏")) {
                        ForEach(available) { tab in
                            Menu(tab.title) {
                                ForEach(BrowserSplitAxis.allCases, id: \.self) { axis in
                                    Button(axis.title) { startSplit(with: tab, axis: axis) }
                                }
                            }
                        }
                    }
                }
            } else {
                if panes.count < TabManager.maximumSplitTabs {
                    Button(L("split.addNew", "新建标签页并加入分屏")) { addToSplit(tabManager.newTab(activate: false)) }
                    if !available.isEmpty {
                        Menu(L("split.addExisting", "将已有标签页加入分屏")) {
                            ForEach(available) { tab in Button(tab.title) { addToSplit(tab) } }
                        }
                    }
                    Divider()
                }
                Button { tabManager.setSplitTabs(tabManager.splitTabIDs, axis: splitAxis.other) } label: {
                    Label(panes.count == 2 ? splitAxis.other.title : L("split.rotate", "切换分屏排列"), systemImage: splitAxis.other.symbol)
                }
                if panes.count == 2 {
                    Button(L("workspace.save", "保存双栏工作区")) { splitAction(panes[0], panes[1], compare: false) }
                    Button(L("compare.title", "比较两栏")) { splitAction(panes[0], panes[1], compare: true) }
                }
            }
            if !otherGroups.isEmpty {
                Divider()
                Menu(L("split.switchGroup", "切换分屏组")) {
                    ForEach(otherGroups) { group in
                        let members = group.tabIDs.compactMap { id in tabs.first { $0.id == id } }
                        if let first = members.first {
                            Button { selectTab(first) } label: {
                                Label(members.map(\.title).joined(separator: " · "), systemImage: group.axis.symbol)
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: panes.count > 2 ? "rectangle.split.2x2" : splitAxis.symbol).frame(width: 22, height: 22)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .leafButtonHelp(L("split.menu", "分屏"), detail: L("tabs.split.groups.detail", "创建或切换分屏组，每组可同时查看两个至四个标签页。"))
        .accessibilityIdentifier("tabs.split.toggle")
    }

    private func tabChip(_ tab: WinFileTab, group: BrowserSplitGroup? = nil) -> some View {
        TabChipView(tab: tab, manager: tabManager,
                    onSelect: { selectTab(tab) }, onClose: { closeTab(tab) },
                    onCloseOthers: { closeOtherTabs(keeping: tab) }, onNew: { newTab() },
                    onDuplicate: { tabManager.duplicate(tab) },
                    onDetach: {
                        if let id = BrowserWindowCommands.shared.prepareDetachedWindow(from: tabManager, tab: tab, engine: engine) {
                            openWindow(value: id)
                        }
                    },
                    onMerge: { BrowserWindowCommands.shared.mergeOtherWindows(into: tabManager) },
                    onSplit: splitTabAction(for: tab), isDropTargeted: dragTargetID == tab.id, group: group)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: TabFramePreferenceKey.self,
                    value: [tab.id: proxy.frame(in: .named("tabStrip"))])
            })
            .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("tabStrip"))
                .onChanged { value in
                    draggingTabID = tab.id
                    dragTargetID = tabFrames.first { $0.value.contains(value.location) && $0.key != tab.id }?.key
                }
                .onEnded { value in
                    if draggingTabID == tab.id,
                       let target = tabFrames.first(where: { $0.value.contains(value.location) && $0.key != tab.id })?.key {
                        tabManager.moveTab(tab.id, over: target)
                    }
                    draggingTabID = nil
                    dragTargetID = nil
                })
            .frame(maxWidth: 160)
    }

    // MARK: - 地址栏

    private func addressBar(compact: Bool) -> some View {
        HStack(spacing: compact ? 4 : 8) {
            HStack(spacing: 0) {
                Button { model.goBack() } label: { Label(L("menu.back", "后退"), systemImage: "chevron.backward") }
                    .disabled(!model.canGoBack)
                    .leafButtonHelp(L("menu.back", "后退"), detail: L("toolbar.back.detail", "返回上一个浏览位置。"))
                Button { model.goForward() } label: { Label(L("menu.forward", "前进"), systemImage: "chevron.forward") }
                    .disabled(!model.canGoForward)
                    .leafButtonHelp(L("menu.forward", "前进"), detail: L("toolbar.forward.detail", "再次打开后退前的位置。"))
                Button { model.goUp() } label: { Label(L("menu.up", "上一级"), systemImage: "arrow.turn.left.up") }
                    .disabled(!model.canGoUp)
                    .leafButtonHelp(L("menu.up", "上一级"), detail: L("toolbar.up.detail", "打开当前目录的上一级文件夹（⌘↑）。"))
                Button { model.reload() } label: { Label(L("action.reload", "刷新"), systemImage: "arrow.clockwise") }
                    .leafButtonHelp(L("action.reload", "刷新"), detail: L("toolbar.reload.detail", "更新当前位置显示的内容。"))
            }
            .labelStyle(.iconOnly)
            .buttonStyle(LeafToolbarButtonStyle())

            // 独立视图直接观察模型：路径变化即重绘（计算属性做不到这点）
            PathBarHost(
                engine: engine,
                model: model,
                editingPath: $editingPath,
                pathText: $pathText,
                suggestions: suggestions,
                onCommitPath: commitPath,
                onTextChange: { value in
                    pathText = value
                    refreshSuggestions(for: value)
                },
                onAcceptSuggestion: { suggestion, descend in
                    pathText = descend && suggestion.isDirectory ? suggestion.path + "/" : suggestion.path
                    refreshSuggestions(for: pathText)
                },
                onCancelEdit: {
                    editingPath = false
                    suggestionTask?.cancel()
                    suggestions = []
                },
                onBeginEditing: beginEditingPath
            )

            if !model.isCleanupView && !model.isFileShelfView {
                if !model.isAndroidPath {
                    Menu {
                        Button(L("rename.batch", "批量重命名")) { dialog = .batchRename(model.selectedItems) }
                            .disabled(model.selectedCount < 2 || !model.canMutateFiles)
                        if model.supportsDirectorySearch {
                            Button(L("search.advanced", "组合搜索")) { dialog = .advancedSearch }
                        }
                        Button(L("duplicates.title", "查找重复文件")) { dialog = .duplicates }
                    } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .leafButtonHelp(L("organize.tools", "文件整理工具"),
                                    detail: L("toolbar.organize.detail", "批量重命名、搜索或查找重复文件。"))
                }
                if model.showsFileList {
                    Menu {
                        layoutPicker
                        if model.layout == .icons || model.layout == .cards {
                            Picker(L("review.view.density", "预览大小"),
                                   selection: Binding(get: { model.gridDensity }, set: { model.setGridDensity($0) })) {
                                ForEach(GridDensity.allCases, id: \.self) { size in Text(size.title).tag(size) }
                            }.pickerStyle(.menu)
                        }
                        if model.canRememberFolderDisplay {
                            Divider()
                            Button(model.folderDisplayActionTitle) { model.toggleFolderDisplay() }
                            if model.layout == .cards {
                                Toggle(L("folderDisplay.covers", "用照片作为子文件夹封面"),
                                       isOn: Binding(get: { model.showsFolderCovers }, set: { _ in model.toggleFolderCovers() }))
                            }
                            Button(L("docBrowser.open", "浏览文档…")) { dialog = .documentBrowser }
                        }
                    } label: {
                        Image(systemName: model.layout.symbol).frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .leafButtonHelp(L("menu.layout", "视图方式"),
                                    detail: L("toolbar.layout.detail", "当前使用%@视图。点按可更改显示方式。", model.layout.title))
                    .accessibilityValue(model.layout.title)
                    .accessibilityIdentifier("layout.toggle")
                }
            }
        }
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.top, 2).padding(.bottom, 8)
    }

    private func beginEditingPath() {
        guard !model.isAndroidPath else { return }
        pathText = model.currentDirectory?.isFileURL == true ? model.currentDirectory!.path : ""
        editingPath = true
        refreshSuggestions(for: pathText)
    }

    private func commitPath() {
        let trimmed = pathText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { editingPath = false; return }
        editingPath = false
        suggestionTask?.cancel()
        suggestions = []
        model.openPath(trimmed)
    }

    private func refreshSuggestions(for text: String) {
        suggestionTask?.cancel()
        suggestions = []
        let base = model.currentDirectory?.isFileURL == true ? model.currentDirectory! : FileSystemService.realHomeDirectory()
        suggestionTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .userInitiated) { () -> [PathSuggestion] in
                PathSuggestion.matches(for: text, relativeTo: base)
            }.value
            guard !Task.isCancelled, editingPath, pathText == text else { return }
            suggestions = found
        }
    }

    // MARK: - 内容区

    private var contentArea: some View {
        let panes = tabManager.splitTabs
        return ZStack {
            if let group = tabManager.activeSplitGroup, !panes.isEmpty {
                VStack(spacing: 0) {
                    splitContent(panes, group: group)
                    if isSplitDisplayed && showSplitTransferBar {
                        splitTransferActions(panes)
                    }
                }
                .opacity(isSplitDisplayed ? 1 : 0)
                .allowsHitTesting(isSplitDisplayed)
                .accessibilityHidden(!isSplitDisplayed)
            }
            if !isSplitDisplayed {
                CachedTabContent(engine: engine, manager: tabManager, tab: activeTab, tabs: tabs,
                                 dialog: $dialog, openFolderPanel: { openFolderPanel() })
            }
        }
    }

    @ViewBuilder private func splitTransferActions(_ panes: [WinFileTab]) -> some View {
        if panes.count == 2 {
            let fromFirst = activeTab.id == panes[0].id
            let direction = splitAxis == .sideBySide
                ? (fromFirst ? "arrow.right" : "arrow.left")
                : (fromFirst ? "arrow.down" : "arrow.up")
            SplitTransferActions(source: model, target: panes[fromFirst ? 1 : 0].model, direction: direction)
        } else {
            MultiPaneTransferActions(source: model, targets: panes.filter { $0.id != activeTab.id })
        }
    }

    private func ratio(_ divider: BrowserSplitGroup.Divider, in group: BrowserSplitGroup) -> Binding<CGFloat> {
        Binding(get: { group.ratio(divider) },
                set: { tabManager.setSplitRatio($0, divider: divider, for: group) })
    }

    @ViewBuilder private func splitContent(_ panes: [WinFileTab], group: BrowserSplitGroup) -> some View {
        if panes.count == 2 {
            BrowserPaneSplit(axis: group.axis, ratio: ratio(.firstPair, in: group),
                             first: splitPane(panes[0]), second: splitPane(panes[1]))
        } else if panes.count >= 3 {
            BrowserPaneSplit(axis: group.axis.other, ratio: ratio(.outer, in: group),
                first: BrowserPaneSplit(axis: group.axis, ratio: ratio(.firstPair, in: group),
                                        first: splitPane(panes[0]), second: splitPane(panes[1])),
                second: Group {
                    if panes.count == 4 {
                        BrowserPaneSplit(axis: group.axis, ratio: ratio(.secondPair, in: group),
                                         first: splitPane(panes[2]), second: splitPane(panes[3]))
                    } else {
                        splitPane(panes[2])
                    }
                })
        }
    }

    private func splitPane(_ tab: WinFileTab) -> some View {
        VStack(spacing: 0) {
            SplitPaneHeading(model: tab.model, active: tab.id == tabManager.activeID, activate: { selectTab(tab) })
            Divider()
            CachedTabContent(engine: engine, manager: tabManager, tab: tab, tabs: tabs, dialog: $dialog,
                             openFolderPanel: { selectTab(tab); openFolderPanel() },
                             onActivate: { if isSplitDisplayed { selectTab(tab) } })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
            .id(tab.id)
            .overlay {
                if isSplitDisplayed && tab.id == tabManager.activeID {
                    Rectangle()
                        .strokeBorder(InterfaceStyle.accent.opacity(0.7), lineWidth: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private func splitAction(_ left: WinFileTab, _ right: WinFileTab, compare: Bool) {
        guard case .folder(let a) = left.model.selection, case .folder(let b) = right.model.selection,
              let first = WorkflowDirectory(a), let second = WorkflowDirectory(b),
              FolderComparison.local(a), FolderComparison.local(b) else {
            model.errorMessage = L("workspace.needFolders", "请在两栏中打开本地磁盘或直连外置盘上的目录。")
            return
        }
        if compare { dialog = .compare(first, second) }
        else {
            dialog = .namePair(SavedPanePair(name: a.lastPathComponent + " ↔ " + b.lastPathComponent,
                                             first: first, second: second, stacked: splitAxis == .stacked,
                                             focusSecond: tabManager.activeID == right.id))
        }
    }

    private func openWorkspace(_ pair: SavedPanePair) {
        let restored = tabManager.openWorkspace(pair)
        guard let (left, right) = restored else { dialog = .repairPair(pair); return }
        tabManager.setSplitTabs([left.id, right.id], axis: pair.stacked ? .stacked : .sideBySide)
    }

    private func startSplit(with other: WinFileTab, axis: BrowserSplitAxis = .sideBySide) {
        tabManager.setSplitTabs([activeTab.id, other.id], axis: axis)
    }

    private func addToSplit(_ tab: WinFileTab) {
        tabManager.setSplitTabs(tabManager.splitTabIDs + [tab.id])
        selectTab(tab)
    }

    private func splitTabAction(for tab: WinFileTab) -> (title: String, action: () -> Void)? {
        let ids = tabManager.splitTabIDs
        if tabManager.splitGroup(containing: tab.id) != nil {
            return (L("split.removeTab", "从分屏移除标签页"), {
                resetTransientState()
                tabManager.removeFromSplit(tab)
            })
        }
        if !ids.isEmpty, ids.count < TabManager.maximumSplitTabs {
            return (L("split.addTab", "加入分屏"), { addToSplit(tab) })
        }
        if ids.isEmpty, tab.id != activeTab.id {
            return (L("split.existingTab", "与已有标签页分屏"), { startSplit(with: tab) })
        }
        return nil
    }

    // MARK: - 工具栏

    private var layoutPicker: some View {
        Picker(L("menu.layout", "视图方式"), selection: Binding(get: { model.layout }, set: { model.setLayout($0) })) {
            ForEach(model.availableLayouts, id: \.self) { layout in
                Label(layout.title, systemImage: layout.symbol).tag(layout)
                    .leafHelp(layout.title)
            }
        }
    }

    @ViewBuilder private var sortControls: some View {
        Menu {
            ForEach(SortField.allCases, id: \.self) { field in
                Button { model.sortByUser(field: field) } label: {
                    if model.sortField == field { Label(field.localizedTitle, systemImage: "checkmark") }
                    else { Text(field.localizedTitle) }
                }
            }
            Divider()
            Toggle(L("sort.foldersFirst", "文件夹优先"), isOn: Binding(
                get: { model.foldersFirst }, set: { model.sortByUser(foldersFirst: $0) }))
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.arrow.down")
                if !compactToolbar { Text(model.sortField.localizedTitle).lineLimit(1) }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }.frame(height: 24)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .leafButtonHelp(L("menu.sortBy", "排序方式"),
                        detail: L("toolbar.sortField.detail", "当前按%@排序。点按可更改排序方式。", model.sortField.localizedTitle))
        .accessibilityValue(model.sortField.localizedTitle)
        .accessibilityIdentifier("sort.field")
        Button { model.sortByUser(ascending: !model.sortAscendingFlag) } label: {
            SortDirectionIcon(ascending: model.sortAscendingFlag)
        }
        .leafButtonHelp(L("toolbar.sortDirection", "排序方向"),
                        detail: model.sortAscendingFlag ? L("sort.switchDescending", "当前升序，点击切换为降序")
                                                        : L("sort.switchAscending", "当前降序，点击切换为升序"))
        .accessibilityValue(model.sortAscendingFlag ? L("menu.ascending", "升序") : L("menu.descending", "降序"))
        .accessibilityIdentifier("sort.direction")
    }

    private var fileToolbar: some View {
        HStack(spacing: compactToolbar ? 4 : 8) {
            Button { dialog = .newFolder } label: {
                Label(L("action.newFolder", "新建文件夹"), systemImage: "folder.badge.plus")
            }
            .disabled(!model.supportsDirectoryCreation || !model.canMutateFiles)
            .leafHelp(L("action.newFolder", "新建文件夹"))
            .accessibilityIdentifier("toolbar.newFolder")
            Button { model.previewSelection() } label: {
                Label(L("action.quickLook", "快速预览"), systemImage: "eye")
            }
            .disabled(model.isAndroidPath
                      ? !model.selectedAndroidEntries.contains { !$0.isDirectory }
                      : model.selectedIDs.isEmpty)
            .leafHelp(L("action.quickLook", "快速预览"))
            .accessibilityIdentifier("toolbar.quickLook")
            let shareURLs = model.shareableSelection
            ShareLink(items: shareURLs) {
                Label(L("action.share", "分享所选项目"), systemImage: "square.and.arrow.up")
            }
            .disabled(shareURLs.isEmpty)
            .leafHelp(L("action.share", "分享所选项目"))
            .accessibilityIdentifier("toolbar.share")
            Divider().frame(height: 16)
            layoutPicker
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("toolbar.layout")
            Divider().frame(height: 16)
            sortControls
        }
        .labelStyle(.iconOnly)
        .buttonStyle(LeafToolbarButtonStyle())
        .fixedSize()
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            if !tabManager.isShowingSettings {
                let sidebarTitle = showSidebar ? L("action.hideSidebar", "隐藏侧边栏") : L("action.showSidebar", "显示侧边栏")
                Button { showSidebar.toggle() } label: {
                    Label(sidebarTitle, systemImage: "sidebar.left")
                }
                .leafButtonHelp(sidebarTitle, detail: showSidebar
                                ? L("toolbar.sidebar.hide.detail", "收起位置和收藏夹列表，为文件留出更多空间。")
                                : L("toolbar.sidebar.show.detail", "在侧边栏中访问常用位置、收藏夹和文件分类。"))
                .accessibilityIdentifier("sidebar.toggle")
                Button { openFolderPanel() } label: {
                    Label(L("action.openFolderInNewTab", "打开文件夹"),
                          systemImage: "folder")
                }
                .leafButtonHelp(L("action.openFolderInNewTab", "打开文件夹"),
                                detail: L("action.openFolder.help", "选择文件夹并在新标签页中打开") + (model.selectedCount == 0 ? " (⌘O)" : ""))
            }
        }
        if !tabManager.isShowingSettings && model.showsFileList {
            ToolbarItem(placement: .principal) {
                fileToolbar
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            TransferCenterButton { dialog = .transfers }
            Button { dialog = .advancedSearch } label: {
                Label(L("search.windowTitle", "搜索文件"), systemImage: "magnifyingglass")
            }
            .leafButtonHelp(tabManager.isShowingSettings ? "" : L("search.windowTitle", "搜索文件"),
                            detail: L("toolbar.search.detail", "按名称搜索文件，也可筛选类型、日期和大小（⌘F）。"))
            .accessibilityIdentifier("search.open")
            .opacity(tabManager.isShowingSettings ? 0 : 1)
            .disabled(tabManager.isShowingSettings)
            .accessibilityHidden(tabManager.isShowingSettings)
            if !model.isCleanupView && !model.isFileShelfView {
                let inspectorTitle = showInspector ? L("action.hideInspector", "隐藏详细信息") : L("action.toggleInspector", "显示详细信息")
                Button { showInspector.toggle() } label: {
                    Label(inspectorTitle, systemImage: "sidebar.right")
                }
                .leafButtonHelp(tabManager.isShowingSettings ? "" : inspectorTitle, detail: showInspector
                                ? L("toolbar.inspector.hide.detail", "收起右侧的信息面板，为文件留出更多空间。")
                                : L("toolbar.inspector.show.detail", "查看所选项目的详细信息，或查看当前文件夹的信息。"))
                .accessibilityIdentifier("inspector.toggle")
                .opacity(tabManager.isShowingSettings ? 0 : 1)
                .disabled(tabManager.isShowingSettings)
                .accessibilityHidden(tabManager.isShowingSettings)
            }
        }
    }

    // MARK: - 授权文件夹 / 删除确认

    /// 选择文件夹：
    /// - 非沙盒：直接作为新页签打开
    /// 选择文件夹并在新页签中打开（本地版可直接访问，无授权概念）
    private func openFolderPanel() {
        dialog = .openFolder
    }

    private func confirmDelete() {
        if model.isWeChatCleanupView || model.isStorageCleanupView || model.isAndroidPath { model.deleteSelection(); return }
        let count = model.selectedCount
        guard count > 0 else { return }
        let alert = NSAlert()
        alert.messageText = count == 1
            ? String(format: WLocalizedString("alert.delete.title", comment: "删除项目"), model.selectedItems.first?.name ?? "")
            : String(format: WLocalizedString("alert.delete.title.multiple", comment: "删除多个项目"), count)
        alert.informativeText = WLocalizedString("alert.delete.message", comment: "项目将移到废纸篓，可从废纸篓恢复。")
        alert.addButton(withTitle: WLocalizedString("action.delete", comment: "移到废纸篓"))
        alert.addButton(withTitle: WLocalizedString("button.cancel", comment: "取消"))
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn {
            model.deleteSelection()
        }
    }
}

private struct SortDirectionIcon: View {
    let ascending: Bool

    var body: some View {
        HStack(spacing: 1) {
            VStack(alignment: .leading, spacing: 2) {
                Capsule().frame(width: ascending ? 4 : 10, height: 1.5)
                Capsule().frame(width: 7, height: 1.5)
                Capsule().frame(width: ascending ? 10 : 4, height: 1.5)
            }
            Image(systemName: ascending ? "arrow.up" : "arrow.down")
                .font(.system(size: 11, weight: .semibold))
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

// MARK: - 对话框类型

enum DialogKind: Identifiable {
    case batchRename([FileItem])
    case advancedSearch
    case namePair(SavedPanePair), repairPair(SavedPanePair), compare(WorkflowDirectory, WorkflowDirectory)
    case savedSearch(SavedSearch), transfers
    case documentBrowser
    case globalSearch
    case openFolder
    case duplicates
    case rename(FileItem)
    case newFolder
    case newFile
    case processFiles(FileProcessingRequest)
    case editText(URL)
    case help
    case getInfo

    var id: String {
        switch self {
        case .batchRename: return "batchRename"
        case .openFolder: return "openFolder"
        case .advancedSearch: return "advancedSearch"
        case .namePair(let pair): return "namePair-" + pair.id.uuidString
        case .repairPair(let pair): return "repairPair-" + pair.id.uuidString
        case .compare: return "compare"
        case .savedSearch(let preset): return "search-" + preset.id.uuidString
        case .transfers: return "transfers"
        case .globalSearch: return "globalSearch"
        case .documentBrowser: return "documentBrowser"
        case .duplicates: return "duplicates"
        case .rename(let item): return "rename-\(item.id)"
        case .newFolder: return "newFolder"
        case .newFile: return "newFile"
        case .processFiles: return "processFiles"
        case .editText(let url): return "editText-" + url.path
        case .help: return "help"
        case .getInfo: return "getInfo"
        }
    }
}

// MARK: - 状态栏

struct StatusBarView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject var model: BrowserModel

    var body: some View {
        let selected = model.selectedItems
        return HStack(spacing: 10) {
            Text(model.statusMessage).lineLimit(1).truncationMode(.middle).leafHelp(model.statusMessage)
            // 计数统一用 selectedItems（与检查器一致）。
            // 若这里用 selectedIDs，会与检查器出现不同数字：
            // Table 自身维护一套高亮状态，程序化改选时两者可能短暂不一致。
            if !selected.isEmpty {
                Divider().frame(height: 12)
                Text(String(format: WLocalizedString("status.selected", comment: "已选择"), selected.count))
                let summary = model.selectionSummary(for: selected)
                if !summary.isEmpty {
                    Text(summary)
                }
            }
            Spacer()
            if let dir = model.currentDirectory, let info = model.volumeInfo(for: dir) {
                Text(String(format: WLocalizedString("status.volume", comment: "磁盘空间"), info.free, info.total))
            }
        }
        .lineLimit(1)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(InterfaceStyle.chrome)
    }
}

// MARK: - 空状态

struct EmptyStateView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject var model: BrowserModel
    let openPanel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(title).font(.headline)

            if model.isLoadingCategory {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(WLocalizedString("empty.categoryLoading", comment: "正在归类提示"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                if !model.isCategoryView {
                    Button(WLocalizedString("action.toggleHidden", comment: "显示/隐藏隐藏文件")) {
                        model.toggleHiddenFiles()
                    }
                }
            }
        }
        .padding(40)
    }

    private var iconName: String {
        if model.isLoadingCategory { return "hourglass" }
        if model.isSearching { return "magnifyingglass" }
        if model.isCategoryView { return model.categoryFilter?.symbol ?? "square.grid.2x2" }
        return "folder"
    }

    private var title: String {
        if model.tagFilter != nil { return L("tags.empty", "没有找到带此标签的项目") }
        if model.isSearching { return WLocalizedString("empty.noSearchResult", comment: "没有匹配的项目") }
        if model.isCategoryView {
            return model.isLoadingCategory
                ? WLocalizedString("status.categoryLoading", comment: "正在归类")
                : WLocalizedString("empty.category", comment: "该分类下没有文件")
        }
        return WLocalizedString("empty.folder", comment: "此文件夹为空")
    }

    private var hint: String {
        if model.tagFilter != nil { return L("tags.hint", "显示聚焦已索引的项目和本次添加标签的项目。") }
        if model.isCategoryView {
            return String(format: WLocalizedString("empty.category.hint", comment: "分类为空说明"),
                          model.categoryFilter?.localizedName ?? "")
        }
        return WLocalizedString("empty.folder.hint", comment: "空文件夹说明")
    }
}

// MARK: - 单个页签

/// 一个页签按钮。
///
/// 关键：本视图用 `@ObservedObject` **直接持有 TabManager**，
/// 因此高亮状态由页签自身驱动 —— 不依赖父视图是否重绘。
/// （此前挂在 MainView 上，那一层在切页签时不再重绘，导致高亮不跟手。）
struct TabChipView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var tab: WinFileTab
    @ObservedObject var manager: TabManager
    let onSelect: () -> Void
    let onClose: () -> Void
    let onCloseOthers: () -> Void
    let onNew: () -> Void
    let onDuplicate: () -> Void
    let onDetach: () -> Void
    let onMerge: () -> Void
    let onSplit: (title: String, action: () -> Void)?
    let isDropTargeted: Bool
    var group: BrowserSplitGroup? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    private var isActive: Bool { manager.activeTab.id == tab.id }

    private var closeDetail: String {
        if manager.count == 1 {
            return L("tabs.closeLast.detail", "关闭「%@」，并在新标签页打开主页。", tab.title)
        }
        if isActive {
            return L("tabs.closeActive.detail", "关闭当前标签页「%@」（⌘W）。", tab.title)
        }
        return L("tabs.close.detail", "关闭「%@」标签页。", tab.title)
    }

    private func logChipRender() -> Bool {
        if TabDiagnostics.recordsViewRendering {
            TabDiagnostics.shared.record("chip", detail: "页签=\(tab.title) 高亮=\(isActive)")
        }
        return true
    }

    var body: some View {
        // 每次求值记录高亮状态：用于确认"切换后页签确实以正确状态重绘了"
        let _ = logChipRender()
        // 上报自身位置：供自动化精确点击（避免猜坐标导致误判）
        let _ = WindowBridge.shared.registerChip(id: tab.id, title: tab.title)
        HStack(spacing: 0) {
            Button {
                TabDiagnostics.shared.record("tap", detail: "tab=\(tab.title) id=\(tab.id.uuidString.prefix(4))")
                onSelect()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: tab.symbol)
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                    Text(tab.title)
                        .font(.callout.weight(isActive ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if tab.isPinned { Image(systemName: "pin.fill").font(.caption2) }
                }
                .padding(.horizontal, 8).frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .leafHelp(tab.pathDescription)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            if !tab.isPinned {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 22, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .leafButtonHelp(L("tab.close", "关闭标签页"), detail: closeDetail)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isActive ? InterfaceStyle.canvas : (isHovering ? InterfaceStyle.softAccent : Color.clear))
                .shadow(color: .black.opacity(isActive && group == nil ? 0.08 : 0), radius: 1.5, y: 1)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(isDropTargeted ? Color.accentColor : (isActive ? InterfaceStyle.border.opacity(contrast == .increased ? 1 : 0.5) : Color.clear), lineWidth: isDropTargeted ? 2 : 1)
                .allowsHitTesting(false)
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(tab.isPinned ? L("tab.unpin", "取消固定标签页") : L("tab.pin", "固定标签页")) { manager.togglePin(tab) }
            Button(L("tab.moveLeft", "向左移动标签页")) { manager.moveTab(tab, direction: -1) }
                .disabled(!manager.canMoveTab(tab, direction: -1))
            Button(L("tab.moveRight", "向右移动标签页")) { manager.moveTab(tab, direction: 1) }
                .disabled(!manager.canMoveTab(tab, direction: 1))
            Divider()
            if let onSplit {
                Button(onSplit.title, action: onSplit.action)
                if let group { SplitGroupColorMenu(manager: manager, group: group) }
                Divider()
            }
            Button(L("tab.detach", "移到新窗口")) { onDetach() }.disabled(manager.count <= 1)
            Button(L("tab.mergeWindows", "合并所有窗口")) { onMerge() }
                .disabled(!BrowserWindowCommands.shared.hasOtherWindows)
            Divider()
            Button(L("tab.close", "关闭标签页")) { onClose() }.disabled(tab.isPinned)
            Button(L("tab.restore", "恢复关闭的标签页")) { manager.restoreClosedTab() }.disabled(manager.closedTabs.isEmpty)
            Button(L("tab.closeOthers", "关闭其它标签页")) { onCloseOthers() }
                .disabled(manager.count <= 1)
            Divider()
            Button(L("tab.new", "新标签页")) { onNew() }
            Button(L("tab.duplicate", "复制标签页")) { onDuplicate() }
        }
        .background(
            TabChipFrameReporter(id: tab.id)
                .allowsHitTesting(false)
        )
    }
}

private struct TabStripSection: Identifiable {
    let group: BrowserSplitGroup?
    var tabs: [WinFileTab]
    var id: UUID { tabs[0].id }
}

private struct SplitGroupColorMenu: View {
    let manager: TabManager
    let group: BrowserSplitGroup

    var body: some View {
        Menu(L("split.group.color", "分屏组颜色")) {
            ForEach(BrowserSplitColor.allCases, id: \.self) { color in
                Toggle(isOn: Binding(get: { group.color == color }, set: { selected in
                    if selected { manager.setSplitGroupColor(color, for: group.id) }
                })) {
                    Label { Text(color.title) } icon: { Image(nsImage: color.menuSwatch) }
                }
                .accessibilityIdentifier("tabs.split.color.\(color.rawValue)")
            }
        }
    }
}

private extension BrowserSplitColor {
    var title: String {
        switch self {
        case .standard: return L("split.group.color.standard", "默认")
        case .blue: return L("split.group.color.blue", "蓝色")
        case .green: return L("split.group.color.green", "绿色")
        case .teal: return L("split.group.color.teal", "青色")
        case .yellow: return L("split.group.color.yellow", "黄色")
        case .orange: return L("split.group.color.orange", "橙色")
        case .red: return L("split.group.color.red", "红色")
        case .purple: return L("split.group.color.purple", "紫色")
        case .pink: return L("split.group.color.pink", "粉色")
        }
    }

    var swatch: NSColor {
        switch self {
        case .standard: return .secondaryLabelColor
        case .blue: return .systemBlue
        case .green: return .systemGreen
        case .teal: return .systemTeal
        case .yellow: return .systemYellow
        case .orange: return .systemOrange
        case .red: return .systemRed
        case .purple: return .systemPurple
        case .pink: return .systemPink
        }
    }

    var menuSwatch: NSImage {
        NSImage(size: NSSize(width: 13, height: 13), flipped: false) { rect in
            swatch.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }
}

private struct TabFramePreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

/// 上报页签在窗口中的位置（供自动化精确点击）
struct TabChipFrameReporter: NSViewRepresentable {
    let id: UUID

    func makeNSView(context: Context) -> NSView {
        let view = ReporterView()
        view.id = id
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? ReporterView)?.id = id
    }

    final class ReporterView: NSView {
        var id: UUID = UUID()
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // 布局完成后再取位置，否则可能拿到零尺寸
            DispatchQueue.main.async { [weak self] in self?.report() }
        }
        override func layout() {
            super.layout()
            report()
        }
        private func report() {
            guard window != nil, bounds.width > 1, bounds.height > 1 else { return }
            let rect = convert(bounds, to: nil)
            WindowBridge.shared.setChipFrame(id: id, frame: rect)
        }
    }
}
