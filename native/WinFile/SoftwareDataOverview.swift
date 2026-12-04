import SwiftUI

struct SoftwareDataOverview: View {
    @ObservedObject var store: StorageCleanupModel
    let openFolder: (URL) -> Void
    @State private var showsLocations = false

    private var isWorking: Bool { store.isDiscoveringSoftware || store.isMeasuringSoftwareData }

    private var summary: String {
        let count = store.softwareDataLocations.count
        if count == 0 {
            if isWorking { return L("software.data.finding", "正在查找数据目录…") }
            return L("software.data.empty", "未发现这个软件的数据目录")
        }
        let countText = count == 1 ? L("software.data.oneFolder", "1 个目录") : L("software.data.folders", "%d 个目录", count)
        let readable = store.softwareDataUsage.filter(\.isReadable)
        if readable.isEmpty {
            if isWorking { return countText + " · " + L("sidebar.counting", "正在统计…") }
            let status = store.softwareDataUsage.count == count ? L("software.data.unreadable", "无法读取") : measurementStatus
            return countText + " · " + status
        }
        let bytes = readable.reduce(0) { $0 + $1.bytes }
        let partial = store.softwareDataScanIncomplete || readable.count < count || readable.contains(where: \.isPartial)
        if partial && bytes == 0 { return countText + " · " + L("software.data.incomplete", "统计不完整") }
        let size = FileItem.formatSize(bytes)
        return countText + " · " + (partial ? L("software.data.atLeast", "至少 %@", size) : size)
    }

    private var measurementStatus: String {
        if isWorking { return L("sidebar.counting", "正在统计…") }
        return store.softwareDataScanIncomplete ? L("software.data.stopped", "统计已停止") : L("software.data.unmeasured", "尚未统计")
    }

    private var folderKinds: String {
        var seen = Set<SoftwareDataKind>()
        return store.softwareDataLocations.compactMap { seen.insert($0.kind).inserted ? $0.kind.title : nil }
            .joined(separator: " / ")
    }

    var body: some View {
        HStack(spacing: 10) {
            WorkspaceFileGlyph(symbol: "folder", color: WorkspaceAppearance.ink)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("software.data.title", "应用数据")).font(.callout.weight(.semibold))
                ViewThatFits(in: .horizontal) {
                    if !store.softwareDataLocations.isEmpty { Text(summary + " · " + folderKinds) }
                    Text(summary)
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 6)
            if store.isMeasuringSoftwareData {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(L("operation.calculating", "正在统计文件大小…"))
                stopMeasuringButton
            }
            if !store.softwareDataLocations.isEmpty {
                Button(L("software.data.browse", "浏览目录")) { showsLocations = true }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .modifier(InsetSurface())
        .sheet(isPresented: $showsLocations) { locationsSheet }
    }

    private var stopMeasuringButton: some View {
        Button { store.cancelSoftwareDataMeasurement() } label: { Image(systemName: "xmark.circle") }
            .buttonStyle(.borderless)
            .leafHelp(L("software.data.stop", "停止统计目录大小"))
            .accessibilityLabel(L("software.data.stop", "停止统计目录大小"))
    }

    private var locationsSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("software.data.locationsForApp", "%@ 的数据目录", store.softwareTitle))
                        .font(.title3.weight(.semibold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if store.isMeasuringSoftwareData { stopMeasuringButton }
                Button(L("button.close", "关闭")) { showsLocations = false }
                    .keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.softwareDataLocations) { location in
                        let usage = store.softwareDataUsage.first { $0.location.id == location.id }
                        locationRow(location, usage: usage)
                        Divider()
                    }
                }.padding(.horizontal, 16)
            }
        }
        .frame(width: 510, height: CGFloat(min(5, max(2, store.softwareDataLocations.count))) * 58 + 86)
    }

    private func locationRow(_ location: SoftwareDataLocation, usage: SoftwareDataUsage?) -> some View {
        HStack(spacing: 12) {
            WorkspaceFileGlyph(symbol: "folder", color: WorkspaceAppearance.ink)
            VStack(alignment: .leading, spacing: 3) {
                Text(location.kind.title).font(.callout.weight(.medium))
                Text(FileSystemService.abbreviate(location.url)).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).leafHelp(location.url.path).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let usage, usage.isReadable && (!usage.isPartial || usage.fileCount > 0) {
                let size = FileItem.formatSize(usage.bytes)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(usage.isPartial ? L("software.data.atLeast", "至少 %@", size) : size)
                        .font(.callout.weight(.medium)).monospacedDigit()
                    let count = usage.fileCount == 1 ? L("software.data.oneFile", "1 个文件") : L("software.data.files", "%d 个文件", usage.fileCount)
                    Text(usage.isPartial ? L("software.data.counted", "已统计 %@", count) : count)
                        .font(.caption).foregroundStyle(.secondary)
                }.fixedSize(horizontal: true, vertical: false)
            } else if let usage {
                Text(usage.isReadable ? L("software.data.incomplete", "统计不完整") : L("software.data.unreadable", "无法读取"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(measurementStatus)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button {
                showsLocations = false
                DispatchQueue.main.async { openFolder(location.url) }
            } label: { Image(systemName: "arrow.up.forward.square") }
                .buttonStyle(.borderless)
                .leafHelp(L("action.openFolderInNewTab", "在新页签中打开文件夹"))
                .accessibilityLabel(L("software.data.open", "打开 %@", location.url.path))
                .disabled(usage?.isReadable == false)
        }
        .padding(.vertical, 10)
    }
}
