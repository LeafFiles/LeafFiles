// 主页（Home）与此电脑（This PC）——对应 Windows 资源管理器的两个页面
import AppKit
import SwiftUI

// MARK: - 主页

struct HomeView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    /// 唯一真相来源：每次求值都从 TabManager 解析当前模型，绝不缓存副本
    let manager: TabManager
    @ObservedObject private var model: BrowserModel

    init(engine: FSEngine, manager: TabManager, tabModel: BrowserModel? = nil) {
        self.engine = engine; self.manager = manager
        self.model = tabModel ?? manager.activeModel
    }

    private let tileColumns = [GridItem(.adaptive(minimum: 146), spacing: 10)]

    /// 主页/此电脑需要各自的背景菜单（与文件夹视图一致的入口）
    @State private var pageMarker: NSView?

    private func pageBackgroundMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void, symbol: String? = nil, enabled: Bool = true) {
            let item = ClosureMenuItem(title: title, closure: action)
            item.isEnabled = enabled
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(item)
        }
        if model.isHomeView {
            add(L("home.quickAccess", "快速访问"), { model.loadHome() }, symbol: "arrow.clockwise")
            if !model.recentEntries.isEmpty {
                add(L("home.clearHistory", "清除打开记录"), { model.clearRecentHistory() }, symbol: "clock.arrow.circlepath")
            }
            menu.addItem(.separator())
        }
        add(L("view.thisPC", "此电脑"), { model.loadThisPC() }, symbol: "internaldrive")
        add(L("view.applications", "应用程序"), { model.navigate(to: .applications) }, symbol: "square.grid.2x2")
        menu.addItem(.separator())
        add(L("action.newFolder", "新建文件夹"), {
            NotificationCenter.default.post(name: .winFileNewFolder, object: manager)
        }, symbol: "folder.badge.plus", enabled: model.supportsDirectoryCreation && model.canMutateFiles)
        add(L("action.paste", "粘贴"), { model.paste() },
            symbol: "clipboard", enabled: model.currentDirectory != nil && model.clipboard != nil)
        return menu
    }

    /// 页面背景（用于空白处右键）
    private var pageBackground: some View {
        EmptyAreaContextMenu(
            buildMenu: { pageBackgroundMenu() },
            onMarker: { pageMarker = $0 }
        )
        .frame(width: 0, height: 0)
        .background(Color.clear)
    }


    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    pageTitle(L("view.home", "主页"))
                    Spacer(minLength: 8)
                    Button {
                        manager.openWeChatFiles(from: model)
                    } label: {
                        Label(L("home.wechatFiles", "微信文件"), systemImage: "bubble.left.and.bubble.right")
                    }
                    .controlSize(.regular)
                    .leafHelp(L("home.wechatFiles", "微信文件"))
                    .accessibilityIdentifier("home.wechatFiles")
                }
                quickAccessSection
                if !model.pinnedFolders.isEmpty { favoritesSection }
                recentSection
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(InterfaceStyle.canvas)
        .background(pageBackground)
    }

    // MARK: 快速访问

    private var quickAccessSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(L("home.quickAccess", "快速访问"))
            LazyVGrid(columns: tileColumns, spacing: 10) {
                ForEach(model.quickAccess) { place in
                    FolderTile(place: place, pinned: model.isPinned(place.url), open: {
                        TabDiagnostics.shared.record("home.openQuickAccess", detail: "位置=\(place.name)")
                        model.selectFolder(place.url)
                    }, togglePin: { model.togglePin(place.url) })
                }
            }
        }
    }

    // MARK: 收藏夹

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(L("home.favorites", "收藏夹"))
            VStack(spacing: 0) {
                ForEach(Array(model.pinnedFolders.enumerated()), id: \.element.path) { index, url in
                    HStack(spacing: 10) {
                        Button {
                            TabDiagnostics.shared.record("home.openPinned", detail: "位置=\(url.lastPathComponent)")
                            model.selectFolder(url)
                        } label: {
                            locationRow(url: url, symbol: "folder.fill")
                        }.buttonStyle(.plain).leafHelp(url.path)
                        Button { model.togglePin(url) } label: {
                            Image(systemName: "pin.slash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L("home.unpin", "取消固定"))
                        .leafHelp(L("home.unpin", "取消固定"))
                    }
                    .padding(.horizontal, 12)
                    if index < model.pinnedFolders.count - 1 {
                        Divider().padding(.leading, 50)
                    }
                }
            }
            .modifier(InsetSurface(radius: 10))
        }
    }

    // MARK: 最近使用

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle(L("home.recent", "最近使用"))
                Spacer()
                if !model.recentEntries.isEmpty {
                    Button(L("home.clearHistory", "清除打开记录")) { model.clearRecentHistory() }
                        .buttonStyle(.borderless)
                        .font(.callout)
                }
            }

            if model.isLoadingHome {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("home.loading", "正在整理…")).foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            } else if model.recentEntries.isEmpty {
                Label(L("home.recent.empty", "最近没有修改或打开过文件。"), systemImage: "clock")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                let shown = model.showAllRecent ? model.recentEntries : Array(model.recentEntries.prefix(12))
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                        RecentRow(entry: entry, model: model)
                        if index < shown.count - 1 {
                            Divider().padding(.leading, 50)
                        }
                    }
                }
                .overlay(alignment: .top) { Divider() }

                if model.recentEntries.count > 12 {
                    Button(model.showAllRecent
                           ? L("home.showLess", "收起")
                           : L("home.showMore", "展开全部 %d 项", model.recentEntries.count)) {
                        model.showAllRecent.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(.callout)
                }
            }
        }
    }

}

