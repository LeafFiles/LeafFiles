// 详细信息窗格：预览、属性、文件夹统计
import SwiftUI
import Quartz

struct InspectorView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: FSEngine
    @ObservedObject var model: BrowserModel
    @State private var folderSize: String?
    @State private var computingSize = false
    @State private var sizeIsComplete = true
    @State private var sizeLimit = 200_000
    @AppStorage("InspectorShowsContentPreview") private var showsContentPreview = true

    private var items: [FileItem] { model.selectedItems }

    var body: some View {
        let selected = items
        return VStack(alignment: .leading, spacing: 0) {
            Text(header(count: selected.count))
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: 46, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if selected.count == 1, let item = selected.first {
                        single(item)
                    } else if selected.count > 1 {
                        multiple(selected)
                    } else {
                        currentFolder
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            if !selected.isEmpty { pinnedActions(selected) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(InterfaceStyle.chrome)
    }

    private func header(count: Int) -> String {
        if count > 1 { return String(format: WLocalizedString("inspector.multiSelect", comment: "已选择项目"), count) }
        if count == 0, model.currentDirectory != nil { return WLocalizedString("inspector.currentFolder", comment: "当前文件夹") }
        return L("inspector.details", "详细信息")
    }

    @ViewBuilder
    private func single(_ item: FileItem) -> some View {
        HStack(spacing: 10) {
            FileIconView(item: item, size: 42)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.headline)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.typeDescription).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        if item.url.isFileURL && !item.isDirectory && !item.isBundle {
            DisclosureGroup(L("inspector.contentPreview", "内容预览"), isExpanded: $showsContentPreview) {
                EmbeddedQuickLook(url: item.url)
                    .id(item.id + "-\(item.modified?.timeIntervalSince1970 ?? 0)")
                    .frame(height: 214)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.top, 6)
            }
            .font(.subheadline.weight(.medium))
        }
        if item.url.isFileURL && item.isDirectory && !item.isBundle {
            InspectorFolderContents(root: item.url).id(item.id)
        }
        attributeRows(item)

        if item.isDirectory && !item.isBundle && item.url.isFileURL {
            VStack(alignment: .leading, spacing: 4) {
                Text(WLocalizedString("inspector.folderSize", comment: "文件夹大小"))
                    .font(.caption).foregroundStyle(.secondary)
                if computingSize {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(WLocalizedString("inspector.computing", comment: "正在统计…")).font(.caption)
                    }
                } else {
                    Text(folderSize ?? "—").font(.callout)
                    if !sizeIsComplete {
                        Text(L("inspector.partialSize", "部分统计，实际大小至少为以上数值；部分位置未读取或已达到遍历上限。"))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(L("scan.continue", "继续加载 / 深入扫描")) { sizeLimit *= 2 }
                    }
                }
            }
            .task(id: "\(item.id)-\(sizeLimit)") { await computeSize(item) }
        }
    }

    @ViewBuilder
    private func multiple(_ selected: [FileItem]) -> some View {
        let bytes = selected.compactMap(\.size).reduce(Int64(0), +)
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .font(.title).foregroundStyle(WorkspaceAppearance.ink)
                .accessibilityHidden(true)
            Text(String(format: WLocalizedString("inspector.count", comment: "项目数"), selected.count))
            Text(String(format: WLocalizedString("inspector.totalSize", comment: "总大小"),
                        FileItem.formatSize(bytes)))
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private func pinnedActions(_ items: [FileItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { if let item = items.first { model.activate(item) } } label: {
                    Label(L("action.open", "打开"), systemImage: "arrow.up.forward.square")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).tint(WorkspaceAppearance.ink).disabled(items.count != 1)
                Menu {
                    Button(L("action.copyPath", "复制完整路径")) { model.copyPathToClipboard() }
                    if items.allSatisfy({ $0.url.isFileURL }) {
                        Button(L("action.reveal", "在访达中显示")) { engine.revealInFinder(items) }
                    }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 26, height: 26) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().leafHelp(L("inspector.more", "更多操作"))
                    .accessibilityLabel(L("inspector.more", "更多操作"))
            }
            Button {
                if let item = items.first { model.openContainingFolder(of: item.url, inNewTab: true) }
            } label: {
                Label(L("search.locate", "在新页签中打开所在文件夹"), systemImage: "folder.badge.plus")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }.buttonStyle(.borderless).disabled(items.count != 1)
        }.padding(.horizontal, 16).padding(.vertical, 10)
            .overlay(alignment: .top) { Divider().padding(.horizontal, 16) }
    }

    @ViewBuilder
    private var currentFolder: some View {
        if model.isHomeView || model.isThisPCView {
            InspectorVolumeSummary(url: URL(fileURLWithPath: "/"), ready: !model.isLoadingDrives)
            if model.isHomeView {
                Button { model.selectSidebarDestination(.thisPC) } label: {
                    Label(L("thispc.drives", "设备和驱动器"), systemImage: "externaldrive")
                }
                .buttonStyle(.link)
            }
        } else if let dir = model.currentDirectory {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.largeTitle).foregroundStyle(WorkspaceAppearance.ink)
                    .accessibilityHidden(true)
                Text(model.windowSubtitle).font(.headline)
                Text(FileSystemService.abbreviate(dir))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(3)
                    .truncationMode(.middle)
                let containers = model.items.filter(\.isContainer).count
                Text(L("status.itemCount", "%d 个项目（%d 个文件夹，%d 个文件）",
                       model.items.count, containers, model.items.count - containers))
                    .font(.callout).padding(.top, 4)
            }
            if dir.isFileURL {
                Divider()
                InspectorVolumeSummary(url: dir, ready: !model.isBusy)
                    .id(dir)
            }
        } else if let category = model.categoryFilter {
            Label(category.localizedName, systemImage: category.symbol).font(.headline)
            Text(L("inspector.count", "项目数：%d", model.displayedItems.count))
                .font(.callout).foregroundStyle(.secondary)
        } else {
            Text(WLocalizedString("inspector.noSelection", comment: "未选择任何项目"))
                .foregroundStyle(.secondary)
                .font(.callout)
        }
    }

    @ViewBuilder
    private func attributeRows(_ item: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            row(WLocalizedString("attr.kind", comment: "种类"), item.isBundle
                ? WLocalizedString("type.applicationBundle", comment: "应用程序")
                : (item.isDirectory ? WLocalizedString("type.folder", comment: "文件夹") : item.typeDescription))
            if let size = item.size {
                row(WLocalizedString("attr.size", comment: "大小"),
                    FileItem.formatSize(size))
            }
            Divider().padding(.vertical, 4)
            if let modified = item.modified {
                row(WLocalizedString("attr.modified", comment: "修改时间"), Self.dateFormatter.string(from: modified))
            }
            if let created = item.created {
                row(WLocalizedString("attr.created", comment: "创建时间"), Self.dateFormatter.string(from: created))
            }
            Divider().padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(WLocalizedString("attr.where", comment: "位置")).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.copyPathToClipboard(includeDirectory: true)
                    } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .leafHelp(L("action.copyDir", "复制所在目录"))
                    .accessibilityLabel(L("action.copyDir", "复制所在目录"))
                }
                Text(FileSystemService.abbreviate(item.url.deletingLastPathComponent()))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if item.isBundle, let bundleID = Bundle(url: item.url)?.bundleIdentifier {
                row(WLocalizedString("attr.bundleID", comment: "标识符"), bundleID)
            }
        }
        .font(.callout)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 2)
            Text(value)
                .textSelection(.enabled)
                .multilineTextAlignment(.trailing)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private func computeSize(_ item: FileItem) async {
        computingSize = true
        folderSize = nil
        let url = item.url
        let limit = sizeLimit
        let token = ScanCancellation()
        let result = await withTaskCancellationHandler {
            await Task.detached(priority: .utility) {
                FileSystemService.directorySize(url, limit: limit, cancelled: { token.isCancelled })
            }.value
        } onCancel: { token.cancel() }
        guard !Task.isCancelled else { return }
        let unitFiles = WLocalizedString("unit.files", comment: "个文件")
        let unitFolders = WLocalizedString("unit.folders", comment: "个文件夹")
        folderSize = "\(FileItem.formatSize(result.bytes)) · \(result.files) \(unitFiles) · \(result.folders) \(unitFolders)"
        sizeIsComplete = result.isComplete
        computingSize = false
    }
}

