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

/// Switching layout keeps the same native tab hosts in place.
struct BrowserPaneSplit<First: View, Second: View>: View {
    let axis: BrowserSplitAxis
    let first: First
    let second: Second
    @State private var horizontalRatio: CGFloat = 0.5
    @State private var verticalRatio: CGFloat = 0.5
    @State private var dragStart: CGFloat?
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
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("paneSplit"))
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
            .coordinateSpace(name: "paneSplit")
        }
    }
}
