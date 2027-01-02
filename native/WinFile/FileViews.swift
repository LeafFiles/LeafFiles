// 文件列表（详细信息表格）、大图标网格、原生图标渲染
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 原生图标

struct FileIconView: View {
    @ObservedObject private var localization = Localization.shared
    let item: FileItem
    var size: CGFloat = 18
    var isCut: Bool = false
    var showsApplicationIconInRow = false
    @ObservedObject private var defaultApps = DefaultAppService.shared
    @State private var image: NSImage?

    private struct IconRequest: Equatable {
        let itemID: String
        let fileVersion: String
        let size: CGFloat
        let preferredApplication: URL?
    }

    var body: some View {
        let application = showsApplicationIconInRow && item.url.isFileURL && !item.isContainer
            ? defaultApps.customApplication(for: item.url) : nil
        let request = IconRequest(itemID: item.id, fileVersion: "\(item.modified?.timeIntervalSince1970 ?? 0)|\(item.size ?? 0)",
                                  size: size, preferredApplication: application)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else if item.isContainer {
                Image(nsImage: FileIconService.folderPlaceholder)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: item.category.symbol)
                    .font(.system(size: size * 0.82))
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(width: size, height: size)
        // 右下角的关联应用徽标（表示双击时用哪个应用打开）
        .overlay(alignment: .bottomTrailing) {
            if isCut {
                Image(systemName: "scissors")
                    .font(.system(size: max(11, badgeSize), weight: .medium))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .rotationEffect(.degrees(-90))
            } else if let badge {
                Image(nsImage: badge)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: badgeSize, height: badgeSize)
                    // 白色描边让徽标在任何底图上都清晰
                    .background(
                        Circle()
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .frame(width: badgeSize + 1.5, height: badgeSize + 1.5)
                    )
                    .offset(x: badgeSize * 0.18, y: badgeSize * 0.18)
            }
        }
        .task(id: request) { await loadImage(request) }
    }

    /// 右下角徽标：直接同步计算。
    /// DefaultAppService 内部按扩展名缓存解析结果、按应用缓存图标，
    /// 因此重复求值不会频繁访问系统。
    private var badge: NSImage? {
        guard !item.isContainer, size >= 24, !AndroidURL.isAndroid(item.url) else { return nil }
        guard defaultApps.showsBadges else { return nil }
        return defaultApps.badgeIcon(for: item.url, size: badgeSize * 2)
    }

    /// 徽标尺寸：随图标大小缩放，但设上下限以免过大或看不清
    private var badgeSize: CGFloat {
        max(7, min(18, size * 0.42))
    }

    /// 加载图标或缩略图
    private func loadImage(_ request: IconRequest) async {
        // 安卓条目是设备上的路径，本机读不到，用符号图标兜底
        if AndroidURL.isAndroid(item.url) {
            image = nil
            return
        }

        // 图片、视频、PDF 在尺寸足够大时显示真实缩略图
        // （视频为封面帧，PDF 为首页渲染图）。
        // 18pt 行图标不请求媒体缩略图。
        let wantsThumbnail = item.supportsThumbnail && size >= 32
        if wantsThumbnail {
            if let thumb = await ThumbnailService.shared.thumbnail(for: item.url, size: size, version: request.fileVersion).image {
                guard !Task.isCancelled else { return }
                image = thumb
                return
            }
            // 生成失败（损坏或未支持的格式）→ 落到系统图标
        }

        guard !Task.isCancelled else { return }
        let loaded = await FileIconService.icon(for: item.url, preferredApplication: request.preferredApplication,
                                                size: size, version: request.fileVersion)
        guard !Task.isCancelled else { return }
        image = loaded.image
    }
}

// MARK: - 详细信息表格

struct FileTableView: View {
    @AppStorage("FileListFontSize") private var fontSize = 13
    @AppStorage("FileListIconSize") private var iconSize = 18
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject var model: BrowserModel
    @Binding var dialog: DialogKind?
    @State private var dropHover = FileListDropHover()

    private var selection: Binding<Set<String>> {
        Binding(
            get: { model.selectedIDs },
            set: { model.selectedIDs = $0 }
        )
    }

    var body: some View {
        table
            // 从分类/搜索跳转过来时，定位并选中目标文件
            .onReceive(model.$pendingSelectionID.compactMap { $0 }.receive(on: RunLoop.main)) { _ in
                selectPendingItem()
            }
            .onReceive(model.$items.combineLatest(model.$categoryResults, model.$searchResults).receive(on: RunLoop.main)) { _ in
                selectPendingItem()
            }
            // 行以下空白处的右键菜单（Windows 资源管理器行为）
            .background(
                EmptyAreaContextMenu(
                    buildMenu: { FileTableView.makeBackgroundMenu(model: model, dialog: $dialog) }
                )
                .frame(width: 0, height: 0)
            )
    }

    private func selectPendingItem() {
        guard let id = model.pendingSelectionID,
              model.displayedItems.contains(where: { $0.id == id }) else { return }
        model.selectedIDs = [id]
        _ = model.consumePendingSelection()
    }

    /// 表格本体（拆出来便于叠加背景捕获层）
    /// 表头排序绑定：点击列标题即按该列排序（与右键「排序方式」共用模型状态）
    private var sortOrder: Binding<[KeyPathComparator<FileItem>]> {
        Binding(
            get: { [SortOrderBridge.comparator(for: model.sortField, ascending: model.sortAscendingFlag)] },
            set: { newValue in
                guard let first = newValue.first,
                      let field = SortOrderBridge.field(for: first) else { return }
                let ascending = first.order == .forward
                guard field != model.sortField || ascending != model.sortAscendingFlag else { return }
                model.sortByUser(field: field, ascending: ascending)
            }
        )
    }

