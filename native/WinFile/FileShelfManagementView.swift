import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FileShelfManagementView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var store: FileShelfStore
    @ObservedObject private var archive = FileShelfArchive.shared
    @State private var selectedIDs = Set<String>()
    @State private var searchQuery = ""
    @State private var scope = FileShelfScope.all
    @State private var collectionEditor: CollectionEditor?
    @State private var confirmsDissolve = false
    @State private var confirmsClear = false
    @State private var isDropTarget = false
    @State private var transferRequest: TransferRequest?

    init(model: BrowserModel, store: FileShelfStore? = nil) {
        self.model = model
        self.store = store ?? .shared
    }

    private struct TransferRequest: Identifiable {
        let id = UUID()
        let entries: [FileShelfEntry]
        let mode: FSEngine.TransferMode

        var title: String {
            mode == .copy ? L("shelf.copyTo", "复制到…") : L("shelf.moveTo", "移动到…")
        }
    }

    private struct CollectionEditor: Identifiable {
        let id = UUID()
        var existing: FileShelfCollection?
        var entries: [FileShelfEntry] = []
    }

    private var visibleEntries: [FileShelfEntry] { store.matchingEntries(searchQuery, in: scope) }
    private var selection: [FileShelfEntry] { entries(matching: selectedIDs) }
    private var currentGroup: FileShelfCollection? { store.collections.first { $0.id == scope.collectionID } }
    private var scopeTitle: String {
        if scope == .ungrouped { return L("shelf.collection.ungrouped", "未分组") }
        return currentGroup?.name ?? L("shelf.collection.all", "所有项目")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                header(compact: false)
                header(compact: true)
                VStack(alignment: .leading, spacing: 8) {
                    shelfHeading
                    HStack { collectionMenu; Spacer(minLength: 4); pasteButton(compact: true) }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 15)
            .background(LinearGradient(colors: [WorkspaceAppearance.ink.opacity(0.08), WorkspaceAppearance.ink.opacity(0.025)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            Divider()
            if store.entries.isEmpty && scope == .all {
                emptyShelf
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { collectionCount; Spacer(minLength: 8); searchField.frame(width: 205); if canClearShelf { clearShelfButton } }
                    HStack(spacing: 8) { searchField; if canClearShelf { clearShelfButton } }
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                if visibleEntries.isEmpty && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emptyShelf
                } else if visibleEntries.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass").font(.system(size: 25)).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(L("shelf.noMatches", "没有匹配的文件")).font(.headline)
                        Button(L("shelf.clearSearch", "清除搜索")) { searchQuery = "" }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GeometryReader { geometry in fileTable(width: geometry.size.width) }
                }
            }
            if !store.entries.isEmpty || archive.busy || archive.result != nil {
                Divider()
                selectionBar
            }
            if let message = store.message {
                Label(message, systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(InterfaceStyle.canvas)
        .background(FileKeyboardShortcuts(model: model, removeShelfSelection: removeSelection).frame(width: 0, height: 0))
        .contentShape(Rectangle())
        .onDrop(of: FileShelfDrop.types, isTargeted: $isDropTarget) { providers in
            guard !FileShelfDrop.isPrivateOnly(providers) else { store.message = FileShelfDrop.privateDragHint; return false }
            let destination = scope
            return FileShelfDrop.receive(providers, store: store) { urls, skipped in store.add(urls, unreadable: skipped, in: destination) }
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: store.entries) { entries in
            selectedIDs.formIntersection(entries.map(\.id))
            if entries.isEmpty { searchQuery = "" }
        }
        .onChange(of: visibleEntries.map(\.id)) { ids in selectedIDs.formIntersection(ids) }
        .onChange(of: store.collections.map(\.id)) { ids in
            if let id = scope.collectionID, !ids.contains(id) { scope = .all }
        }
        .sheet(item: $collectionEditor) { editor in
            FileShelfCollectionEditor(store: store, group: editor.existing, entries: editor.entries) { id in
                if editor.existing == nil {
                    scope = .collection(id)
                    searchQuery = ""
                    selectedIDs = Set(editor.entries.map(\.id))
                }
            }
        }
        .alert(L("shelf.collection.dissolve", "解散分组"), isPresented: $confirmsDissolve, presenting: currentGroup) { group in
            Button(L("button.cancel", "取消"), role: .cancel) {}
            Button(L("shelf.collection.dissolve", "解散分组"), role: .destructive) { store.dissolveCollection(group.id) }
        } message: { group in Text(L("shelf.collection.dissolveHint", "「%@」中的项目将保留在中转区的「未分组」里。", group.name)) }
        .fileShelfClearConfirmation(isPresented: $confirmsClear, store: store)
        .sheet(item: $transferRequest) { request in
            FolderPickerSheet(initialDirectory: request.entries.first?.url.deletingLastPathComponent(),
                              title: request.title) { directory in
                let queued = Set(store.entries)
                let available = request.entries.filter { queued.contains($0) && !store.unavailable.contains($0.id) }
                guard !available.isEmpty else { return L("shelf.unavailable", "源已移动、被替换或暂时无法访问") }
                guard model.canMutateFiles else { return L("shelf.transferBusy", "请等待当前文件操作完成。") }
                return model.transferShelfEntries(available, to: directory, mode: request.mode)
            }
        }
    }

    private var shelfHeading: some View {
        WorkspaceHeading(title: L("shelf.title", "文件中转区"), symbol: "tray.2")
    }

    private func header(compact: Bool) -> some View {
        HStack(spacing: 12) {
            shelfHeading
            Spacer(minLength: 0)
            collectionMenu
            pasteButton(compact: compact)
        }
    }

    private func pasteButton(compact: Bool) -> some View {
        let title = L("shelf.pasteImage", "粘贴图片或文件")
        return Button { FileShelfDrop.paste(to: scope, store: store) } label: {
            Label(title, systemImage: "doc.on.clipboard").labelStyle(ShelfActionLabelStyle(compact: compact))
        }
        .buttonStyle(.borderedProminent).controlSize(.large).tint(WorkspaceAppearance.ink)
        .fileShelfButtonHelp(title, detail: L("shelf.pasteImageHint", "粘贴图片或文件。直接导入的图片保存在「图片/LeafFiles」。"))
        .accessibilityIdentifier("shelf.paste")
    }

    private var canClearShelf: Bool { scope == .all && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var collectionMenu: some View {
        Menu {
            Picker(L("shelf.collection.filter", "查看分组"), selection: $scope) {
                Text(L("shelf.collection.all", "所有项目")).tag(FileShelfScope.all)
                Text(L("shelf.collection.ungrouped", "未分组")).tag(FileShelfScope.ungrouped)
                ForEach(store.collections) { group in Text(group.name).tag(FileShelfScope.collection(group.id)) }
            }.pickerStyle(.inline)
            Divider()
            Button(selection.isEmpty ? L("shelf.collection.create", "新建分组…") : L("shelf.collection.fromSelection", "从所选项目新建分组…")) {
                collectionEditor = CollectionEditor(entries: selection)
            }.accessibilityIdentifier("shelf.collection.create")
            if let currentGroup {
                Button(L("shelf.collection.rename", "重命名分组…")) { collectionEditor = CollectionEditor(existing: currentGroup) }
                    .accessibilityIdentifier("shelf.collection.rename")
                Button(L("shelf.collection.dissolve", "解散分组"), role: .destructive) { confirmsDissolve = true }
                    .accessibilityIdentifier("shelf.collection.dissolve")
            }
        } label: {
            Label { Text(scopeTitle).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: "folder") }
        }
        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 160, alignment: .trailing)
        .accessibilityLabel(L("shelf.collection.filter", "查看分组")).accessibilityValue(scopeTitle)
        .accessibilityIdentifier("shelf.collection.filter")
    }

    private var collectionCount: some View {
        HStack(spacing: 8) {
            Text(L("shelf.items", "%d 项", visibleEntries.count)).font(.subheadline.weight(.semibold)).monospacedDigit()
            let sources = Set(visibleEntries.map { $0.url.deletingLastPathComponent() })
            if !sources.isEmpty {
                Text(L("shelf.sourceCount", "来自 %d 个文件夹", sources.count)).font(.caption).foregroundStyle(.secondary)
            }
        }.fixedSize()
    }

    private var searchField: some View {
        FileShelfSearchField(query: Binding(get: { searchQuery }, set: { query in
            searchQuery = query
            selectedIDs.formIntersection(store.matchingEntries(query, in: scope).map(\.id))
        }))
    }

    private var clearShelfButton: some View {
        Button { confirmsClear = true } label: { Image(systemName: "trash") }
            .buttonStyle(LeafToolbarButtonStyle())
            .fileShelfButtonHelp(L("shelf.clear", "清空中转区"), detail: L("shelf.clearHint", "所有项目都会从中转区移出，原文件仍保留在原位。"))
            .accessibilityIdentifier("shelf.management.clear")
    }

    private var emptyShelf: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 33, weight: .medium)).foregroundStyle(WorkspaceAppearance.ink)
                .frame(width: 70, height: 64)
                .background(WorkspaceAppearance.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)
            Text(L("shelf.empty", "拖入文件或文件夹")).font(.title3.weight(.semibold))
            Text(scope == .all ? L("shelf.emptySourceHint", "也可在文件的右键菜单中选择「加入文件中转区」。")
                 : L("shelf.collection.emptyHint", "拖入或粘贴文件，或从「所有项目」将已有文件移至此处。"))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(18).frame(maxWidth: 540, minHeight: 150, idealHeight: 215, maxHeight: 230)
        .background(WorkspaceAppearance.ink.opacity(isDropTarget ? 0.08 : 0.025), in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15).strokeBorder(WorkspaceAppearance.ink.opacity(isDropTarget ? 0.65 : 0.24),
                style: StrokeStyle(lineWidth: 1, dash: [6, 5])).allowsHitTesting(false)
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var selectionBar: some View {
        let selected = selection
        let available = availableEntries(from: selected)
        return ViewThatFits(in: .horizontal) {
            selectionRow(selected, available: available, compact: false)
            selectionRow(selected, available: available, compact: true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    selectionStatus(selected)
                    Spacer(minLength: 0)
                    FileShelfArchiveActions(entries: selected)
                }
                HStack(spacing: 6) {
                    transferButtons(available, compact: true)
                    Spacer(minLength: 4)
                    FileShelfShareButton(entries: available)
                    selectionMenu(selected, available: available)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(InterfaceStyle.chrome)
    }

    private func selectionRow(_ selected: [FileShelfEntry], available: [FileShelfEntry], compact: Bool) -> some View {
        HStack(spacing: 8) {
            selectionStatus(selected)
            Spacer(minLength: 4)
            transferButtons(available, compact: compact)
            Divider().frame(height: 17)
            FileShelfArchiveActions(entries: selected)
            FileShelfShareButton(entries: available)
            selectionMenu(selected, available: available)
        }
    }

    @ViewBuilder
    private func selectionStatus(_ selected: [FileShelfEntry]) -> some View {
        Text(L("shelf.selection", "已选 %d 项", selected.count))
            .font(.caption.weight(.medium)).foregroundStyle(selected.isEmpty ? Color.secondary : WorkspaceAppearance.ink)
            .monospacedDigit().fixedSize()
        FileShelfClearSelectionButton(hasSelection: !selected.isEmpty) { selectedIDs = [] }
    }

    private func selectionMenu(_ selected: [FileShelfEntry], available: [FileShelfEntry]) -> some View {
        Menu {
            if selected.count == 1 {
                Button(L("action.open", "打开")) { open(available) }
                    .disabled(available.isEmpty).accessibilityIdentifier("shelf.management.open")
                Button(L("action.openContainingFolder", "打开所在文件夹")) { locate(available) }
                    .disabled(available.isEmpty).accessibilityIdentifier("shelf.management.locate")
                Divider()
            }
            fileActions(for: selected, includesTransfers: false)
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityIdentifier("shelf.management.actions").disabled(selected.isEmpty)
        .fileShelfButtonHelp(L("shelf.actions", "所选项目操作"))
    }

    private func transferButtons(_ entries: [FileShelfEntry], compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button { transferRequest = TransferRequest(entries: entries, mode: .copy) } label: {
                Label(L("shelf.copyTo", "复制到…"), systemImage: "doc.on.doc")
                    .labelStyle(ShelfActionLabelStyle(compact: compact))
            }.fileShelfButtonHelp(L("shelf.copyTo", "复制到…"))
            Button { transferRequest = TransferRequest(entries: entries, mode: .move) } label: {
                Label(L("shelf.moveTo", "移动到…"), systemImage: "arrow.turn.up.right")
                    .labelStyle(ShelfActionLabelStyle(compact: compact))
            }.fileShelfButtonHelp(L("shelf.moveTo", "移动到…"))
            FileShelfRecentDestinationMenu(entries: entries, model: model, compact: compact)
        }
        .controlSize(.small).disabled(entries.isEmpty || !model.canMutateFiles)
    }

    private func fileTable(width: CGFloat) -> some View {
        let usableWidth = max(220, width - 32)
        let nameWidth = (usableWidth * 0.46).rounded(.down)
        let sourceWidth = usableWidth - nameWidth
        return Table(visibleEntries, selection: $selectedIDs) {
            TableColumn(L("column.name", "名称")) { entry in
                let unavailable = store.unavailable.contains(entry.id)
                HStack(spacing: 9) {
                    FileShelfIcon(entry: entry, unavailable: unavailable, size: 27)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        if unavailable {
                            Text(store.isRefreshing ? L("shelf.checking", "正在检查") : L("shelf.missing", "暂不可用"))
                                .font(.caption).foregroundStyle(.secondary)
                                .leafHelp(L("shelf.unavailable", "源已移动、被替换或暂时无法访问"))
                        } else if scope == .all, let id = entry.collectionID, let group = store.collections.first(where: { $0.id == id }) {
                            Text(group.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }.leafHelp(entry.path)
            }.width(min: 105, ideal: nameWidth)
            TableColumn(L("shelf.originalFolder", "所在文件夹")) { entry in
                let parent = entry.url.deletingLastPathComponent().standardizedFileURL
                let ancestor = parent.deletingLastPathComponent()
                let fullPath = FileSystemService.abbreviate(ancestor)
                let shortPath = ancestor.pathComponents.count > 2 ? "…/" + ancestor.lastPathComponent : fullPath
                Button { locate([entry]) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "folder").foregroundStyle(WorkspaceAppearance.ink).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(parent.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            if parent.path != "/" {
                                ViewThatFits(in: .horizontal) {
                                    Text(verbatim: fullPath).fixedSize()
                                    Text(verbatim: shortPath).lineLimit(1).truncationMode(.middle)
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.frame(maxWidth: sourceWidth - 12, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(store.unavailable.contains(entry.id))
                .leafHelp(parent.path)
                .accessibilityLabel(L("action.openContainingFolder", "打开所在文件夹") + " " + parent.path)
            }.width(min: 100, ideal: sourceWidth)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .environment(\.defaultMinListRowHeight, 44)
        .contextMenu(forSelectionType: String.self) { ids in
            let entries = entries(matching: ids)
            if entries.count == 1 {
                let available = availableEntries(from: entries)
                Button(L("action.open", "打开")) { open(available) }.disabled(available.isEmpty)
                Button(L("action.openContainingFolder", "打开所在文件夹")) { locate(available) }
                    .disabled(available.isEmpty)
                Divider()
            }
            if !entries.isEmpty { fileActions(for: entries) }
        } primaryAction: { ids in
            let matches = entries(matching: ids)
            if matches.count == 1 { open(availableEntries(from: matches)) }
        }
        .accessibilityIdentifier("shelf.management.files")
    }

    @ViewBuilder
    private func fileActions(for entries: [FileShelfEntry], includesTransfers: Bool = true) -> some View {
        let available = availableEntries(from: entries)
        Button(L("action.quickLook", "快速预览")) {
            performOnCurrent(available) { QuickLookService.shared.show($0.map(\.url)) }
        }
        .disabled(available.isEmpty)
        if includesTransfers {
            Button(L("shelf.copyTo", "复制到…")) { transferRequest = TransferRequest(entries: available, mode: .copy) }
                .disabled(available.isEmpty || !model.canMutateFiles)
            Button(L("shelf.moveTo", "移动到…")) { transferRequest = TransferRequest(entries: available, mode: .move) }
                .disabled(available.isEmpty || !model.canMutateFiles)
        }
        Divider()
        Menu(L("shelf.collection.move", "移至分组")) {
            ForEach(store.collections) { group in
                Button(group.name) { store.assign(entries, to: group.id) }
                    .disabled(entries.allSatisfy { $0.collectionID == group.id })
            }
            Button(L("shelf.collection.ungrouped", "未分组")) { store.assign(entries, to: nil) }
                .disabled(entries.allSatisfy { $0.collectionID == nil })
            Divider()
            Button(L("shelf.collection.create", "新建分组…")) { collectionEditor = CollectionEditor(entries: entries) }
        }.accessibilityIdentifier("shelf.collection.move")
        Button(L("shelf.remove", "移出中转区")) { store.remove(Set(entries)) }
            .accessibilityIdentifier("shelf.management.removeSelection")
    }

    private func entries(matching ids: Set<String>) -> [FileShelfEntry] {
        visibleEntries.filter { ids.contains($0.id) }
    }

    private func removeSelection() {
        let selected = selection
        guard !selected.isEmpty else { return }
        store.remove(Set(selected))
    }

    private func availableEntries(from entries: [FileShelfEntry]) -> [FileShelfEntry] {
        entries.filter { !store.unavailable.contains($0.id) }
    }

    private func open(_ entries: [FileShelfEntry]) {
        performOnCurrent(entries) { available in
            guard let entry = available.first,
                  let item = FileItem(url: entry.url, resourceKeys: FileSystemService.resourceKeys, showHidden: true) else { return }
            model.activate(item)
        }
    }

    private func locate(_ entries: [FileShelfEntry]) {
        performOnCurrent(entries) { available in
            if let entry = available.first { model.openContainingFolder(of: entry.url) }
        }
    }

    private func performOnCurrent(_ entries: [FileShelfEntry], action: @escaping ([FileShelfEntry]) -> Void) {
        guard !entries.isEmpty else { return }
        Task {
            let current = await Task.detached(priority: .userInitiated) { entries.filter(\.isCurrent) }.value
            guard model.isFileShelfView else { return }
            let queued = Set(store.entries)
            let available = current.filter { queued.contains($0) }
            if current.count < entries.count { store.refresh() }
            guard !available.isEmpty else {
                model.errorMessage = L("shelf.unavailable", "源已移动、被替换或暂时无法访问")
                return
            }
            action(available)
        }
    }
}

private struct FileShelfCollectionEditor: View {
    @ObservedObject var store: FileShelfStore
    let group: FileShelfCollection?
    let entries: [FileShelfEntry]
    let didSave: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(store: FileShelfStore, group: FileShelfCollection?, entries: [FileShelfEntry], didSave: @escaping (UUID) -> Void) {
        self.store = store
        self.group = group
        self.entries = entries
        self.didSave = didSave
        _name = State(initialValue: group?.name ?? "")
    }

    var body: some View {
        let error = store.collectionNameError(name, except: group?.id)
        VStack(alignment: .leading, spacing: 14) {
            Text(group == nil ? L("shelf.collection.newTitle", "新建分组") : L("shelf.collection.renameTitle", "重命名分组")).font(.title3.bold())
            TextField(L("shelf.collection.name", "分组名称"), text: $name)
                .accessibilityIdentifier("shelf.collection.name")
            if !name.isEmpty, let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button(L("button.cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("workflow.save", "保存")) {
                    if let group {
                        store.renameCollection(group.id, to: name)
                        didSave(group.id)
                    } else if let id = store.createCollection(name, including: entries) { didSave(id) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(error != nil || (group != nil && !store.collections.contains { $0.id == group?.id }))
                    .accessibilityIdentifier("shelf.collection.save")
            }
        }.padding(20).frame(width: 350)
    }
}

private struct ShelfActionLabelStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            if !compact { configuration.title }
        }
        .fixedSize()
    }
}

extension View {
    func fileShelfClearConfirmation(isPresented: Binding<Bool>, store: FileShelfStore? = nil) -> some View {
        alert(L("shelf.clear", "清空中转区"), isPresented: isPresented) {
            Button(L("button.cancel", "取消"), role: .cancel) {}
            Button(L("shelf.clearConfirm", "清空"), role: .destructive) { (store ?? .shared).clear() }
        } message: {
            Text(L("shelf.clearHint", "所有项目都会从中转区移出，原文件仍保留在原位。"))
        }
    }
}
