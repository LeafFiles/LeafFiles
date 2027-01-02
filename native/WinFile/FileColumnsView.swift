import SwiftUI

/// Keep the active selection in the tab's browser model so menus and keyboard
/// commands operate on the same files as in the details and icon views.
struct FileColumnsView: View {
    @ObservedObject var model: BrowserModel
    let directory: URL
    @Binding var dialog: DialogKind?
    @State private var anchor: URL?
    @State private var dropHover = FileListDropHover()

    private var directories: [URL] {
        let start = anchor ?? directory.deletingLastPathComponent()
        let parents = BrowserModel.columnPath(from: start, to: directory)
        guard !model.isBusy, model.selectedIDs.count == 1,
              let item = model.selectedItems.first, item.isBrowsableFolder else { return parents }
        return parents + [item.url]
    }

    var body: some View {
        let path = directories
        GeometryReader { geometry in
            // Fit whole columns across the visible pane. Once they reach a readable
            // minimum width, keep the older ancestors accessible by horizontal scroll.
            let slots = max(1, min(path.count, Int(geometry.size.width / 230)))
            let columnWidth = geometry.size.width / CGFloat(slots)
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Array(path.enumerated()), id: \.element.path) { index, folder in
                            VStack(alignment: .leading, spacing: 0) {
                                columnHeader(folder, current: folder.path == directory.path)
                                Divider()
                                if folder.path == directory.path {
                                    currentColumn
                                } else {
                                    NeighborFileColumn(model: model, directory: folder,
                                        highlighted: path.indices.contains(index + 1) ? path[index + 1].path : nil)
                                }
                            }
                            .frame(width: columnWidth, height: geometry.size.height)
                            .overlay(alignment: .trailing) { Divider().allowsHitTesting(false) }
                            .id(folder)
                        }
                    }
                }
                .onAppear {
                    anchor = path.first
                    if let last = path.last { scroll.scrollTo(last, anchor: .trailing) }
                }
                .onChange(of: path.first?.path) { _ in anchor = path.first }
                .onChange(of: path.last) { last in
                    if let last { scroll.scrollTo(last, anchor: .trailing) }
                }
            }
        }
    }

    private func columnHeader(_ folder: URL, current: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: current ? "folder.fill" : "folder")
                .foregroundStyle(current ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            Text(folder.lastPathComponent.isEmpty ? "/" : folder.lastPathComponent)
                .font(.callout.weight(current ? .semibold : .medium))
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 32)
        .background(current ? Color.accentColor.opacity(0.08) : InterfaceStyle.chrome)
        .leafHelp(folder.path)
    }

    private var currentColumn: some View {
        let cutIDs = model.cutItemIDs
        return ScrollViewReader { scroll in
            List(selection: $model.selectedIDs) {
                if !model.isBusy {
                    ForEach(model.displayedItems) { item in
                        ColumnFileRow(item: item, isCut: cutIDs.contains(item.id))
                            .overlay { RenameAnchor(model: model, item: item).padding(.leading, 24) }
                            .modifier(FileFolderDrop(item: item, model: model, directory: directory, hover: $dropHover))
                            .tag(item.id)
                            .listRowSeparator(.hidden)
                            .itemProvider { SidebarFolderDrop.provider(for: item.url) }
                    }
                }
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: String.self) { ids in
                if ids.isEmpty {
                    FileBackgroundContextMenu(engine: model.engine, model: model, dialog: $dialog)
                } else {
                    FileItemContextMenu(engine: model.engine, model: model, dialog: $dialog,
                        item: model.displayedItems.first { ids.contains($0.id) }, contextIDs: ids)
                }
            } primaryAction: { ids in
                if let item = model.displayedItems.first(where: { ids.contains($0.id) }) { model.activate(item) }
            }
            .onDrop(of: [.fileURL], delegate: FileListDropDelegate(model: model, directory: directory, hover: $dropHover))
            .overlay { if let feedback = dropHover.visible { FileDropTargetOverlay(feedback: feedback) } }
            .overlay {
                if !model.isBusy, model.displayedItems.isEmpty {
                    VStack {
                        Text(model.directoryReadError ?? WLocalizedString("empty.folder", comment: "此文件夹为空"))
                            .foregroundStyle(.secondary)
                        if model.directoryReadError != nil {
                            Button(L("directory.retry", "重新读取")) { model.reload() }
                        }
                    }.padding()
                }
            }
            .onAppear { revealPending(in: scroll) }
            .onChange(of: model.isBusy) { _ in revealPending(in: scroll) }
            .onChange(of: model.pendingSelectionID) { _ in revealPending(in: scroll) }
        }
    }

    private func revealPending(in scroll: ScrollViewProxy) {
        guard !model.isBusy, let id = model.pendingSelectionID, model.selectedIDs.contains(id) else { return }
        scroll.scrollTo(id)
        _ = model.consumePendingSelection()
    }
}