private func pageTitle(_ title: String) -> some View {
    Text(title).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
}

private func sectionTitle(_ title: String) -> some View {
    Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
}

private func locationRow(url: URL, symbol: String) -> some View {
    HStack(spacing: 10) {
        WorkspaceFileGlyph(symbol: symbol, color: WorkspaceAppearance.ink)
        VStack(alignment: .leading, spacing: 2) {
            Text(url.lastPathComponent).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
            Text(FileSystemService.abbreviate(url)).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
        }
        Spacer(minLength: 0)
    }
    .padding(.vertical, 7).contentShape(Rectangle())
}

// MARK: - 快速访问磁贴

private struct FolderTile: View {
    let place: SidebarPlace
    let pinned: Bool
    let open: () -> Void
    let togglePin: () -> Void

    @State private var hovering = false

    @State private var icon: NSImage?

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(nsImage: icon ?? FileIconService.folderPlaceholder)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: 38, height: 38)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.name).font(.body.weight(.medium)).lineLimit(1)
                    Text(FileSystemService.abbreviate(place.url)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if pinned {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(LocationCardStyle(hovering: hovering)).onHover { hovering = $0 }.leafHelp(place.url.path)
        .task(id: place.url) {
            let loaded = await FileIconService.shared.thumbnail(for: place.url, size: 38).image
            if !Task.isCancelled { icon = loaded }
        }
        .contextMenu {
            Button(L("action.open", "打开"), action: open)
            Button(pinned ? L("home.unpin", "从主页取消固定") : L("home.pin", "固定到主页收藏夹"), action: togglePin)
            Divider()
            Button(L("action.reveal", "在访达中显示")) {
                FinderIntegration.revealInFinder([place.url])
            }
            Button(L("action.copyPath", "复制完整路径")) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(place.url.path, forType: .string)
            }
        }
    }
}

private struct LocationCardStyle: ButtonStyle {
    let hovering: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let pressed = configuration.isPressed
        let tint = WorkspaceAppearance.ink
        configuration.label
            .background {
                shape.fill(Color.primary.opacity(0.035))
                shape.fill(tint.opacity(pressed ? 0.15 : (hovering ? 0.07 : 0)))
            }
            .overlay {
                shape.strokeBorder(hovering || pressed ? tint.opacity(0.55) : InterfaceStyle.border.opacity(contrast == .increased ? 1 : 0.55))
                    .allowsHitTesting(false)
            }
            .scaleEffect(pressed && !reduceMotion ? 0.985 : 1)
            .animation(pressed || reduceMotion ? nil : .interactiveSpring(response: 0.28, dampingFraction: 1), value: pressed)
    }
}

// MARK: - 最近使用行

