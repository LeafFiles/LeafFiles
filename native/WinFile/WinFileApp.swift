// 应用入口：原生 SwiftUI 生命周期、菜单栏、设置与关于面板
import AppKit
import SwiftUI

@main
enum LeafFilesEntryPoint {
    @MainActor static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.first == "--install-icon-variant" {
            exit(AppIconInstaller.installPreparedVariant(arguments.dropFirst()) ? 0 : 1)
        }
        if arguments.first == "--reveal" {
            guard arguments.count == 2, let path = arguments.last else {
                fputs("Usage: WinFile --reveal /absolute/path\n", stderr)
                exit(2)
            }
            exit(ExternalFileRequests.launchReveal(at: path) ? 0 : 1)
        }
        WinFileApp.main()
    }
}

struct WinFileApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var engine = FSEngine()
    @ObservedObject private var localization = Localization.shared
    @AppStorage("StartFolderPath") private var startFolderPath: String = ""

    var body: some Scene {
        WindowGroup(for: UUID.self) { $windowID in
            MainView(engine: engine, existingManager: BrowserWindowCommands.shared.detachedManager(for: windowID))
                // File URLs and reveal links both belong in an existing browser.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { ExternalFileRequests.shared.receiveOpenEvents([$0]) }
                .environment(\.locale, localization.locale)
                .frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1180, height: 720)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands { WinFileCommands(engine: engine) }

    }

    private var startDirectory: URL? {
        startFolderPath.isEmpty ? nil : URL(fileURLWithPath: startFolderPath)
    }
}

@MainActor final class AppIconPreferences: ObservableObject {
    static let shared = AppIconPreferences()
    static let choiceKey = AppIconChoice.preferenceKey
    static let promptKey = "Appearance.DockIconPrompt.v1"
    @Published private(set) var choice: AppIconChoice

    private init() {
        choice = AppIconChoice(rawValue: UserDefaults.standard.string(forKey: Self.choiceKey) ?? "") ?? AppIconInstaller.installedChoice()
    }

    func select(_ selected: AppIconChoice) {
        let requiresRestart: Bool
        do {
            requiresRestart = try AppIconInstaller.switchIfNeeded(to: selected)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            return
        }
        UserDefaults.standard.set(true, forKey: Self.promptKey)
        if requiresRestart {
            NSApp.terminate(nil)
            return
        }
        choice = selected
        UserDefaults.standard.set(selected.rawValue, forKey: Self.choiceKey)
        apply()
    }