private struct ColumnFileRow: View {
    let item: FileItem
    var isCut = false

    var body: some View {
        HStack(spacing: 6) {
            FileIconView(item: item, isCut: isCut, showsApplicationIconInRow: true)
            Text(item.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if item.isBrowsableFolder {
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .leafHelp(item.url.path)
        .background {
            if ColumnRowTestMarker.enabled {
                ColumnRowTestMarker(itemID: item.id).allowsHitTesting(false)
            }
        }
    }
}

/// Ancestors and the preview of a selected folder are read independently.
private struct NeighborFileColumn: View {
    @ObservedObject var model: BrowserModel
    let directory: URL
    let highlighted: String?
    @State private var items: [FileItem] = []
    @State private var error: String?
    @State private var loading = true
    @State private var revision = 0
    @State private var watcher: DirectoryWatcher?
    @State private var dropHover = FileListDropHover()

    private struct Request: Hashable {
        let url: URL
        let hidden: Bool
        let sort: SortField
        let ascending: Bool
        let foldersFirst: Bool
        let revision: Int
    }

    var body: some View {
        let request = Request(url: directory, hidden: model.showHidden, sort: model.sortField,
                              ascending: model.sortAscendingFlag, foldersFirst: model.foldersFirst, revision: revision)
        ScrollViewReader { scroll in
            List(selection: Binding<String?>(
                get: { highlighted },
                set: { id in
                    guard let item = items.first(where: { $0.id == id }) else { return }
                    model.openContainingFolder(of: item.url, inNewTab: false)
                }
            )) {
                ForEach(items) { item in
                    Group {
                        if item.id == highlighted {
                            // Clicking the already-highlighted ancestor doesn't change
                            // List selection, but should make its parent the active column.
                            ColumnFileRow(item: item).onTapGesture {
                                model.openContainingFolder(of: item.url, inNewTab: false)
                            }
                        } else {
                            ColumnFileRow(item: item)
                        }
                    }
                    .modifier(FileFolderDrop(item: item, model: model, directory: directory, hover: $dropHover))
                    .tag(item.id)
                    .listRowSeparator(.hidden)
                }
            }
            .listStyle(.inset)
            .onDrop(of: [.fileURL], delegate: FileListDropDelegate(model: model, directory: directory, hover: $dropHover))
            .overlay { if let feedback = dropHover.visible { FileDropTargetOverlay(feedback: feedback) } }
            .overlay {
                if loading { ProgressView().controlSize(.small) }
                else if items.isEmpty {
                    VStack {
                        Text(error ?? WLocalizedString("empty.folder", comment: "此文件夹为空"))
                            .foregroundStyle(.secondary)
                        if error != nil { Button(L("directory.retry", "重新读取")) { revision += 1 } }
                    }.padding()
                }
            }
            .task(id: request) {
                loading = true
                do {
                    let loaded = try await Task.detached(priority: .userInitiated) {
                        let rows = try FileSystemService.list(request.url, showHidden: request.hidden)
                        return FileSystemService.sort(rows, field: request.sort, ascending: request.ascending,
                                                      foldersFirst: request.foldersFirst)
                    }.value
                    try Task.checkCancellation()
                    items = loaded
                    error = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    items = []
                    self.error = error.localizedDescription
                }
                loading = false
                if let highlighted { scroll.scrollTo(highlighted) }
            }
            .onChange(of: highlighted) { id in if let id { scroll.scrollTo(id) } }
            .onAppear {
                watcher = DirectoryWatcher(directory: directory) {
                    Task { @MainActor in revision += 1 }
                }
            }
            .onDisappear { watcher = nil }
        }
    }
}
