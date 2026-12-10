import AppKit
import SwiftUI

struct CleanupHubView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var model: BrowserModel
    @Binding var dialog: DialogKind?

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { heading; Spacer(minLength: 12); sectionPicker }
                    VStack(alignment: .leading, spacing: 10) { heading; sectionPicker }
                }.padding(.horizontal, 18).padding(.vertical, 12)
                Divider().opacity(0.6)
                if model.cleanupSection == .software {
                    SoftwareCleanupView(model: model, dialog: $dialog)
                } else {
                    StorageCleanupView(store: model.storageCleanup, model: model)
                }
            }.disabled(model.isCleaningStorage)
            if model.isStorageCleanupView && model.storageCleanup.isCleaning {
                CleanupProgressOverlay(completed: model.storageCleanup.cleaningIndex, total: model.storageCleanup.cleaningTotal,
                                       isStopping: model.storageCleanup.isStoppingCleanup, stop: model.storageCleanup.cancel)
            } else if model.isWeChatCleanupView && model.weChatCleanup.isCleaning {
                CleanupProgressOverlay(completed: model.weChatCleanup.cleaningCompleted, total: model.weChatCleanup.cleaningTotal,
                                       isStopping: model.weChatCleanup.isStoppingCleanup, stop: model.weChatCleanup.cancelCleaning)
            } else if model.isWeChatCleanupView && model.softwareCleanup.isCleaning {
                CleanupProgressOverlay(completed: model.softwareCleanup.cleaningIndex, total: model.softwareCleanup.cleaningTotal,
                                       isStopping: model.softwareCleanup.isStoppingCleanup, stop: model.softwareCleanup.cancel)
            }
        }.background(InterfaceStyle.canvas)
    }

    private var heading: some View {
        WorkspaceHeading(title: L("cleanup.title", "空间清理"), symbol: "internaldrive")
    }

    private var sectionPicker: some View {
        Picker(L("cleanup.section", "清理范围"), selection: Binding(
            get: { model.cleanupSection }, set: { model.selectCleanupSection($0) }
        )) {
            Text(L("cleanup.general", "通用清理")).tag(CleanupSection.general)
            Text(L("software.title", "软件清理")).tag(CleanupSection.software)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 260).disabled(model.isCleaningStorage)
    }

}

/// Covers only the active cleanup page; other tabs and the window remain usable.
struct CleanupProgressOverlay: View {
    let completed: Int
    let total: Int
    let isStopping: Bool
    let stop: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(L("cleanup.cleaningTitle", "正在清理…")).font(.headline)
            Text(L("cleanup.cleaningProgress", "已处理 %d / %d 项", completed, total))
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            ProgressView(value: Double(min(completed, total)), total: Double(max(1, total)))
                .frame(maxWidth: 260)
            Text(L("cleanup.cleaningDetail", "正在检查文件状态并移到废纸篓。"))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(isStopping ? L("cleanup.stopping", "正在停止…") : L("cleanup.stop", "停止清理"), action: stop)
                .disabled(isStopping)
            Text(L("cleanup.stopHint", "当前项目处理完成后停止，已移到废纸篓的文件不会自动恢复。"))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .accessibilityIdentifier("cleanup.progress.overlay")
    }
}

/// Keep the outcome visible without interrupting navigation or hiding failures.
struct CleanupMessageBanner: View {
    let message: String
    let showsDetails: Bool
    let showDetails: () -> Void
    let dismiss: () -> Void

    private var summary: String { message.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? message }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "info.circle").foregroundStyle(Color.accentColor)
            Text(summary).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if !showsDetails {
                Button(L("cleanup.resultDetails", "查看详情"), action: showDetails)
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
            }
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .leafHelp(L("button.close", "关闭"))
                .accessibilityLabel(L("cleanup.dismissResult", "关闭清理结果"))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("cleanup.result.banner")
    }
}

struct CleanupSelectionActions: View {
    let canSelectPage: Bool
    @Binding var selection: Set<String>
    let selectPage: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(L("cleanup.selectPage", "全选本页"), action: selectPage)
                .disabled(!canSelectPage)
            if !selection.isEmpty {
                Button(L("cleanup.clearSelection", "清除选择")) { selection = [] }
            }
        }.buttonStyle(.link)
    }
}

