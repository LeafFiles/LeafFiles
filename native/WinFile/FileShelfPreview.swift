import AppKit
import SwiftUI

@MainActor
final class FileShelfPreview {
    private var hovered: FileShelfEntry?
    private var hoverTask: Task<Void, Never>?
    private var fullTask: Task<Void, Never>?
    private var window: NSPanel?

    func enter(_ entry: FileShelfEntry, in owner: NSPanel, shape: FileShelfPresentation) {
        guard hovered != entry else { return }
        dismissHover()
        hovered = entry
        hoverTask = Task { [weak self, weak owner] in
            do { try await Task.sleep(for: .milliseconds(700)) }
            catch { return }
            guard let self, let owner, owner.isVisible, NSEvent.pressedMouseButtons == 0 else { return }
            let current = await Task.detached(priority: .utility) { entry.isCurrent }.value
            guard !Task.isCancelled, hovered == entry, owner.isVisible, NSEvent.pressedMouseButtons == 0,
                  let screen = owner.screen else { return }
            guard current else { FileShelfStore.shared.refresh(); return }
            presentHover(entry.url, in: owner, shape: shape, visible: screen.visibleFrame)
        }
    }

    func leave(_ entry: FileShelfEntry) {
        if hovered == entry { dismissHover() }
    }

    func dismissHover() {
        hoverTask?.cancel()
        hoverTask = nil
        hovered = nil
        if let window {
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
            self.window = nil
        }
    }

    func dismiss() {
        dismissHover()
        fullTask?.cancel()
        fullTask = nil
    }

    func show(_ entry: FileShelfEntry, in owner: NSPanel) {
        dismiss()
        fullTask = Task { [weak owner] in
            let current = await Task.detached(priority: .utility) { entry.isCurrent }.value
            guard !Task.isCancelled, let owner, owner.isVisible else { return }
            guard current else { FileShelfStore.shared.refresh(); return }
            QuickLookService.shared.show([entry.url], from: owner)
        }
    }

    private func presentHover(_ url: URL, in owner: NSPanel, shape: FileShelfPresentation, visible: CGRect) {
        let frame = FileShelfPreviewPlacement.frame(for: owner.frame, pointer: NSEvent.mouseLocation,
                                                     in: visible, shape: shape)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = owner.level
        panel.collectionBehavior = owner.collectionBehavior
        panel.title = L("action.quickLook", "快速预览")
        let view = NSHostingView(rootView: ShelfHoverContent(url: url))
        view.sizingOptions = []
        panel.contentView = view
        owner.addChildWindow(panel, ordered: .above)
        panel.orderFrontRegardless()
        window = panel
    }
}

private struct ShelfHoverContent: View {
    let url: URL

    var body: some View {
        let shell = RoundedRectangle(cornerRadius: 12)
        VStack(alignment: .leading, spacing: 0) {
            Text(url.lastPathComponent).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 10).padding(.vertical, 7)
            Divider()
            EmbeddedQuickLook(url: url, style: .compact, autostarts: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(InterfaceStyle.chrome)
        .clipShape(shell)
        .overlay(shell.strokeBorder(InterfaceStyle.border.opacity(0.65)).allowsHitTesting(false))
    }
}
