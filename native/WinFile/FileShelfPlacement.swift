import CoreGraphics

enum FileShelfPresentation: String, CaseIterable, Identifiable {
    case side, notch

    var id: Self { self }
    var title: String {
        switch self {
        case .side: return L("shelf.presentation.side", "侧边抽屉")
        case .notch: return L("shelf.presentation.notch", "刘海中转站")
        }
    }
}

enum FileShelfEdge: String, CaseIterable, Identifiable {
    case left, right
    static let handleLengths: ClosedRange<Double> = 40...240
    static let defaultHandleLength = 80.0

    var id: Self { self }
    var title: String {
        switch self {
        case .left: return L("shelf.edge.left", "屏幕左侧")
        case .right: return L("shelf.edge.right", "屏幕右侧")
        }
    }

    func panelFrame(size: CGSize, in visible: CGRect, verticalPosition: CGFloat = 0.5) -> CGRect {
        let verticalInset = min(14, visible.height / 4)
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height - 2 * verticalInset)
        let x = self == .left ? visible.minX : visible.maxX - width
        let travel = visible.height - 2 * verticalInset - height
        let y = visible.minY + verticalInset + travel * Self.normalized(verticalPosition)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    func handleFrame(length: Double, in visible: CGRect, verticalPosition: CGFloat) -> CGRect {
        panelFrame(size: CGSize(width: 18, height: Self.handleLength(length)), in: visible,
                   verticalPosition: verticalPosition)
    }

    static func handleLength(_ length: Double) -> Double {
        length.isFinite ? min(handleLengths.upperBound, max(handleLengths.lowerBound, length)) : defaultHandleLength
    }

    func feedbackFrame(size: CGSize, beside handle: CGRect, in visible: CGRect) -> CGRect {
        let space = max(0, self == .left ? visible.maxX - handle.maxX : handle.minX - visible.minX)
        let gap = min(8, space / 4)
        let width = min(size.width, space - gap)
        let height = min(size.height, visible.height)
        let x = self == .left ? handle.maxX + gap : handle.minX - gap - width
        let y = min(max(handle.midY - height / 2, visible.minY), visible.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func nearest(to panel: CGRect, in visible: CGRect) -> Self {
        panel.midX < visible.midX ? .left : .right
    }

    static func verticalPosition(of panel: CGRect, in visible: CGRect) -> CGFloat {
        let inset = min(14, visible.height / 4)
        let travel = visible.height - 2 * inset - panel.height
        guard travel > 0 else { return 0.5 }
        return normalized((panel.minY - visible.minY - inset) / travel)
    }

    private static func normalized(_ value: CGFloat) -> CGFloat {
        value.isFinite ? min(1, max(0, value)) : 0.5
    }
}

struct FileShelfNotchPlacement {
    let screen: CGRect
    let visible: CGRect
    let topInset: CGFloat
    let topLeft: CGRect?
    let topRight: CGRect?

    var physicalNotchFrame: CGRect? {
        guard topInset > 0, let topLeft, let topRight, topLeft.maxX < topRight.minX else { return nil }
        return CGRect(x: topLeft.maxX, y: screen.maxY - topInset,
                      width: topRight.minX - topLeft.maxX, height: topInset)
    }

    private var center: CGFloat {
        physicalNotchFrame?.midX ?? screen.midX
    }

    var triggerFrame: CGRect {
        physicalNotchFrame ?? panelFrame(size: CGSize(width: 156, height: 28))
    }

    func containsTrigger(_ point: CGPoint) -> Bool {
        let frame = triggerFrame
        return frame.contains(point) ||
            (physicalNotchFrame != nil && point.y == screen.maxY && point.x >= frame.minX && point.x < frame.maxX)
    }

    func panelFrame(size: CGSize) -> CGRect {
        let top = max(visible.minY, min(visible.maxY, screen.maxY - topInset))
        let inset = min(12, visible.width / 4)
        let width = min(size.width, visible.width - 2 * inset)
        let height = min(size.height, top - visible.minY)
        let x = min(max(center - width / 2, visible.minX + inset), visible.maxX - inset - width)
        return CGRect(x: x, y: top - height, width: width, height: height)
    }
}

enum FileShelfPreviewPlacement {
    static func frame(for owner: CGRect, pointer: CGPoint, in visible: CGRect, shape: FileShelfPresentation) -> CGRect {
        let bounds = visible.insetBy(dx: min(8, visible.width / 4), dy: min(8, visible.height / 4))
        let gap: CGFloat = 10
        let width = min(300, bounds.width)
        let height = min(220, bounds.height)
        let x: CGFloat
        let y: CGFloat
        switch shape {
        case .side:
            let left = owner.minX - bounds.minX
            let right = bounds.maxX - owner.maxX
            x = left >= right ? owner.minX - width - gap : owner.maxX + gap
            y = pointer.y - height / 2
        case .notch:
            x = pointer.x - width / 2
            y = owner.minY - height - gap
        }
        return CGRect(x: min(max(x, bounds.minX), bounds.maxX - width),
                      y: min(max(y, bounds.minY), bounds.maxY - height), width: width, height: height)
    }
}
