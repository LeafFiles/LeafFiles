import AppKit
import SwiftUI

extension View {
    func leafButtonHelp(_ title: String, detail: String) -> some View {
        background(FileShelfHelpTarget(title: title, detail: detail).accessibilityHidden(true))
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityHint(Text(verbatim: detail))
    }

    func fileShelfButtonHelp(_ title: String, detail: String? = nil) -> some View {
        leafButtonHelp(title, detail: detail ?? "")
    }
}

private struct FileShelfHelpTarget: NSViewRepresentable {
    let title: String
    let detail: String

    func makeNSView(context: Context) -> FileShelfHelpTrackingView { FileShelfHelpTrackingView() }
    func updateNSView(_ view: FileShelfHelpTrackingView, context: Context) {
        view.update(title: title, detail: detail)
    }
    static func dismantleNSView(_ view: FileShelfHelpTrackingView, coordinator: ()) { view.hideHint() }
}

final class FileShelfHelpTrackingView: NSView {
    private static weak var current: FileShelfHelpTrackingView?
    private static let windowChanges = [NSWindow.didResignKeyNotification, NSWindow.didResizeNotification,
                                        NSWindow.willBeginSheetNotification, NSWindow.willCloseNotification]
    private var title = ""
    private var detail = ""
    private var area: NSTrackingArea?
    private var delay: Task<Void, Never>?
    private var eventMonitor: Any?
    private weak var bubble: FileShelfHelpBubble?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(title: String, detail: String) {
        guard self.title != title || self.detail != detail else { return }
        self.title = title
        self.detail = detail
        if bubble != nil { presentHint() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area); self.area = nil }
        let rect = bounds.intersection(visibleRect)
        guard let window, !(window is ShelfOverlayPanel), !rect.isEmpty else { return }
        let next = NSTrackingArea(rect: rect, options: [.activeInActiveApp, .mouseEnteredAndExited],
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
        guard window?.attachedSheet == nil,
              bounds.intersection(visibleRect).contains(convert(windowPoint, from: nil)),
              LeafButtonHelpPreference.isEnabled else { return false }
        // SwiftUI can keep inactive pages and toolbar items mounted under a transparent ancestor.
        var ancestor: NSView? = self
        while let view = ancestor {
            if view.isHidden || view.alphaValue <= 0.01 { return false }
            ancestor = view.superview
        }
        return true
    }

    @objc private func windowChanged(_ notification: Notification) { hideHint() }

    @objc private nonisolated func defaultsChanged(_ notification: Notification) {
        guard !LeafButtonHelpPreference.isEnabled else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { hideHint() }
        } else {
            Task { @MainActor [weak self] in
                if !LeafButtonHelpPreference.isEnabled { self?.hideHint() }
            }
        }
    }

    func hideHint() {
        delay?.cancel()
        delay = nil
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor); self.eventMonitor = nil }
        for name in Self.windowChanges { NotificationCenter.default.removeObserver(self, name: name, object: window) }
        NotificationCenter.default.removeObserver(self, name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        bubble?.removeFromSuperview()
        bubble = nil
        if Self.current === self { Self.current = nil }
    }

    func showHint() {
        guard let window, !title.isEmpty, Self.current !== self,
              contains(windowPoint: window.mouseLocationOutsideOfEventStream) else { return }
        Self.current?.hideHint()
        Self.current = self
        for name in Self.windowChanges {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: window)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged(_:)),
                                               name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown,
                                                                   .keyDown, .scrollWheel]) { [weak self] event in
            self?.hideHint()
            return event
        }
        delay = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            self?.presentHint()
        }
    }

    private func presentHint() {
        guard !title.isEmpty, let window, window.isVisible, let host = window.contentView,
              contains(windowPoint: window.mouseLocationOutsideOfEventStream), NSEvent.pressedMouseButtons == 0 else {
            hideHint()
            return
        }
        // A window-level overlay escapes the toolbar's and any scroll view's clipping.
        let available = host.bounds.intersection(host.convert(window.contentLayoutRect, from: nil)).insetBy(dx: 4, dy: 4)
        guard available.width >= 28, available.height >= 18 else { hideHint(); return }
        let hint = FileShelfHelpBubble(title: title, detail: detail, maximumWidth: available.width)
        let size = hint.frame.size
        guard size.height <= available.height else { hideHint(); return }
        let anchor = convert(bounds.intersection(visibleRect), to: host)
        let below = host.isFlipped ? anchor.maxY + 4 : anchor.minY - size.height - 4
        let above = host.isFlipped ? anchor.minY - size.height - 4 : anchor.maxY + 4
        let fitsBelow = below >= available.minY && below + size.height <= available.maxY
        let x = min(max(anchor.midX - size.width / 2, available.minX), available.maxX - size.width)
        let y = min(max(fitsBelow ? below : above, available.minY), available.maxY - size.height)
        hint.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        bubble?.removeFromSuperview()
        host.addSubview(hint, positioned: .above, relativeTo: nil)
        bubble = hint
    }
}

private final class FileShelfHelpBubble: NSView {
    override var isFlipped: Bool { true }

    init(title: String, detail: String, maximumWidth: CGFloat) {
        func label(_ text: String, weight: NSFont.Weight) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: text)
            field.font = .systemFont(ofSize: 12, weight: weight)
            field.textColor = .white
            field.setAccessibilityElement(false)
            return field
        }
        let heading = label(title, weight: .semibold)
        let labels = detail.isEmpty ? [heading] : [heading, label(detail, weight: .regular)]
        let naturalWidth = labels.map { $0.cell?.cellSize.width ?? 0 }.max() ?? 0
        let width = min(maximumWidth, min(304, ceil(naturalWidth) + 20))
        let textWidth = width - 20
        var y: CGFloat = 5
        for field in labels {
            let height = ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 10_000)).height ?? 16)
            field.frame = NSRect(x: 10, y: y, width: textWidth, height: height)
            y += height + 2
        }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: y + 3))
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.8 : 0.25).cgColor
        labels.forEach { addSubview($0) }
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
