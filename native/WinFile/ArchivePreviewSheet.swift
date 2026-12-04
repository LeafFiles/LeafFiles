import AppKit
import Quartz
import SwiftUI

struct ArchivePreviewSheet: View {
    let request: ArchivePreviewRequest
    @ObservedObject var browser: BrowserModel
    @StateObject private var model: ArchivePreviewModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: FileCategory?
    @AppStorage("archive.gridView") private var gridView = false
    @State private var selectionAnchor: String?
    @State private var directory = ""
    @State private var selection: Set<String> = []
    @State private var password = ""
    @State private var choosingDestination = false
    @State private var choosingSelectedDestination = false
    @State private var showsDetails = false
    @State private var showsPreview = false
    @State private var previewMember: ArchiveMember?
    @State private var pendingExternalOpen = false

    init(request: ArchivePreviewRequest, browser: BrowserModel) {
        self.request = request
        self.browser = browser
        _model = StateObject(wrappedValue: ArchivePreviewModel(archive: request.archive))
    }

    private var entries: [ArchiveBrowserEntry] { model.directoryIndex.rows(in: directory, matching: query, category: category) }
    private var selected: ArchiveBrowserEntry? { selection.count == 1 ? entries.first { selection.contains($0.id) } : nil }
    private var isFiltering: Bool { category != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func bytes(_ value: Int64?) -> String {
        value.map { FileItem.formatSize($0) } ?? "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            GeometryReader { geometry in
                HStack(spacing: 16) {
                    if geometry.size.width >= 850 {
                        typeSidebar.frame(width: 158)
                        Divider()
                    }
                    VStack(spacing: 10) {
                        navigation(showTypeMenu: geometry.size.width < 850)
                        if showsPreview && geometry.size.width >= 980 {
                            HSplitView {
                                memberBrowser.frame(minWidth: 320)
                                filePreview.frame(minWidth: 240, idealWidth: 310)
                            }
                        } else {
                            memberBrowser.frame(minHeight: 100)
                            if showsPreview {
                                filePreview.frame(height: min(220, max(130, geometry.size.height * 0.45)))
                            }
                        }
                    }
                }
            }.frame(minHeight: 260)
            if model.contents == nil {
                if model.needsPassword { passwordControls }
                if let error = model.error {
                    HStack {
                        Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
                        Spacer()
                        Button(L("android.retry", "重试")) { model.load() }.disabled(model.isLoading)
                    }
                }
            }
            Divider().opacity(0.6)
            HStack {
                Button { showsDetails.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.borderless).leafHelp(L("archive.preview.details", "归档详情与预览说明"))
                    .popover(isPresented: $showsDetails) { archiveDetails }
                Button(L("archive.open.default", "用默认应用打开")) { openSelected() }
                    .disabled(selected == nil || selected?.directory == true || model.isPreparing)
                Button(L("archive.preview.file", "查看所选文件")) { showSelected() }
                    .keyboardShortcut(.space, modifiers: [])
                    .disabled(selected == nil || selected?.directory == true || model.isPreparing)
                if model.isOpening {
                    ProgressView().controlSize(.small)
                    Button(L("button.cancel", "取消")) { model.clearPreview() }
                } else {
                    Text(selection.isEmpty ? L("archive.preview.gesture", "双击打开 · 空格预览") : L("shelf.selection", "已选 %d 项", selection.count))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if model.isExtractingSelection {
                    ProgressView().controlSize(.small)
                    Button(L("button.cancel", "取消")) { model.cancelSelectionExtraction() }
                } else {
                    Button {
                        choosingSelectedDestination = true
                    } label: {
                        Label(L("archive.selected.extract", "提取所选项目…"), systemImage: "arrow.down.to.line")
                    }.buttonStyle(.borderedProminent)
                        .disabled(selection.isEmpty || model.contents == nil || !browser.canMutateFiles || model.isPreparing)
                }
                Menu(L("archive.preview.extractAll", "解压全部")) {
                    Button(L("action.extractHere", "解压到当前文件夹")) { extract(to: request.destination) }
                    Button(L("action.extractFolder", "解压到独立文件夹")) { extract(to: request.destination, createFolder: true) }
                    Button(L("action.extractTo", "解压到…")) { choosingDestination = true }
                }.fixedSize().disabled(model.contents == nil || !browser.canMutateFiles || model.isLoading || model.isPreparing || model.isExtractingSelection)
            }
        }
        .padding(20).background(InterfaceStyle.canvas)
        .frame(minWidth: 720, idealWidth: 1080, maxWidth: 1200, minHeight: 540, idealHeight: 720, maxHeight: 900)
        .onAppear { model.load() }
        .onDisappear { model.close(); password = "" }
        .onChange(of: query) { _ in selection = []; selectionAnchor = nil }
        .onChange(of: model.needsPassword) { needed in
            if needed && model.contents != nil { showsPreview = true }
        }
        .alert(L("archive.open.alert", "无法直接打开"), isPresented: Binding(
            get: { model.openError != nil }, set: { if !$0 { model.dismissOpenError() } })) {
                Button(L("action.extractTo", "解压到…")) { choosingDestination = true }.disabled(!browser.canMutateFiles)
                Button(L("button.cancel", "取消"), role: .cancel) {}
            } message: { Text(model.openError ?? "") }
        .sheet(isPresented: $choosingDestination) {
            FolderPickerSheet(initialDirectory: request.destination, title: L("archive.chooseDestination", "选择解压文件的保存位置")) { directory in
                extract(to: directory)
                return nil
            }
        }
        .sheet(isPresented: $choosingSelectedDestination) {
            FolderPickerSheet(initialDirectory: request.destination, title: L("archive.chooseDestination", "选择解压文件的保存位置")) { directory in
                model.extractSelection(entries.filter { selection.contains($0.id) }.map(\.path), to: directory)
                return nil
            }
        }
        .alert(L("archive.selected.title", "提取所选项目"), isPresented: Binding(
            get: { model.selectionExtractionMessage != nil }, set: { if !$0 { model.selectionExtractionMessage = nil } })) {
                Button(L("button.ok", "好")) { model.selectionExtractionMessage = nil }
            } message: { Text(model.selectionExtractionMessage ?? "") }
    }

