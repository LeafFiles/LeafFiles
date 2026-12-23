// 侧边栏：个人收藏 / 位置 / 分类
import SwiftUI

struct SidebarView: View {
    @ObservedObject private var localization = Localization.shared
    @State private var showSidebarManager = false
    @State private var showAddFolder = false
    @State private var editingFavorite: URL?
    @State private var favoriteName = ""
    @State private var showFavoriteName = false
    @State private var categoryForScanSettings: FileCategory?
    @State private var isDropTargeted = false
    @StateObject private var groupDrop = SidebarGroupDropTarget()
    @ObservedObject var engine: FSEngine
    @ObservedObject var model: BrowserModel
    var isShowingSettings = false
    var openSettings: () -> Void = {}
    var openPair: (SavedPanePair) -> Void = { _ in }
    var showDialog: (DialogKind) -> Void = { _ in }
    @ObservedObject private var workflows = SavedWorkflows.shared
    /// 分类的显示与顺序（右键菜单与拖拽排序共用）
    @ObservedObject private var preferences = SidebarPreferences.shared
    @ObservedObject private var shelf = FileShelfStore.shared
    @ObservedObject private var android = AndroidDeviceRegistry.shared

    private var visibleGroups: [SidebarGroup] {
        preferences.groups.filter { group in
            switch group {
            case .workspaces: return !workflows.pairs.isEmpty
            case .searches: return !workflows.searches.isEmpty
            case .network: return !engine.networkLocations.isEmpty
            case .android: return !android.devices.isEmpty
            default: return true
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L("sidebar.navigation", "导航"))
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { showSidebarManager = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(LeafToolbarButtonStyle())
                .leafButtonHelp(L("sidebar.manage", "管理侧边栏…"),
                                detail: L("toolbar.manageSidebar.detail", "选择要显示的文件分类，或调整个人收藏的顺序。"))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            navigationList
            sidebarFooter
        }
        .background(WorkspaceChrome(material: .regularMaterial))
        .sheet(isPresented: $showSidebarManager) { SidebarManagerSheet(engine: engine) }
        .sheet(isPresented: $showAddFolder) {
            FolderPickerSheet(initialDirectory: model.currentSidebarFolder) { model.addFoldersToSidebar($0) }
        }
        .sheet(item: $categoryForScanSettings) { category in
            CategoryScanSettingsSheet(preferences: engine.categoryScan, category: category)
        }
        .alert(L("sidebar.favorite.rename", "修改收藏显示名称"), isPresented: $showFavoriteName) {
            TextField(L("dialog.name", "名称"), text: $favoriteName)
            Button(L("button.cancel", "取消"), role: .cancel) {}
            Button(L("button.ok", "好")) {
                if let url = editingFavorite { engine.setFavoriteName(favoriteName, for: url) }
            }
        }
        .onDrop(of: [.fileURL], delegate: folderDropDelegate)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8).strokeBorder(WorkspaceAppearance.ink, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }

    private var navigationList: some View {
        List(selection: Binding<SidebarSelection?>(
            get: { model.sidebarSelection },
            set: { newValue in
                guard !isShowingSettings, let newValue else { return }
                model.selectSidebarDestination(newValue)
            }
        )) {
            ForEach(visibleGroups, id: \.self) { group in
                switch group {
                case .shortcuts: shortcutsSection
                case .favorites: favoritesSection
                case .workspaces: workspacesSection
                case .searches: searchesSection
                case .categories: categoriesSection
                case .tags:
                    SidebarGroupSection(.tags, title: L("tags.title", "标签")) {
                        ForEach(FinderTagColor.allCases, id: \.self) { color in
                            Label {
                                Text(color.title)
                            } icon: {
                                if color == .all { Image(systemName: "tag") }
                                else { Circle().fill(color.color).frame(width: 11, height: 11) }
                            }
                            .tag(SidebarSelection.finderTag(color))
                        }
                    }
                case .locations: locationsSection
                case .network: networkSection
                case .android: AndroidSidebarSection()
                }
            }
        }
        .listStyle(.sidebar)
        .environment(\.defaultMinListRowHeight, 27)
        .scrollContentBackground(.hidden)
        .environmentObject(groupDrop)
        .background(SidebarGroupDropArea(target: groupDrop, groups: visibleGroups))
        .onDrop(of: [SidebarGroup.contentType], delegate: groupDrop)
    }

    /// Selected rows inherit the native sidebar foreground, including its inactive-window appearance.
    private func navigationLabel(_ title: String, symbol: String, destination: SidebarSelection,
                                 tint: Color = WorkspaceAppearance.ink) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).foregroundColor(model.sidebarSelection == destination ? nil : tint)
        }
        .tag(destination)
    }

    @ViewBuilder private var shortcutsSection: some View {
        SidebarGroupSection(.shortcuts, title: L("sidebar.shortcuts", "快捷导航")) {
            navigationLabel(L("view.home", "主页"), symbol: model.isHomeView ? "house.fill" : "house", destination: .home)
                .fontWeight(model.isHomeView ? .semibold : .regular)

            navigationLabel(L("view.thisPC", "此电脑"), symbol: "desktopcomputer", destination: .thisPC)
                .fontWeight(model.isThisPCView ? .semibold : .regular)
        }
    }

    @ViewBuilder private var favoritesSection: some View {
        SidebarGroupSection(.favorites, title: WLocalizedString("sidebar.favorites", comment: "个人收藏")) {
            ForEach(engine.authorizedRoots, id: \.path) { url in
                favoriteRow(url)
            }
            .onMove(perform: engine.moveFolders)
            // 空列表时给出提示，避免看起来像坏了
            if engine.authorizedRoots.isEmpty {
                Text(L("sidebar.favorites.empty", "右键可管理收藏"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .onDrop(of: [.fileURL], delegate: folderDropDelegate)
            }
        }
    }

    @ViewBuilder private var workspacesSection: some View {
        SidebarGroupSection(.workspaces, title: L("workspace.list", "双栏工作区")) {
            ForEach(workflows.pairs) { pair in
                Button { openPair(pair) } label: {
                    Label { Text(pair.name) } icon: {
                        Image(systemName: "rectangle.split.2x1").foregroundStyle(WorkspaceAppearance.ink)
                    }
                }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(L("action.rename", "重命名")) { showDialog(.namePair(pair)) }
                        Button(L("workflow.remove", "移除记录")) { workflows.remove(pair.id) }
                    }
            }
        }
    }

    @ViewBuilder private var searchesSection: some View {
        SidebarGroupSection(.searches, title: L("workflow.searches", "常用搜索")) {
            ForEach(workflows.searches) { preset in
                Button { showDialog(.savedSearch(preset)) } label: {
                    Label { Text(preset.name) } icon: {
                        Image(systemName: "magnifyingglass").foregroundStyle(WorkspaceAppearance.ink)
                    }
                }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(L("workflow.editSearch", "编辑搜索条件")) { showDialog(.savedSearch(preset)) }
                        Button(L("workflow.remove", "移除记录")) { workflows.remove(preset.id) }
                    }
            }
        }
    }

    @ViewBuilder private var categoriesSection: some View {
        SidebarGroupSection(.categories, title: WLocalizedString("sidebar.categories", comment: "按类型分类")) {
            ForEach(preferences.visibleCategories) { category in
                Label {
                    HStack(spacing: 6) {
                        Text(category.localizedName).lineLimit(1)
                        Spacer(minLength: 0)
                        if let count = engine.categoryCounts[category], count > 0 {
                            Text(count >= FileSystemService.categoryBudget ? "\(count)+" : "\(count)")
                                .leafHelp(L("scan.badgeScope", "初始扫描范围内的计数；可进入分类继续深入扫描。"))
                                .font(.caption.weight(.medium))
                                .foregroundColor(model.sidebarSelection == .category(category) ? nil : .secondary)
                                .monospacedDigit()
                        }
                    }
                } icon: {
                    Image(systemName: category.symbol)
                        .foregroundColor(model.sidebarSelection == .category(category) ? nil : Color(nsColor: category.tint))
                }
                .tag(SidebarSelection.category(category))
                .contextMenu {
                    Button(L("category.settings.open", "扫描设置…")) {
                        categoryForScanSettings = category
                    }
                    Divider()
                    Button(L("sidebar.moveUp", "上移")) { preferences.move(category, by: -1) }
                        .disabled(!preferences.canMove(category, by: -1))
                    Button(L("sidebar.moveDown", "下移")) { preferences.move(category, by: 1) }
                        .disabled(!preferences.canMove(category, by: 1))
                    Divider()
                    Button(L("sidebar.remove", "从侧边栏移除")) { preferences.hide(category) }
                        .disabled(preferences.visibleCategories.count <= 1)
                    Button(L("sidebar.manage", "管理侧边栏…")) { showSidebarManager = true }
                }
            }
            .onMove(perform: preferences.moveVisibleCategories)
            if engine.countingCategories {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(WLocalizedString("sidebar.counting", comment: "正在统计…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var locationsSection: some View {
        SidebarGroupSection(.locations, title: WLocalizedString("sidebar.locations", comment: "位置")) {
            navigationLabel(L("place.applications", "应用程序"), symbol: "square.grid.2x2", destination: .applications)

            navigationLabel(L("view.appData", "应用数据"), symbol: "shippingbox", destination: .appData)

            ForEach(engine.volumes) { volume in
                HStack(spacing: 4) {
                    navigationLabel(volume.name, symbol: volume.symbol, destination: .folder(volume.url))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if volume.isEjectable {
                        VolumeEjectButton(name: volume.name, isEjecting: engine.isEjectingVolume(at: volume.url)) {
                            model.ejectVolume(at: volume.url, name: volume.name)
                        }
                    }
                }
                    .tag(SidebarSelection.folder(volume.url))
                    .leafHelp(volume.url.path)
                    .contextMenu {
                        if volume.isEjectable {
                            Button(L("drive.eject", "弹出")) { model.ejectVolume(at: volume.url, name: volume.name) }
                                .disabled(engine.isEjectingVolume(at: volume.url))
                        }
                    }
            }
        }
    }

    @ViewBuilder private var networkSection: some View {
        SidebarGroupSection(.network, title: L("network.locations", "网络位置")) {
            ForEach(engine.networkLocations) { location in
                navigationLabel(location.name, symbol: "network", destination: .folder(location.url))
                    .lineLimit(1)
                    .leafHelp(location.url.path)
            }
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 2) {
            Divider().padding(.horizontal, 8).padding(.bottom, 5)
            Button {
                FileShelfPanel.shared.closeOverlay()
                model.selectSidebarDestination(.fileShelf)
            } label: {
                Label(shelf.entries.isEmpty ? L("shelf.title", "文件中转区") :
                      L("shelf.count", "文件中转区（%d）", shelf.entries.count), systemImage: "tray")
            }.buttonStyle(SidebarFooterStyle(selected: model.isFileShelfView)).accessibilityIdentifier("sidebar.shelf")
                .onDrop(of: FileShelfDrop.types, isTargeted: nil, perform: receiveShelfDrop)
                .accessibilityAddTraits(model.isFileShelfView ? .isSelected : [])
                .contextMenu {
                    ForEach(FileShelfPresentation.allCases) { shape in
                        Button(shape.title) { FileShelfPanel.shared.toggle(shape) }
                    }
                    Divider()
                    Button(L("shelf.settings", "中转区设置…")) { FileShelfPanel.shared.openSettings() }
                }
            Button { model.selectSidebarDestination(.storageCleanup) } label: {
                Label(L("cleanup.title", "空间清理"), systemImage: "externaldrive.badge.minus")
            }
            .buttonStyle(SidebarFooterStyle(selected: model.sidebarSelection == .storageCleanup))
            .accessibilityAddTraits(model.sidebarSelection == .storageCleanup ? .isSelected : [])
            Button(action: openSettings) {
                Label(L("nativeMenu.settingsTitle", "设置"), systemImage: "gearshape")
            }
            .buttonStyle(SidebarFooterStyle(selected: isShowingSettings))
            .accessibilityIdentifier("sidebar.settings")
        }
        .padding(8)
        .onDrop(of: [.fileURL], delegate: folderDropDelegate)
    }

    private var folderDropDelegate: SidebarFolderDropDelegate {
        SidebarFolderDropDelegate(isTargeted: $isDropTargeted) { urls, failed in
            model.addFoldersToSidebar(urls, unresolvedCount: failed)
        }
    }

    @ViewBuilder
    /// 收藏行：支持右键上移/下移/移除
    private func favoriteRow(_ url: URL) -> some View {
        let unavailable = engine.unavailableFavoritePaths.contains(url.path)
        navigationLabel(engine.favoriteDisplayName(url), symbol: unavailable ? "folder.badge.questionmark" : "folder",
                        destination: .folder(url), tint: unavailable ? .secondary : WorkspaceAppearance.ink)
        .leafHelp(unavailable ? L("review.favorites.unavailable", "暂不可用") + " · " + url.path : url.path)
        .accessibilityValue(unavailable ? L("review.favorites.unavailable", "暂不可用") : "")
        .contextMenu {
            Button(L("action.open", "打开")) { model.selectFolder(url) }
            Button(L("sidebar.favorite.rename", "修改收藏显示名称")) {
                editingFavorite = url
                favoriteName = engine.favoriteDisplayName(url)
                showFavoriteName = true
            }
            if engine.hasFavoriteName(url) {
                Button(L("sidebar.favorite.reset", "恢复文件夹名称")) { engine.setFavoriteName(nil, for: url) }
            }
            Button(WLocalizedString("action.reveal", comment: "在访达中显示")) {
                FinderIntegration.revealInFinder([url])
            }
            .disabled(unavailable)
            Divider()
            Button(L("sidebar.moveUp", "上移")) { engine.moveFolder(url, by: -1) }
                .disabled(!engine.canMoveFolder(url, by: -1))
            Button(L("sidebar.moveDown", "下移")) { engine.moveFolder(url, by: 1) }
                .disabled(!engine.canMoveFolder(url, by: 1))
            Divider()
            Button(L("sidebar.remove", "从侧边栏移除")) { engine.removeFolder(url) }
            Button(L("sidebar.addFolder", "添加文件夹…")) { showAddFolder = true }
        }
        .onDrop(of: [.fileURL], delegate: folderDropDelegate)
    }
}

private struct SidebarGroupSection<Rows: View>: View {
    let group: SidebarGroup
    let title: String
    let rows: Rows
    @AppStorage private var expanded: Bool
    @EnvironmentObject private var dropTarget: SidebarGroupDropTarget

    init(_ group: SidebarGroup, title: String, @ViewBuilder rows: () -> Rows) {
        self.group = group
        self.title = title
        self.rows = rows()
        _expanded = AppStorage(wrappedValue: true, "Sidebar.\(group.rawValue.capitalized)Expanded")
    }

    var body: some View {
        Section {
            if expanded { rows }
        } header: {
            HStack(spacing: 4) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 4) {
                        Text(title).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(expanded ? L("sidebar.expanded", "已展开") : L("sidebar.collapsed", "已折叠"))

                Image(systemName: "line.3.horizontal")
                    .font(.caption2.weight(.medium))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .overlay { SidebarGroupGrip(group: group, title: title, target: dropTarget) }
                    .leafHelp(L("sidebar.group.drag", "拖动以调整导航分组顺序"))
                    .accessibilityLabel(L("sidebar.group.drag", "拖动以调整导航分组顺序"))
                    .accessibilityValue(title)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        // The header button owns disclosure. A native disclosure would also react to clicks on the drag handle.
        .collapsible(false)
    }
}

private struct SidebarGroupGrip: NSViewRepresentable {
    let group: SidebarGroup
    let title: String
    let target: SidebarGroupDropTarget

    func makeNSView(context: Context) -> SidebarGroupGripView { SidebarGroupGripView() }

    func updateNSView(_ view: SidebarGroupGripView, context: Context) {
        view.group = group
        view.title = title
        view.target = target
        view.registerOutline()
    }
}

private struct SidebarGroupDropArea: NSViewRepresentable {
    let target: SidebarGroupDropTarget
    let groups: [SidebarGroup]

    func makeNSView(context: Context) -> NSView {
        let view = FlippedArea()
        target.area = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        target.area = view
        target.groups = groups
    }

    private final class FlippedArea: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private final class SidebarGroupGripView: NSView, NSDraggingSource {
    static weak var dragging: SidebarGroupGripView?
    var group: SidebarGroup?
    var title = ""
    weak var target: SidebarGroupDropTarget?
    private var mouseDownPoint: CGPoint?
    let marker = SidebarGroupInsertionLine()
    weak var markerOwner: SidebarGroupDropTarget?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); registerOutline() }
    func registerOutline() {
        if let outline = sequence(first: self as NSView, next: { $0.superview }).first(where: { $0 is NSOutlineView }) as? NSOutlineView {
            target?.outline = outline
        }
    }

    override func mouseDown(with event: NSEvent) { mouseDownPoint = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { mouseDownPoint = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, let group else { return }
        let point = event.locationInWindow
        guard hypot(point.x - start.x, point.y - start.y) >= 3,
              let payload = try? JSONEncoder().encode(group) else { return }
        mouseDownPoint = nil
        let writer = NSPasteboardItem()
        writer.setData(payload, forType: NSPasteboard.PasteboardType(SidebarGroup.contentType.identifier))
        let item = NSDraggingItem(pasteboardWriter: writer)
        let text = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                                                  .foregroundColor: NSColor.labelColor])
        let size = NSSize(width: ceil(text.size().width) + 16, height: 23)
        let preview = NSImage(size: size, flipped: false) { rect in
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            text.draw(at: NSPoint(x: 8, y: (rect.height - text.size().height) / 2))
            return true
        }
        let local = convert(point, from: nil)
        item.setDraggingFrame(NSRect(x: local.x - size.width + 8, y: local.y - size.height / 2,
                                     width: size.width, height: size.height), contents: preview)
        Self.dragging = self
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        markerOwner?.clear()
        marker.removeFromSuperview()
        if Self.dragging === self { Self.dragging = nil }
    }
}

private final class SidebarGroupInsertionLine: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.selectedContentBackgroundColor.setFill()
        NSRect(x: 7, y: bounds.midY - 1, width: max(0, bounds.width - 7), height: 2).fill()
        let ring = NSBezierPath(ovalIn: NSRect(x: 0, y: bounds.midY - 4, width: 8, height: 8))
        ring.appendOval(in: NSRect(x: 2, y: bounds.midY - 2, width: 4, height: 4))
        ring.windingRule = .evenOdd
        ring.fill()
    }
}

