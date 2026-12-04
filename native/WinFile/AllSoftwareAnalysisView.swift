import SwiftUI

struct AllSoftwareAnalysisView: View {
    @ObservedObject var analysis: SoftwareAnalysisModel
    let rescan: () -> Void
    let openFolder: (URL) -> Void
    let locateFile: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var query = ""
    private var apps: [SoftwareDataApp] { analysis.apps }
    private var usage: [String: [SoftwareDataUsage]] { analysis.usage }
    private var downloads: DownloadInventory { analysis.downloads }
    private var loading: Bool { analysis.loading }

    private var filtered: [SoftwareDataApp] {
        apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("analysis.all", "分析所有软件")).font(.title2.bold())
                    Text(loading ? L("analysis.progress", "正在分析 · %d / %d 个软件", usage.count, apps.count)
                         : L("analysis.complete", "%d 个软件 · %d 个下载文件来源待确认", apps.count, downloads.unassigned))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button(L("appData.rescan", "重新扫描")) { rescan() }.disabled(loading)
                Button(L("button.close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HSplitView {
                VStack {
                    TextField(L("analysis.search", "搜索软件"), text: $query).textFieldStyle(.roundedBorder)
                    List(filtered, selection: $selected) { app in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.name).lineLimit(1)
                            if let measured = usage[app.id] {
                                Text(sizeText(measured)).font(.caption).foregroundStyle(.secondary)
                            }
                        }.tag(app.id)
                    }.listStyle(.sidebar)
                }.padding(.trailing, 8).frame(minWidth: 165, idealWidth: 200, maxWidth: 255)
                ScrollView {
                    if let app = filtered.first(where: { $0.id == selected }) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(app.name).font(.title3.bold())
                            Text(app.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            Divider()
                            Text(L("software.data.title", "应用数据")).font(.headline)
                            if app.locations.isEmpty {
                                Text(L("software.data.empty", "未发现这个软件的数据目录")).foregroundStyle(.secondary)
                            }
                            ForEach(app.locations) { location in
                                let item = usage[app.id]?.first { $0.id == location.id }
                                Button { openFolder(location.url) } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(location.kind.title + (item.map { " · " + sizeText([$0]) } ?? ""))
                                        Text(FileSystemService.abbreviate(location.url)).font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain).leafHelp(location.url.path)
                            }
                            Divider()
                            let files = downloads.byApp[app.id] ?? []
                            Text(L("analysis.downloadCount", "来源下载 · %d 个文件", files.count)).font(.headline)
                            if files.isEmpty {
                                Text(L("analysis.noDownloads", "下载目录中未发现来源匹配的文件。")).foregroundStyle(.secondary)
                            }
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(files) { file in
                                    Button { locateFile(file.url) } label: {
                                        HStack {
                                            Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            Text(FileItem.formatSize(file.bytes)).foregroundStyle(.secondary)
                                            Image(systemName: "arrow.up.forward.square")
                                        }
                                    }.buttonStyle(.plain).leafHelp(file.url.path)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    } else if !loading {
                        Text(L("analysis.select", "选择软件查看数据目录和下载文件。")).foregroundStyle(.secondary).padding()
                    }
                }.frame(minWidth: 295, maxWidth: .infinity)
            }
            if downloads.partial {
                Text(L("analysis.partial", "下载目录仅完成部分统计。")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16).frame(minWidth: 570, idealWidth: 730, minHeight: 320, idealHeight: 475)
        .onChange(of: query) { _ in
            if !filtered.contains(where: { $0.id == selected }) { selected = filtered.first?.id }
        }
        .onAppear { selectFirstResult() }
        .onChange(of: apps.map(\.id)) { _ in selectFirstResult() }
    }

    private func selectFirstResult() {
        if !filtered.contains(where: { $0.id == selected }) {
            selected = filtered.first(where: { downloads.byApp[$0.id] != nil })?.id ?? filtered.first?.id
        }
    }

    private func sizeText(_ items: [SoftwareDataUsage]) -> String {
        if items.isEmpty { return L("analysis.noDirectory", "未发现目录") }
        if items.allSatisfy({ !$0.isReadable }) { return L("software.data.unreadable", "无法读取") }
        let size = FileItem.formatSize(items.reduce(0) { $0 + $1.bytes })
        return items.contains(where: { $0.isPartial }) ? L("analysis.partialSize", "%@（部分统计）", size) : size
    }

}

struct SoftwareAnalysisButton: View {
    @ObservedObject var analysis: SoftwareAnalysisModel
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            Label(title, systemImage: "chart.bar")
        }.leafHelp(L("analysis.automaticHint", "打开软件清理会自动分析这台 Mac 上的应用。"))
    }

    private var title: String {
        if analysis.loading && analysis.apps.isEmpty { return L("analysis.discovering", "正在识别本机软件…") }
        if analysis.loading { return L("analysis.progress", "正在分析 · %d / %d 个软件", analysis.usage.count, analysis.apps.count) }
        return L("analysis.viewCount", "查看分析（%d）", analysis.apps.count)
    }
}
