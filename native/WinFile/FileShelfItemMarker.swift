import AppKit
import SwiftUI

/// Lets the shelf window observe file gestures while SwiftUI controls keep normal mouse handling.
struct FileShelfItemMarker: NSViewRepresentable {
    let reservedTrailingWidth: CGFloat
    let onHover: (Bool) -> Void
    let onPreview: () -> Void
    let onHold: () -> Void
    let onSelect: ((NSEvent.ModifierFlags) -> Void)?
    let dragEntries: (() -> [FileShelfEntry])?

    func makeNSView(context: Context) -> FileShelfItemMarkerView {
        let view = FileShelfItemMarkerView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: FileShelfItemMarkerView, context: Context) {
        view.reservedTrailingWidth = reservedTrailingWidth
        view.onHover = onHover
        view.onPreview = onPreview
        view.onHold = onHold
        view.onSelect = onSelect
        view.dragEntries = dragEntries
    }
}

final class FileShelfItemMarkerView: NSView, NSDraggingSource {
    var reservedTrailingWidth: CGFloat = 0
    var onHover: ((Bool) -> Void)?
    var onPreview: (() -> Void)?
    var onHold: (() -> Void)?
    var onSelect: ((NSEvent.ModifierFlags) -> Void)?
    var dragEntries: (() -> [FileShelfEntry])?
    private var area: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let panel = window as? ShelfOverlayPanel {
            panel.clearHover(on: self)
            panel.itemMarkers.remove(self)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? ShelfOverlayPanel)?.itemMarkers.add(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }

    override func mouseEntered(with event: NSEvent) {
        if contains(windowPoint: event.locationInWindow) { (window as? ShelfOverlayPanel)?.setHovered(self) }
    }

    override func mouseExited(with event: NSEvent) { (window as? ShelfOverlayPanel)?.clearHover(on: self) }

    func startFileDrag(from mouseDown: NSEvent) {
        guard let entries = dragEntries?(), let primary = entries.first, primary.isCurrent else { return }
        let current = [primary] + entries.dropFirst().filter(\.isCurrent)
        let origin = convert(mouseDown.locationInWindow, from: nil)
        let frame = CGRect(x: origin.x - 18, y: origin.y - 18, width: 36, height: 36)
        let items = current.map { entry in
            let item = NSDraggingItem(pasteboardWriter: entry.url as NSURL)
            item.setDraggingFrame(frame, contents: NSWorkspace.shared.icon(forFile: entry.path))
            return item
        }
        let session = beginDraggingSession(with: items, event: mouseDown, source: self)
        session.draggingFormation = .stack
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        TabDiagnostics.shared.record("shelf.drag.began")
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        TabDiagnostics.shared.record("shelf.drag.ended", detail: "operation=\(operation.rawValue)")
    }

    func contains(windowPoint point: CGPoint) -> Bool {
        guard !isHiddenOrHasHiddenAncestor else { return false }
        let active = CGRect(x: bounds.minX, y: bounds.minY, width: max(0, bounds.width - reservedTrailingWidth),
                            height: bounds.height)
        return visibleRect.intersection(active).contains(convert(point, from: nil))
    }
}
