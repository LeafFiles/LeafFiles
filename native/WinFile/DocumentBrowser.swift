import SwiftUI

private struct DocumentRow: Identifiable {
    let url: URL
    let folder: Bool
    var id: URL { url }
}

struct DocumentBrowser: View {
    let root: URL
    let model: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var branches: [URL: [DocumentRow]] = [:]
    @State private var errors: [URL: String] = [:]
    @State private var expanded: Set<URL>
    @State private var selection: URL?
    @State private var didRestore = false
    @FocusState private var treeFocused: Bool

    init(root: URL, model: BrowserModel) {
        self.root = Self.directoryID(root)
        self.model = model
        let same = model.documentTreeRoot.map(Self.directoryID) == self.root
        _expanded = State(initialValue: same ? Set(model.expandedDocumentFolders.map(Self.directoryID)) : [])
        _selection = State(initialValue: same ? model.selectedDocument : nil)
    }

    private nonisolated static func directoryID(_ url: URL) -> URL {
        URL(fileURLWithPath: url.resolvingSymlinksInPath().standardizedFileURL.path, isDirectory: true)
    }

    private struct Entry: Identifiable {
        let row: DocumentRow
        let depth: Int
        var id: URL { row.url }
    }

    private var rows: [Entry] {
        var entries: [Entry] = []
        func append(_ folder: URL, depth: Int) {
            for row in branches[folder] ?? [] {
                entries.append(Entry(row: row, depth: depth))
                if row.folder, expanded.contains(row.url) { append(row.url, depth: depth + 1) }
            }
        }
        append(root, depth: 0)
        return entries
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("docBrowser.title", "浏览文档")).font(.headline)
                Spacer()
                Button(L("search.close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text((selection ?? root).path).font(.caption).textSelection(.enabled).truncationMode(.middle).lineLimit(1)
            HSplitView {
                List(selection: $selection) {
                    ForEach(rows) { entry in
                        HStack(spacing: 5) {
                            if entry.row.folder {
                                Button { toggle(entry.id) } label: {
                                    Image(systemName: expanded.contains(entry.id) ? "chevron.down" : "chevron.right")
                                }.buttonStyle(.borderless).accessibilityLabel(Text(entry.id.lastPathComponent))
                            }
                            Label(entry.id.lastPathComponent, systemImage: entry.row.folder ? "folder" : "doc")
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.leading, CGFloat(entry.depth) * 12)
                        .tag(entry.id)
                    }
                }
                .focused($treeFocused)
                .onMoveCommand(perform: moveSelection)
                .frame(minWidth: 180, idealWidth: 260)
                .accessibilityIdentifier("documents.tree")
                VStack {
                    if let url = selection, rows.contains(where: { $0.id == url && !$0.row.folder }) {
                        EmbeddedQuickLook(url: url).id(url)
                        HStack {
                            Button(L("action.open", "打开")) {
                                if let item = FileItem(url: url, resourceKeys: FileSystemService.resourceKeys, showHidden: false) {
                                    dismiss()
                                    DispatchQueue.main.async { model.activate(item) }
                                }
                            }
                            Button(L("action.openContainingFolder", "打开所在文件夹")) {
                                dismiss()
                                model.openContainingFolder(of: url, inNewTab: true)
                            }
                        }
                    } else {
                        Text(errors[selection ?? root] ?? (branches[root]?.isEmpty == true
                             ? L("docBrowser.empty", "当前目录没有可浏览的文档")
                             : L("docBrowser.choose", "选择左侧文件以预览")))
                            .foregroundStyle(.secondary)
                    }
                }.frame(minWidth: 330, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding().frame(minWidth: 640, idealWidth: 860, minHeight: 400, idealHeight: 580)
        .task(id: expanded) { await loadExpandedBranches() }
        .onAppear { treeFocused = true }
        .onDisappear {
            model.documentTreeRoot = root
            model.expandedDocumentFolders = expanded
            model.selectedDocument = selection
        }
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        let visible = rows
        guard !visible.isEmpty else { return }
        guard let index = visible.firstIndex(where: { $0.id == selection }) else { selection = visible[0].id; return }
        let entry = visible[index]
        switch direction {
        case .up: selection = visible[max(0, index - 1)].id
        case .down: selection = visible[min(visible.count - 1, index + 1)].id
        case .right:
            if entry.row.folder {
                if expanded.insert(entry.id).inserted { return }
                if index + 1 < visible.count, visible[index + 1].depth > entry.depth { selection = visible[index + 1].id }
            }
        case .left:
            if !entry.row.folder || expanded.remove(entry.id) == nil {
                if entry.depth > 0 { selection = entry.id.deletingLastPathComponent() }
            }
        default: break
        }
    }

    private func toggle(_ url: URL) {
        if expanded.contains(url) { expanded.remove(url) } else { expanded.insert(url) }
        selection = url
    }

    private func loadExpandedBranches() async {
        var pending = [root]
        while let folder = pending.popLast(), !Task.isCancelled {
            if branches[folder] == nil {
                let result = await Task.detached(priority: .userInitiated) { Result { try Self.list(folder) } }.value
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let children): branches[folder] = children; errors[folder] = nil
                case .failure(let error): errors[folder] = error.localizedDescription
                }
            }
            pending += (branches[folder] ?? []).filter { $0.folder && expanded.contains($0.url) }.map(\.url)
        }
        if !Task.isCancelled && !didRestore {
            didRestore = true
            if let priorRoot = model.documentTreeRoot, Self.directoryID(priorRoot) == root,
               let prior = model.selectedDocument, let row = rows.first(where: { $0.id.path == prior.path }) {
                selection = row.id
            }
        }
    }

    private nonisolated static func list(_ directory: URL) throws -> [DocumentRow] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isPackageKey, .isSymbolicLinkKey]
        let children = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                                   options: .skipsHiddenFiles)
        return children.compactMap { url -> DocumentRow? in
            guard let info = try? url.resourceValues(forKeys: keys), info.isSymbolicLink != true else { return nil }
            let folder = info.isDirectory == true && info.isPackage != true
            if folder { return DocumentRow(url: URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true), folder: true) }
            guard info.isRegularFile == true || info.isPackage == true else { return nil }
            let category = FileTypeDB.info(name: url.lastPathComponent, isDirectory: false, isSymlink: false, isBundle: false).category
            guard [.document, .spreadsheet, .presentation, .pdf, .ebook].contains(category) || EditableTextFile.supports(url) else { return nil }
            return DocumentRow(url: URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: false), folder: false)
        }.sorted { left, right in
            if left.folder != right.folder { return left.folder }
            return left.url.lastPathComponent.localizedStandardCompare(right.url.lastPathComponent) == .orderedAscending
        }
    }
}