    private var table: some View {
        let cutIDs = model.cutItemIDs
        return Table(of: FileItem.self, selection: selection, sortOrder: sortOrder) {
            TableColumn(WLocalizedString("column.name", comment: "名称"), value: \FileItem.name, comparator: .localizedStandard) { item in
                HStack(spacing: 6) {
                    FileIconView(item: item, size: CGFloat(iconSize), isCut: cutIDs.contains(item.id), showsApplicationIconInRow: true)
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.url.isFileURL {
                        FinderTagDots(item: item).id(engine.tagRevision)
                    }
                    if item.isSymlink {
                        Image(systemName: "arrowshape.turn.up.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
                .overlay {
                    RenameAnchor(model: model, item: item).padding(.leading, CGFloat(iconSize) + 6)
                }
                .leafHelp(item.url.path)
                .modifier(FileFolderDrop(item: item, model: model, directory: model.currentDirectory, hover: $dropHover))
            }
            .width(min: 200, ideal: 320)

            TableColumn(WLocalizedString("column.modified", comment: "修改日期"), value: \FileItem.sortableModified) { item in
                Text(item.modified.map(Self.dateText) ?? "—")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .modifier(FileFolderDrop(item: item, model: model, directory: model.currentDirectory, hover: $dropHover))
            }
            .width(min: 120, ideal: 150)

            TableColumn(WLocalizedString("column.type", comment: "类型"), value: \FileItem.typeDescription, comparator: .localizedStandard) { item in
                Text(item.typeDescription)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .modifier(FileFolderDrop(item: item, model: model, directory: model.currentDirectory, hover: $dropHover))
            }
            .width(min: 100, ideal: 140)

            TableColumn(WLocalizedString("column.size", comment: "大小"), value: \FileItem.sortableSize) { item in
                Text(item.sizeText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .contentShape(Rectangle())
                    .modifier(FileFolderDrop(item: item, model: model, directory: model.currentDirectory, hover: $dropHover))
            }
            .width(min: 70, ideal: 90)
        } rows: {
            ForEach(model.displayedItems) { item in
                TableRow(item).itemProvider { SidebarFolderDrop.provider(for: item.url) }
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .font(.system(size: CGFloat(fontSize)))
        .environment(\.defaultMinListRowHeight, CGFloat(max(fontSize + 9, iconSize + 4)))
        .contextMenu(forSelectionType: String.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            if let id = ids.first, let item = model.displayedItems.first(where: { $0.id == id }) {
                model.activate(item)
            }
        }
        .onDeleteCommand { model.deleteSelection() }
        // 双击打开：在底层 NSTableView 上直接挂 doubleAction。
        // 这比依赖 SwiftUI 的 primaryAction 可靠 —— 后者在部分情况下不会触发。
        .background(
            TableDoubleClickInstaller(marqueeSelection: { rows in
                model.selectedIDs = Set(rows.compactMap { row in
                    model.displayedItems.indices.contains(row) ? model.displayedItems[row].id : nil
                })
            }, openRow: openRow) { table in
                TableColumnPreferences.install(on: table, kind: "files")
                table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
                table.setDraggingSourceOperationMask(.copy, forLocal: false)
                TableDiagnostics.installDoubleClick(on: table, handler: openRow)
            }
            .frame(width: 0, height: 0)
        )
        .onDrop(of: [.fileURL], delegate: FileListDropDelegate(model: model, directory: model.currentDirectory, hover: $dropHover))
        .overlay { if let feedback = dropHover.visible { FileDropTargetOverlay(feedback: feedback) } }
    }

    private func openRow(_ row: Int) {
        guard model.displayedItems.indices.contains(row) else { return }
        let item = model.displayedItems[row]
        model.selectedIDs = [item.id]
        if AndroidURL.isAndroid(item.url) {
            if let entry = model.androidEntries.first(where: { $0.path == item.url.path }) {
                model.activateAndroid(entry)
            }
        } else {
            model.activate(item)
        }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<String>) -> some View {
        // 使用 Table 提供的菜单目标，避免添加到侧边栏时误用此前选中的行。
        let _ = TabDiagnostics.shared.record(
            "itemMenu",
            detail: "系统给出选中=\(ids.count) 项 → \(ids.isEmpty ? "空白菜单" : "文件菜单")")
        if ids.isEmpty {
            emptyAreaMenu
        } else {
            FileItemContextMenu(engine: engine, model: model, dialog: $dialog,
                                item: model.displayedItems.first { ids.contains($0.id) }, contextIDs: ids)
        }
    }

    @ViewBuilder
    private var emptyAreaMenu: some View {
        FileBackgroundContextMenu(engine: engine, model: model, dialog: $dialog)
    }

    // MARK: - 空白处右键菜单（原生 NSMenu）

    static func makeBackgroundMenu(model: BrowserModel, dialog: Binding<DialogKind?>) -> NSMenu {
        let menu = NSMenu()
        let inFolder = model.currentDirectory != nil && !model.isCategoryView

        func add(_ title: String, _ action: @escaping () -> Void, enabled: Bool = true,
                 key: String = "", symbol: String? = nil) {
            let item = ClosureMenuItem(title: title, closure: action)
            item.isEnabled = enabled
            if !key.isEmpty { item.keyEquivalent = key }
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(item)
        }

        if let directory = model.currentSidebarFolder {
            let alreadyAdded = model.engine.containsFolder(directory)
            add(alreadyAdded ? L("sidebar.add.already", "已在侧边栏")
                            : L("sidebar.add.current", "将当前文件夹添加到侧边栏"), {
                model.addFoldersToSidebar([directory])
            }, enabled: !alreadyAdded, symbol: "sidebar.left")
            menu.addItem(.separator())
        }

        // 新建
        add(L("action.newFolder", "新建文件夹"), { dialog.wrappedValue = .newFolder },
            enabled: inFolder && model.canMutateFiles, key: "N", symbol: "folder.badge.plus")
        add(L("processing.text.new", "从模板新建文件"), { dialog.wrappedValue = .newFile },
            enabled: inFolder, symbol: "doc.badge.plus")
        if model.clipboardHasText {
            add(L("action.pasteClipboardAsFile", "把剪贴板文本存成文件"), {
                _ = model.saveClipboardTextAsFile()
            }, enabled: inFolder, symbol: "doc.on.clipboard")
        }
        menu.addItem(.separator())

        // 粘贴
        add(model.canPaste ? model.pasteTitle(into: model.currentDirectory) : L("action.paste", "粘贴"), { model.paste() },
            enabled: model.canPaste, key: "v", symbol: "clipboard")
        menu.addItem(.separator())

        // 排序
        let sortItem = NSMenuItem(title: L("menu.sortBy", "排序方式"), action: nil, keyEquivalent: "")
        sortItem.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: nil)
        let sortMenu = NSMenu()
        for field in SortField.allCases {
            let item = ClosureMenuItem(title: field.localizedTitle, closure: { [weak model] in
                model?.sortByUser(field: field)
            })
            item.state = model.sortField == field ? .on : .off
            sortMenu.addItem(item)
        }
        sortMenu.addItem(.separator())
        let ascending = ClosureMenuItem(title: L("menu.ascending", "升序"), closure: { [weak model] in
            model?.sortByUser(ascending: true)
        })
        ascending.state = model.sortAscendingFlag ? .on : .off
        sortMenu.addItem(ascending)
        let descending = ClosureMenuItem(title: L("menu.descending", "降序"), closure: { [weak model] in
            model?.sortByUser(ascending: false)
        })
        descending.state = model.sortAscendingFlag ? .off : .on
        sortMenu.addItem(descending)
        sortMenu.addItem(.separator())
        let foldersFirst = ClosureMenuItem(title: L("sort.foldersFirst", "文件夹优先"), closure: { [weak model] in
            guard let model else { return }
            model.sortByUser(foldersFirst: !model.foldersFirst)
        })
        foldersFirst.state = model.foldersFirst ? .on : .off
        sortMenu.addItem(foldersFirst)
        sortItem.submenu = sortMenu
        menu.addItem(sortItem)

        // 视图
        let viewItem = NSMenuItem(title: L("menu.layout", "视图方式"), action: nil, keyEquivalent: "")
        viewItem.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        let viewMenu = NSMenu()
        for layout in model.availableLayouts {
            let option = ClosureMenuItem(title: layout.title, closure: { [weak model] in model?.setLayout(layout) })
            option.state = model.layout == layout ? .on : .off
            viewMenu.addItem(option)
        }
        if model.canRememberFolderDisplay {
            viewMenu.addItem(.separator())
            viewMenu.addItem(ClosureMenuItem(title: model.folderDisplayActionTitle) { [weak model] in model?.toggleFolderDisplay() })
        }
        viewItem.submenu = viewMenu
        menu.addItem(viewItem)

        let hidden = ClosureMenuItem(title: L("action.toggleHidden", "显示/隐藏隐藏文件"), closure: { [weak model] in
            model?.toggleHiddenFiles()
        })
        hidden.state = model.showHidden ? .on : .off
        hidden.image = NSImage(systemSymbolName: "eye", accessibilityDescription: nil)
        menu.addItem(hidden)
        menu.addItem(.separator())

        // 刷新
        add(L("action.reload", "重新载入"), { model.reload() }, key: "r", symbol: "arrow.clockwise")

        // 在访达 / 终端中打开当前目录
        if let dir = model.currentDirectory {
            menu.addItem(.separator())
            add(L("action.revealHere", "在访达中显示当前文件夹"), {
                FinderIntegration.revealInFinder([dir])
            }, symbol: "magnifyingglass")
            add(L("action.copyCurrentPath", "复制当前文件夹路径"), {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(dir.path, forType: .string)
            }, symbol: "link")
        }

        return menu
    }

    static func dateText(_ date: Date) -> String {
        FileItem.formatDate(date)   // 统一实现在模型层，避免多处重复
    }
}

// MARK: - 大图标网格

struct FileIconGridView: View {
    var style: IconGridStyle = .icons
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject var model: BrowserModel
    @Binding var dialog: DialogKind?

    private struct LocateTarget: Equatable { let index: Int; let request = UUID() }
    @State private var locateTarget: LocateTarget?
    @State private var iconPositions: [String: CGPoint] = [:]
    @State private var scrollOffset: CGPoint = .zero
    @State private var dragState = IconGridDragState()
    @State private var dropFeedback: FileDropFeedback?

    private var sizedStyle: IconGridStyle { IconGridStyle(isCard: style.isCard, density: model.gridDensity) }
    private var canArrange: Bool { !model.isCategoryView && !model.isSearching && model.currentDirectory?.isFileURL == true }
    private var positionKey: String { model.currentDirectory.map { FileItem.canonicalID(for: $0) } ?? "" }

    private func loadPositions() {
        guard canArrange else { iconPositions = [:]; return }
        let all = UserDefaults.standard.dictionary(forKey: IconPositionStorage.key) as? [String: [String: [Double]]] ?? [:]
        iconPositions = (all[positionKey] ?? [:]).reduce(into: [:]) { result, pair in
            if pair.value.count == 2, pair.value[0].isFinite, pair.value[1].isFinite {
                let scale = sizedStyle.storedPositionScale
                result[pair.key] = CGPoint(x: min(100_000, max(0, pair.value[0] * scale.width)),
                                           y: min(100_000, max(0, pair.value[1] * scale.height)))
            }
        }
    }

    private func savePosition(_ url: URL, at point: CGPoint) {
        guard canArrange, let current = model.currentDirectory,
              FileItem.canonicalID(for: url.deletingLastPathComponent()) == FileItem.canonicalID(for: current),
              model.displayedItems.contains(where: { $0.id == FileItem.canonicalID(for: url) }) else { return }
        let x = min(100_000, max(0, point.x + scrollOffset.x - (sizedStyle.columnPitch - 10) / 2))
        let y = min(100_000, max(0, point.y + scrollOffset.y - (sizedStyle.pitch - 10) / 2))
        iconPositions[FileItem.canonicalID(for: url)] = CGPoint(x: x, y: y)
        var all = UserDefaults.standard.dictionary(forKey: IconPositionStorage.key) as? [String: [String: [Double]]] ?? [:]
        let scale = sizedStyle.storedPositionScale
        all[positionKey] = iconPositions.mapValues { [$0.x / scale.width, $0.y / scale.height] }
        UserDefaults.standard.set(all, forKey: IconPositionStorage.key)
    }

    private func resetPositions() {
        iconPositions = [:]
        model.resetIconPositions()
    }

    var body: some View {
        NativeIconGrid(style: sizedStyle, items: model.displayedItems, selectedIDs: model.selectedIDs, cutIDs: model.cutItemIDs,
            onSelectionChange: { model.selectedIDs = $0 },
            positions: canArrange ? iconPositions : [:], onScrollOffset: { offset in
                if scrollOffset != offset { scrollOffset = offset }
            }, locateIndex: locateTarget?.index, locateRequest: locateTarget?.request,
            makeTile: { AnyView(tile(for: $0)) },
            onNativeDragItems: { item in model.selectedIDs.contains(item.id) ? model.selectedItems : [item] },
            onNativeDragUpdate: nativeDragUpdate,
            onNativeDragExit: { dropFeedback = nil; nativeDragExit() },
            onNativeDragPrepare: { info in dragState.capturePrepared(sequence: info.draggingSequenceNumber) },
            onNativeSourceMove: { point in nativeSourceMove(point) },
            onNativeSourceEnd: { nativeSourceEnd() },
            onNativeDrop: { info, point in dropFeedback = nil; return nativeDrop(info, point: point) })
            .id(sizedStyle)
            .onChange(of: model.gridDensity) { _ in
                loadPositions()
                if let index = model.displayedItems.firstIndex(where: { model.selectedIDs.contains($0.id) }) {
                    locateTarget = LocateTarget(index: index)
                }
            }
            .onAppear { DragPreviewGeometry.shared.install(); loadPositions(); selectPendingItem() }
            .onChange(of: positionKey) { _ in loadPositions() }
            .onChange(of: canArrange) { _ in loadPositions() }
            .onReceive(NotificationCenter.default.publisher(for: IconPositionStorage.didReset)) { notification in
                if notification.object as? String == positionKey { loadPositions() }
            }
            .onReceive(model.$pendingSelectionID.compactMap { $0 }.receive(on: RunLoop.main)) { _ in
                selectPendingItem()
            }
            .onReceive(model.$items.combineLatest(model.$categoryResults, model.$searchResults).receive(on: RunLoop.main)) { _ in
                DragPreviewGeometry.shared.invalidateTargets()
                selectPendingItem()
            }
        .onDrop(of: [.fileURL], delegate: IconGridFallbackDropDelegate(model: model, canArrange: canArrange,
            place: savePosition, state: dragState, feedback: $dropFeedback))
        .overlay { if let dropFeedback { FileDropTargetOverlay(feedback: dropFeedback) } }
        // 空白处右键菜单（与详细信息视图一致）
        // 未命中原生滚动容器的空白区域仍使用同一份菜单兜底。
        // 磁贴自己的菜单优先，仍由 FileItemContextMenu 处理。
        .contextMenu {
            FileBackgroundContextMenu(engine: engine, model: model, dialog: $dialog)
            if canArrange && !iconPositions.isEmpty {
                Divider()
                Button(L("icon.resetPositions", "重置图标位置")) { resetPositions() }
            }
        }
        .background(
            EmptyAreaContextMenu(
                buildMenu: {
                    let menu = FileTableView.makeBackgroundMenu(model: model, dialog: $dialog)
                    if canArrange && !iconPositions.isEmpty {
                        menu.addItem(.separator())
                        menu.addItem(ClosureMenuItem(title: L("icon.resetPositions", "重置图标位置"), closure: resetPositions))
                    }
                    return menu
                }
            )
            .frame(width: 0, height: 0)
        )
    }

    private func selectPendingItem() {
        guard let id = model.pendingSelectionID,
              let index = model.displayedItems.firstIndex(where: { $0.id == id }) else { return }
        model.selectedIDs = [id]
        locateTarget = LocateTarget(index: index)
        _ = model.consumePendingSelection()
    }

    private func nativeDragUpdate(_ info: NSDraggingInfo) -> NSDragOperation {
        guard let current = model.currentDirectory else { return [] }
        let wasNativeActive = dragState.nativeActive
        dragState.nativeExitGeneration &+= 1
        dragState.nativeActive = true
        let markedLocal = info.draggingPasteboard.types?.contains(NSPasteboard.PasteboardType("local.leaffiles.internal-file-drag")) == true
        let isLocal = dragState.isLocal || DragMoveIndicator.shared.hasPreview || markedLocal
        dragState.isLocal = isLocal
        let cursor = info.draggingDestinationWindow?.convertPoint(toScreen: info.draggingLocation)
        if DragPreviewGeometry.shared.usesManagedDrag, let cursor {
            DragMoveIndicator.shared.positionOverlay(screenCenter: cursor)
        }
        let target = DragPreviewGeometry.shared.destination(currentDirectory: current, local: isLocal, cursor: cursor)
        let localCount = markedLocal ? info.draggingPasteboard.pasteboardItems?.count : nil
        let feedback = SidebarFolderDrop.feedback(current: current, folder: target, localCount: localCount,
                                                  canArrange: canArrange, intent: model.dropIntent(local: markedLocal))
        dragState.isMove = feedback.kind == .move
        let operation = FileDropPolicy.permittedOperation(preferMove: dragState.isMove, allowed: info.draggingSourceOperationMask)
        let visible = operation.isEmpty || !current.isFileURL ? nil : feedback
        if visible != dropFeedback { dropFeedback = visible }
        let show = visible?.kind == .move
        if ProcessInfo.processInfo.environment["WINFILE_DRAG_GEOMETRY"] == "1",
           ProcessInfo.processInfo.systemUptime >= dragState.nextGeometrySample {
            dragState.nextGeometrySample = ProcessInfo.processInfo.systemUptime + 0.5
            let details = DragPreviewGeometry.shared.diagnosticOffsets(currentDirectory: current, local: isLocal, eventCursor: cursor)
            TabDiagnostics.shared.record("grid.drag.geometry", detail: "folder=\(target != nil) scissors=\(show) \(DragMoveIndicator.shared.diagnosticStatus) \(details)")
        }
        if dragState.destination != target || dragState.showsMoveIndicator != show || !wasNativeActive {
            dragState.destination = target
            dragState.showsMoveIndicator = show
            DragMoveIndicator.shared.setVisible(show)
            TabDiagnostics.shared.record("grid.native.drag.target", detail: "folder=\(target != nil) scissors=\(show) sourceMask=\(info.draggingSourceOperationMask.rawValue)")
        }
        // SwiftUI's source may offer only copy even when our file policy is a
        // move. The system needs an allowed operation to deliver the drop; the
        // actual move/copy decision remains in model.dropFiles.
        return operation
    }

    private func nativeSourceMove(_ screenPoint: NSPoint?) {
        guard DragPreviewGeometry.shared.usesManagedDrag, let current = model.currentDirectory else { return }
        dragState.nativeExitGeneration &+= 1
        dragState.isLocal = true
        let target = screenPoint.flatMap {
            DragPreviewGeometry.shared.destination(currentDirectory: current, local: true, cursor: $0)
        }
        let feedback = SidebarFolderDrop.feedback(current: current, folder: target,
            localCount: SidebarFolderDrop.currentDraggedURLs.count, canArrange: canArrange, intent: model.dropIntent(local: true))
        dragState.isMove = feedback.kind == .move
        if dragState.nativeActive, dropFeedback != nil, dropFeedback != feedback { dropFeedback = feedback }
        let show = feedback.kind == .move
        if dragState.destination != target || dragState.showsMoveIndicator != show {
            dragState.destination = target
            dragState.showsMoveIndicator = show
            if dragState.nativeActive { DragMoveIndicator.shared.setVisible(show) }
            TabDiagnostics.shared.record("grid.source.drag.target", detail: "folder=\(target != nil) scissors=\(show)")
        }
    }

    private func nativeSourceEnd() {
        dropFeedback = nil
        dragState.nativeExitGeneration &+= 1
        dragState.nativeActive = false
        dragState.isLocal = false
        dragState.isMove = false
        dragState.destination = nil
        dragState.showsMoveIndicator = false
        DragMoveIndicator.shared.setVisible(false)
    }

    private func nativeDragExit() {
        // The source session continues to supply position while the pointer
        // crosses hosted destination views; it owns the indicator state.
        if DragPreviewGeometry.shared.usesManagedDrag { return }
        if ProcessInfo.processInfo.environment["WINFILE_DRAG_GEOMETRY"] == "1" {
            TabDiagnostics.shared.record("grid.native.exit", detail: DragMoveIndicator.shared.diagnosticStatus)
        }
        // Crossing between hosted views produces exit/enter pairs. Clear the
        // actionable target immediately, but defer hiding the indicator so a
        // same-session re-entry does not visibly flicker.
        dragState.destination = nil
        dragState.nativeExitGeneration &+= 1
        let generation = dragState.nativeExitGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard dragState.nativeExitGeneration == generation else { return }
            dragState.nativeActive = false
            dragState.isLocal = false
            dragState.isMove = false
            dragState.showsMoveIndicator = false
            DragMoveIndicator.shared.setVisible(false)
        }
    }

    private func nativeDrop(_ info: NSDraggingInfo, point: NSPoint) -> Bool {
        guard let current = model.currentDirectory else { return false }
        let prepared = dragState.takePrepared(sequence: info.draggingSequenceNumber)
        let target = prepared?.destination ?? (prepared == nil ? dragState.destination : nil)
        let local = prepared?.isLocal ?? dragState.isLocal
        let urls = (info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let sources = urls.isEmpty && local ? SidebarFolderDrop.currentDraggedURLs : urls
        let incomplete = local && DragPreviewGeometry.shared.usesManagedDrag && !urls.isEmpty
            && urls.count != SidebarFolderDrop.currentDraggedURLs.count
        TabDiagnostics.shared.record("grid.native.drag.drop", detail: "folder=\(target != nil) count=\(sources.count)")
        dragState.destination = nil
        dragState.isLocal = false
        dragState.isMove = false
        dragState.showsMoveIndicator = false
        dragState.nativeActive = false
        dragState.nativeExitGeneration &+= 1
        DragPreviewGeometry.shared.restoreSourceIcon()
        if incomplete {
            model.statusMessage = L("operation.dropReadFailed", "无法读取拖入的部分文件，请重试。")
            return false
        }
        guard !sources.isEmpty else { return false }
        let markedLocal = info.draggingPasteboard.types?.contains(NSPasteboard.PasteboardType("local.leaffiles.internal-file-drag")) == true
        let intent = model.dropIntent(local: markedLocal)
        if let target {
            model.dropFiles(sources, from: current, to: target, intent: intent)
        } else if canArrange, sources.count == 1,
                  FileItem.canonicalID(for: sources[0].deletingLastPathComponent()) == FileItem.canonicalID(for: current) {
            savePosition(sources[0], at: point)
        } else {
            model.dropFiles(sources, from: current, to: current, intent: intent)
        }
        return true
    }

    private func tile(for item: FileItem) -> some View {
        FileTile(model: model, style: sizedStyle, item: item, selected: model.selectedIDs.contains(item.id), isCut: model.cutItemIDs.contains(item.id), folderCovers: model.showsFolderCovers && !model.isSearching && !model.isCategoryView)
            // 图标视图没有 NSTableView，双击通过标记交给窗口级鼠标监听处理
            .background(
                FileTileMarker(item: item) {
                    model.selectedIDs = [item.id]
                    model.activate(item)
                }
            )
            .onTapGesture {
                let flags = NSEvent.modifierFlags
                model.select(item, extend: flags.contains(.shift), toggle: flags.contains(.command))
            }
            .onTapGesture(count: 2) { model.activate(item) }
            // 与列表视图共用同一份菜单，保证功能完全一致
            .contextMenu {
                FileItemContextMenu(engine: engine, model: model, dialog: $dialog, item: item)
            }
    }
}

struct FileDropTargetOverlay: View {
    let feedback: FileDropFeedback
    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
            Text(feedback.label)
                .font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6)).padding(8)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Keeps the SwiftUI hosting surface registered as a destination; the native
/// document view handles its own drops without having its state cleared here.
struct IconGridFallbackDropDelegate: DropDelegate {
    let model: BrowserModel
    let canArrange: Bool
    let place: (URL, CGPoint) -> Void
    let state: IconGridDragState
    @Binding var feedback: FileDropFeedback?

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let directory = model.currentDirectory else { return nil }
        if state.nativeActive { return DropProposal(operation: state.isMove ? .move : .copy) }
        let markedLocal = SidebarFolderDrop.isLocal(info)
        let local = markedLocal || DragMoveIndicator.shared.hasPreview
        let target = DragPreviewGeometry.shared.destination(currentDirectory: directory, local: local)
        let count = markedLocal ? info.itemProviders(for: [.fileURL]).count : nil
        let preview = SidebarFolderDrop.feedback(current: directory, folder: target, localCount: count,
                                                 canArrange: canArrange, intent: model.dropIntent(local: markedLocal))
        let move = preview.kind == .move
        if directory.isFileURL, preview != feedback { feedback = preview }
        let show = preview.kind == .move
        state.isLocal = local
        state.isMove = move
        state.destination = target
        state.showsMoveIndicator = show
        DragMoveIndicator.shared.setVisible(show)
        return DropProposal(operation: move ? .move : .copy)
    }
    func dropExited(info: DropInfo) {
        if !state.nativeActive { feedback = nil; DragMoveIndicator.shared.setVisible(false) }
    }
    func performDrop(info: DropInfo) -> Bool {
        feedback = nil
        guard let directory = model.currentDirectory else { return false }
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }
        // Keep the most recent accepted drag target; querying the global mouse
        // position after release can resolve a different location.
        let target = state.destination
        let point = info.location
        state.destination = nil
        state.isLocal = false
        state.isMove = false
        state.showsMoveIndicator = false
        DragPreviewGeometry.shared.restoreSourceIcon()
        let intent = model.dropIntent(local: SidebarFolderDrop.isLocal(info))
        SidebarFolderDrop.load(providers) { urls, failed in
            if let target { model.dropFiles(urls, from: directory, to: target, failed: failed, intent: intent) }
            else if canArrange, failed == 0, urls.count == 1,
                    FileItem.canonicalID(for: urls[0].deletingLastPathComponent()) == FileItem.canonicalID(for: directory) {
                place(urls[0], point)
            } else { model.dropFiles(urls, from: directory, to: directory, failed: failed, intent: intent) }
        }
        return true
    }
}

/// Table 的空目标菜单与网格空白区域共用，覆盖未命中 NSScrollView 的区域。
struct FileBackgroundContextMenu: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject var model: BrowserModel
    @Binding var dialog: DialogKind?

    var body: some View {
        if let directory = model.currentSidebarFolder {
            Button(engine.containsFolder(directory)
                   ? L("sidebar.add.already", "已在侧边栏")
                   : L("sidebar.add.current", "将当前文件夹添加到侧边栏")) {
                model.addFoldersToSidebar([directory])
            }
            .disabled(engine.containsFolder(directory))
            Divider()
        }
        Button(WLocalizedString("action.newFolder", comment: "新建文件夹")) { dialog = .newFolder }
            .disabled(!model.supportsDirectoryCreation || !model.canMutateFiles)
        Button(L("processing.text.new", "从模板新建文件")) { dialog = .newFile }
            .disabled(!model.supportsDirectoryCreation)
        if model.clipboardHasText {
            Button(WLocalizedString("action.pasteClipboardAsFile", comment: "把剪贴板文本存成文件")) {
                _ = model.saveClipboardTextAsFile()
            }
            .disabled(!model.supportsDirectoryCreation)
        }
        Divider()
        Button(model.canPaste ? model.pasteTitle(into: model.currentDirectory) : L("action.paste", "粘贴")) { model.paste() }
            .disabled(!model.canPaste)
        Divider()
        Button(WLocalizedString("action.toggleHidden", comment: "显示/隐藏隐藏文件")) { model.toggleHiddenFiles() }
        Button(WLocalizedString("action.reload", comment: "重新载入")) { model.reload() }
    }
}


/// 文件右键菜单（列表视图与图标视图**共用同一份**，保证功能一致）
struct FileItemContextMenu: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject var model: BrowserModel
    @Binding var dialog: DialogKind?
    /// 被右键的那一项（单选时用于「打开方式」「重命名」）
    let item: FileItem?
    var contextIDs: Set<String>? = nil
    /// 当前选中项（多选时部分操作作用于全部选中项）
    private var sidebarTargets: [FileItem] {
        if model.isWeChatAttachmentsView { return model.selectedItems }
        return model.sidebarContextItems(item: item, ids: contextIDs)
    }