private final class SidebarGroupDropTarget: ObservableObject, DropDelegate {
    weak var area: NSView?
    weak var outline: NSOutlineView?
    var groups: [SidebarGroup] = []
    private var destination: (group: SidebarGroup, edge: SidebarGroupInsertionEdge)?

    func validateDrop(info: DropInfo) -> Bool {
        SidebarGroupGripView.dragging != nil && info.hasItemsConforming(to: [SidebarGroup.contentType])
    }

    func dropEntered(info: DropInfo) { _ = update(at: info.location) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: update(at: info.location) ? .move : .forbidden)
    }
    func dropExited(info: DropInfo) { clear() }

    func performDrop(info: DropInfo) -> Bool {
        defer { clear() }
        guard let source = SidebarGroupGripView.dragging?.group, update(at: info.location), let destination else { return false }
        SidebarPreferences.shared.moveGroup(source, relativeTo: destination.group, edge: destination.edge)
        return true
    }

    func clear() {
        destination = nil
        guard let source = SidebarGroupGripView.dragging, source.markerOwner === self else { return }
        source.marker.removeFromSuperview()
        source.markerOwner = nil
    }

    private func update(at point: CGPoint) -> Bool {
        guard let area, let outline, let window = area.window, outline.window === window, let source = SidebarGroupGripView.dragging,
              let group = source.group else { clear(); return false }
        let location = outline.convert(point, from: area)
        let line = source.marker
        // Keep the visible insertion point active as the pointer crosses into the neighboring group.
        if source.markerOwner === self, line.superview === outline, line.frame.contains(location),
           let destination, SidebarPreferences.shared.canMoveGroup(group, relativeTo: destination.group, edge: destination.edge, among: groups) {
            return true
        }
        if source.markerOwner !== self { source.markerOwner?.clear() }
        let headers = (0..<outline.numberOfRows).filter { outline.level(forRow: $0) == 0 }
        guard !headers.isEmpty, headers.count == groups.count else { clear(); return false }
        // NSOutlineView is flipped. A header's lower half and all its children target the end of that group.
        let index = headers.lastIndex(where: { outline.rect(ofRow: $0).minY <= location.y }) ?? 0
        let header = outline.rect(ofRow: headers[index])
        let edge: SidebarGroupInsertionEdge = location.y < header.midY ? .before : .after
        let target = groups[index]
        guard SidebarPreferences.shared.canMoveGroup(group, relativeTo: target, edge: edge, among: groups) else { clear(); return false }

        let lastRow = index + 1 < headers.count ? headers[index + 1] - 1 : outline.numberOfRows - 1
        let y = edge == .before ? header.minY : outline.rect(ofRow: lastRow).maxY
        source.markerOwner = self
        destination = (target, edge)
        if line.superview !== outline { outline.addSubview(line, positioned: .above, relativeTo: nil) }
        line.frame = NSRect(x: header.minX + 14, y: y - 4, width: max(0, header.width - 25), height: 8)
        return true
    }
}