private struct InspectorVolumeSummary: View {
    let url: URL
    let ready: Bool
    @State private var name: String?
    @State private var capacity: VolumeCapacity?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "internaldrive")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(WorkspaceAppearance.ink)
                    .frame(width: 38, height: 38)
                    .background(WorkspaceAppearance.ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.path == "/" ? L("drive.kind.system", "系统磁盘") : L("drive.capacity", "容量"))
                        .font(.caption).foregroundStyle(.secondary)
                    if let name {
                        Text(name).font(.headline).lineLimit(2).truncationMode(.middle)
                    }
                }
            }
            if let capacity {
                let used = capacity.total - capacity.free
                VStack(alignment: .leading, spacing: 7) {
                    Text(L("drive.free", "%@ 可用", FileItem.formatSize(capacity.free)))
                        .font(.title3.weight(.medium)).monospacedDigit()
                    ProgressView(value: Double(used), total: Double(capacity.total))
                        .progressViewStyle(.linear)
                        .tint(WorkspaceAppearance.ink)
                        .accessibilityHidden(true)
                    Text(L("cleanup.volumeUsage", "已使用 %@，共 %@", FileItem.formatSize(used), FileItem.formatSize(capacity.total)))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            } else if name != nil {
                Text(L("drive.capacityUnavailable", "容量信息不可用")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: ready) {
            guard ready else { return }
            let directory = url
            let info = await Task.detached(priority: .utility) {
                let volumeName = try? directory.resourceValues(forKeys: [.volumeNameKey]).volumeName
                return (volumeName, VolumeCapacity.read(directory))
            }.value
            guard !Task.isCancelled else { return }
            name = info.0 ?? (directory.path == "/" ? L("place.macintoshHD", "Macintosh HD") : nil)
            capacity = info.1
        }
    }
}