private struct RecentRow: View {
    let entry: RecentEntry
    @ObservedObject var model: BrowserModel
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            FileIconView(item: entry.item, size: 27)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.item.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if entry.openedRecently {
                        Image(systemName: "clock.arrow.circlepath").font(.caption2).foregroundStyle(WorkspaceAppearance.ink)
                            .accessibilityLabel(L("recent.openedBadge", "已打开")).leafHelp(L("recent.openedBadge", "已打开"))
                    }
                }
                Text(FileSystemService.abbreviate(entry.item.url.deletingLastPathComponent()))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.timeDescription).font(.caption).foregroundStyle(.secondary)
                Text(entry.item.sizeText).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
            .lineLimit(1).layoutPriority(1)
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background(hovering ? WorkspaceAppearance.ink.opacity(0.065) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { model.openRecent(entry) }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.openRecent(entry) }
        .contextMenu {
            Button(L("action.open", "打开")) { model.openRecent(entry) }
            Button(L("action.reveal", "在访达中显示")) {
                FinderIntegration.revealInFinder([entry.item.url])
            }
            Button(L("home.openContaining", "打开所在文件夹")) {
                model.openContainingFolder(of: entry.item)
            }
            Divider()
            Button(L("action.copyPath", "复制完整路径")) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(entry.item.url.path, forType: .string)
            }
        }
    }
}

// MARK: - 此电脑

struct ThisPCView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    /// 与 HomeView 同理：每次求值都从 TabManager 解析当前模型
    let manager: TabManager
    @ObservedObject private var model: BrowserModel

    init(engine: FSEngine, manager: TabManager, tabModel: BrowserModel? = nil) {
        self.engine = engine; self.manager = manager
        self.model = tabModel ?? manager.activeModel
    }

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 10)]
    @State private var pageMarker: NSView?

    private func pageBackgroundMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void, symbol: String? = nil, enabled: Bool = true) {
            let item = ClosureMenuItem(title: title, closure: action)
            item.isEnabled = enabled
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(item)
        }
        add(L("thispc.refresh", "刷新磁盘信息"), { model.loadThisPC() }, symbol: "arrow.clockwise")
        add(L("view.home", "主页"), { model.loadHome() }, symbol: "house")
        menu.addItem(.separator())
        add(L("thispc.showAll", "显示全部驱动器"), { model.loadThisPC() }, symbol: "internaldrive")
        return menu
    }

    private var pageBackground: some View {
        EmptyAreaContextMenu(
            buildMenu: { pageBackgroundMenu() },
            onMarker: { pageMarker = $0 }
        )
        .frame(width: 0, height: 0)
        .background(Color.clear)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    pageTitle(L("view.thisPC", "此电脑"))
                    Spacer(minLength: 0)
                    Button { model.loadThisPC() } label: {
                        Image(systemName: "arrow.clockwise")
                    }.leafHelp(L("thispc.refresh", "刷新磁盘信息"))
                        .accessibilityLabel(L("thispc.refresh", "刷新磁盘信息")).disabled(model.isLoadingDrives)
                }
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle(L("thispc.drives", "设备和驱动器"))
                    if model.isLoadingDrives {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L("thispc.loading", "正在读取…")).foregroundStyle(.secondary)
                        }.padding(.vertical, 12)
                    } else {
                        if let startup = model.drives.first(where: \.isRoot) {
                            DriveCard(drive: startup, model: model, engine: engine)
                        }
                        let volumes = model.drives.filter { !$0.isRoot }
                        if !volumes.isEmpty {
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(volumes) { drive in DriveCard(drive: drive, model: model, engine: engine) }
                            }
                        } else if model.drives.isEmpty {
                            Text(L("thispc.drives.subtitle", "%d 个驱动器", 0)).foregroundStyle(.secondary)
                        }
                    }
                }

                if !engine.authorizedRoots.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle(L("thispc.authorized", "已授权文件夹"))
                        VStack(spacing: 0) {
                            ForEach(Array(engine.authorizedRoots.enumerated()), id: \.element.path) { index, url in
                                Button { model.selectFolder(url) } label: {
                                    locationRow(url: url, symbol: "lock.open").padding(.horizontal, 12)
                                }.buttonStyle(.plain).leafHelp(url.path)
                                if index < engine.authorizedRoots.count - 1 { Divider().padding(.leading, 50) }
                            }
                        }
                        .modifier(InsetSurface(radius: 10))
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(InterfaceStyle.canvas)
        .background(pageBackground)
    }
}

