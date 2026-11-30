import AppKit
import SwiftUI

struct FileShelfSearchField: View {
    @Binding var query: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(L("shelf.search", "搜索文件名"), text: $query)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("shelf.search")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("shelf.clearSearch", "清除搜索"))
                .help(L("shelf.clearSearch", "清除搜索"))
            }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .frame(height: 27)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct FileShelfClearSelectionButton: View {
    let hasSelection: Bool
    let clear: () -> Void

    var body: some View {
        Button(action: clear) {
            Label(L("shelf.clearSelection", "清除选择"), systemImage: "checkmark.circle.badge.xmark")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(LeafToolbarButtonStyle())
        .help(L("shelf.clearSelection", "清除选择"))
        .accessibilityIdentifier("shelf.clearSelection")
        .disabled(!hasSelection)
    }
}

struct FileShelfShareButton: NSViewRepresentable {
    let entries: [FileShelfEntry]
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> ShareButton {
        let button = ShareButton()
        button.target = button
        button.action = #selector(ShareButton.share)
        button.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.isEnabled = false
        button.setAccessibilityIdentifier("shelf.share")
        return button
    }

    func updateNSView(_ button: ShareButton, context: Context) {
        let title = L("shelf.share", "发送所选文件")
        button.setAccessibilityLabel(title)
        button.toolTip = title
        button.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        button.entries = entries
    }

    final class ShareButton: NSButton {
        private var picker: NSSharingServicePicker?
        private var preparation: Task<Void, Never>?
        var entries: [FileShelfEntry] = [] {
            didSet {
                guard entries != oldValue else { return }
                preparation?.cancel()
                preparation = nil
                isEnabled = !entries.isEmpty
            }
        }

        @objc func share() {
            guard !entries.isEmpty, preparation == nil else { return }
            let requested = entries
            preparation = Task { [weak self] in
                let current = await Task.detached(priority: .userInitiated) { requested.filter(\.isCurrent) }.value
                guard !Task.isCancelled, let self else { return }
                preparation = nil
                guard window?.isVisible == true else { return }
                let store = FileShelfStore.shared
                let queued = Set(store.entries)
                let available = current.filter { queued.contains($0) }
                if available.count < requested.count { store.refresh() }
                guard !available.isEmpty else {
                    store.message = L("shelf.unavailable", "源已移动、被替换或暂时无法访问")
                    return
                }
                let picker = NSSharingServicePicker(items: available.map { $0.url as NSURL })
                self.picker = picker
                picker.show(relativeTo: bounds, of: self, preferredEdge: .minY)
            }
        }
    }
}