    func apply() {
        let resource = choice == .original ? "ClassicAppIcon" : "AppIcon"
        NSApp.applicationIconImage = Bundle.main.url(forResource: resource, withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) }
        if let identifier = Bundle.main.bundleIdentifier {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("\(identifier).DockIconChanged"), object: nil,
                userInfo: ["choice": choice.rawValue], deliverImmediately: true)
        }
    }

    func promptAfterUpgradeIfNeeded(wasExistingUser: Bool) {
        guard !UserDefaults.standard.bool(forKey: Self.promptKey) else { return }
        guard wasExistingUser else {
            UserDefaults.standard.set(true, forKey: Self.promptKey)
            return
        }
        let alert = NSAlert()
        alert.messageText = L("icon.prompt.title", "选择应用图标")
        alert.informativeText = L("icon.prompt.body", "你可以选择绿色叶子图标或保留经典图标，之后可在设置中更改。切换图标需要重新启动应用。")
        alert.addButton(withTitle: L("icon.prompt.green", "使用绿色图标"))
        alert.addButton(withTitle: L("icon.prompt.original", "保留经典图标"))
        select(alert.runModal() == .alertFirstButtonReturn ? .green : .original)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 标签页保护定时器（补齐后来创建的窗口）
    private var tabbingGuardTimer: Timer?
    private var wasExistingUserBeforeLaunch = false

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let item = NSMenuItem(title: L("window.new", "新建窗口"), action: #selector(openDockWindow(_:)), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func openDockWindow(_ sender: Any?) {
        MainActor.assumeIsolated { BrowserWindowCommands.shared.openNewWindow?() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        ExternalFileRequests.shared.receiveOpenEvents(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A reveal can also send a reopen event. Don't create another WindowGroup.
        guard let (window, _) = BrowserWindowCommands.shared.preferredBrowser() else { return true }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Diagnostic runs create and dismiss their own windows before reporting results.
        !CommandLine.arguments.contains { $0 == "--run-tests" || $0.hasPrefix("--selftest-") }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let center = LocalTransferCenter.shared
            guard center.busy else { return .terminateNow }
            let alert = NSAlert()
            alert.messageText = L("transfer.quitTitle", "尚有本地文件传输任务")
            alert.addButton(withTitle: L("transfer.keep", "继续使用"))
            alert.addButton(withTitle: L("transfer.waitQuit", "传输结束后退出"))
            alert.addButton(withTitle: L("transfer.stopQuit", "取消任务后退出"))
            let choice = alert.runModal()
            guard choice != .alertFirstButtonReturn else { return .terminateCancel }
            guard center.busy else { return .terminateNow }
            center.whenIdle = { sender.reply(toApplicationShouldTerminate: true) }
            if choice == .alertThirdButtonReturn { for job in center.jobs { center.cancel(job) } }
            return .terminateLater
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            (BrowserWindowCommands.shared.manager ?? WindowBridge.shared.tabManager)?.persistNow()
            AndroidDeviceRegistry.shared.stopMonitoring()
            AndroidVideoPlayer.shared.close()
            MTPRunner.stopAll()
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if let identifier = Bundle.main.bundleIdentifier,
           let saved = UserDefaults.standard.persistentDomain(forName: identifier) {
            let existingKeys = ["BrowserSession.v1", "AddedFolderPaths", "AppLanguage", "PinnedFolders", "ShowHiddenFiles"]
            wasExistingUserBeforeLaunch = existingKeys.contains { saved[$0] != nil }
        }
        // 关闭 macOS 自带的窗口标签页。
        //
        // 原因：本应用已有一套完整的页签实现（TabManager + 内容区页签栏），
        // 系统的标签页是**另一份独立的窗口实例**，两者数据不互通。
        // 若同时存在，标题栏会出现 ⊕ 按钮，点它新建的是"另一个 WinFile 窗口"，
        // 结果两套页签栏堆叠、状态归属混乱，快捷键也会与应用的 ⌘T 冲突。
        //
        // 必须在窗口创建前设置，因此放在 willFinishLaunching（而非 didFinish）。
        NSWindow.allowsAutomaticWindowTabbing = false
        ExternalFileRequests.shared.collectFiles = { FileShelfPanel.shared.collectFiles($0) }
        ExternalFileRequests.shared.registerRevealHandler()
        NSApp.servicesProvider = ExternalFileRequests.shared
        // 应用级设置可能被 SwiftUI 在创建窗口时覆盖，因此再加一道窗口级保险
        installTabbingGuard()
    }

    /// 逐个窗口禁止标签页。
    ///
    /// 仅靠 `NSWindow.allowsAutomaticWindowTabbing = false` 在 SwiftUI 下不总是生效 ——
    /// WindowGroup 创建窗口时会重新配置标题栏，⊕ 按钮可能仍然出现。
    /// 这里对每个窗口显式设置 `tabbingMode = .disallowed`，
    /// 并在有新窗口时补设（含稍后打开的窗口）。
    private func installTabbingGuard() {
        for window in NSApp.windows {
            window.tabbingMode = .disallowed
            window.tabbingIdentifier = ""
        }
        // SwiftUI 可能稍后才创建/恢复窗口，这里持续补设（幂等，开销可忽略）
        tabbingGuardTimer?.invalidate()
        tabbingGuardTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            for window in NSApp.windows where window.tabbingMode != .disallowed {
                window.tabbingMode = .disallowed
                window.tabbingIdentifier = ""
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Preserve the previous session, including device failures before a restart.
        TabDiagnostics.shared.beginSession()
        TabDiagnostics.shared.record("app.launch", detail: "版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")) | \(ProcessInfo.processInfo.operatingSystemVersionString)")
        // 界面快照：必须在应用启动完成后执行，否则 SF Symbols 无法解析
        if let index = CommandLine.arguments.firstIndex(of: "--render-snapshot") {
            let target = index + 1 < CommandLine.arguments.count
                ? CommandLine.arguments[index + 1]
                : "/tmp/winfile-snapshot.png"
            var mode = SnapshotRenderer.Mode.details
            if let modeIndex = CommandLine.arguments.firstIndex(of: "--snapshot-mode"),
               modeIndex + 1 < CommandLine.arguments.count,
               let parsed = SnapshotRenderer.Mode(rawValue: CommandLine.arguments[modeIndex + 1]) {
                mode = parsed
            }
            SnapshotRenderer.render(path: target, mode: mode)
            exit(0)
        }
        // 自测模式：不启动界面，直接跑逻辑测试（用于 CI / 回归验证）
        if CommandLine.arguments.contains("--run-tests") {
            NativeTestSuite.run()
            let failures = MainActor.assumeIsolated { TestReporter.shared.failures.count }
            exit(failures == 0 ? 0 : 1)
        }
        // 视图层级转储：用于验证 Table 在真实运行时的行/背景结构
        if let index = CommandLine.arguments.firstIndex(of: "--dump-view-tree"),
           index + 1 < CommandLine.arguments.count {
            let target = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                ViewTreeDumper.dump(to: target)
                exit(0)
            }
        }
        // 页签切换冒烟测试（真实运行环境）
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-scroll"),
           index + 1 < CommandLine.arguments.count {
            let target = CommandLine.arguments[index + 1]
            Task { @MainActor in
                let ok = await TabSmokeTest.runScrollPerformance(to: target)
                exit(ok ? 0 : 1)
            }
        }
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-tabs"),
           index + 1 < CommandLine.arguments.count {
            let target = CommandLine.arguments[index + 1]
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                let ok = await TabSmokeTest.run(to: target)
                exit(ok ? 0 : 1)
            }
        }
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-file-shortcuts"),
           index + 1 < CommandLine.arguments.count {
            let target = CommandLine.arguments[index + 1]
            Task { @MainActor in
                let ok = await TabSmokeTest.runFileShortcuts(to: target)
                exit(ok ? 0 : 1)
            }
        }
        // 空白右键判定诊断（在真实界面上核对判定规则）
        if let index = CommandLine.arguments.firstIndex(of: "--probe-context-menu"),
           index + 1 < CommandLine.arguments.count {
            let target = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                ViewTreeDumper.probeContextMenu(to: target)
                exit(0)
            }
        }
        // 沙盒行为探测：验证沙盒是否真正生效、授权书签是否可用

        NSApp.setActivationPolicy(.regular)
        NativeMenuLocalization.shared.start()
        NSUpdateDynamicServices()
        if !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) {
            GlobalFileSearch.shared.start()
            FileShelfPanel.shared.start()
            AppIconPreferences.shared.apply()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                let preferences = AppIconPreferences.shared
                let hadPrompted = UserDefaults.standard.bool(forKey: AppIconPreferences.promptKey)
                preferences.promptAfterUpgradeIfNeeded(wasExistingUser: self?.wasExistingUserBeforeLaunch ?? false)
                // Sparkle installs the green bundle. Restore a previously selected
                // classic variant once the updated bundle has launched.
                if hadPrompted, !CommandLine.arguments.contains(AppIconInstaller.skipAutomaticRestoreArgument),
                   UserDefaults.standard.string(forKey: AppIconPreferences.choiceKey) == AppIconChoice.original.rawValue,
                   AppIconInstaller.installedChoice() == .green {
                    Task { @MainActor in
                        while AppUpdatePolicy.hasActiveFileOperations(in: TabManager.allModels) {
                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                            guard UserDefaults.standard.string(forKey: AppIconPreferences.choiceKey) == AppIconChoice.original.rawValue else { return }
                        }
                        guard AppIconInstaller.installedChoice() == .green else { return }
                        preferences.select(.original)
                    }
                }
            }
        }
        AppUpdater.shared.start()
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-native-menus"),
           index + 1 < CommandLine.arguments.count {
            let target = CommandLine.arguments[index + 1]
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let ok = await TabSmokeTest.runNativeMenus(to: target)
                exit(ok ? 0 : 1)
            }
        }
    }
}