struct SoftwareCleanupView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var model: BrowserModel
    @ObservedObject var store: StorageCleanupModel
    @Binding var dialog: DialogKind?
    @State private var showsAnalysis = false

    init(model: BrowserModel, dialog: Binding<DialogKind?>) {
        self.model = model; self.store = model.softwareCleanup; self._dialog = dialog
    }

    private var showsAppData: Bool { store.selectedSoftwareID != "wechat" && !store.isBaidu }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.isRestoringSoftware {
                ProgressView(L("software.finding", "正在查找软件…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 12) {
                    Picker(L("software.select", "选择软件"), selection: Binding(
                        get: { store.selectedSoftwareID }, set: { model.selectCleanupSoftware($0) }
                    )) {
                        ForEach(store.softwareChoices) { Text($0.title).tag($0.id) }
                    }.labelsHidden().frame(maxWidth: 220)
                    if store.isQQ {
                        Picker(L("qq.view", "QQ 文件类别"), selection: Binding(
                            get: { store.showsQQReceivedFiles }, set: { store.setShowsQQReceivedFiles($0) }
                        )) {
                            Text(L("qq.received", "接收文件")).tag(true)
                            Text(L("qq.cleanup", "缓存与日志")).tag(false)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    Spacer(minLength: 8)
                    SoftwareAnalysisButton(analysis: store.analysis) { showsAnalysis = true }
                    if store.isDiscoveringSoftware {
                        ProgressView().controlSize(.small)
                            .leafHelp(L("software.finding", "正在查找软件…"))
                            .accessibilityLabel(L("software.finding", "正在查找软件…"))
                    }
                    if !store.isBaidu && !(store.isQQ && store.showsQQReceivedFiles) {
                        let refreshTitle = showsAppData ? L("software.refreshData", "重新扫描软件数据") : L("software.refresh", "刷新软件列表")
                        Button {
                            if showsAppData { store.refreshSelectedSoftware() }
                            else { store.refreshSoftwareChoices() }
                        } label: { Image(systemName: "arrow.clockwise") }
                            .leafHelp(refreshTitle).accessibilityLabel(refreshTitle)
                            .disabled(store.busy || store.isDiscoveringSoftware || store.isMeasuringSoftwareData)
                    }
                }
                .disabled(model.weChatCleanup.isCleaning || store.isCleaning)
                .padding(.horizontal, 16).padding(.vertical, 10)
                if showsAppData {
                    SoftwareDataOverview(store: store) { url in
                        if let manager = model.tabManager { manager.newTab(startDirectory: url) }
                        else { model.selectFolder(url) }
                    }
                    .id(store.selectedSoftwareID)
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
                Divider()
                if store.selectedSoftwareID == "wechat" {
                    WeChatCleanupView(model: model, dialog: $dialog)
                } else if store.isQQ && store.showsQQReceivedFiles {
                    QQReceivedFilesView(store: store, model: model)
                } else {
                    StorageCleanupView(store: store, model: model)
                }
            }
        }
        .background(InterfaceStyle.canvas)
        .onAppear { store.prepareSoftwarePage() }
        .sheet(isPresented: $showsAnalysis) {
            AllSoftwareAnalysisView(analysis: store.analysis, rescan: store.refreshSoftwareChoices, openFolder: { url in
                showsAnalysis = false
                DispatchQueue.main.async {
                    if let manager = model.tabManager { manager.newTab(startDirectory: url) }
                    else { model.selectFolder(url) }
                }
            }, locateFile: { url in
                showsAnalysis = false
                DispatchQueue.main.async { model.openContainingFolder(of: url) }
            })
        }
    }
}

struct WeChatCleanupView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var store: WeChatCleanupModel
    @ObservedObject var model: BrowserModel
    @Binding var dialog: DialogKind?
    @State private var selectionTable = CleanupSelectionTable()
    @State private var showAdvancedFilters = false
    @State private var showFolderPicker = false
    @State private var usageByMonth = false
    @State private var showScanDetails = false

    init(model: BrowserModel, dialog: Binding<DialogKind?>) {
        self.model = model
        self.store = model.weChatCleanup
        self._dialog = dialog
    }

    private var operationInProgress: Bool { store.isScanning || store.isCleaning || model.isBusy || model.archiveProgress != nil || model.fileTransferProgress != nil }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 560
            VStack(alignment: .leading, spacing: compact ? 6 : 12) {
                header
                if let message = store.message {
                    CleanupMessageBanner(message: message, showsDetails: showScanDetails,
                                         showDetails: { showScanDetails = true }, dismiss: { store.message = nil })
                }
                if showScanDetails {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Button { showScanDetails = false } label: {
                                Label(L("cleanup.backToResults", "返回清理"), systemImage: "chevron.left")
                            }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                            Text(L("wechat.scanDetails", "扫描详情与占用分布")).font(.headline)
                            Spacer()
                        }
                        Divider()
                        ScrollView { scanDetails.padding(.vertical, 4) }
                    }.padding(16).frame(maxHeight: .infinity).modifier(InsetSurface())
                } else {
                    if store.result.isPartial {
                        HStack {
                            Text(L("wechat.partialScan", "当前仅显示部分扫描结果，占用统计并非全部文件；可提高上限重新扫描。"))
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button(L("wechat.expandScan", "提高上限重新扫描")) { store.expandScan() }
                                .disabled(!store.canExpandScan)
                        }
                    }
                    filters
                    files.frame(minHeight: 100).modifier(InsetSurface())
                    footer
                }
            }
            .controlSize(compact ? .small : .regular)
            .padding(compact ? 10 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(InterfaceStyle.canvas)
        .onAppear { if !store.hasScanned && !store.waitsForAttachmentScan { store.scan() } }
        .sheet(isPresented: $showFolderPicker) {
            FolderPickerSheet(title: L("wechat.choose", "选择微信文件夹…"), onSelect: store.addFolder)
        }
        .alert(L("wechat.confirmTitle", "将所选附件移到废纸篓？"), isPresented: $store.confirmsTrash) {
            Button(L("action.moveToTrash", "移到废纸篓"), role: .destructive) { store.clean() }
            Button(L("button.cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("wechat.confirmMessage", "将清理 %d 个文件（%@）。这些附件可能无法在微信中再次打开。可从废纸篓恢复到原位置；建议先退出微信。", store.pendingTrashFiles.count,
                   FileItem.formatSize(store.pendingTrashFiles.reduce(0) { $0 + $1.size })))
        }
    }

    private var scanDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("wechat.explain", "扫描本机微信下载的聊天附件。清理后，对应附件可能无法在微信中打开；聊天数据库不会被清理。"))
                .font(.callout).foregroundStyle(.secondary)
            Text(L("wechat.usage.scope", "仅统计已扫描的本机附件，不包含聊天数据库；清理后自动更新。"))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("wechat.choose", "选择微信文件夹…")) { showScanDetails = false; showFolderPicker = true }
                    .disabled(operationInProgress)
                if let date = store.lastScanDate {
                    Text(L("wechat.lastScan", "最后扫描：%@", FileItem.formatDate(date)))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            roots
            usageAnalysis
            if store.isScanning { Text(store.scanProgress.currentPath).font(.caption).textSelection(.enabled) }
            if !store.result.inaccessible.isEmpty { accessHint }
            if let message = store.message, message.contains("\n") { Text(message).font(.caption).textSelection(.enabled) }
            if !model.statusMessage.isEmpty { Text(model.statusMessage).font(.caption).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var usageSummary: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("wechat.usage.total", "全部附件")).font(.callout.weight(.medium)).foregroundStyle(WorkspaceAppearance.ink)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(store.isScanning || store.hasScanned ? FileItem.formatSize(store.isScanning ? store.scanProgress.bytes : store.totalSize) : "—")
                    .font(.system(size: 27, weight: .semibold, design: .rounded))
                if !store.activeFilters.isEmpty {
                    Text(L("wechat.usage.filtered", "当前筛选") + "  " + L("cleanup.resultCount", "%d 项 / %@", store.matchingCount, FileItem.formatSize(store.matchingSize)))
                        .font(.caption).foregroundStyle(.secondary)
                } else if store.isScanning || store.hasScanned {
                    Text(L("shelf.items", "%d 项", store.isScanning ? store.scanProgress.files : store.result.files.count))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.monospacedDigit()
        }
    }

    private var usageAnalysis: some View {
        DisclosureGroup(L("wechat.usage.analysis", "占用分布（当前筛选）")) {
            VStack(alignment: .leading, spacing: 8) {
                Picker(L("wechat.usage.group", "分组"), selection: $usageByMonth) {
                    Text(L("inspector.type", "类型")).tag(false)
                    Text(L("wechat.month", "月份")).tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 240)
                let buckets = store.usageBuckets(byMonth: usageByMonth)
                let total = max(1, buckets.reduce(Int64(0)) { $0 + $1.bytes })
                ForEach(buckets) { bucket in
                    Button {
                        if usageByMonth { store.month = bucket.id } else { store.kind = bucket.id }
                    } label: {
                        HStack {
                            Text(bucket.title).frame(width: 110, alignment: .leading)
                            ProgressView(value: Double(bucket.bytes), total: Double(total))
                            Text(L("wechat.usage.bucket", "%@ · %d 项", FileItem.formatSize(bucket.bytes), bucket.count))
                                .monospacedDigit().frame(width: 150, alignment: .trailing)
                        }.font(.caption)
                    }.buttonStyle(.plain).leafHelp(L("wechat.usage.filter", "点击筛选此分组"))
                }
            }.padding(.top, 6).disabled(operationInProgress)
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { usageSummary; Spacer(minLength: 8); scanActions }
            VStack(alignment: .leading, spacing: 8) { usageSummary; scanActions }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(WorkspaceAppearance.ink.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }

    private var attachmentEmptyTitle: String {
        if store.isScanning { return L("wechat.scanning", "正在扫描微信附件…") }
        if !store.hasScanned { return L("wechat.startHint", "扫描后可浏览本机已下载的微信附件") }
        if store.result.files.isEmpty {
            return store.result.inaccessible.isEmpty ? L("wechat.noDownloads", "尚未找到已下载的附件")
                : L("wechat.noAccess", "部分微信目录无法读取，请查看扫描详情")
        }
        return L("wechat.noMatch", "没有符合筛选条件的文件。")
    }

    private var scanActions: some View {
        HStack(spacing: 8) {
            Button { showScanDetails.toggle() } label: { Image(systemName: "ellipsis.circle") }
                .leafHelp(L("wechat.scanDetails", "扫描详情与占用分布"))
                .accessibilityLabel(L("wechat.scanDetails", "扫描详情与占用分布"))
            if operationInProgress { ProgressView().controlSize(.small) }
            if store.isScanning { Button(L("button.cancel", "取消")) { store.cancelScan() } }
            else {
                Button { store.scan() } label: {
                    Label(store.hasScanned ? L("appData.rescan", "重新扫描") : L("wechat.startScan", "扫描微信附件"), systemImage: "arrow.clockwise")
                }.buttonStyle(.borderedProminent).controlSize(.large).tint(WorkspaceAppearance.ink)
                    .disabled(operationInProgress)
            }
        }.fixedSize(horizontal: true, vertical: false)
    }

    private var roots: some View {
        DisclosureGroup(L("wechat.sources", "扫描位置（%d 个自动发现，%d 个手动添加）",
                          store.result.roots.filter { !store.customRoots.contains($0) }.count, store.customRoots.count)) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(store.result.roots.filter { !store.customRoots.contains($0) }, id: \.path) { root in
                        Text(root.path).font(.caption).textSelection(.enabled)
                    }
                    ForEach(store.customRoots, id: \.path) { root in
                        HStack {
                            Text(root.path).font(.caption).textSelection(.enabled)
                            Spacer()
                            Button(L("settings.folders.remove", "从列表移除")) { store.removeFolder(root) }
                                .disabled(operationInProgress)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 85)
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(L("wechat.search", "按文件名筛选"), text: $store.search)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 100)
                Button {
                    showAdvancedFilters.toggle()
                } label: {
                    Label(L("cleanup.filters", "筛选"),
                          systemImage: "line.3.horizontal.decrease.circle")
                }
                .popover(isPresented: $showAdvancedFilters, arrowEdge: .bottom) { advancedFilters }
                .leafHelp(L("wechat.filters.advancedHint", "按账号、月份、来源、大小和修改时间筛选"))
            }
            if !store.activeFilters.isEmpty {
                HStack(spacing: 8) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(store.activeFilters) { filter in
                                ActiveFilterChip(title: store.filterTitle(filter)) { store.clearFilter(filter) }
                            }
                        }
                    }.scrollIndicators(.hidden).frame(height: 28)
                    Button(L("wechat.filters.reset", "重置筛选")) { store.resetFilters() }
                }.font(.caption)
            }
        }.disabled(operationInProgress)
    }

    private var advancedFilters: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("cleanup.filters", "筛选")).font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text(L("inspector.type", "类型"))
                    Picker(L("inspector.type", "类型"), selection: $store.kind) {
                        Text(L("wechat.all", "全部类型")).tag("all")
                        ForEach(WeChatFileKind.allCases) { kind in Text(kind.title).tag(kind.rawValue) }
                    }.labelsHidden()
                }
                GridRow {
                    Text(L("wechat.account", "账号"))
                    Picker(L("wechat.account", "账号"), selection: $store.account) {
                        Text(L("wechat.allAccounts", "全部账号")).tag("all")
                        ForEach(store.accounts, id: \.self) { account in
                            Text(account == "custom" ? L("wechat.customAccount", "其它 / 自定义位置") : account).tag(account)
                        }
                    }.labelsHidden()
                }
                GridRow {
                    Text(L("wechat.month", "月份"))
                    Picker(L("wechat.month", "月份"), selection: $store.month) {
                        Text(L("wechat.allMonths", "全部月份")).tag("all")
                        ForEach(store.months, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden()
                }
                GridRow {
                    Text(L("wechat.source", "来源"))
                    Picker(L("wechat.source", "来源"), selection: $store.source) {
                        Text(L("wechat.allSources", "全部来源")).tag("all")
                        Text(L("wechat.attachments", "聊天附件")).tag("attachment")
                        Text(L("wechat.caches", "缓存 / 缩略图")).tag("cache")
                    }.labelsHidden()
                }
                GridRow {
                    Text(L("wechat.minimumSize", "最小大小"))
                    Picker(L("wechat.minimumSize", "最小大小"), selection: $store.minimumMB) {
                        Text(L("wechat.anySize", "不限大小")).tag(0)
                        Text("10 MB").tag(10)
                        Text("100 MB").tag(100)
                        Text("1 GB").tag(1024)
                    }.labelsHidden()
                }
                GridRow {
                    Text(L("wechat.age", "修改时间"))
                    Picker(L("wechat.age", "修改时间"), selection: $store.olderThanDays) {
                        Text(L("wechat.anyTime", "不限时间")).tag(0)
                        ForEach([30, 90, 180], id: \.self) { days in
                            Text(L("wechat.days", "%d 天以前", days)).tag(days)
                        }
                    }.labelsHidden()
                }
            }
            HStack {
                Button(L("wechat.filters.reset", "重置筛选")) { store.resetFilters() }
                    .disabled(store.activeFilters.isEmpty)
                Spacer()
                Button(L("button.done", "完成")) { showAdvancedFilters = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 340).disabled(operationInProgress)
    }

    private var sortOrder: Binding<[KeyPathComparator<WeChatFile>]> {
        Binding(
            get: { [WeChatSortOrderBridge.comparator(for: store.sortState.field,
                                                    ascending: store.sortState.ascending)] },
            set: { value in
                guard let first = value.first, let field = WeChatSortOrderBridge.field(for: first) else { return }
                // 一次写入：模型内部合并为单个状态，只重算一次
                store.setSort(field: field, ascending: first.order == .forward)
            }
        )
    }

    private var accessHint: some View {
        HStack(alignment: .top) {
            Image(systemName: "lock.shield").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("wechat.access", "部分目录无法读取，结果可能不完整。可授予 LeafFiles 完整磁盘访问权限后重新扫描，或手动选择微信文件夹。"))
                    .font(.caption)
                DisclosureGroup(L("wechat.unreadable", "查看无法读取的位置")) {
                    ScrollView { Text(store.result.inaccessible.joined(separator: "\n")).font(.caption2).textSelection(.enabled) }
                        .frame(maxHeight: 65)
                }
            }
            Button(L("appData.openSettings", "打开系统设置")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(8)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var files: some View {
        let page = CleanupPageSelection(store.pagedFiles)
        return Table(of: WeChatFile.self, selection: page.binding(to: $store.selection, table: selectionTable, rows: { store.pagedFiles }), sortOrder: sortOrder) {
            TableColumn(L("column.name", "名称"), value: \WeChatFile.name, comparator: .localizedStandard) { file in
                let category = FileCategory(rawValue: file.kind.rawValue) ?? .other
                HStack(spacing: 8) {
                    WorkspaceFileGlyph(symbol: category.symbol, color: Color(nsColor: category.tint))
                    Text(file.url.lastPathComponent).lineLimit(1).leafHelp(file.url.path)
                }
            }.width(min: 140, ideal: 240)
            TableColumn(L("inspector.type", "类型"), value: \WeChatFile.typeDescription, comparator: .localizedStandard) { file in Text(file.kind.title) }.width(min: 65, ideal: 85)
            TableColumn(L("column.size", "大小"), value: \WeChatFile.size) { file in Text(FileItem.formatSize(file.size)) }.width(min: 70, ideal: 90)
            TableColumn(L("column.modified", "修改日期"), value: \WeChatFile.modified) { file in Text(FileItem.formatDate(file.modified)) }.width(min: 120, ideal: 140)
            TableColumn(L("wechat.location", "所在目录"), value: \WeChatFile.parentPath, comparator: .localizedStandard) { file in
                Button { model.openContainingFolder(of: file.url) } label: {
                    Text(FileSystemService.abbreviate(file.url.deletingLastPathComponent())).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
                .buttonStyle(.link)
                .leafHelp(L("action.openContainingFolder", "打开所在文件夹") + "\n" + file.url.deletingLastPathComponent().path)
            }.width(min: 150, ideal: 240)
        } rows: {
            ForEach(store.pagedFiles) { file in
                TableRow(file)
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .environment(\.defaultMinListRowHeight, 34)
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty, let file = store.pagedFiles.first(where: { ids.contains($0.id) }) {
                let _ = store.selectForContextMenu(ids)
                FileItemContextMenu(engine: model.engine, model: model, dialog: $dialog,
                                    item: FileItem(weChatFile: file))
            } else {
                Button(L("appData.rescan", "重新扫描")) { store.scan() }
                Button(L("cleanup.selectPage", "全选本页")) { store.selectAll() }
                    .disabled(!canSelectPage || operationInProgress)
            }
        }
        .onDeleteCommand { model.deleteSelection() }
        .background(
            TableDoubleClickInstaller { table in
                selectionTable.view = table
                TableColumnPreferences.install(on: table, kind: "wechat")
                TableDiagnostics.installDoubleClick(on: table, afterClick: { table in
                    CleanupPageSelection.finishClick(in: table, rows: store.pagedFiles, selection: $store.selection)
                }) { row in
                    guard !operationInProgress, let item = store.itemForActivation(at: row) else { return }
                    model.activate(item)
                }
            }.frame(width: 0, height: 0)
        )
        .frame(minHeight: 0, maxHeight: .infinity)
        .layoutPriority(-1)
        .disabled(operationInProgress)
        .overlay {
            if store.matchingCount == 0 {
                VStack(spacing: 0) {
                    InterfaceStateView(symbol: "bubble.left.and.bubble.right",
                        title: attachmentEmptyTitle,
                        detail: store.hasScanned && store.result.files.isEmpty && !store.isScanning ? L("wechat.empty", "未发现可清理的附件。可手动选择微信数据目录；无法读取的位置请检查访问权限。") : "",
                        loading: store.isScanning)
                    if !store.activeFilters.isEmpty && !operationInProgress {
                        Button(L("wechat.filters.reset", "重置筛选")) { store.resetFilters() }.padding(.bottom, 20)
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.6)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { selectionSummary; selectionActions; Spacer(minLength: 8); pageActions; trashAction }
                VStack(alignment: .leading, spacing: 8) {
                    HStack { selectionSummary; selectionActions; Spacer(); pageActions }
                    HStack { Spacer(); trashAction }
                }
            }
        }
    }

    private var selectionSummary: some View {
        Text(L("cleanup.selectionSummary", "已选 %d 项 · %@", store.selectedCount, FileItem.formatSize(store.selectedSize)))
            .font(.caption.weight(.medium)).monospacedDigit().fixedSize()
    }

    @ViewBuilder
    private var pageActions: some View {
        if store.matchingCount > WeChatCleanupModel.pageSize {
            HStack(spacing: 8) {
                Button { store.goToPage(store.page - 1) } label: { Image(systemName: "chevron.left") }
                    .leafHelp(L("wechat.pagePrev", "上一页")).disabled(!store.canGoPrevious || operationInProgress)
                Text(L("wechat.page", "第 %d / %d 页", store.page + 1, store.pageCount))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Button { store.goToPage(store.page + 1) } label: { Image(systemName: "chevron.right") }
                    .leafHelp(L("wechat.pageNext", "下一页")).disabled(!store.canGoNext || operationInProgress)
            }
        }
    }

    private var canSelectPage: Bool {
        store.selectedCount < store.pagedFiles.count
    }

    private var selectionActions: some View {
        CleanupSelectionActions(canSelectPage: canSelectPage, selection: $store.selection, selectPage: store.selectAll)
            .disabled(operationInProgress)
    }

    private var trashAction: some View {
        Button(role: .destructive) { store.requestTrash() } label: {
            Label(L("action.moveToTrash", "移到废纸篓"), systemImage: "trash")
        }.buttonStyle(TrashActionStyle()).disabled(store.selectedCount == 0 || operationInProgress)
    }
}
