import SwiftUI

struct QQReceivedFilesView: View {
    @ObservedObject var store: StorageCleanupModel
    let model: BrowserModel
    @State private var showsFolderPicker = false
    @State private var selection: QQReceivedFile.ID?

    private var files: [QQReceivedFile] {
        let all = store.qqReceivedFiles.files
        let query = store.qqReceivedSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? all : all.filter { $0.url.lastPathComponent.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let visible = files
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(L("qq.title", "QQ 接收文件")).font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                locationsMenu
                Button {
                    store.refreshQQReceivedFiles()
                } label: {
                    Label(L("appData.rescan", "重新扫描"), systemImage: "arrow.clockwise")
                }
                .disabled(store.isScanningQQReceivedFiles)
            }
            HStack(spacing: 8) {
                if store.isScanningQQReceivedFiles {
                    ProgressView().controlSize(.small)
                    Text(L("qq.scanning", "正在查找已下载的文件…"))
                } else {
                    let count = visible.count == 1 ? L("software.data.oneFile", "1 个文件") : L("software.data.files", "%d 个文件", visible.count)
                    let bytes = visible.reduce(Int64(0)) { $0 + $1.size }
                    Text(count + " · " + FileItem.formatSize(bytes)).monospacedDigit()
                }
                Spacer(minLength: 4)
                TextField(L("qq.search", "按文件名筛选"), text: $store.qqReceivedSearch)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 210)
            }.font(.callout).foregroundStyle(.secondary)
            if !store.qqReceivedFiles.inaccessible.isEmpty {
                Label(L("qq.access", "部分目录无法读取，可在「扫描位置」查看路径。"), systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
            } else if store.qqReceivedFiles.isPartial {
                Label(L("qq.partial", "扫描未完成，仅显示已找到的文件。"), systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if visible.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity).modifier(InsetSurface())
            } else {
                fileTable(visible).modifier(InsetSurface())
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(InterfaceStyle.canvas)
        .sheet(isPresented: $showsFolderPicker) {
            FolderPickerSheet(initialDirectory: store.qqReceivedCustomFolder ?? store.qqReceivedFiles.roots.first,
                              title: L("qq.choose", "选择 QQ 接收目录…")) { url in
                store.chooseQQReceivedFolder(url) ? nil : L("qq.invalidFolder", "请选择可读取的 QQ 接收文件夹。")
            }
        }
    }

    private var locationsMenu: some View {
        Menu {
            Button(L("qq.choose", "选择 QQ 接收目录…")) { showsFolderPicker = true }
            if store.qqReceivedCustomFolder != nil {
                Button(L("qq.reset", "移除自选接收目录")) { store.resetQQReceivedFolder() }
            }
            if !store.qqReceivedFiles.roots.isEmpty {
                Divider()
                Text(L("qq.downloadsFilter", "系统下载目录仅列入带有 QQ 来源记录的文件。"))
                ForEach(store.qqReceivedFiles.roots, id: \.path) { url in
                    Button(FileSystemService.abbreviate(url)) {
                        if let manager = model.tabManager { manager.newTab(startDirectory: url) }
                        else { model.selectFolder(url) }
                    }
                }
            }
            if !store.qqReceivedFiles.inaccessible.isEmpty {
                Divider()
                ForEach(store.qqReceivedFiles.inaccessible, id: \.path) { url in
                    Label(FileSystemService.abbreviate(url), systemImage: "lock")
                }
            }
        } label: {
            Label(L("qq.locations", "扫描位置"), systemImage: "folder")
        }
        .fixedSize()
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.isScanningQQReceivedFiles || !store.hasScannedQQReceivedFiles {
            ProgressView().controlSize(.small)
                .accessibilityLabel(L("qq.scanning", "正在查找已下载的文件…"))
        } else if !store.qqReceivedSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(spacing: 8) {
                Text(L("qq.noMatch", "没有匹配的接收文件")).foregroundStyle(.secondary)
                Button(L("search.clearFilter", "清除筛选")) { store.qqReceivedSearch = "" }
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "tray").font(.title2).foregroundStyle(WorkspaceAppearance.ink)
                Text(L("qq.empty", "未找到已下载的 QQ 接收文件")).font(.headline)
                Text(L("qq.emptyHint", "如果在 QQ 中更改了保存位置，可以选择实际使用的接收目录。"))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(L("qq.choose", "选择 QQ 接收目录…")) { showsFolderPicker = true }
            }.padding(12)
        }
    }

    private func fileTable(_ visible: [QQReceivedFile]) -> some View {
        Table(visible, selection: $selection) {
            TableColumn(L("column.name", "名称")) { file in
                HStack(spacing: 8) {
                    WorkspaceFileGlyph(symbol: "doc", color: WorkspaceAppearance.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle).leafHelp(file.url.lastPathComponent)
                        let parent = file.url.deletingLastPathComponent()
                        Button { model.openContainingFolder(of: file.url) } label: {
                            Text(FileSystemService.abbreviate(parent)).font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                        .buttonStyle(.link)
                        .leafHelp(L("action.openContainingFolder", "打开所在文件夹") + "\n" + parent.path)
                    }
                }
            }.width(min: 135, ideal: 340)
            TableColumn(L("column.modified", "修改日期")) { file in
                Text(FileItem.formatDate(file.modified)).lineLimit(1)
            }.width(min: 110, ideal: 148)
            TableColumn(L("column.size", "大小")) { file in
                Text(FileItem.formatSize(file.size)).monospacedDigit().lineLimit(1)
            }.width(min: 60, ideal: 88)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .environment(\.defaultMinListRowHeight, 40)
        .contextMenu(forSelectionType: QQReceivedFile.ID.self) { ids in
            if let id = ids.first, let file = visible.first(where: { $0.id == id }) {
                Button(L("action.open", "打开")) { open(file) }
                Button(L("action.openContainingFolder", "打开所在文件夹")) { model.openContainingFolder(of: file.url) }
            }
        } primaryAction: { ids in
            if let id = ids.first, let file = visible.first(where: { $0.id == id }) { open(file) }
        }
    }

    private func open(_ file: QQReceivedFile) {
        guard let item = FileItem(url: file.url, resourceKeys: FileSystemService.resourceKeys, showHidden: true) else {
            model.errorMessage = L("error.notFound", "“%@”不存在", file.url.lastPathComponent)
            return
        }
        model.activate(item)
    }
}
