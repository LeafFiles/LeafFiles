import SwiftUI

enum BrowserSplitAxis: CaseIterable, Hashable {
    case sideBySide, stacked

    var other: Self { self == .sideBySide ? .stacked : .sideBySide }
    var symbol: String { self == .sideBySide ? "rectangle.split.2x1" : "rectangle.split.1x2" }
    var title: String {
        self == .sideBySide ? L("split.open", "左右分屏") : L("split.stacked", "上下分屏")
    }
    var newTabTitle: String {
        self == .sideBySide ? L("split.newSideBySide", "新建标签页并左右分屏") : L("split.newStacked", "新建标签页并上下分屏")
    }
}

struct SplitPaneHeading: View {
    @ObservedObject var model: BrowserModel
    let active: Bool
    let activate: () -> Void
    @State private var volume: (directory: URL, name: String)?

    var body: some View {
        let directory = model.transferDirectory
        let path = directory.map(FileSystemService.abbreviate) ?? model.windowSubtitle
        Button(action: activate) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    if let directory {
                        let components = directory.pathComponents
                        let mounted = components.starts(with: ["/", "Volumes"]) && components.count >= 3
                        let drive = volume?.directory == directory ? volume?.name : nil
                        Label(drive ?? (mounted ? components[2] : L("split.localDisk", "本机")),
                              systemImage: mounted ? "externaldrive" : "internaldrive")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        let tail = mounted ? Array(components.dropFirst(3)) : (path as NSString).pathComponents.filter { $0 != "/" }
                        Text(tail.isEmpty ? "/" : tail.suffix(2).joined(separator: " › "))
                            .fontWeight(active ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text(path).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if active { Text(L("split.activePane", "当前操作栏")).font(.caption2).fixedSize() }
            }.padding(.horizontal, 10).frame(height: 38).contentShape(Rectangle())
        }
        .buttonStyle(.plain).font(.caption)
        .foregroundStyle(active ? WorkspaceAppearance.ink : .secondary)
        .background(active ? WorkspaceAppearance.ink.opacity(0.08) : .clear)
        .leafHelp(path).accessibilityLabel(path).accessibilityAddTraits(active ? .isSelected : [])
        .task(id: directory) {
            guard let directory else { return }
            let name = await Task.detached(priority: .utility) {
                try? directory.resourceValues(forKeys: [.volumeNameKey]).volumeName
            }.value
            if !Task.isCancelled, let name { volume = (directory, name) }
        }
    }
}

struct SplitTransferActions: View {
    @ObservedObject var source: BrowserModel
    @ObservedObject var target: BrowserModel
    let direction: String

    var body: some View {
        if source.transferDirectory != nil, let destination = target.transferDirectory, !source.selectedIDs.isEmpty {
            Divider()
            let path = FileSystemService.abbreviate(destination)
            HStack(spacing: 8) {
                Text(L("split.selectedCount", "已选 %d 项", source.selectedIDs.count)).fixedSize()
                Image(systemName: direction).accessibilityHidden(true)
                Text(path).lineLimit(1).truncationMode(.middle).leafHelp(destination.path)
                Spacer(minLength: 0)
                Button(L("action.copy", "复制")) { source.transferSelection(to: target, mode: .copy) }
                    .leafHelp(L("transfer.copyInto", "复制到「%@」", path))
                    .accessibilityLabel(L("transfer.copyInto", "复制到「%@」", path))
                    .accessibilityIdentifier("split.copyToOther")
                Button(L("transfer.move", "移动文件")) { source.transferSelection(to: target, mode: .move) }
                    .leafHelp(L("transfer.moveInto", "移动到「%@」", path))
                    .accessibilityLabel(L("transfer.moveInto", "移动到「%@」", path))
                    .accessibilityIdentifier("split.moveToOther")
            }
            .disabled(!source.canTransferSelection(to: target))
            .controlSize(.small).font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 6).background(InterfaceStyle.chrome)
        }
    }
}

struct MultiPaneTransferActions: View {
    @ObservedObject var source: BrowserModel
    let targets: [WinFileTab]

    var body: some View {
        if source.transferDirectory != nil, !source.selectedIDs.isEmpty {
            Divider()
            HStack(spacing: 8) {
                Text(L("split.selectedCount", "已选 %d 项", source.selectedIDs.count))
                Spacer(minLength: 0)
                Menu(L("split.copyTo", "复制到…")) {
                    ForEach(targets) { tab in destination(tab, mode: .copy) }
                }
                Menu(L("split.moveTo", "移动到…")) {
                    ForEach(targets) { tab in destination(tab, mode: .move) }
                }
            }
            .controlSize(.small).font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 6).background(InterfaceStyle.chrome)
        }
    }

    private func destination(_ tab: WinFileTab, mode: FSEngine.TransferMode) -> some View {
        Button(tab.pathDescription) { source.transferSelection(to: tab.model, mode: mode) }
            .disabled(!source.canTransferSelection(to: tab.model))
    }
}

/// Switching layout keeps the same native tab hosts in place.
struct BrowserPaneSplit<First: View, Second: View>: View {
    let axis: BrowserSplitAxis
    let first: First
    let second: Second
    @State private var horizontalRatio: CGFloat = 0.5
    @State private var verticalRatio: CGFloat = 0.5
    @State private var dragStart: CGFloat?
    @Namespace private var coordinateSpace
    private let divider: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            let horizontal = axis == .sideBySide
            let span = max(0, (horizontal ? geometry.size.width : geometry.size.height) - divider)
            let ratio = horizontal ? $horizontalRatio : $verticalRatio
            let minimum = min(span / 2, horizontal ? 220 : 120)
            let firstSize = max(minimum, min(span - minimum, span * ratio.wrappedValue))
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                first.frame(width: horizontal ? firstSize : nil, height: horizontal ? nil : firstSize)
                ZStack {
                    Color.clear
                    Rectangle().fill(Color(nsColor: .separatorColor))
                        .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
                }
                .frame(width: horizontal ? divider : nil, height: horizontal ? nil : divider)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpace))
                    .onChanged { value in
                        guard span > 0 else { return }
                        if dragStart == nil { dragStart = firstSize }
                        let delta = horizontal ? value.translation.width : value.translation.height
                        ratio.wrappedValue = max(minimum, min(span - minimum, (dragStart ?? firstSize) + delta)) / span
                    }
                    .onEnded { _ in dragStart = nil })
                .accessibilityElement()
                .accessibilityLabel(L("split.divider", "分屏分隔条"))
                .accessibilityAdjustableAction { direction in
                    guard span > 0 else { return }
                    let delta: CGFloat = direction == .increment ? 20 : -20
                    ratio.wrappedValue = max(minimum, min(span - minimum, firstSize + delta)) / span
                }
                second.frame(width: horizontal ? span - firstSize : nil, height: horizontal ? nil : span - firstSize)
            }
            .coordinateSpace(name: coordinateSpace)
        }
    }
}