// MARK: - 驱动器卡片

private struct DriveCard: View {
    let drive: DriveInfo
    @ObservedObject var model: BrowserModel
    @ObservedObject var engine: FSEngine
    @State private var hovering = false
    @State private var showInfo = false

    private var capacityTint: Color {
        drive.usedFraction >= 0.75 ? Color(nsColor: drive.barColor) : WorkspaceAppearance.ink
    }

    private var capacityLabel: some View {
        HStack(spacing: 6) {
            Text(L("drive.free", "%@ 可用", drive.freeText)).fontWeight(.medium)
            Text("·").accessibilityHidden(true)
            Text(L("drive.total", "共 %@", drive.totalText))
        }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
    }

    var body: some View {
        Button { model.selectFolder(drive.url) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: drive.symbol).font(drive.isRoot ? .largeTitle : .title)
                        .symbolRenderingMode(.hierarchical).foregroundStyle(WorkspaceAppearance.ink)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(drive.name).font(drive.isRoot ? .title2.weight(.semibold) : .headline)
                            .lineLimit(1).truncationMode(.middle)
                        Text(drive.kindDescription).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.trailing, drive.isEjectable && !drive.isRoot ? 28 : 0)
                if drive.showsCapacityBar {
                    GeometryReader { geometry in
                        Capsule().fill(WorkspaceAppearance.ink.opacity(0.13)).overlay(alignment: .leading) {
                            Capsule().fill(capacityTint).frame(width: geometry.size.width * drive.usedFraction)
                        }
                    }.frame(height: 5).accessibilityHidden(true)
                    capacityLabel
                } else {
                    Text(drive.isDiskImage && drive.capacityAvailable
                         ? L("drive.imageHint", "只读映像 · 大小 %@", drive.totalText)
                         : L("drive.capacityUnavailable", "容量信息不可用"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(drive.isRoot ? 16 : 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(LocationCardStyle(hovering: hovering)).onHover { hovering = $0 }.leafHelp(drive.url.path)
        .overlay(alignment: .topTrailing) {
            if drive.isEjectable && !drive.isRoot {
                VolumeEjectButton(name: drive.name, isEjecting: engine.isEjectingVolume(at: drive.url)) {
                    model.ejectVolume(at: drive.url, name: drive.name)
                }
                    .padding(10)
            }
        }
        .contextMenu {
            Button(L("action.open", "打开")) { model.selectFolder(drive.url) }
            Button(L("drive.info", "获取信息")) { showInfo = true }
            if drive.isEjectable && !drive.isRoot {
                Divider()
                Button(L("drive.eject", "弹出")) { model.ejectVolume(at: drive.url, name: drive.name) }
                    .disabled(engine.isEjectingVolume(at: drive.url))
            }
            Divider()
            Button(L("action.copyPath", "复制完整路径")) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(drive.url.path, forType: .string)
            }
            Button(L("drive.openInFinder", "在访达中打开")) {
                FinderIntegration.revealInFinder([drive.url])
            }
        }
        .alert(L("drive.info", "获取信息"), isPresented: $showInfo) {
            Button(L("button.ok", "好"), role: .cancel) { }
        } message: {
            Text("""
            \(drive.name)
            \(L("drive.kind", "类型"))：\(drive.kindDescription)
            \(L("drive.fileSystem", "文件系统"))：\(drive.fileSystem ?? "—")
            \(L("drive.capacity", "容量"))：\(drive.totalText)
            \(L("drive.used", "已用"))：\(drive.capacityAvailable ? "\(drive.usedText)（\(Int(drive.usedFraction * 100))%）" : "—")
            \(L("drive.available", "可用"))：\(drive.freeText)
            """)
        }
    }
}

struct VolumeEjectButton: View {
    let name: String
    let isEjecting: Bool
    let action: () -> Void

    var body: some View {
        let title = isEjecting ? L("drive.ejectingNamed", "正在弹出「%@」", name) : L("drive.ejectNamed", "弹出「%@」", name)
        Button(action: action) {
            Group {
                if isEjecting { ProgressView().controlSize(.mini) }
                else { Image(systemName: "eject").font(.caption) }
            }
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(isEjecting)
        .leafHelp(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier("volume.eject")
    }
}
