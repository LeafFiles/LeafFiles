import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FileShelfManagementView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var store = FileShelfStore.shared
    @State private var selectedIDs = Set<String>()
    @State private var searchQuery = ""
    @State private var confirmsClear = false
    @State private var isDropTarget = false
    @State private var transferRequest: TransferRequest?

    private struct TransferRequest: Identifiable {
        let id = UUID()
        let entries: [FileShelfEntry]
        let mode: FSEngine.TransferMode

        var title: String {
            mode == .copy ? L("shelf.copyTo", "复制到…") : L("shelf.moveTo", "移动到…")
        }
    }

    private var visibleEntries: [FileShelfEntry] { store.matchingEntries(searchQuery) }
    private var selection: [FileShelfEntry] { entries(matching: selectedIDs) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                header(compact: false)
                header(compact: true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            HStack(spacing: 8) {
                FileShelfSearchField(query: Binding(get: { searchQuery }, set: { query in
                    searchQuery = query
                    selectedIDs.formIntersection(store.matchingEntries(query).map(\.id))
                }))
                .frame(maxWidth: 280)
                FileShelfShareButton(entries: availableEntries(from: selection)).frame(width: 24, height: 24)
                FileShelfClearSelectionButton(hasSelection: !selectedIDs.isEmpty) { selectedIDs = [] }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
            Divider()
            if store.entries.isEmpty {
                InterfaceStateView(symbol: "tray", title: L("shelf.empty", "拖入文件或文件夹"),
                                   detail: L("shelf.emptyHint", "也可从文件的右键菜单添加。"))
            } else if visibleEntries.isEmpty {
                InterfaceStateView(symbol: "magnifyingglass", title: L("shelf.noMatches", "没有匹配的文件"))
            } else {
                fileTable
            }
            if let message = store.message {
                Label(message, systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FileKeyboardShortcuts(model: model, removeShelfSelection: removeSelection).frame(width: 0, height: 0))
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget, perform: receiveShelfDrop)
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: store.entries) { entries in selectedIDs.formIntersection(entries.map(\.id)) }
        .fileShelfClearConfirmation(isPresented: $confirmsClear)
        .sheet(item: $transferRequest) { request in
            FolderPickerSheet(initialDirectory: request.entries.first?.url.deletingLastPathComponent(),
                              title: request.title) { directory in
                let queued = Set(store.entries)
                let available = request.entries.filter { queued.contains($0) && !store.unavailable.contains($0.id) }
                guard !available.isEmpty else { return L("shelf.unavailable", "源已移动、被替换或暂时无法访问") }
                guard model.canMutateFiles else { return L("shelf.transferBusy", "请等待当前文件操作完成。") }
                model.transferShelfEntries(available, to: directory, mode: request.mode)
                return nil
            }
        }
    }

    private func header(compact: Bool) -> some View {
        let selected = selection
        let available = availableEntries(from: selected)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("shelf.title", "文件中转区")).font(.title3.weight(.semibold))
                Text(selected.isEmpty ? L("shelf.items", "%d 项", visibleEntries.count) :
                        L("shelf.selection", "已选 %d 项", selected.count))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .fixedSize()
            Spacer(minLength: 8)
            action(L("action.open", "打开"), "arrow.up.right.square", compact: compact) { open(available) }
                .disabled(selected.count != 1 || available.isEmpty)
                .accessibilityIdentifier("shelf.management.open")
            action(L("action.openContainingFolder", "打开所在文件夹"), "folder", compact: compact) { locate(available) }
                .disabled(selected.count != 1 || available.isEmpty)
                .accessibilityIdentifier("shelf.management.locate")
            Menu {
                fileActions(for: selected)
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 14))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(L("shelf.actions", "所选项目操作"))
            .accessibilityLabel(L("shelf.actions", "所选项目操作"))
            .accessibilityIdentifier("shelf.management.actions")
            .disabled(selected.isEmpty)
            action(L("shelf.removeSelection", "从中转区移除所选项"), "minus.circle", compact: compact,
                   hint: L("shelf.removeHint", "只移除所选中转记录，原文件保留在原位。"), perform: removeSelection)
            .disabled(selected.isEmpty)
            .accessibilityIdentifier("shelf.management.removeSelection")
            action(L("shelf.clear", "清空中转区"), "trash", compact: compact) { confirmsClear = true }
                .disabled(store.entries.isEmpty)
                .accessibilityIdentifier("shelf.management.clear")
        }
    }

    private func action(_ title: String, _ icon: String, compact: Bool,
                        hint: String? = nil, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .labelStyle(ShelfActionLabelStyle(compact: compact))
        }
        .buttonStyle(LeafToolbarButtonStyle())
        .help(hint ?? title)
        .accessibilityLabel(title)
    }

    private var fileTable: some View {
        Table(visibleEntries, selection: $selectedIDs) {
            TableColumn(L("column.name", "名称")) { entry in
                HStack(spacing: 6) {
                    FileShelfIcon(entry: entry, unavailable: store.unavailable.contains(entry.id), size: 18)
                    Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                .help(entry.path)
            }
            .width(min: 120, ideal: 240)
            TableColumn(L("shelf.originalFolder", "所在文件夹")) { entry in
                Text(FileSystemService.abbreviate(entry.url.deletingLastPathComponent()))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(entry.url.deletingLastPathComponent().path)
            }
            .width(min: 90, ideal: 250)
            TableColumn(L("shelf.status", "状态")) { entry in
                if store.unavailable.contains(entry.id) {
                    Text(store.isRefreshing ? L("shelf.checking", "正在检查") : L("shelf.missing", "暂不可用"))
                        .foregroundStyle(.secondary)
                        .help(L("shelf.unavailable", "源已移动、被替换或暂时无法访问"))
                }
            }
            .width(min: 65, ideal: 95)
        }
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
    private func fileActions(for entries: [FileShelfEntry]) -> some View {
        let available = availableEntries(from: entries)
        Button(L("action.quickLook", "快速预览")) {
            performOnCurrent(available) { QuickLookService.shared.show($0.map(\.url)) }
        }
        .disabled(available.isEmpty)
        Button(L("shelf.copyTo", "复制到…")) { transferRequest = TransferRequest(entries: available, mode: .copy) }
            .disabled(available.isEmpty || !model.canMutateFiles)
        Button(L("shelf.moveTo", "移动到…")) { transferRequest = TransferRequest(entries: available, mode: .move) }
            .disabled(available.isEmpty || !model.canMutateFiles)
        Divider()
        Button(L("shelf.remove", "移出中转区")) { store.remove(Set(entries)) }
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
    func fileShelfClearConfirmation(isPresented: Binding<Bool>) -> some View {
        alert(L("shelf.clear", "清空中转区"), isPresented: isPresented) {
            Button(L("button.cancel", "取消"), role: .cancel) {}
            Button(L("shelf.clearConfirm", "清空"), role: .destructive) { FileShelfStore.shared.clear() }
        } message: {
            Text(L("shelf.clearHint", "所有项目都会从中转区移出，原文件仍保留在原位。"))
        }
    }
}
