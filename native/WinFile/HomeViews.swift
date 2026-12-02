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

    private let tileColumns = [GridItem(.adaptive(minimum: 155), spacing: 10)]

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
        add(L("action.newFolder", "新建文件夹"), { model.createFolder(named: L("default.newFolderName", "新建文件夹")) },
            symbol: "folder.badge.plus", enabled: model.currentDirectory != nil)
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
            VStack(alignment: .leading, spacing: 20) {
                quickAccessSection
                if !model.pinnedFolders.isEmpty {
                    favoritesSection.padding(.horizontal, 20)
                }
                recentSection.padding(.horizontal, 20)
            }
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(InterfaceStyle.canvas)
        .background(pageBackground)
    }

    // MARK: 快速访问

    private var quickAccessSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                WorkspaceHeading(title: L("home.quickAccess", "快速访问"), symbol: "square.grid.2x2")
                Spacer(minLength: 8)
                Button {
                    manager.openWeChatFiles(from: model)
                } label: {
                    Label(L("home.wechatFiles", "微信文件"), systemImage: "bubble.left.and.bubble.right")
                }
                .help(L("home.wechatFiles", "微信文件"))
                .accessibilityIdentifier("home.wechatFiles")
            }
            LazyVGrid(columns: tileColumns, spacing: 10) {
                ForEach(model.quickAccess) { place in
                    FolderTile(place: place, pinned: model.isPinned(place.url), open: {
                        TabDiagnostics.shared.record("home.openQuickAccess", detail: "位置=\(place.name)")
                        model.selectFolder(place.url)
                    }, togglePin: { model.togglePin(place.url) })
                }
            }
        }
        .padding(20)
        .background(LinearGradient(colors: [WorkspaceAppearance.ink.opacity(0.085), WorkspaceAppearance.ink.opacity(0.02)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: 收藏夹

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("home.favorites", "收藏夹")).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(model.pinnedFolders.enumerated()), id: \.element.path) { index, url in
                    HStack(spacing: 10) {
                        Button {
                            TabDiagnostics.shared.record("home.openPinned", detail: "位置=\(url.lastPathComponent)")
                            model.selectFolder(url)
                        } label: {
                            locationRow(url: url, symbol: "folder.fill")
                        }.buttonStyle(.plain).help(url.path)
                        Button { model.togglePin(url) } label: {
                            Image(systemName: "pin.slash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L("home.unpin", "取消固定"))
                        .help(L("home.unpin", "取消固定"))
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
                Text(L("home.recent", "最近使用")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if !model.recentEntries.isEmpty {
                    Button(L("home.clearHistory", "清除打开记录")) { model.clearRecentHistory() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }

            if model.isLoadingHome {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("home.loading", "正在整理…")).foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            } else if model.recentEntries.isEmpty {
                Text(L("home.recent.empty", "最近没有修改或打开过文件。"))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                let shown = model.showAllRecent ? model.recentEntries : Array(model.recentEntries.prefix(12))
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                        RecentRow(entry: entry, model: model)
                        if index < shown.count - 1 {
                            Divider().padding(.leading, 44)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .modifier(InsetSurface(radius: 10))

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

    /// Reuse the sidebar palette; symbol names stay stable across languages.
    private var iconColor: Color {
        switch place.symbol {
        case "photo": return Color(nsColor: FileCategory.image.tint)
        case "film": return Color(nsColor: FileCategory.video.tint)
        case "music.note": return Color(nsColor: FileCategory.audio.tint)
        case "square.grid.2x2": return Color(nsColor: FileCategory.app.tint)
        case "doc": return Color(nsColor: FileCategory.document.tint)
        default: return WorkspaceAppearance.ink
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: place.symbol)
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(iconColor)
                    .frame(width: 35, height: 35)
                    .background(iconColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(FileSystemService.abbreviate(place.url)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if pinned {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 11).frame(maxWidth: .infinity, minHeight: 59, alignment: .leading)
            .background(hovering ? iconColor.opacity(0.08) : InterfaceStyle.canvas, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hovering ? iconColor.opacity(0.52) : InterfaceStyle.border.opacity(0.55))
                .allowsHitTesting(false))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(place.url.path)
        .contextMenu {
            Button(L("action.open", "打开"), action: open)
            Button(pinned ? L("home.unpin", "从主页取消固定") : L("home.pin", "固定到主页收藏夹"), action: togglePin)
            Divider()
            Button(L("action.reveal", "在访达中显示")) {
                NSWorkspace.shared.activateFileViewerSelecting([place.url])
            }
            Button(L("action.copyPath", "复制完整路径")) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(place.url.path, forType: .string)
            }
        }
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
                            .accessibilityLabel(L("recent.openedBadge", "已打开")).help(L("recent.openedBadge", "已打开"))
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
        .padding(.vertical, 6).padding(.horizontal, 12)
        .background(hovering ? WorkspaceAppearance.ink.opacity(0.065) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { model.openRecent(entry) }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.openRecent(entry) }
        .contextMenu {
            Button(L("action.open", "打开")) { model.openRecent(entry) }
            Button(L("action.reveal", "在访达中显示")) {
                NSWorkspace.shared.activateFileViewerSelecting([entry.item.url])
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

    private let columns = [GridItem(.adaptive(minimum: 260, maximum: 380), spacing: 14)]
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
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    WorkspaceHeading(title: L("thispc.drives", "设备和驱动器"), symbol: "externaldrive")
                    Spacer(minLength: 0)
                    Button { model.loadThisPC() } label: {
                        Image(systemName: "arrow.clockwise")
                    }.help(L("thispc.refresh", "刷新磁盘信息"))
                        .accessibilityLabel(L("thispc.refresh", "刷新磁盘信息")).disabled(model.isLoadingDrives)
                }
                if model.isLoadingDrives {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("thispc.loading", "正在读取…")).foregroundStyle(.secondary)
                    }.padding(.vertical, 12)
                } else {
                    if let startup = model.drives.first(where: \.isRoot) {
                        DriveCard(drive: startup, model: model)
                    }
                    let volumes = model.drives.filter { !$0.isRoot }
                    if !volumes.isEmpty {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(volumes) { drive in DriveCard(drive: drive, model: model) }
                        }
                    } else if model.drives.isEmpty {
                        Text(L("thispc.drives.subtitle", "%d 个驱动器", 0)).foregroundStyle(.secondary)
                    }
                }

                if !engine.authorizedRoots.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("thispc.authorized", "已授权文件夹")).font(.headline).accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(Array(engine.authorizedRoots.enumerated()), id: \.element.path) { index, url in
                                Button { model.selectFolder(url) } label: {
                                    locationRow(url: url, symbol: "lock.open").padding(.horizontal, 12)
                                }.buttonStyle(.plain).help(url.path)
                                if index < engine.authorizedRoots.count - 1 { Divider().padding(.leading, 50) }
                            }
                        }
                        .modifier(InsetSurface(radius: 10))
                    }.padding(.top, 4)
                }
            }
            .padding(20)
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
    @State private var hovering = false
    @State private var showInfo = false

    private var capacityTint: Color {
        drive.usedFraction >= 0.75 ? Color(nsColor: drive.barColor) : WorkspaceAppearance.ink
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(drive.kindDescription).font(.caption).foregroundStyle(.secondary)
            Text(drive.name).font(drive.isRoot ? .title2.weight(.semibold) : .headline)
                .lineLimit(1).truncationMode(.middle)
        }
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
            Group {
                if drive.isRoot && drive.showsCapacityBar {
                    HStack(spacing: 16) {
                        ZStack {
                            Circle().stroke(WorkspaceAppearance.ink.opacity(0.13), lineWidth: 5)
                            Circle().trim(from: 0, to: drive.usedFraction)
                                .stroke(capacityTint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Image(systemName: drive.symbol).font(.system(size: 25)).foregroundStyle(WorkspaceAppearance.ink)
                        }
                        .frame(width: 60, height: 60).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) { title; capacityLabel }
                        Spacer(minLength: 0)
                    }
                    .padding(18)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            WorkspaceFileGlyph(symbol: drive.symbol, color: WorkspaceAppearance.ink)
                            title
                            Spacer(minLength: 0)
                            if drive.isEjectable { Image(systemName: "eject").font(.caption).foregroundStyle(.secondary) }
                        }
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
                    }.padding(14)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: drive.isRoot ? [WorkspaceAppearance.ink.opacity(hovering ? 0.16 : 0.1), WorkspaceAppearance.ink.opacity(0.035)] :
                [InterfaceStyle.surface, InterfaceStyle.surface], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hovering ? WorkspaceAppearance.ink.opacity(0.55) : InterfaceStyle.border.opacity(0.55))
                .allowsHitTesting(false))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(drive.url.path)
        .contextMenu {
            Button(L("action.open", "打开")) { model.selectFolder(drive.url) }
            Button(L("drive.info", "获取信息")) { showInfo = true }
            if drive.isEjectable && !drive.isRoot {
                Divider()
                Button(L("drive.eject", "弹出")) { _ = model.eject(drive) }
            }
            Divider()
            Button(L("action.copyPath", "复制完整路径")) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(drive.url.path, forType: .string)
            }
            Button(L("drive.openInFinder", "在访达中打开")) {
                NSWorkspace.shared.activateFileViewerSelecting([drive.url])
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
