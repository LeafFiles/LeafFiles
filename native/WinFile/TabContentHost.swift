// 内容区（主页 / 此电脑 / 文件列表 / 空状态 / 状态栏）
//
// 关键：本视图用 `@ObservedObject` **直接持有** BrowserModel。
// 内容区原先挂在 MainView 的计算属性上，而 MainView 不随模型变化重绘，
// 于是文件列表一直绑定在旧模型上 —— 表现为"在主页点了文件夹，
// 地址栏变了，但列表还是主页，要切换页签才显示正确内容"。
import AppKit
import SwiftUI

struct TabContentHost: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    /// Each cached view is permanently bound to its own tab model.
    @ObservedObject var model: BrowserModel
    @Binding var dialog: DialogKind?
    @State private var categoryForScanSettings: FileCategory?
    let openFolderPanel: () -> Void

    /// 当前渲染的视图类型（供自动化验证内容区是否真的切换）
    static func renderedKind(for model: BrowserModel) -> String {
        if model.isFileShelfView { return "fileShelf" }
        if model.isStorageCleanupView { return "storageCleanup" }
        if model.isWeChatCleanupView { return "wechatCleanup" }
        if model.isHomeView { return "home" }
        if model.isThisPCView { return "thisPC" }
        if model.isCategoryView { return "category:\(model.categoryFilter?.rawValue ?? "")" }
        return "\(model.layout.rawValue):\(model.currentDirectory?.lastPathComponent ?? "-")"
    }

    /// 登记当前渲染的视图类型（供自动化验证内容区是否随导航切换）
    private func logRender() -> Bool {
        if model.tabManager?.activeModel === model {
            WindowBridge.shared.recordContentKind(Self.renderedKind(for: model))
        }
        return true
    }

    /// 内容区当前渲染的类型（供诊断输出）
    var currentRenderedKind: String { Self.renderedKind(for: model) }

    private var androidTransferCancellation: (() -> Void)? {
        guard model.transferProgress != nil else { return nil }
        return { model.cancelAndroidTransfer() }
    }

    var body: some View {
        let _ = logRender()
        VStack(spacing: 0) {
            activityBanners
            content
            if !model.isCleanupView && !model.isFileShelfView {
                StatusBarView(engine: engine, model: model)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .background {
            if !model.isFileShelfView {
                FileKeyboardShortcuts(model: model).frame(width: 0, height: 0)
            }
        }
        .onAppear { model.beginWatchingDirectory() }
        .onChange(of: model.currentDirectory) { _ in model.beginWatchingDirectory() }
        .sheet(item: $categoryForScanSettings) { category in
            CategoryScanSettingsSheet(preferences: engine.categoryScan, category: category)
        }
        .sheet(item: $model.openWithRequest, onDismiss: model.showNextOpenWithRequest) { request in
            OpenWithSheet(engine: engine, request: request, onSetDefault: { app in
                model.setDefaultApplication(app, for: request.item)
            }) { app, remember in
                model.openDocument(request.item, with: app, remember: remember)
            }
        }
    }

    private var content: some View {
        ZStack {
            if model.isHomeView, let manager = model.tabManager {
                HomeView(engine: engine, manager: manager, tabModel: model)
            } else if model.isThisPCView, let manager = model.tabManager {
                ThisPCView(engine: engine, manager: manager, tabModel: model)
            } else if model.isCleanupView {
                CleanupHubView(model: model, dialog: $dialog)
            } else if model.isFileShelfView {
                FileShelfManagementView(model: model)
            } else if model.isAppDataView {
                AppDataView(engine: engine, model: model)
            } else if case .androidDevice(let serial) = model.selection {
                AndroidDeviceView(model: model, serial: serial)
            } else if model.layout == .columns, !model.isCategoryView, let directory = model.currentDirectory {
                FileColumnsView(model: model, directory: directory, dialog: $dialog)
            } else if model.layout == .details || model.layout == .columns {
                FileTableView(engine: engine, model: model, dialog: $dialog)
            } else {
                FileIconGridView(style: model.layout == .cards ? .cards : .icons, engine: engine, model: model, dialog: $dialog)
                    .id(model.layout.rawValue + (model.showsFolderCovers ? ".covers" : ""))
            }
            // 仅文件列表视图才显示空状态；自定义页面（主页/此电脑/应用数据/
            // 安卓设备/应用程序）不使用 displayedItems，否则会误报"此文件夹为空"
            if model.showsFileList && !model.isBusy && (model.layout != .columns || model.isCategoryView || model.tagFilter != nil) {
                if let error = model.directoryReadError, !model.isSearching, !model.isCategoryView {
                    VStack(spacing: 12) {
                        Image(systemName: "folder.badge.questionmark").font(.system(size: 36)).foregroundStyle(.secondary)
                        Text(L("directory.unavailable", "无法读取此文件夹")).font(.headline)
                        Text(error).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        HStack {
                            Button(L("directory.retry", "重新读取")) { model.reload() }
                            Button(L("panel.open", "打开")) { openFolderPanel() }
                        }
                    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .textBackgroundColor))
                } else if model.displayedItems.isEmpty {
                    EmptyStateView(engine: engine, model: model, openPanel: openFolderPanel)
                }
            }
            if model.isBusy && model.deletionProgress == nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.statusMessage).font(.callout).lineLimit(2)
                    if model.isSearching || model.isLoadingCategory {
                        Button(L("button.cancel", "取消")) { model.cancelScan() }
                    }
                }
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
            if let progress = model.deletionProgress {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text(L("status.deleting", "正在删除…")).font(.headline)
                    Text(L("delete.progress", "已处理 %d / %d 项", progress.processed, progress.total))
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    ProgressView(value: Double(progress.processed), total: Double(max(1, progress.total)))
                        .frame(width: 220)
                    Button(progress.isStopping ? L("delete.stopping", "正在停止…") : L("delete.stop", "停止删除")) {
                        model.cancelDeletion()
                    }.disabled(progress.isStopping)
                    Text(L("delete.stopHint", "当前项目处理完成后停止，已删除的项目不会自动恢复。"))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
                .accessibilityIdentifier("delete.progress.overlay")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var activityBanners: some View {
        VStack(spacing: 0) {
            if model.isCategoryView, let category = model.categoryFilter {
                HStack(spacing: 8) {
                    let rule = engine.categoryScan.configuration.rule(for: category)
                    let defaultLabel = rule.usesCustomRoots
                        ? L("category.configuredScope", "扫描范围：%d 个指定目录", rule.paths.count)
                        : L("category.defaultScope", "扫描范围：默认位置")
                    Button { categoryForScanSettings = category } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.badge.gearshape").foregroundStyle(.secondary)
                            Text(defaultLabel)
                                .font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .leafHelp(L("category.settings.open", "扫描设置…"))
                    .accessibilityLabel(defaultLabel + " · " + L("category.settings.open", "扫描设置…"))
                    .accessibilityIdentifier("category.scan.settings")
                    Spacer(minLength: 4)
                }.padding(8).background(.regularMaterial)
            }
            if let message = model.scanCompletenessMessage {
                HStack {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("scan.continue", "继续加载 / 深入扫描")) { model.expandScan() }
                        .disabled(!model.canExpandScan)
                }.padding(8).background(.regularMaterial)
            }
            if let outcome = model.lastTransferOutcome {
                FileTransferSummary(outcome: outcome, route: outcome.jobID == model.fileTransferJob?.id ? model.fileTransferJob?.routeDescription : nil,
                                    dismiss: { model.lastTransferOutcome = nil },
                                    openResult: model.openTransferResult, retry: model.retryFileTransfer)
            }
            if model.fileTransferProgress != nil, let job = model.fileTransferJob {
                FileTransferBanner(job: job, cancel: { model.cancelFileTransfer() })
            }
            if let progress = model.transferProgress {
                AndroidTransferBanner(progress: progress, cancel: androidTransferCancellation)
            }
            if let progress = model.archiveProgress {
                ArchiveProgressBanner(progress: progress, cancel: model.cancelArchiveExtraction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