private struct InspectorFolderContents: View {
    let root: URL
    @State private var directory: URL
    @State private var children: [URL] = []
    @State private var selectedFile: URL?
    @State private var error: String?
    @State private var truncated = false
    @State private var expanded = false

    init(root: URL) {
        self.root = root.standardizedFileURL
        _directory = State(initialValue: root.standardizedFileURL)
    }

    var body: some View {
        DisclosureGroup(L("inspector.folderContents", "文件夹内容"), isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button { directory = directory.deletingLastPathComponent(); selectedFile = nil } label: {
                        Image(systemName: "arrow.up")
                    }.disabled(directory == root)
                    Text(directory.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                if let error { Text(error).foregroundStyle(.secondary) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(children, id: \.self) { url in
                            Button {
                                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
                                if values?.isDirectory == true && values?.isPackage != true && values?.isSymbolicLink != true {
                                    directory = url; selectedFile = nil
                                } else { selectedFile = url }
                            } label: {
                                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight: 160)
                if truncated { Text(L("inspector.folderLimited", "仅显示前 200 项")).foregroundStyle(.secondary) }
                if let selectedFile {
                    EmbeddedQuickLook(url: selectedFile).id(selectedFile).frame(height: 180)
                }
            }.padding(.top, 6)
        }
        .font(.caption)
        .task(id: "\(expanded)-\(directory.path)") {
            guard expanded else { children = []; selectedFile = nil; return }
            let url = directory
            let result: Result<[URL], Error> = await Task.detached(priority: .utility) {
                Result { try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) }
            }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let urls):
                let sorted = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                children = Array(sorted.prefix(200)); truncated = sorted.count > 200; error = nil
            case .failure(let failure): children = []; truncated = false; error = failure.localizedDescription
            }
        }
    }
}