    private var archiveDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let member = selected?.member {
                Text(L("archive.preview.method", "压缩方式") + ": " + member.method + " · " + L("archive.preview.packed", "压缩后") + ": " + bytes(member.packedSize))
                if member.encrypted { Label(L("archive.preview.encrypted", "已加密"), systemImage: "lock") }
            }
            Text(L("archive.preview.hint", "双击使用默认应用打开小于 64 MiB 的文件，达到限制或大小未知时请先解压。仅临时解出所选文件，外部打开使用只读缓存，关闭此窗口后仍保留，后续按期限与容量清理；修改不会写回压缩包。空格使用内置预览，关闭后删除预览副本。压缩 TAR 需临时展开中间归档（最大 512 MiB）。"))
            Text(L("archive.selected.hint", "普通 ZIP 按需提取所选文件。目录、链接、含 Mac 辅助文件的归档和其他格式需要整包暂存。目标同名时停止提取。"))
        }.font(.callout)
            .padding(16).frame(width: 360)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "archivebox.fill")
                .font(.system(size: 23, weight: .medium)).foregroundStyle(Color.accentColor)
                .frame(width: 46, height: 46)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(request.archive.lastPathComponent).font(.system(size: 21, weight: .semibold)).lineLimit(1).truncationMode(.middle).leafHelp(request.archive.path)
                if let contents = model.contents {
                    Text(L("archive.preview.summary", "%d 个项目 · 已知原始大小 %@", contents.entries.count, bytes(contents.totalSize)))
                        .font(.caption).foregroundStyle(.secondary)
                } else { Text(L("archive.preview.title", "预览压缩包")).font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("archive.preview.filter", "筛选包内文件名或路径"), text: $query).textFieldStyle(.plain)
                    .accessibilityIdentifier("archive.preview.filter")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).leafHelp(L("search.clearFilter", "清除筛选"))
                }
            }.padding(8).modifier(InsetSurface()).frame(width: 240)
            Button(L("button.close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    private func navigation(showTypeMenu: Bool) -> some View {
        HStack(spacing: 8) {
            Button { navigate(to: directory.split(separator: "/").dropLast().joined(separator: "/")) } label: { Image(systemName: "arrow.up") }
                .disabled(directory.isEmpty || isFiltering).leafHelp(L("archive.preview.up", "上一级"))
            if showTypeMenu {
                Menu {
                    Button(L("archive.contents", "归档目录")) { navigate(to: "") }
                    ForEach(model.directoryIndex.categories) { type in
                        Button(type.localizedName) { filter(type) }
                    }
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                .fixedSize().leafHelp(L("archive.types", "按类型浏览"))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button(L("archive.preview.root", "压缩包")) { navigate(to: "") }
                    if let category {
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        Text(category.localizedName)
                    } else if isFiltering {
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        Text(L("archive.preview.allMatches", "搜索整个压缩包"))
                    } else {
                        let parts = directory.split(separator: "/").map(String.init)
                        ForEach(parts.indices, id: \.self) { index in
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            Button(parts[index]) { navigate(to: parts.prefix(index + 1).joined(separator: "/")) }
                        }
                    }
                }.font(.callout).buttonStyle(.link).fixedSize()
            }
            Text(L("archive.preview.visibleCount", "%d 项", entries.count)).font(.caption).foregroundStyle(.secondary)
            Picker(L("archive.layout", "浏览视图"), selection: $gridView) {
                Image(systemName: "list.bullet").tag(false).accessibilityLabel(L("archive.list", "列表"))
                Image(systemName: "square.grid.2x2").tag(true).accessibilityLabel(L("archive.grid", "图标"))
            }.pickerStyle(.segmented).labelsHidden().frame(width: 74)
            Button { showsPreview.toggle() } label: { Image(systemName: "sidebar.trailing") }
                .leafHelp(L("archive.preview.toggle", "显示或隐藏文件预览"))
                .accessibilityIdentifier("archive.preview.toggle")
        }
    }

    private var typeSidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { navigate(to: "") } label: {
                Label(L("archive.contents", "归档目录"), systemImage: "archivebox").frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8).background(category == nil ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain)
            if !model.directoryIndex.categories.isEmpty {
                Text(L("archive.types", "按类型浏览")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, 14).padding(.leading, 8)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.directoryIndex.categories) { type in
                            Button { filter(type) } label: {
                                HStack {
                                    Image(systemName: type.symbol).foregroundStyle(Color(nsColor: type.tint)).frame(width: 18)
                                    Text(type.localizedName)
                                    Spacer()
                                    Text(String(model.directoryIndex.count(for: type))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }.padding(8).contentShape(Rectangle())
                                    .background(category == type ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }.padding(.top, 4)
    }

    private func filter(_ type: FileCategory) {
        category = type
        selection = []
        selectionAnchor = nil
    }

    @ViewBuilder private var memberBrowser: some View {
        if gridView && !entries.isEmpty {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 180), spacing: 10)], spacing: 10) {
                    ForEach(entries) { row in
                        let chosen = selection.contains(row.id)
                        VStack(spacing: 7) {
                            Image(systemName: row.member?.isLink == true ? "link" : row.category.symbol)
                                .font(.system(size: 30, weight: .regular)).foregroundStyle(Color(nsColor: row.category.tint))
                                .frame(height: 38)
                            Text(row.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                            Text(isFiltering ? row.path : row.directory ? row.category.localizedName : bytes(row.member?.size))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .padding(8).frame(maxWidth: .infinity, minHeight: 100)
                        .background(chosen ? Color.accentColor.opacity(0.14) : InterfaceStyle.chrome.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(chosen ? Color.accentColor : InterfaceStyle.border.opacity(0.45)))
                        .contentShape(Rectangle()).leafHelp(row.path)
                        .onTapGesture(count: 2) { activate(row) }
                        .onTapGesture { selectGrid(row) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
                        .accessibilityAction { selectGrid(row) }
                        .accessibilityAction(named: Text(L("action.open", "打开"))) { activate(row) }
                    }
                }.padding(8)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else { memberTable }
    }

    private func selectGrid(_ row: ArchiveBrowserEntry) {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift), let selectionAnchor,
           let start = entries.firstIndex(where: { $0.id == selectionAnchor }),
           let end = entries.firstIndex(where: { $0.id == row.id }) {
            selection = Set(entries[min(start, end)...max(start, end)].map(\.id))
        } else {
            if modifiers.contains(.command) {
                if !selection.insert(row.id).inserted { selection.remove(row.id) }
            } else { selection = [row.id] }
            selectionAnchor = row.id
        }
    }

    private func activate(_ entry: ArchiveBrowserEntry) {
        selection = [entry.id]
        if entry.directory { navigate(to: entry.path) } else { open(entry) }
    }

    private var memberTable: some View {
        Table(entries, selection: $selection) {
            TableColumn(L("column.name", "名称")) { row in
                HStack(spacing: 6) {
                    Image(systemName: row.member?.isLink == true ? "link" : row.category.symbol)
                        .foregroundStyle(Color(nsColor: row.category.tint))
                    Text(isFiltering ? row.path : row.name).lineLimit(1).truncationMode(.middle)
                    if row.member?.encrypted == true { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                }.leafHelp(row.path)
            }.width(min: 160, ideal: 300)
            TableColumn(L("column.size", "大小")) { Text($0.directory ? "—" : bytes($0.member?.size)).monospacedDigit().foregroundStyle(.secondary) }.width(80)
            TableColumn(L("column.type", "类型")) { row in
                Text(row.directory ? L("type.folder", "文件夹") : row.member?.isLink == true ? L("archive.preview.link", "链接") : (row.name as NSString).pathExtension.uppercased())
                    .lineLimit(1).foregroundStyle(.secondary)
            }.width(80)
        }
        .modifier(InsetSurface()).accessibilityIdentifier("archive.preview.entries")
        .background(TableDoubleClickInstaller { table in
            TableDiagnostics.installDoubleClick(on: table) { row in
                let visible = entries
                guard visible.indices.contains(row) else { return }
                activate(visible[row])
            }
        }.frame(width: 0, height: 0))
        .overlay {
            if entries.isEmpty {
                InterfaceStateView(symbol: isFiltering ? "magnifyingglass" : "archivebox",
                    title: model.isLoading ? L("archive.preview.loading", "正在读取压缩包目录…") : model.needsPassword ? L("archive.error.passwordRequired", "此压缩包需要密码。") : L("archive.preview.empty", "没有可显示的项目"),
                    detail: isFiltering ? L("archive.preview.noMatches", "试试其他名称，或清除搜索返回目录。") : "", loading: model.isLoading)
                    .allowsHitTesting(false)
            }
        }
    }

    private var filePreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(previewMember?.path.split(separator: "/").last.map(String.init) ?? L("archive.preview.file", "查看所选文件"))
                    .font(.headline).lineLimit(1).truncationMode(.middle).leafHelp(previewMember?.path ?? "")
                Spacer(minLength: 4)
                Button { showsPreview = false; model.clearPreview(); previewMember = nil; password = "" } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).leafHelp(L("archive.preview.closeFile", "关闭文件预览"))
            }
            Divider().opacity(0.5)
            if let preview = model.preview {
                ArchiveQuickLookView(url: preview.url).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.isPreparing {
                InterfaceStateView(symbol: "doc", title: L("archive.preview.preparing", "正在准备预览…"), detail: "", loading: true)
                Button(L("button.cancel", "取消")) { model.clearPreview() }
            } else if model.needsPassword {
                Text(L("archive.error.passwordRequired", "此压缩包需要密码。")).foregroundStyle(.secondary)
                if let error = model.error { Text(error).font(.caption).foregroundStyle(.red) }
                passwordControls
                Spacer(minLength: 0)
            } else if let error = model.error {
                InterfaceStateView(symbol: "exclamationmark.triangle", title: L("archive.preview.failed", "暂时无法预览"), detail: error)
                Button(L("android.retry", "重试")) { if let member = previewMember { model.show(member) } }
            } else {
                InterfaceStateView(symbol: "doc.text.magnifyingglass", title: previewMember?.canPreview == false ? L("archive.preview.unavailable", "此项目无法直接预览") : L("archive.preview.choose", "选择文件后按空格预览"),
                    detail: previewMember?.canPreview == false ? L("archive.preview.extractHint", "不预览链接。大于 64 MiB 的文件可先解压，再打开查看。") : L("archive.preview.explicitHint", "双击使用默认应用打开，空格使用内置预览；单击选择不会解压文件。"))
                if previewMember?.canPreview == false && previewMember?.isLink == false {
                    Button(L("archive.preview.extractAll", "解压全部")) { choosingDestination = true }.disabled(!browser.canMutateFiles)
                }
            }
        }.padding(12)
            .background(InterfaceStyle.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(InterfaceStyle.border.opacity(0.6)))
    }

    private var passwordControls: some View {
        HStack {
            SecureField(L("archive.password.placeholder", "密码（仅用于本次解压）"), text: $password).textFieldStyle(.roundedBorder).onSubmit { unlock() }
            Button(L("archive.preview.unlock", "解锁预览")) { unlock() }.disabled(password.isEmpty || model.isPreparing || model.isLoading)
        }
    }

    private func navigate(to path: String) { directory = path; query = ""; category = nil; selection = []; selectionAnchor = nil }
    private func unlock() {
        guard !password.isEmpty else { return }
        let secret = password
        password = ""
        if model.contents == nil { model.load(password: secret) }
        else if let member = previewMember {
            if pendingExternalOpen { model.open(member, password: secret) }
            else { model.show(member, password: secret) }
        }
    }
    private func openSelected() { if let selected { open(selected) } }
    private func open(_ entry: ArchiveBrowserEntry) {
        guard !entry.directory, let member = entry.member, !model.isPreparing else { return }
        model.clearPreview()
        password = ""
        previewMember = member
        pendingExternalOpen = true
        model.open(member)
    }
    private func showSelected() { if let selected { show(selected) } }
    private func show(_ entry: ArchiveBrowserEntry) {
        guard !entry.directory, let member = entry.member, !model.isPreparing else { return }
        pendingExternalOpen = false
        if previewMember?.id == member.id && (model.preview != nil || model.isPreparing) { showsPreview = true; return }
        model.clearPreview()
        password = ""
        previewMember = member
        showsPreview = true
        if member.canPreview { model.show(member) }
    }
    private func extract(to directory: URL, createFolder: Bool = false) {
        dismiss()
        let archive = request.archive
        DispatchQueue.main.async { browser.extractArchives([archive], to: directory, createFolder: createFolder) }
    }
}

private struct ArchiveQuickLookView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = false
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) { view.previewItem = url as NSURL }
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.previewItem = nil; view.close() }
}