// MARK: - 菜单栏命令（中文，符合 macOS 习惯）

private struct LocalizedApplicationCommands: Commands {
    @ObservedObject private var localization = Localization.shared

    var body: some Commands {
        // The generated application commands keep macOS's launch language even
        // after SwiftUI's locale changes. Own their labels and retain the native
        // actions while routing Settings to the current browser window.
        CommandGroup(replacing: .appInfo) {
            Button(L("nativeMenu.about", "关于 LeafFiles")) {
                NSApp.orderFrontStandardAboutPanel(nil)
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button(L("nativeMenu.settings", "设置…")) {
                BrowserWindowCommands.shared.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .appVisibility) {
            Button(L("nativeMenu.hide", "隐藏 LeafFiles")) { NSApp.hide(nil) }
                .keyboardShortcut("h", modifiers: .command)
            Button(L("nativeMenu.hideOthers", "隐藏其他")) { NSApp.hideOtherApplications(nil) }
                .keyboardShortcut("h", modifiers: [.command, .option])
            Button(L("nativeMenu.showAll", "全部显示")) { NSApp.unhideAllApplications(nil) }
        }
        CommandGroup(replacing: .appTermination) {
            Button(L("nativeMenu.quit", "退出 LeafFiles")) { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
    }
}

struct WinFileCommands: Commands {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var windowCommands = BrowserWindowCommands.shared
    private var isShowingSettings: Bool { windowCommands.manager?.isShowingSettings == true }
    private var model: BrowserModel? { isShowingSettings ? nil : windowCommands.manager?.activeModel }
    private func goTo(_ directory: FileManager.SearchPathDirectory) {
        if let url = FileManager.default.urls(for: directory, in: .userDomainMask).first {
            model?.selectFolder(url)
        }
    }
    private var canRestoreTab: Bool { !isShowingSettings && !(windowCommands.manager?.closedTabs.isEmpty ?? true) }

    @ObservedObject private var operationHistory = FileOperationHistory.shared
    private var editingText: Bool { NSApp.keyWindow?.firstResponder is NSTextView }
    private func clipboardAction(_ selector: String, action: () -> Void) {
        if editingText { NSApp.sendAction(Selector(selector), to: nil, from: nil) }
        else { action() }
    }

    var body: some Commands {
        LocalizedApplicationCommands()
        CommandGroup(after: .appInfo) {
            Button(L("update.check", "检查更新…")) { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
        }
        CommandGroup(replacing: .pasteboard) {
            Button(L("action.cut", "剪切")) { clipboardAction("cut:") { model?.cutSelectionToClipboard() } }
                .keyboardShortcut("x", modifiers: .command)
            Button(L("action.copy", "复制")) { clipboardAction("copy:") { model?.copySelectionToClipboard() } }
                .keyboardShortcut("c", modifiers: .command)
            Button(L("action.paste", "粘贴")) { clipboardAction("paste:") { model?.paste() } }
                .keyboardShortcut("v", modifiers: .command)
            Button(L("action.moveHere", "将项目移到此处")) { model?.pasteMoving() }
                .keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(editingText || !(model?.canMoveClipboardHere ?? false))
        }
        CommandGroup(replacing: .undoRedo) {
            Button(operationHistory.undoTitle) {
                if editingText { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) }
                else { operationHistory.undo() }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!editingText && (isShowingSettings || !operationHistory.canUndo))
            Button(L("operation.redoText", "重做文本编辑")) {
                NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
            }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!editingText)
        }
        // 文件
        CommandGroup(replacing: .newItem) {
            Button(L("window.new", "新建窗口")) {
                windowCommands.openNewWindow?()
            }
            .keyboardShortcut("n", modifiers: .command)

            // 页签：与 Windows 资源管理器一致
            Button(L("tab.new", "新标签页")) {
                NotificationCenter.default.post(name: .winFileNewTab, object: windowCommands.manager)
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(isShowingSettings)

            Button(L("tab.close", "关闭标签页")) {
                if isShowingSettings { windowCommands.manager?.isShowingSettings = false }
                else if model == nil { NSApp.keyWindow?.performClose(nil) }
                else { NotificationCenter.default.post(name: .winFileCloseTab, object: windowCommands.manager) }
            }
            .keyboardShortcut("w", modifiers: .command)

            Button(L("tab.restore", "恢复关闭的标签页")) { model?.tabManager?.restoreClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!canRestoreTab)

            Divider()

            Button(WLocalizedString("menu.newFolder", comment: "新建文件夹")) {
                NotificationCenter.default.post(name: .winFileNewFolder, object: windowCommands.manager)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(model?.supportsDirectoryCreation != true || model?.canMutateFiles != true)

            Button(WLocalizedString("action.getInfo", comment: "显示简介")) {
                if let model { model.showFinderInfo(for: model.selectedItems) }
            }
            .keyboardShortcut("i", modifiers: .command)
            .disabled(model?.canShowFinderInfoForSelection != true || NSApp.keyWindow?.attachedSheet != nil)

            Button(WLocalizedString("menu.newTab", comment: "在新窗口中打开")) {
                if let url = model?.currentDirectory {
                    NSWorkspace.shared.open(url)
                }
            }
            .disabled(model?.currentDirectory == nil)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button(WLocalizedString("menu.copyPath", comment: "复制路径")) {
                model?.copyPathToClipboard()
            }
            .keyboardShortcut("c", modifiers: [.command, .option])

            Button(WLocalizedString("menu.copyName", comment: "复制文件名")) {
                model?.copyNameToClipboard()
            }
            .disabled(model?.selectedIDs.isEmpty ?? true)

            Divider()
            Button(WLocalizedString("menu.duplicate", comment: "制作副本")) {
                model?.duplicateSelection()
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(model?.selectedIDs.isEmpty ?? true)

            Button(WLocalizedString("menu.rename", comment: "重命名")) {
                NotificationCenter.default.post(name: .winFileBeginRename, object: windowCommands.manager)
            }
            .disabled((model?.selectedCount ?? 0) != 1)
        }

        // 显示
        CommandGroup(after: .toolbar) {
            Menu(L("shelf.title", "文件中转区")) {
                Button(L("shelf.manage", "管理中转区")) { FileShelfPanel.shared.openManagement() }
                Divider()
                ForEach(FileShelfPresentation.allCases) { shape in
                    Button(shape.title) { FileShelfPanel.shared.toggle(shape) }
                }
                Divider()
                Button(L("shelf.settings", "中转区设置…")) { FileShelfPanel.shared.openSettings() }
            }
            Button(WLocalizedString("menu.toggleHidden", comment: "显示隐藏文件")) {
                model?.toggleHiddenFiles()
            }
            .keyboardShortcut(".", modifiers: [.command, .shift])

            Picker(WLocalizedString("menu.layout", comment: "视图方式"), selection: Binding(
                get: { model?.layout ?? .details },
                set: { model?.setLayout($0) }
            )) {
                ForEach(model?.availableLayouts ?? [], id: \.self) { layout in Text(layout.title).tag(layout) }
            }
            if let model, model.canRememberFolderDisplay {
                Button(model.folderDisplayActionTitle) { model.toggleFolderDisplay() }
                Button(L("docBrowser.open", "浏览文档…")) {
                    NotificationCenter.default.post(name: .winFileBrowseDocuments, object: windowCommands.manager)
                }
            }
        }

        CommandGroup(after: .textEditing) {
            Button(L("search.windowTitle", "搜索文件")) {
                NotificationCenter.default.post(name: .winFileSearch, object: windowCommands.manager)
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(windowCommands.manager == nil || isShowingSettings)
        }

        // 前往
        CommandMenu(WLocalizedString("menu.go", comment: "前往")) {
            Button(L("path.edit", "输入路径")) {
                NotificationCenter.default.post(name: .winFileEditPath, object: windowCommands.manager)
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(windowCommands.manager == nil || isShowingSettings || (model?.isAndroidPath ?? false))
            Divider()
            Button(WLocalizedString("menu.back", comment: "后退")) { model?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!(model?.canGoBack ?? false))
            Button(WLocalizedString("menu.forward", comment: "前进")) { model?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!(model?.canGoForward ?? false))
            Button(WLocalizedString("menu.up", comment: "上一级")) { model?.goUp() }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(!(model?.canGoUp ?? false))
            Divider()
            Button(L("view.home", "主页")) { model?.navigate(to: .home) }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button(L("view.thisPC", "此电脑")) { model?.navigate(to: .thisPC) }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Divider()
            Button(WLocalizedString("menu.home", comment: "个人文件夹")) {
                model?.selectFolder(FileManager.default.homeDirectoryForCurrentUser)
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            Button(L("go.desktop", "桌面")) { goTo(.desktopDirectory) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button(L("go.documents", "文稿")) { goTo(.documentDirectory) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button(L("go.downloads", "下载")) { goTo(.downloadsDirectory) }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button(L("go.utilities", "实用工具")) { model?.selectFolder(URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true)) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            Button(WLocalizedString("menu.applications", comment: "应用程序")) {
                model?.navigate(to: .applications)
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            Button(L("menu.openSelection", "打开所选项目 / 打开文件夹…")) {
                if !editingText, let model, model.selectedCount > 0 {
                    model.openSelection()
                } else {
                    NotificationCenter.default.post(name: .winFileOpenFolder, object: windowCommands.manager)
                }
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(isShowingSettings)
        }

        // 帮助
        CommandGroup(replacing: .help) {
            Button(WLocalizedString("menu.help", comment: "LeafFiles 帮助")) {
                NotificationCenter.default.post(name: .winFileShowHelp, object: windowCommands.manager)
            }
            Divider()
            Button(L("menu.openDiagnostics", "打开诊断日志")) {
                NSWorkspace.shared.open(TabDiagnostics.liveURL)
            }
            Button(L("menu.revealDiagnostics", "在访达中显示日志")) {
                FinderIntegration.revealInFinder([TabDiagnostics.liveURL])
            }
        }
    }
}

extension Notification.Name {
    static let winFileBrowseDocuments = Notification.Name("LeafFiles.browseDocuments")
    static let winFileSearch = Notification.Name("WinFileSearch")
    static let winFileEditPath = Notification.Name("WinFileEditPath")
    static let winFileOpenFolder = Notification.Name("WinFileOpenFolder")
    static let winFileNewFolder = Notification.Name("WinFileNewFolder")
    static let winFileShowHelp = Notification.Name("WinFileShowHelp")
    static let winFileGetInfo = Notification.Name("WinFileGetInfo")
    static let winFileNewTab = Notification.Name("WinFileNewTab")
    static let winFileCloseTab = Notification.Name("WinFileCloseTab")
}

// 让命令能拿到当前窗口的浏览状态
struct BrowserModelKey: FocusedValueKey {
    typealias Value = BrowserModel
}

struct TabCountKey: FocusedValueKey {
    typealias Value = Int
}

struct CanRestoreTabKey: FocusedValueKey { typealias Value = Bool }

extension FocusedValues {
    var canRestoreTab: Bool? {
        get { self[CanRestoreTabKey.self] }
        set { self[CanRestoreTabKey.self] = newValue }
    }
    var browserModel: BrowserModel? {
        get { self[BrowserModelKey.self] }
        set { self[BrowserModelKey.self] = newValue }
    }

    /// 当前窗口的页签数量（菜单据此决定「关闭标签页」是否可用）
    var tabCount: Int? {
        get { self[TabCountKey.self] }
        set { self[TabCountKey.self] = newValue }
    }
}