    private func withContextSelection(_ targets: [FileItem], _ action: () -> Void) {
        guard !targets.isEmpty else { return }
        if !model.isWeChatAttachmentsView { model.selectedIDs = Set(targets.map(\.id)) }
        action()
    }

    private var sidebarFolders: [FileItem] {
        sidebarTargets.filter { $0.isBrowsableFolder && $0.url.isFileURL && $0.url.pathExtension.lowercased() != "app" }
    }

    private var archiveTargets: [URL] {
        sidebarTargets.filter { !$0.isDirectory && $0.url.isFileURL && ArchiveService.isArchive($0.url) }.map(\.url)
    }

    private var singleContextArchive: URL? { sidebarTargets.count == 1 ? archiveTargets.first : nil }

    @ViewBuilder
    private var processingActions: some View {
        let targets = sidebarTargets
        if model.canMutateFiles, !targets.isEmpty, targets.allSatisfy({ !$0.isDirectory && $0.url.isFileURL }) {
            if targets.allSatisfy({ $0.url.pathExtension.lowercased() == "pdf" }) {
                Button(targets.count == 1 ? L("processing.pdf.title", "处理 PDF") :
                       FileProcessingService.PDFAction.merge.title) {
                    dialog = .processFiles(.pdf(targets.map(\.url)))
                }
            }
            if targets.count == 1, let target = targets.first {
                if UTType(filenameExtension: target.url.pathExtension)?.conforms(to: .image) == true {
                    Button(L("processing.image.title", "处理图片")) { dialog = .processFiles(.image(target.url)) }
                }
                if EditableTextFile.supports(target.url) {
                    Button(L("processing.text.edit", "在 LeafFiles 中编辑文本")) { dialog = .editText(target.url) }
                }
            }
        }
    }

