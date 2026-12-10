import AppKit
import SwiftUI

final class CleanupSelectionTable {
    weak var view: NSTableView?

    var isEditingSelection: Bool {
        guard let view, let event = NSApp.currentEvent, event.window === view.window else { return false }
        switch event.type {
        case .keyDown, .keyUp:
            return view.window?.firstResponder === view
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged:
            return view.visibleRect.contains(view.convert(event.locationInWindow, from: nil))
        default:
            return false
        }
    }
}

extension CleanupPageSelection {
    func binding<Row: Identifiable>(to selection: Binding<Set<String>>, table: CleanupSelectionTable,
                                    rows: @escaping () -> [Row]) -> Binding<Set<String>> where Row.ID == String {
        Binding(
            get: { visible(in: selection.wrappedValue) },
            set: { ids in
                let extending = NSApp.currentEvent?.modifierFlags.contains(.command) == true
                guard let updated = updating(selection.wrappedValue, to: ids) else { return }
                if !extending, table.isEditingSelection, let view = table.view {
                    let actual = Self.selectedIDs(in: view, rows: rows())
                    if selection.wrappedValue != actual { selection.wrappedValue = actual }
                } else {
                    selection.wrappedValue = updated
                }
            }
        )
    }

    private static func selectedIDs<Row: Identifiable>(in table: NSTableView, rows: [Row]) -> Set<String> where Row.ID == String {
        Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
    }

    // SwiftUI may include unrealized rows or report an empty set during a click.
    // AppKit sends the table's action after it has finalized the actual row selection.
    static func finishClick<Row: Identifiable>(in table: NSTableView, rows: [Row],
                                                selection: Binding<Set<String>>) where Row.ID == String {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown,
              !event.modifierFlags.contains(.command), !event.modifierFlags.contains(.control),
              table.clickedRow >= 0 else { return }
        let ids = selectedIDs(in: table, rows: rows)
        if selection.wrappedValue != ids { selection.wrappedValue = ids }
    }
}

