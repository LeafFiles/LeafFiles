// 设置页面：导航与设置内容随窗口大小自适应。
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @State private var chooseStartFolder = false
    @State private var chooseFavorites = false
    @State private var finderSettings: Set<FinderIntegration.Setting> = []
    @State private var changingFinderSetting: FinderIntegration.Setting?
    @State private var folderChangeDeclined = false
    @State private var finderIntegrationError: (setting: FinderIntegration.Setting, detail: String)?
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var iconPreferences = AppIconPreferences.shared
    @ObservedObject private var shelfPanel = FileShelfPanel.shared
    @AppStorage("Layout.ShowSplitTransferBar") private var showSplitTransferBar = false
    @AppStorage("StartFolderPath") private var startFolderPath: String = ""
    @AppStorage("ShowHiddenFiles") private var showHidden: Bool = false
    @AppStorage(LeafButtonHelpPreference.key) private var showsHoverHelp = true
    @AppStorage("ViewLayout") private var layoutRaw: String = ViewLayout.details.rawValue
    @AppStorage("FileListFontSize") private var fontSize = 13
    @AppStorage("FileListIconSize") private var iconSize = 18
    @AppStorage(BrowserWindowCommands.settingsPaneKey) private var selectedPane = "general"
    @AppStorage(FileReturnAction.preferenceKey) private var fileReturnAction: FileReturnAction = .rename

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 560
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    settingsNavigationItem("general", title: L("settings.general", "通用"), icon: "gearshape", compact: compact)
                    settingsNavigationItem("shortcuts", title: L("settings.shortcuts", "快捷键"), icon: "keyboard", compact: compact)
                    settingsNavigationItem(BrowserWindowCommands.fileShelfPane, title: L("shelf.title", "文件中转区"),
                                           icon: "tray", compact: compact)
                    settingsNavigationItem("privacy", title: L("settings.privacy", "隐私与授权"), icon: "lock.shield", compact: compact)
                    settingsNavigationItem("sidebar", title: L("settings.sidebar.title", "侧边栏"), icon: "sidebar.left", compact: compact)
                    settingsNavigationItem("associations", title: L("settings.assoc.title", "默认打开方式"), icon: "arrow.up.forward.app", compact: compact)
                    settingsNavigationItem("diagnostics", title: L("settings.diagnostics.title", "诊断"), icon: "stethoscope", compact: compact)
                    settingsNavigationItem("about", title: L("settings.about", "关于"), icon: "info.circle", compact: compact)
                    Spacer(minLength: 0)
                }
                .padding(.top, 24)
                .frame(width: compact ? 52 : 190)
                .frame(maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor))

                Divider()
                Group {
                    switch selectedPane {
                    case "shortcuts": keyboardShortcuts(compact: compact)
                    case BrowserWindowCommands.fileShelfPane: fileShelfSettings(compact: compact)
                    case "privacy": privacy
                    case "sidebar": sidebarSettings
                    case "associations": associationsSettings
                    case "diagnostics": diagnosticsSettings
                    case "about": about
                    default: general(compact: compact)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if selectedPane == "categoryScan" { selectedPane = "general" } }
        .sheet(isPresented: $chooseStartFolder) {
            FolderPickerSheet(initialDirectory: startFolderPath.isEmpty ? nil : URL(fileURLWithPath: startFolderPath),
                              title: WLocalizedString("settings.startFolder", comment: "启动时打开")) { url in
                startFolderPath = url.path; return nil
            }
        }
        .sheet(isPresented: $chooseFavorites) { FolderPickerSheet { engine.addFolders($0) } }
    }

    private func settingsNavigationItem(_ id: String, title: String, icon: String, compact: Bool) -> some View {
        let selected = selectedPane == id
        return Button { selectedPane = id } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 22)
                if !compact {
                    Text(title).font(.system(size: 14, weight: selected ? .semibold : .regular))
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, compact ? 15 : 18)
            .frame(height: 42)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .leafHelp(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func settingsRow<Control: View>(
        _ title: String, detail: String? = nil, compact: Bool = false, @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(spacing: 0) {
            if compact {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.system(size: 14))
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    control()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
            } else {
                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 14))
                        if let detail {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 12)
                    control()
                }
                .padding(.vertical, 14)
            }
            Divider()
        }
    }

    private func general(compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("settings.general", "通用")).font(.title3.weight(.semibold))
                    .padding(.bottom, 18)
                Divider()
                settingsRow(L("settings.language", "语言"), detail: L("settings.language.hint", "切换后立即生效；不支持的系统语言使用英文。"), compact: compact) {
                    Picker(L("settings.language", "语言"), selection: $localization.language) {
                        Text(L("settings.language.system", "跟随系统")).tag(AppLanguage.system)
                        Text("简体中文").tag(AppLanguage.simplifiedChinese)
                        Text("English").tag(AppLanguage.english)
                    }.labelsHidden().frame(width: 135)
                }
                settingsRow(L("icon.settings.label", "应用图标"), detail: L("icon.settings.hint", "切换时将重新启动 LeafFiles，并更新 Dock、启动台和访达图标。"), compact: compact) {
                    Picker(L("icon.settings.label", "应用图标"), selection: Binding(
                        get: { iconPreferences.choice }, set: { iconPreferences.select($0) })) {
                        Text(L("icon.settings.original", "经典黄色")).tag(AppIconChoice.original)
                        Text(L("icon.settings.green", "绿色叶子")).tag(AppIconChoice.green)
                    }.labelsHidden().frame(width: 135)
                }
                settingsRow(L("settings.layout", "默认视图"), compact: compact) {
                    Picker(L("settings.layout", "默认视图"), selection: $layoutRaw) {
                        ForEach(ViewLayout.allCases, id: \.self) { layout in Text(layout.title).tag(layout.rawValue) }
                    }.labelsHidden().frame(width: 135)
                }
                settingsRow(L("list.font", "详细信息列表字号"), compact: compact) {
                    Stepper("\(fontSize) pt", value: $fontSize, in: 10...24).monospacedDigit().fixedSize()
                }
                settingsRow(L("list.icon", "详细信息列表图标大小"), compact: compact) {
                    Stepper("\(iconSize) pt", value: $iconSize, in: 14...44, step: 2).monospacedDigit().fixedSize()
                }
                settingsRow(L("settings.showHidden", "显示隐藏文件"), compact: compact) {
                    Toggle(L("settings.showHidden", "显示隐藏文件"), isOn: $showHidden).labelsHidden().toggleStyle(.switch)
                }
                settingsRow(L("split.transferBar", "显示分屏传输栏"),
                            detail: L("split.dragHint", "分屏间拖放时，同卷移动，跨卷复制。按住 Option 可复制。"), compact: compact) {
                    Toggle(L("split.transferBar", "显示分屏传输栏"), isOn: $showSplitTransferBar)
                        .labelsHidden().toggleStyle(.switch)
                }
                settingsRow(L("settings.hoverHelp", "悬停文字提示"),
                            detail: L("settings.hoverHelp.detail", "指针停留时，显示按钮说明、完整路径等提示。"), compact: compact) {
                    Toggle(L("settings.hoverHelp", "悬停文字提示"), isOn: $showsHoverHelp)
                        .labelsHidden().toggleStyle(.switch)
                        .accessibilityIdentifier("settings.hoverHelp")
                }
                settingsRow(L("update.automatic", "每次启动时检查更新"), detail: L("update.hint", "发现新版本时提示安装；可以跳过此版本或下次再说。"), compact: compact) {
                    Toggle(L("update.automatic", "每次启动时检查更新"), isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.setAutomaticallyChecksForUpdates($0) })).labelsHidden().toggleStyle(.switch)
                }
                settingsRow(L("settings.startFolder", "启动时打开"), detail: startFolderPath.isEmpty
                            ? L("settings.startFolder.default", "上次使用的位置")
                            : (startFolderPath as NSString).abbreviatingWithTildeInPath, compact: compact) {
                    HStack {
                        Button(L("settings.choose", "选择…")) { chooseStartFolder = true }
                        Button(L("settings.clear", "清除")) { startFolderPath = "" }.disabled(startFolderPath.isEmpty)
                    }
                }
            }
            .padding(.horizontal, compact ? 16 : 32).padding(.vertical, 28)
        }
    }

    private func keyboardShortcuts(compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("settings.shortcuts", "快捷键")).font(.title3.weight(.semibold))
                    .padding(.bottom, 18)
                Divider()
                settingsRow(L("settings.shortcuts.return", "文件列表中的回车键"),
                            detail: L("settings.shortcuts.return.hint", "数字键盘的 Enter 键使用相同设置。"), compact: compact) {
                    Picker(L("settings.shortcuts.return", "文件列表中的回车键"), selection: $fileReturnAction) {
                        ForEach(FileReturnAction.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 170)
                }
                settingsRow(L("globalSearch.title", "全局搜索文件"), compact: compact) {
                    GlobalSearchShortcutControl()
                }
                settingsRow(L("settings.shortcuts.open", "打开所选项目"), compact: compact) { Text("⌘O / ⌘↓") }
                settingsRow(L("settings.shortcuts.rename", "重命名所选项目"), compact: compact) { Text("F2") }
            }
            .padding(.horizontal, compact ? 16 : 32).padding(.vertical, 28)
        }
    }

    private func fileShelfSettings(compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("shelf.title", "文件中转区")).font(.title3.weight(.semibold))
                    .padding(.bottom, 18)
                Divider()
                settingsRow(L("shelf.overlay", "显示中转区浮窗"),
                            detail: L("shelf.overlay.hint", "关闭后隐藏刘海和侧边把手，仍可从侧栏使用文件中转区。"), compact: compact) {
                    Toggle(L("shelf.overlay", "显示中转区浮窗"), isOn: $shelfPanel.overlayEnabled)
                        .labelsHidden().toggleStyle(.switch).accessibilityIdentifier("shelf.overlay")
                }
                settingsRow(L("shelf.presentation", "中转区显示方式"), compact: compact) {
                    Picker(L("shelf.presentation", "中转区显示方式"), selection: $shelfPanel.presentation) {
                        ForEach(FileShelfPresentation.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 155)
                }
                .disabled(!shelfPanel.overlayEnabled)
                if shelfPanel.overlayEnabled && shelfPanel.presentation == .side {
                    settingsRow(L("shelf.dock", "停靠位置"),
                                detail: L("shelf.dock.hint", "拖动抽屉标题栏，松手后吸附到最近的屏幕侧边。"), compact: compact) {
                        Picker(L("shelf.dock", "停靠位置"), selection: $shelfPanel.edge) {
                            ForEach(FileShelfEdge.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden().frame(width: 155)
                    }
                    settingsRow(L("shelf.grip.length", "侧边白条长度"),
                                detail: L("shelf.grip.hint", "单击展开，上下拖动调整位置，也可拖入文件。"), compact: compact) {
                        HStack(spacing: 8) {
                            Slider(value: $shelfPanel.sideHandleLength, in: FileShelfEdge.handleLengths, step: 10) {
                                Text(L("shelf.grip.length", "侧边白条长度"))
                            }
                            .labelsHidden().frame(width: 96)
                            .accessibilityIdentifier("shelf.side.length")
                            Text(L("shelf.grip.points", "%d 点", Int(shelfPanel.sideHandleLength)))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    settingsRow(L("shelf.edge.title", "从屏幕边缘打开中转区"),
                                detail: L("shelf.edge.hint", "点击屏幕边缘的中转区把手即可打开。开启后，指针停在把手上也会展开。"), compact: compact) {
                        Toggle(L("shelf.edge.title", "从屏幕边缘打开中转区"), isOn: $shelfPanel.sideHover)
                            .labelsHidden().toggleStyle(.switch)
                    }
                } else if shelfPanel.overlayEnabled {
                    settingsRow(L("shelf.notch.hover", "悬停展开刘海中转站"),
                                detail: L("shelf.notch.hint", "指针移入刘海即可展开，关闭后仍可单击。拖入文件时，看到提示后松手即可加入。无刘海的屏幕可使用顶部中转条。"), compact: compact) {
                        Toggle(L("shelf.notch.hover", "悬停展开刘海中转站"), isOn: $shelfPanel.notchHover)
                            .labelsHidden().toggleStyle(.switch)
                    }
                }
            }
            .padding(.horizontal, compact ? 16 : 32).padding(.vertical, 28)
        }
    }

    private var privacy: some View {
        Form {
            Section(L("settings.privacy", "隐私与授权")) {
                Text(L("settings.local.explain", "本应用为本地使用形态，未启用沙盒，可直接访问整个磁盘（包括其它应用的数据目录）。"))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private var sidebarSettings: some View {
        Form { sidebarSection }.formStyle(.grouped)
    }

    private var associationsSettings: some View {
        Form {
            Section(L("settings.finder.section", "系统集成")) {
                finderToggle(.reveal)
                    .accessibilityIdentifier("settings.finder.integration")
                finderToggle(.folders)
                    .accessibilityIdentifier("settings.finder.folders")
                Text(L("settings.finder.independentHint", "「在访达中显示」会在 LeafFiles 新标签页中定位文件。更改后请重启来源应用。默认打开文件夹仅影响直接打开目录的请求，需要 macOS 允许。"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if folderChangeDeclined {
                    Text(L("settings.finder.folders.refused", "macOS 未更改默认应用。若只想定位文件，开启上方的「在访达中显示」即可。"))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            associationsSection
        }
        .formStyle(.grouped)
        .onAppear { refreshFinderSettings() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if changingFinderSetting == nil { refreshFinderSettings() }
        }
        .alert(finderIntegrationError?.setting.errorTitle ?? "", isPresented: Binding(
            get: { finderIntegrationError != nil }, set: { if !$0 { finderIntegrationError = nil } }
        )) {
            Button(L("button.ok", "好"), role: .cancel) { finderIntegrationError = nil }
        } message: {
            Text(finderIntegrationError?.detail ?? "")
        }
    }

    private func finderToggle(_ setting: FinderIntegration.Setting) -> some View {
        Toggle(setting.title, isOn: Binding(get: { finderSettings.contains(setting) },
                                            set: { changeFinderIntegration($0, for: setting) }))
            .disabled(changingFinderSetting != nil)
    }

    private func refreshFinderSettings() {
        finderSettings = Set([.reveal, .folders].filter { FinderIntegration.isEnabled($0) })
    }

    private func changeFinderIntegration(_ enabled: Bool, for setting: FinderIntegration.Setting) {
        guard changingFinderSetting == nil else { return }
        changingFinderSetting = setting
        if setting == .folders { folderChangeDeclined = false }
        Task { @MainActor in
            defer {
                refreshFinderSettings()
                changingFinderSetting = nil
            }
            do {
                try await FinderIntegration.setEnabled(enabled, for: setting)
            } catch {
                let failure = error as NSError
                if setting == .folders, failure.domain == NSCocoaErrorDomain,
                   [NSFileReadUnknownError, NSFileWriteUnknownError, NSUserCancelledError].contains(failure.code) {
                    folderChangeDeclined = true
                } else {
                    finderIntegrationError = (setting, "\(failure.localizedDescription)\n\(failure.domain) (\(failure.code))")
                }
            }
        }
    }

    private var diagnosticsSettings: some View {
        Form {
            Section(L("settings.diagnostics.title", "诊断")) {
                Text(L("settings.diagnostics.explain", "遇到页签点击没反应等问题时，可先复现一次，再把日志发给我定位。"))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L("settings.diagnostics.open", "打开诊断日志")) {
                        TabDiagnostics.shared.flush()
                        NSWorkspace.shared.open(TabDiagnostics.liveURL)
                    }
                    Button(L("settings.diagnostics.reveal", "在访达中显示")) {
                        TabDiagnostics.shared.flush()
                        FinderIntegration.revealInFinder([TabDiagnostics.liveURL])
                    }
                    Button(L("settings.diagnostics.clear", "清空日志")) {
                        TabDiagnostics.shared.clearPersistedLog()
                    }
                }
            }
        }.formStyle(.grouped)
    }

    private var about: some View {
        VStack(spacing: 10) {
            if let icon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: icon).resizable().frame(width: 72, height: 72)
            }
            Text(WLocalizedString("app.name", comment: "应用名"))
                .font(.title3).fontWeight(.semibold)
            Text(String(format: WLocalizedString("settings.version", comment: "版本"),
                        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(WLocalizedString("settings.about.description", comment: "应用说明"))
                .font(.callout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 30)
            Button(L("update.check", "检查更新…")) { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
            if updater.waitingForFileOperations {
                Text(L("update.waiting", "文件操作完成后将安装更新并重新启动。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.top, 18)
    }

    // MARK: - 侧边栏管理（分类与常用文件夹）

    @ViewBuilder
    private var sidebarSection: some View {
        SidebarManagementSection(engine: engine)
    }
    // MARK: - 默认打开方式（仅本应用）

    @ViewBuilder
    private var associationsSection: some View {
        AssociationsSection()
    }

}

struct CategoryScanSettingsView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var preferences: CategoryScanPreferences
    @State private var choosingFolder = false
    @State private var limitText = "800"
    @State private var selectedCategoryRaw: String

    init(preferences: CategoryScanPreferences, category: FileCategory) {
        self.preferences = preferences
        _selectedCategoryRaw = State(initialValue: category.rawValue)
    }

    private var selectedCategory: FileCategory? { FileCategory(rawValue: selectedCategoryRaw) }
    private var rule: CategoryScanRule { preferences.configuration.rule(for: selectedCategory) }
    private var isInherited: Bool {
        guard let category = selectedCategory else { return false }
        return preferences.configuration.overrides?[category.rawValue] == nil
    }
    private func updateRule(_ change: (inout CategoryScanRule) -> Void) {
        var value = rule
        change(&value)
        preferences.setRule(value, for: selectedCategory)
    }
    private func syncLimit() { limitText = String(rule.resultLimit == 0 ? 800 : rule.resultLimit) }

    private var customScope: Binding<Bool> {
        Binding(get: { rule.usesCustomRoots }, set: { value in updateRule { $0.usesCustomRoots = value } })
    }
    private var unlimited: Binding<Bool> {
        Binding(get: { rule.resultLimit == 0 }, set: { value in
            updateRule { $0.resultLimit = value ? 0 : (Int(limitText).flatMap { (1...1_000_000).contains($0) ? $0 : nil } ?? 800) }
        })
    }
    private var parsedLimit: Int? {
        guard let number = Int(limitText), (1...1_000_000).contains(number) else { return nil }
        return number
    }
    private func categoryItem(_ raw: String, title: String, icon: String) -> some View {
        let selected = selectedCategoryRaw == raw
        return Button { selectedCategoryRaw = raw } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 20)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 15).frame(height: 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor : Color.clear)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    categoryItem("", title: L("category.settings.all", "所有类别的默认设置"), icon: "square.grid.2x2")
                    ForEach(FileCategory.sidebarOrder) { category in
                        categoryItem(category.rawValue, title: category.localizedName, icon: category.symbol)
                    }
                }.padding(.vertical, 16)
            }
            .frame(width: 190)
            .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(selectedCategory?.localizedName ?? L("category.settings.all", "所有类别的默认设置"))
                        .font(.title3.weight(.semibold)).padding(.bottom, 18)
                    Divider()
                    if let category = selectedCategory {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("category.settings.override", "为此类别单独设置"))
                                if isInherited {
                                    Text(L("category.settings.inherited", "当前使用所有类别的默认设置。"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Toggle(L("category.settings.override", "为此类别单独设置"), isOn: Binding(
                                get: { !isInherited }, set: { enabled in
                                    if enabled { preferences.setRule(preferences.configuration.defaultRule, for: category) }
                                    else { preferences.useDefault(for: category) }
                                })).labelsHidden().toggleStyle(.switch)
                        }.padding(.vertical, 14)
                        Divider()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(L("category.settings.scope", "默认扫描范围"))
                            Spacer(minLength: 12)
                            Picker(L("category.settings.scope", "默认扫描范围"), selection: customScope) {
                                Text(L("category.settings.default", "默认位置（含可见外置磁盘）")).tag(false)
                                Text(L("category.settings.custom", "仅扫描指定目录")).tag(true)
                            }.labelsHidden().frame(maxWidth: 220)
                        }
                        if rule.usesCustomRoots {
                            if rule.paths.isEmpty {
                                Text(L("category.settings.empty", "尚未添加目录，分类扫描不会搜索其他位置。"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(rule.paths, id: \.self) { path in
                                HStack {
                                    Image(systemName: "folder")
                                    Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).leafHelp(path)
                                    Spacer()
                                    Button { preferences.remove(path, for: selectedCategory) } label: { Image(systemName: "minus.circle") }
                                        .buttonStyle(.borderless).leafHelp(L("category.settings.remove", "移除扫描目录"))
                                }
                            }
                            Button(L("category.settings.add", "添加扫描目录…")) { choosingFolder = true }
                            Text(L("category.settings.multiHint", "可以一次选择多个文件夹，也可以多次添加不同位置。"))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(L("category.settings.offline", "目录暂时不可用时会保留设置；重新连接后可继续扫描。"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 14).disabled(isInherited)
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(L("category.settings.unlimited", "不限制结果数量"))
                            Spacer()
                            Toggle(L("category.settings.unlimited", "不限制结果数量"), isOn: unlimited).labelsHidden().toggleStyle(.switch)
                        }
                        if rule.resultLimit != 0 {
                            HStack {
                                Text(L("category.settings.limitLabel", "每类上限"))
                                Spacer()
                                TextField(L("category.settings.limitField", "每个分类的结果上限"), text: $limitText)
                                    .labelsHidden().frame(width: 100).textFieldStyle(.roundedBorder)
                                Button(L("category.settings.apply", "应用")) {
                                    guard let limit = parsedLimit else { return }
                                    updateRule { $0.resultLimit = limit }
                                }.disabled(parsedLimit == nil || parsedLimit == rule.resultLimit)
                            }
                            Text(L("category.settings.limitHint", "输入 1 至 1,000,000；仍可在分类页继续加载和深入扫描。"))
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(L("category.settings.unlimitedHint", "不限数量时也会深入遍历所选范围，扫描可能较慢并占用较多内存，可随时取消。"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 14).disabled(isInherited)
                    Divider()
                }.padding(.horizontal, 28).padding(.vertical, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .onAppear { syncLimit() }
        .onChange(of: selectedCategoryRaw) { _ in syncLimit() }
        .onChange(of: preferences.configuration) { _ in syncLimit() }
        .sheet(isPresented: $choosingFolder) {
            FolderPickerSheet(title: L("category.settings.add", "添加扫描目录…"), onSelectMany: { urls in
                preferences.add(urls, for: selectedCategory).message
            })
        }
    }
}

/// 侧边栏管理：按类型分类与个人收藏的增删
///
/// 需求：支持删除和新增，但**只能从现有条目里选** ——
/// 因此分类管理的是"显示/隐藏"，收藏管理的是"从已有文件夹里挑选"。
struct SidebarManagementSection: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject private var preferences = SidebarPreferences.shared

    @State private var isChoosingFolder = false

    var body: some View {
        Section {
            // 当前显示的分类
            ForEach(preferences.visibleCategories) { category in
                HStack {
                    Image(systemName: category.symbol)
                        .foregroundStyle(Color(nsColor: category.tint))
                    Text(category.localizedName)
                    Spacer()
                    Button {
                        preferences.hide(category)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .leafHelp(L("settings.categories.remove", "从侧边栏移除"))
                    .disabled(preferences.visibleCategories.count <= 1)
                }
            }
            // 已移除的分类：可加回
            if !preferences.hiddenCategoryList.isEmpty {
                Divider()
                ForEach(preferences.hiddenCategoryList) { category in
                    HStack {
                        Image(systemName: category.symbol)
                            .foregroundStyle(.tertiary)
                        Text(category.localizedName)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            preferences.show(category)
                        } label: {
                            Image(systemName: "plus.circle")
                        }
                        .buttonStyle(.borderless)
                        .leafHelp(L("settings.categories.add", "加入到侧边栏"))
                    }
                }
            }
            HStack {
                Button(L("settings.categories.reset", "恢复默认")) {
                    preferences.resetToDefault()
                }
                .disabled(preferences.hiddenCategoryList.isEmpty)
            }
        } header: {
            Text(L("settings.categories.title", "按类型分类"))
        } footer: {
            Text(L("settings.categories.footer",
                   "移除只是不在侧边栏显示，不会删除任何文件。"))
                .font(.caption)
        }

        Section {
            ForEach(engine.authorizedRoots, id: \.path) { url in
                HStack {
                    Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                    Text((url.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        engine.removeFolder(url)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .leafHelp(L("settings.folders.remove", "从列表移除"))
                }
            }
            if engine.authorizedRoots.isEmpty {
                Text(L("settings.folders.empty", "尚未添加常用文件夹。"))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(L("settings.folders.add", "添加文件夹…")) { isChoosingFolder = true }
                if !engine.authorizedRoots.isEmpty {
                    Button(role: .destructive) {
                        engine.removeAllAddedFolders()
                    } label: {
                        Text(L("settings.folders.clear", "清空列表"))
                    }
                }
            }
        } header: {
            Text(L("settings.folders.title", "个人收藏"))
        } footer: {
            Text(L("settings.folders.footer",
                   "从已有文件夹中选择；只是快捷入口，不影响可访问范围。"))
                .font(.caption)
        }
        .sheet(isPresented: $isChoosingFolder) {
            FolderPickerSheet { engine.addFolders($0) }
        }
    }

}

/// 管理 WinFile 内的默认打开方式
///
/// 这些设置只存在本应用的 UserDefaults 中，**不会调用系统 API 修改
/// macOS 的文件关联** —— 访达与其它应用仍按系统设置打开。
struct AssociationsSection: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject private var associations = FileAssociations.shared
    @ObservedObject private var defaultApps = DefaultAppService.shared

    var body: some View {
        Section {
            Toggle(L("settings.assoc.showBadge", "在文件图标右下角显示关联应用"),
                   isOn: $defaultApps.showsBadges)
            if associations.entries.isEmpty {
                Text(L("settings.assoc.empty", "尚未设置。可在文件右键菜单中指定。"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(associations.entries, id: \.ext) { entry in
                    HStack {
                        Text(".\(entry.ext)")
                            .monospaced()
                            .frame(width: 60, alignment: .leading)
                        Image(nsImage: NSWorkspace.shared.icon(forFile: entry.app.path))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(entry.app.deletingPathExtension().lastPathComponent)
                        Spacer()
                        Button {
                            associations.clear(extension: entry.ext)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .leafHelp(L("settings.assoc.remove", "恢复跟随系统"))
                    }
                }
                Button(role: .destructive) {
                    associations.clearAll()
                } label: {
                    Text(L("settings.assoc.clearAll", "全部恢复跟随系统"))
                }
            }
        } header: {
            Text(L("settings.assoc.title", "默认打开方式"))
        } footer: {
            Text(L("settings.assoc.hint", "只影响本应用，不会改动 macOS 的文件关联设置。"))
                .font(.caption)
        }
    }
}