    var body: some View {
        let targets = sidebarTargets
        let selectedCount = targets.count
        Button(WLocalizedString("action.open", comment: "打开")) { withContextSelection(targets, model.openSelection) }
        if !sidebarTargets.isEmpty, sidebarTargets.allSatisfy({ $0.url.isFileURL }) {
            FinderTagMenu(urls: targets.map(\.url), model: model)
            Button(L("shelf.add", "加入文件中转区")) { FileShelfPanel.shared.collectFiles(sidebarTargets.map(\.url)) }
        }
        if !sidebarFolders.isEmpty {
            let alreadyAdded = sidebarFolders.allSatisfy { engine.containsFolder($0.url) }
            Button(alreadyAdded ? L("sidebar.add.already", "已在侧边栏")
                   : sidebarFolders.count == 1 ? L("sidebar.add.folder", "添加到侧边栏")
                   : L("sidebar.add.folders", "将 %d 个文件夹添加到侧边栏", sidebarFolders.count)) {
                model.addFoldersToSidebar(sidebarTargets.map(\.url))
            }
            .disabled(alreadyAdded)
        }
        if !model.isAndroidPath || !model.selectedAndroidEntries.filter({ !$0.isDirectory }).isEmpty {
            Button(L("action.quickLook", "快速预览")) {
                if let archive = singleContextArchive { model.previewArchive(archive) }
                else { withContextSelection(targets, model.previewSelection) }
            }
        }
        // 安卓文件在本机没有可用的打开方式，只在本地条目上提供
        if selectedCount <= 1, let item, !AndroidURL.isAndroid(item.url) {
            Button(WLocalizedString("action.openWith", comment: "打开方式…")) { model.requestOpenWith(item) }
            // 仅在本应用内生效的默认打开方式（不改动 macOS 的关联设置）
            Menu(L("assoc.menu", "默认打开方式（仅本应用）")) {
                if let ext = FileAssociations.key(for: item.url) {
                    let current = FileAssociations.shared.displayName(forExtension: ext)
                    Text(current == nil
                         ? L("assoc.currentSystem", "当前：跟随系统")
                         : L("assoc.current", "当前：%@", current ?? ""))
                    Divider()
                    // 候选应用：系统为该类型推荐的 + 手动选择
                    ForEach(engine.applications(for: item), id: \.path) { app in
                        Button(app.deletingPathExtension().lastPathComponent) {
                            model.setDefaultApplication(app, for: item)
                        }
                    }
                    Divider()
                    Button(L("assoc.choose", "选择其它应用…")) { model.requestOpenWith(item, remember: true) }
                    if current != nil {
                        Button(L("assoc.clear", "恢复跟随系统")) {
                            model.clearDefaultApplication(for: item)
                        }
                    }
                } else {
                    Text(L("assoc.error.noExtension", "该文件没有扩展名，无法按类型设置。"))
                }
            }
        }
        // 分类视图与搜索结果中的文件不在当前目录，提供"回到真实位置"的入口
        if let item, model.isAggregatedView, !AndroidURL.isAndroid(item.url) {
            Button(L("action.openContainingFolder", "打开所在文件夹")) {
                model.openContainingFolder(of: item)
            }
        }
        Divider()
        if let item, AndroidURL.isAndroid(item.url) {
            Button(L("android.downloadToLocal", "下载到本机…")) {
                withContextSelection(targets, model.downloadSelectedToLocalFolder)
            }
        } else {
            Button(WLocalizedString("action.reveal", comment: "在访达中显示")) { withContextSelection(targets, model.revealSelection) }
        }
        processingActions
        Divider()
        Button(WLocalizedString("action.cut", comment: "剪切")) { withContextSelection(targets, model.cutSelectionToClipboard) }
        Button(WLocalizedString("action.copy", comment: "复制")) { withContextSelection(targets, model.copySelectionToClipboard) }
        if selectedCount == 1, let folder = targets.first, folder.isBrowsableFolder {
            Button(model.pasteTitle(into: folder.url)) { model.paste(into: folder.url) }
                .disabled(!model.canPaste(into: folder.url))
                .accessibilityIdentifier("files.pasteIntoFolder")
        }
        if model.showsFileList, !targets.isEmpty, targets.allSatisfy({ $0.url.isFileURL }) {
            Button(L("shelf.moveTo", "移动到…")) { model.chooseMoveDestination(for: targets) }
                .disabled(!model.canMutateFiles)
                .accessibilityIdentifier("files.moveTo")
        }
        Menu(WLocalizedString("action.copyAs", comment: "复制为")) {
            Button(WLocalizedString("action.copyPath", comment: "完整路径")) { withContextSelection(targets) { model.copyPathToClipboard() } }
            Button(WLocalizedString("action.copyName", comment: "文件名")) { withContextSelection(targets, model.copyNameToClipboard) }
            Button(WLocalizedString("action.copyDir", comment: "所在目录")) {
                withContextSelection(targets) { model.copyPathToClipboard(includeDirectory: true) }
            }
        }
        Divider()
        // 压缩与解压（安卓路径不适用，走 MTP 无对应能力）
        if !model.isAndroidPath {
            if let archive = singleContextArchive {
                Button(L("archive.preview.title", "预览压缩包")) { model.previewArchive(archive) }
            }
            if model.canMutateFiles, !archiveTargets.isEmpty {
                Button(model.currentDirectory == nil ? L("action.extractBeside", "解压到所在文件夹") : L("action.extractHere", "解压到当前文件夹")) { model.extractArchives(archiveTargets) }
                Button(L("action.extractFolder", "解压到独立文件夹")) { model.extractArchives(archiveTargets, createFolder: true) }
                Button(L("action.extractTo", "解压到…")) { model.chooseExtractionDestination(for: archiveTargets) }
            }
            let itemsToZip = sidebarTargets
            Button(L("action.compress", "压缩为 zip")) { model.compressSelection(itemsToZip) }
                .disabled(!model.canCompress(itemsToZip))
            Button(L("action.compressWindows", "压缩为 ZIP（检查 Windows 文件名）")) {
                model.compressSelection(itemsToZip, checkWindowsNames: true)
            }.disabled(!model.canCompress(itemsToZip))
            Divider()
        }
        Button(WLocalizedString("menu.duplicate", comment: "制作副本")) { withContextSelection(targets, model.duplicateSelection) }
        if selectedCount > 1, !model.isAndroidPath {
            Button(L("rename.batch", "批量重命名")) { dialog = .batchRename(targets) }
                .disabled(!model.canMutateFiles)
        }
        Button(WLocalizedString("action.rename", comment: "重命名…")) {
            if let target = targets.first, !InlineRenameHost.begin(target, in: model) { dialog = .rename(target) }
        }
        .disabled(selectedCount != 1)
        Button(model.deleteActionTitle, role: .destructive) {
            withContextSelection(targets) { model.deleteSelection() }
        }
        Divider()
        Button(WLocalizedString("action.getInfo", comment: "显示简介")) {
            let targets = sidebarTargets
            if targets.allSatisfy({ $0.url.isFileURL }) {
                model.showFinderInfo(for: targets)
            } else {
                NotificationCenter.default.post(name: .winFileGetInfo, object: model.tabManager)
            }
        }
    }
}

struct FileTile: View {
    let model: BrowserModel
    let style: IconGridStyle
    @ObservedObject private var localization = Localization.shared
    let item: FileItem
    let selected: Bool
    var isCut: Bool = false
    var folderCovers = false
    @ObservedObject private var defaultApps = DefaultAppService.shared

    var body: some View {
        NativeFileTile(model: model, style: style, item: item, selected: selected, badge: badge, isCut: isCut, folderCovers: folderCovers)
        .frame(maxWidth: .infinity, minHeight: style.pitch - 10, maxHeight: style.pitch - 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.name + " " + (item.isContainer ? item.typeDescription : item.sizeText)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var badge: NSImage? {
        guard !item.isContainer, defaultApps.showsBadges, !AndroidURL.isAndroid(item.url) else { return nil }
        return defaultApps.badgeIcon(for: item.url, size: 36)
    }
}
