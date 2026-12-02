import AppKit
import SwiftUI

extension View {
    func fileShelfButtonHelp(_ title: String, detail: String? = nil) -> some View {
        background(FileShelfHelpTarget(title: title))
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityHint(Text(verbatim: detail ?? ""))
    }
}

private struct FileShelfHelpTarget: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> FileShelfHelpTrackingView { FileShelfHelpTrackingView() }
    func updateNSView(_ view: FileShelfHelpTrackingView, context: Context) { view.title = title }
}

final class FileShelfHelpTrackingView: NSView {
    var title = "" {
        didSet { if title != oldValue, bubble != nil { showHint() } }
    }
    private var area: NSTrackingArea?
    private weak var bubble: FileShelfHelpBubble?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area); self.area = nil }
        let rect = bounds.intersection(visibleRect)
        guard window != nil, !(window is ShelfOverlayPanel), !rect.isEmpty else { return }
        let next = NSTrackingArea(rect: rect, options: [.activeAlways, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }

    override func mouseEntered(with event: NSEvent) { showHint() }
    override func mouseExited(with event: NSEvent) { hideHint() }
    override func viewDidHide() { super.viewDidHide(); hideHint() }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        (window as? ShelfOverlayPanel)?.buttonHints.remove(self)
        hideHint()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? ShelfOverlayPanel)?.buttonHints.add(self)
    }

    func contains(windowPoint: CGPoint) -> Bool {
        !isHiddenOrHasHiddenAncestor && bounds.intersection(visibleRect).contains(convert(windowPoint, from: nil))
    }

    func hideHint() {
        bubble?.removeFromSuperview()
        bubble = nil
    }

    func showHint() {
        guard !title.isEmpty, !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty,
              let host = window?.contentView else { return }
        host.subviews.compactMap { $0 as? FileShelfHelpBubble }.forEach { $0.removeFromSuperview() }
        let hint = FileShelfHelpBubble(title: title)
        let anchor = convert(bounds, to: host)
        let size = hint.frame.size
        let x = min(max(host.bounds.minX + 4, anchor.midX - size.width / 2), host.bounds.maxX - size.width - 4)
        let below = host.isFlipped ? anchor.maxY + 4 : anchor.minY - size.height - 4
        let above = host.isFlipped ? anchor.minY - size.height - 4 : anchor.maxY + 4
        let fitsBelow = below >= host.bounds.minY && below + size.height <= host.bounds.maxY
        hint.setFrameOrigin(NSPoint(x: x.rounded(), y: (fitsBelow ? below : above).rounded()))
        host.addSubview(hint, positioned: .above, relativeTo: nil)
        bubble = hint
    }
}

private final class FileShelfHelpBubble: NSView {
    init(title: String) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        super.init(frame: NSRect(x: 0, y: 0, width: label.frame.width + 16, height: label.frame.height + 8))
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.25).cgColor
        label.setFrameOrigin(NSPoint(x: 8, y: 4))
        addSubview(label)
        setAccessibilityElement(false)
        label.setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