private struct SidebarFooterStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return configuration.label
            .font(.body.weight(selected ? .semibold : .regular))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background {
                if configuration.isPressed { shape.fill(Color.primary.opacity(0.14)) }
                else if selected { shape.fill(WorkspaceAppearance.ink.opacity(0.14)) }
            }
            .overlay {
                if contrast == .increased && (selected || configuration.isPressed) {
                    shape.strokeBorder(WorkspaceAppearance.ink)
                }
            }
            .contentShape(shape)
    }
}

/// 侧边栏的安卓设备区块
///
/// 独立成视图有两个原因：一是避免侧边栏表达式过于复杂导致编译超时，
/// 二是它自己观察设备注册表，设备插拔后能独立刷新。
struct AndroidSidebarSection: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject private var registry = AndroidDeviceRegistry.shared

    var body: some View {
        SidebarGroupSection(.android, title: L("sidebar.android", "安卓设备")) {
            ForEach(registry.devices) { device in
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.displayName)
                        Text(subtitle(for: device))
                            .font(.caption2)
                            .foregroundStyle(device.isReady ? Color.secondary : Color.orange)
                    }
                } icon: {
                    Image(systemName: "candybarphone")
                        .foregroundStyle(device.isReady ? Color.accentColor : Color.orange)
                }
                .tag(SidebarSelection.androidDevice(serial: device.serial))
            }
        }
    }

    private func subtitle(for device: AndroidDevice) -> String {
        if !device.isReady {
            return L("android.mtp.waiting", "等待文件传输就绪")
        }
        return "MTP"
    }
}


struct CategoryScanSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var preferences: CategoryScanPreferences
    let category: FileCategory

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("category.settings.title", "分类扫描")).font(.headline)
                Spacer()
                Button(L("button.done", "完成")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
            Divider()
            CategoryScanSettingsView(preferences: preferences, category: category)
        }
        .frame(width: 760, height: 560)
    }
}