struct StorageCleanupView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var store: StorageCleanupModel
    @ObservedObject var model: BrowserModel
    @State private var selectionTable = CleanupSelectionTable()
    @State private var showsDetails = false
    @State private var showsSettings = false
    @State private var settingsPage = 0
    @State private var showsFolderPicker = false
    @State private var showsFilters = false
    @State private var capacity: VolumeCapacity?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 560
            VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                header(compact: compact)
                if let message = store.message, !showsFolderPicker {
                    CleanupMessageBanner(message: message, showsDetails: showsDetails,
                                         showDetails: { showsDetails = true }, dismiss: store.dismissMessage)
                }
                if showsDetails {
                    details.frame(minHeight: 80, maxHeight: .infinity)
                } else if !store.hasScanned && !store.isScanning {
                    scanScopeOverview(width: geometry.size.width - (compact ? 20 : 32))
                } else {
                    if store.hasScanned && !store.result.files.isEmpty { categoryFilters }
                    filters
                    resultsContent.frame(minHeight: 80, maxHeight: .infinity)
                    footer
                }
            }
            .padding(compact ? 10 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .controlSize(compact ? .small : .regular)
        }
        .background(InterfaceStyle.canvas)
        .task(id: store.configuration.home) {
            let home = store.configuration.home
            let value = await Task.detached(priority: .utility) { VolumeCapacity.read(home) }.value
            if !Task.isCancelled { capacity = value }
        }
        .sheet(isPresented: $showsSettings) {
            settings
                .sheet(isPresented: $showsFolderPicker) {
                    FolderPickerSheet(initialDirectory: (store.isBaidu ? store.downloadFolder : store.largeFolder) ?? FileSystemService.realHomeDirectory(),
                                      title: store.folderPickerTitle) { url in
                        store.chooseFolder(url) ? nil : store.message
                    }
                }
        }
        .onChange(of: store.selectedSoftwareID) { _ in
            showsSettings = false
            showsFolderPicker = false
            showsDetails = false
            showsFilters = false
            settingsPage = 0
        }
        .alert(L("cleanup.confirm", "将所选文件移到废纸篓？"), isPresented: $store.confirmsTrash) {
            Button(L("action.moveToTrash", "移到废纸篓"), role: .destructive) { store.clean() }
            Button(L("button.cancel", "取消"), role: .cancel) {}
        } message: {
            Text(store.isBaidu ? L("software.baiduConfirm", "共 %d 项（%@）。下载文件是个人资料，请核对后再清理；请先退出百度网盘。执行前会复查文件身份与占用状态。", store.pendingFiles.count,
                   FileItem.formatSize(store.pendingFiles.reduce(0) { $0 + $1.size })) : store.softwareMode ? L("software.confirm", "共 %d 项（%@），仅限当前软件的缓存和日志。执行前会复查文件身份、应用运行及占用状态。", store.pendingFiles.count,
                   FileItem.formatSize(store.pendingFiles.reduce(0) { $0 + $1.size })) : L("cleanup.confirmDetail", "共 %d 项（%@）。附件、下载文件、安装包和大文件可能是你需要保留的资料，请先核对。执行前会复查文件身份、应用运行及占用状态。", store.pendingFiles.count,
                   FileItem.formatSize(store.pendingFiles.reduce(0) { $0 + $1.size })))
        }
    }
    private var candidateBytes: Int64 { store.display.kindBytes.values.reduce(0, +) }

    private var largestKind: StorageCleanupKind? {
        guard candidateBytes > 0 else { return nil }
        return store.availableKinds.max { (store.display.kindBytes[$0.rawValue] ?? 0) < (store.display.kindBytes[$1.rawValue] ?? 0) }
    }

    private func header(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: compact ? 12 : 18) {
                    usageRing(compact: compact)
                    headerTitle
                    Spacer(minLength: 10)
                    scanActions
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) { usageRing(compact: true); headerTitle }
                    scanActions
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 15 : 22).padding(.vertical, compact ? 10 : 17)
            .background(LinearGradient(colors: colorScheme == .dark
                ? [Color(red: 0.07, green: 0.16, blue: 0.26), Color(red: 0.06, green: 0.12, blue: 0.19)]
                : [Color(red: 0.07, green: 0.23, blue: 0.39), Color(red: 0.11, green: 0.33, blue: 0.54)],
                startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 15))
            if store.scanNeedsRefresh {
                Label(L("cleanup.rescanNeeded", "扫描设置已更改，请重新扫描后再清理。"), systemImage: "arrow.clockwise.circle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if store.result.cancelled || store.result.limited || !store.result.inaccessible.isEmpty {
                Label(store.result.cancelled ? L("cleanup.cancelled", "已取消，结果不完整。") : L("cleanup.partial", "扫描有上限或部分目录无法读取，结果不完整。可在扫描设置中选择单一类别缩小范围。"), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func usageRing(compact: Bool) -> some View {
        ZStack {
            Canvas { context, size in
                let line: CGFloat = compact ? 5 : 7
                let radius = (min(size.width, size.height) - line) / 2
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                var start = -90.0
                func arc(_ fraction: Double, color: Color) {
                    guard fraction > 0 else { return }
                    let end = start + 360 * fraction
                    var path = Path()
                    path.addArc(center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
                    context.stroke(path, with: .color(color), lineWidth: line)
                    start = end
                }
                arc(1, color: .white.opacity(0.17))
                start = -90
                if store.hasScanned, candidateBytes > 0 {
                    for kind in store.availableKinds {
                        arc(Double(store.display.kindBytes[kind.rawValue] ?? 0) / Double(candidateBytes), color: categoryColor(kind))
                    }
                } else if !store.hasScanned, let capacity, capacity.total > 0 {
                    arc(Double(capacity.free) / Double(capacity.total), color: Color(red: 0.57, green: 0.79, blue: 1))
                }
            }
            Image(systemName: store.hasScanned ? "doc.on.doc" : "internaldrive")
                .font(.system(size: compact ? 17 : 22, weight: .medium)).foregroundStyle(.white)
        }
        .frame(width: compact ? 43 : 64, height: compact ? 43 : 64)
        .accessibilityHidden(true)
    }

    private var headerTitle: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(store.hasScanned ? L("cleanup.candidateSize", "候选文件大小") : L("cleanup.volumeFree", "所在磁盘可用空间"))
                .font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.88))
            Text(store.hasScanned ? FileItem.formatSize(candidateBytes) : capacity.map { FileItem.formatSize($0.free) } ?? "—")
                .font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(.white).monospacedDigit()
            HStack(spacing: 6) {
                if store.hasScanned {
                    Text(L("cleanup.candidateCount", "%d 项 · 不会自动删除", store.result.files.count))
                    if let largestKind {
                        let share = Double(store.display.kindBytes[largestKind.rawValue] ?? 0) / Double(candidateBytes)
                        Text("·").accessibilityHidden(true)
                        Text(largestKind.title + " " + share.formatted(.percent.precision(.fractionLength(0...1))))
                    }
                } else if let capacity {
                    Text(L("cleanup.volumeUsage", "已用 %@ / 共 %@", FileItem.formatSize(capacity.total - capacity.free), FileItem.formatSize(capacity.total)))
                }
            }.font(.caption).foregroundStyle(.white.opacity(0.84))
        }
    }

    private var scanActions: some View {
        HStack(spacing: 8) {
            Button { showsSettings = true } label: {
                Label(L("cleanup.settings", "扫描设置"), systemImage: "slider.horizontal.3")
                    .padding(.horizontal, 9).frame(height: 29)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.4)).allowsHitTesting(false))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(store.busy)
            Menu {
                Button {
                    DispatchQueue.main.async { showsDetails = true }
                } label: {
                    Label(L("cleanup.details", "扫描详情 / 忽略 / 历史"), systemImage: "info.circle")
                }
                if store.softwareMode {
                    Divider()
                    Button {
                        store.refreshSoftwareChoices()
                    } label: {
                        Label(L("software.refresh", "刷新软件列表"), systemImage: "arrow.clockwise")
                    }.disabled(store.busy)
                }
            } label: {
                Label(L("cleanup.detailShort", "详情"), systemImage: "list.bullet")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .leafHelp(L("cleanup.options", "清理选项"))
            .accessibilityLabel(L("cleanup.options", "清理选项"))
            if store.busy {
                ProgressView().controlSize(.small)
                Button(L("button.cancel", "取消")) { store.cancel() }
            } else {
                Button {
                    if store.softwareMode { store.refreshSelectedSoftware() } else { store.scan() }
                } label: {
                    Label(store.hasScanned ? L("appData.rescan", "重新扫描") : L("cleanup.scan", "开始扫描"), systemImage: "arrow.clockwise")
                }.buttonStyle(.borderedProminent).controlSize(.large).tint(WorkspaceAppearance.ink)
            }
        }.fixedSize(horizontal: true, vertical: false).environment(\.colorScheme, .dark)
    }
    private func scanSettingRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.subheadline)
            Spacer(minLength: 12)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingsNavigationItem(_ page: Int, title: String, icon: String) -> some View {
        let selected = settingsPage == page
        return Button { settingsPage = page } label: {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 12).frame(height: 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var settings: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("cleanup.settings", "扫描设置")).font(.headline)
                Spacer()
                Button(L("button.done", "完成")) { showsSettings = false }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 3) {
                    settingsNavigationItem(0, title: L("cleanup.settings.scopeTab", "扫描范围"), icon: "folder.badge.gearshape")
                    settingsNavigationItem(1, title: L("cleanup.settings.rulesTab", "清理规则"), icon: "slider.horizontal.3")
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 18).frame(width: 190)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Color(nsColor: .controlBackgroundColor))
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(settingsPage == 0 ? L("cleanup.settings.scopeTab", "扫描范围") : L("cleanup.settings.rulesTab", "清理规则"))
                            .font(.headline).padding(.bottom, 10)
                        Divider()
                        if settingsPage == 0 {
                            scanSettingRow(L("cleanup.scanScope", "本次扫描")) { scopeSetting }
                                .padding(.vertical, 10)
                            if !store.softwareMode || store.isBaidu {
                                Divider()
                                folderSettings.padding(.vertical, 10)
                            }
                        } else {
                            scanSettingRow(store.softwareMode ? L("software.age", "缓存 / 日志保留") : L("cleanup.age", "缓存 / 日志 / 安装包保留")) { ageSetting }
                                .padding(.vertical, 10)
                            if !store.softwareMode {
                                Divider()
                                scanSettingRow(L("cleanup.threshold", "大文件至少")) { thresholdSetting }
                                    .padding(.vertical, 10)
                            }
                        }
                        if store.scanNeedsRefresh {
                            Label(L("cleanup.rescanNeeded.short", "重新扫描后生效"), systemImage: "arrow.clockwise")
                                .font(.caption).foregroundStyle(.orange).padding(.top, 6)
                        }
                    }
                    .disabled(store.busy)
                    .padding(.horizontal, 28).padding(.vertical, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 720, height: 440)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var scopeSetting: some View {
        Picker(L("cleanup.scanScope", "本次扫描"), selection: $store.scanScope) {
            Text(L("wechat.all", "全部类型")).tag("all")
            ForEach(store.availableKinds) { Text($0.title).tag($0.rawValue) }
        }.labelsHidden().fixedSize()
    }

    private var ageSetting: some View {
        Picker(store.softwareMode ? L("software.age", "缓存 / 日志保留") : L("cleanup.age", "缓存 / 日志 / 安装包保留"), selection: $store.minimumAgeDays) {
            Text(L("cleanup.age0", "不限时间")).tag(0)
            Text(L("cleanup.age7", "最近 7 天不清理")).tag(7)
            Text(L("cleanup.age30", "最近 30 天不清理")).tag(30)
        }.labelsHidden().fixedSize()
    }

    private var thresholdSetting: some View {
        Picker(L("cleanup.threshold", "大文件至少"), selection: $store.minimumLargeMB) {
            Text("100 MB").tag(100); Text("500 MB").tag(500); Text("1 GB").tag(1024)
        }.labelsHidden().fixedSize()
    }

    private var folderSettings: some View {
        let custom = store.isBaidu ? store.downloadFolder != nil : store.largeFolder != nil
        let path = store.isBaidu ? store.downloadScopeDescription : (store.largeFolder?.path ?? L("cleanup.defaultFolders.short", "下载、桌面、文稿、影片、图片和音乐"))
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(store.isBaidu ? L("cleanup.downloadLocation", "下载目录") : L("cleanup.largeFileLocation", "大文件扫描目录"))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button(L("cleanup.chooseLocation", "选择…")) { showsFolderPicker = true }
                    .leafHelp(store.folderPickerTitle)
                if custom {
                    Button(L("cleanup.restoreLocation", "恢复默认")) {
                        if store.isBaidu { store.useDefaultDownloadFolders() } else { store.useDefaultFolders() }
                    }
                }
            }
            Text(path).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if !store.softwareMode {
                Text(L("cleanup.locationHint", "自选目录须位于个人文件夹内，不能选择 Library。"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
    private func scanScopeOverview(width: CGFloat) -> some View {
        let columnCount = min(3, max(1, Int(width / 240)))
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: columnCount)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("cleanup.settings.scopeTab", "扫描范围")).font(.headline)
                    Spacer()
                    Button { store.scanScope = "all" } label: {
                        Label(L("wechat.all", "全部类型"), systemImage: store.scanScope == "all" ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.plain).font(.callout).foregroundStyle(WorkspaceAppearance.ink)
                    .accessibilityAddTraits(store.scanScope == "all" ? .isSelected : [])
                    .accessibilityIdentifier("cleanup.scope.all")
                }
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(store.availableKinds) { kind in
                        let chosen = store.scanScope == kind.rawValue
                        Button { store.scanScope = kind.rawValue } label: {
                            HStack(spacing: 11) {
                                Image(systemName: categorySymbol(kind)).font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(categoryColor(kind)).frame(width: 38, height: 38)
                                    .background(categoryColor(kind).opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(kind.title).font(.body.weight(.semibold))
                                    Text(scanRule(for: kind)).font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(2).truncationMode(.middle)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(chosen ? WorkspaceAppearance.ink : InterfaceStyle.border)
                                    .accessibilityHidden(true)
                            }
                            .padding(14).frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
                            .background(chosen ? WorkspaceAppearance.ink.opacity(0.085) : InterfaceStyle.surface, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(chosen ? WorkspaceAppearance.ink : InterfaceStyle.border.opacity(0.55)).allowsHitTesting(false))
                            .contentShape(RoundedRectangle(cornerRadius: 11))
                        }
                        .buttonStyle(.plain)
                        .leafHelp(L("cleanup.onlyKind", "仅扫描%@", kind.title))
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .accessibilityIdentifier("cleanup.scope." + kind.rawValue)
                    }
                }
            }.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func scanRule(for kind: StorageCleanupKind) -> String {
        switch kind {
        case .largeFile: return L("cleanup.largeFrom", "%d MB 及以上", store.minimumLargeMB)
        case .download: return L("cleanup.cloudDownloads", "百度网盘的本地下载目录")
        case .wechatAttachment: return L("cleanup.localAttachments", "本机已下载的微信附件")
        case .cache, .log, .installer:
            return store.minimumAgeDays == 0 ? L("cleanup.age0", "不限时间")
                : L("cleanup.ageRule", "保留最近 %d 天的文件", store.minimumAgeDays)
        }
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                resultCount
                Spacer(minLength: 4)
                filterSearch.frame(minWidth: 135, maxWidth: 260)
                filterControls.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) { resultCount; HStack { filterSearch; filterControls } }
        }.disabled(store.busy)
    }

    private var resultCount: some View {
        HStack(spacing: 8) {
            Text(L("cleanup.filesTitle", "候选文件")).font(.headline)
            if hasFilters {
                Text(L("cleanup.resultCount", "%d 项 / %@", store.display.filtered.count, FileItem.formatSize(store.display.bytes)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var hasFilters: Bool { !store.search.isEmpty || store.category != "all" || store.owner != "all" }
    private func resetFilters() { store.search = ""; store.category = "all"; store.owner = "all" }

    private var filterSearch: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("cleanup.search", "按文件名或路径筛选"), text: $store.search).textFieldStyle(.plain)
        }
        .padding(.horizontal, 9).padding(.vertical, 6).modifier(InsetSurface(radius: 6))
    }

    private var filterControls: some View {
        HStack(spacing: 8) {
            Button { showsFilters.toggle() } label: {
                Label(L("cleanup.filters", "筛选"), systemImage: "line.3.horizontal.decrease.circle")
            }
            .popover(isPresented: $showsFilters) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("cleanup.filters", "筛选")).font(.headline)
                    filterPickers
                    HStack {
                        Button(L("wechat.filters.reset", "重置筛选")) { resetFilters() }.disabled(!hasFilters)
                        Spacer()
                        Button(L("button.done", "完成")) { showsFilters = false }
                    }
                }.padding(16).frame(width: 300)
            }
            Picker(L("wechat.sort", "排序"), selection: $store.sort) {
                Text(L("sort.size", "按大小")).tag("size")
                Text(L("sort.name", "按名称")).tag("name")
                Text(L("cleanup.oldest", "最早修改优先")).tag("date")
            }.labelsHidden().frame(width: 135)
        }
    }

    private var filterPickers: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(L("inspector.type", "类型"), selection: $store.category) {
                Text(L("wechat.all", "全部类型")).tag("all")
                ForEach(visibleCategoryKinds) { Text($0.title).tag($0.rawValue) }
            }
            Picker(L("cleanup.owner", "应用 / 来源"), selection: $store.owner) {
                Text(L("cleanup.allOwners", "全部应用 / 来源")).tag("all")
                ForEach(store.owners, id: \.self) { Text(store.ownerTitle($0)).tag($0) }
            }
        }
    }
    private var resultsContent: some View {
        files.frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .modifier(InsetSurface(radius: 9))
    }

    private var categoryFilters: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 6) {
                categoryRow(id: "all", title: L("wechat.all", "全部类型"), count: store.result.files.count, bytes: candidateBytes, icon: "square.grid.2x2")
                ForEach(visibleCategoryKinds) { kind in
                    categoryRow(id: kind.rawValue, title: kind.title,
                                count: store.display.kindCounts[kind.rawValue] ?? 0,
                                bytes: store.display.kindBytes[kind.rawValue] ?? 0, icon: categorySymbol(kind))
                }
            }.padding(.vertical, 2)
        }.disabled(store.busy)
    }

    // These categories depend on optional app data. Keep scanning them, but
    // only show them in the overview when there are results or an active filter.
    private var visibleCategoryKinds: [StorageCleanupKind] {
        store.availableKinds.filter { kind in
            guard !store.softwareMode, kind == .download || kind == .wechatAttachment else { return true }
            return (store.display.kindCounts[kind.rawValue] ?? 0) > 0 || store.category == kind.rawValue
        }
    }

    private func categorySymbol(_ kind: StorageCleanupKind) -> String {
        switch kind {
        case .cache: return "folder"
        case .log: return "doc.text"
        case .installer: return "shippingbox"
        case .largeFile: return "doc.on.doc"
        case .download: return "arrow.down.circle"
        case .wechatAttachment: return "paperclip"
        }
    }

    private func categoryColor(_ kind: StorageCleanupKind) -> Color {
        switch kind {
        case .cache: return WorkspaceAppearance.ink.opacity(0.65)
        case .log: return Color(nsColor: .linkColor)
        case .installer: return .orange
        case .largeFile: return .indigo
        case .download: return .cyan
        case .wechatAttachment: return WorkspaceAppearance.ink
        }
    }

    private func categoryRow(id: String, title: String, count: Int, bytes: Int64, icon: String) -> some View {
        let selected = store.category == id
        return Button { store.category = id } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(StorageCleanupKind(rawValue: id).map(categoryColor) ?? WorkspaceAppearance.ink)
                Text(title).fontWeight(selected ? .semibold : .regular)
                Text(count.formatted()).foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.callout).padding(.horizontal, 10).frame(height: 29)
            .background(selected ? WorkspaceAppearance.ink.opacity(0.13) : InterfaceStyle.chrome.opacity(0.5), in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? WorkspaceAppearance.ink.opacity(0.55) : InterfaceStyle.border.opacity(0.5)).allowsHitTesting(false))
            .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
        .leafHelp(title + " · " + L("cleanup.resultCount", "%d 项 / %@", count, FileItem.formatSize(bytes)))
    }

    private var files: some View {
        let page = CleanupPageSelection(store.display.rows)
        return Table(of: StorageCleanupFile.self, selection: page.binding(to: $store.selection, table: selectionTable, rows: { store.display.rows })) {
            TableColumn(L("column.name", "名称")) { file in
                let parent = file.url.deletingLastPathComponent()
                HStack(spacing: 9) {
                    WorkspaceFileGlyph(symbol: categorySymbol(file.rule.kind), color: categoryColor(file.rule.kind))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).leafHelp(file.url.path)
                        Button { model.openContainingFolder(of: file.url) } label: {
                            Label(parent.lastPathComponent, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                        }
                        .font(.caption).foregroundStyle(.secondary).buttonStyle(.plain)
                        .leafHelp(L("action.openContainingFolder", "打开所在文件夹") + "\n" + parent.path)
                    }
                }
            }.width(min: 160, ideal: 260)
            TableColumn(L("inspector.type", "类型")) { Text($0.rule.kind.title) }.width(min: 60, ideal: 85, max: 110)
            TableColumn(L("cleanup.owner", "应用 / 来源")) { Text(store.displayOwner(for: $0)).lineLimit(1) }.width(min: 75, ideal: 120, max: 160)
            TableColumn(L("column.size", "大小")) { Text(FileItem.formatSize($0.size)).monospacedDigit() }.width(83)
            TableColumn(L("cleanup.allocated", "磁盘占用")) { Text(FileItem.formatSize($0.allocated)).foregroundStyle(.secondary).monospacedDigit() }.width(88)
        } rows: {
            ForEach(store.display.rows) { TableRow($0) }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .environment(\.defaultMinListRowHeight, 44)
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty, let file = store.display.rows.first(where: { ids.contains($0.id) }) {
                Button(L("action.open", "打开")) { NSWorkspace.shared.open(file.url) }
                Button(L("action.quickLook", "快速查看")) { QuickLookService.shared.show([file.url]) }
                Button(L("action.openContainingFolder", "打开所在文件夹")) { model.openContainingFolder(of: file.url) }
                Button(L("action.copyPath", "复制完整路径")) {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(file.url.path, forType: .string)
                }
                Divider()
                Button(L("cleanup.ignoreFile", "忽略此文件")) { store.ignore(file.url) }
                Button(L("cleanup.ignoreFolder", "忽略所在文件夹")) { store.ignore(file.url.deletingLastPathComponent()) }
                Divider()
                Button(L("action.moveToTrash", "移到废纸篓"), role: .destructive) {
                    store.requestTrash(page.contextTargets(ids, in: store.selection))
                }.disabled(store.busy || store.scanNeedsRefresh)
            }
        } primaryAction: { ids in
            if let file = store.display.rows.first(where: { ids.contains($0.id) }) { NSWorkspace.shared.open(file.url) }
        }
        .background(TableDoubleClickInstaller { table in
            selectionTable.view = table
            TableDiagnostics.installDoubleClick(on: table, afterClick: { table in
                CleanupPageSelection.finishClick(in: table, rows: store.display.rows, selection: $store.selection)
            }) { row in
                guard !store.busy, store.display.rows.indices.contains(row),
                      let item = FileItem(url: store.display.rows[row].url, resourceKeys: FileSystemService.resourceKeys, showHidden: true) else { return }
                model.activate(item)
            }
        }.frame(width: 0, height: 0))
        .disabled(store.busy)
        .overlay {
            if store.display.filtered.isEmpty {
                VStack(spacing: 0) {
                    InterfaceStateView(symbol: "externaldrive",
                        title: store.busy ? L("cleanup.scanning", "正在扫描空间占用…") : hasFilters ? L("wechat.noMatch", "没有符合筛选条件的文件。") : L("cleanup.noCandidates", "暂无清理候选"),
                        detail: store.busy ? "" : store.hasScanned ? L("cleanup.empty", "当前范围内没有符合条件的文件，可调整筛选或扫描设置。") : L("cleanup.ready", "点击“开始扫描”查看空间占用和清理候选。"), loading: store.busy)
                    if hasFilters && !store.busy {
                        Button(L("wechat.filters.reset", "重置筛选")) { resetFilters() }.padding(.bottom, 20)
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
            if store.isScanning {
                Text(L("cleanup.progress", "已检查 %d 项，发现 %d 个候选", store.progress.visited, store.progress.candidates))
                    .font(.caption2).foregroundStyle(.secondary)
            } else if !store.selection.isEmpty {
                Text(L("cleanup.trashNote", "移到废纸篓不会立即释放磁盘空间；可用 ⌘Z 撤销成功的移动。占用受 APFS 共享块影响，仅作估算。"))
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var selectionSummary: some View {
        Text(L("cleanup.selectionSummary", "已选 %d 项 · %@", store.selectedCount, FileItem.formatSize(store.selectedBytes)))
            .font(.caption.weight(.medium)).monospacedDigit().fixedSize()
    }

    private var selectionActions: some View {
        let canSelectPage = !store.scanNeedsRefresh && store.selectedCount < store.display.rows.count
        return CleanupSelectionActions(canSelectPage: canSelectPage, selection: $store.selection, selectPage: store.selectAll)
            .disabled(store.busy)
    }

    @ViewBuilder
    private var pageActions: some View {
        if store.display.pages > 1 {
            HStack(spacing: 8) {
                Button { store.goToPage(store.display.page - 1) } label: { Image(systemName: "chevron.left") }
                    .leafHelp(L("wechat.pagePrev", "上一页")).disabled(store.busy || store.display.page == 0)
                Text("\(store.display.page + 1) / \(store.display.pages)").font(.caption).monospacedDigit()
                Button { store.goToPage(store.display.page + 1) } label: { Image(systemName: "chevron.right") }
                    .leafHelp(L("wechat.pageNext", "下一页")).disabled(store.busy || store.display.page + 1 >= store.display.pages)
            }
        }
    }

    private var trashAction: some View {
        Button(role: .destructive) { store.requestTrash() } label: {
            Label(L("action.moveToTrash", "移到废纸篓"), systemImage: "trash")
        }.buttonStyle(TrashActionStyle()).disabled(store.busy || store.scanNeedsRefresh || store.selection.isEmpty)
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { showsDetails = false } label: {
                    Label(L("cleanup.backToResults", "返回清理"), systemImage: "chevron.left")
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                Text(L("cleanup.details", "扫描详情 / 忽略 / 历史")).font(.headline)
                Spacer()
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let message = store.message, message.contains("\n") {
                        Text(message).font(.caption).textSelection(.enabled)
                    }
                    Text(L("cleanup.scannedDisk", "已扫描磁盘占用（估算）") + "  " + FileItem.formatSize(store.result.scannedBytes))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(store.isBaidu ? L("software.baiduProtection", "仅处理明确下载目录中的文件，以及已识别的缓存和日志。不读取下载记录数据库；跳过未完成下载、数据库、凭据、隐藏文件、符号链接及硬链接。清理时检查百度网盘运行及文件占用状态，默认不勾选文件。") : store.softwareMode ? L("software.protection", "仅处理当前软件的缓存和日志。跳过运行中的应用、数据库、凭据、持久数据、受保护缓存、符号链接及硬链接；无法确认安全状态的项目会保留。") : L("cleanup.protection", "清理前检查应用运行和文件占用状态，跳过数据库、凭据、受保护缓存、符号链接及硬链接；无法确认安全状态的文件会保留。附件和下载文件是个人资料，请核对后再清理。"))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(L("cleanup.skippedOwners", "已跳过 %d 个运行中应用的扫描位置", store.result.skippedRunning)).font(.caption)
                    if !store.softwareMode {
                    Text(L("cleanup.distribution", "已扫描的大文件目录范围占用")).font(.subheadline.bold())
                    ForEach(store.result.folders.prefix(12)) { usage in
                        Button {
                            if let manager = model.tabManager { manager.newTab(startDirectory: usage.url) }
                            else { model.selectFolder(usage.url) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder").foregroundStyle(.secondary)
                                Text(usage.url.lastPathComponent).lineLimit(1)
                                Spacer()
                                Text(FileItem.formatSize(usage.bytes)).foregroundStyle(.secondary).monospacedDigit()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).leafHelp(usage.url.path).font(.caption)
                    }
                    Button(L("cleanup.defaultFolders", "恢复默认大文件扫描范围")) { store.useDefaultFolders() }.disabled(store.busy)
                    }
                    if !store.result.inaccessible.isEmpty { Text(store.result.inaccessible.joined(separator: "\n")).font(.caption2).textSelection(.enabled) }
                    Divider()
                    Text(L("cleanup.ignored", "忽略列表")).font(.subheadline.bold())
                    ForEach(store.ignored, id: \.path) { url in
                        HStack { Text(url.path).lineLimit(2).truncationMode(.middle); Spacer(); Button(L("cleanup.unignore", "取消忽略")) { store.removeIgnore(url) }.disabled(store.busy) }.font(.caption)
                    }
                    Divider()
                    Text(L("cleanup.history", "最近清理记录（仅本机）")).font(.subheadline.bold())
                    ForEach(store.history) { entry in
                        Text("\(entry.softwareName.map { $0 + " · " } ?? "")\(FileItem.formatDate(entry.date)) · \(entry.count) · \(FileItem.formatSize(entry.bytes)) · \(entry.failures) \(L("cleanup.skipped", "项跳过 / 失败"))\(entry.cancelled ? " · " + L("button.cancel", "取消") : "")").font(.caption)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }
        }.padding(16).modifier(InsetSurface())
    }
}
