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
                .fileShelfButtonHelp(L("shelf.clearSearch", "清除搜索"))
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
        .accessibilityIdentifier("shelf.clearSelection")
        .disabled(!hasSelection)
        .fileShelfButtonHelp(L("shelf.clearSelection", "清除选择"))
    }
}

struct FileShelfShareButton: View {
    let entries: [FileShelfEntry]

    var body: some View {
        FileShelfShareControl(entries: entries)
            .frame(width: 24, height: 24)
            .fileShelfButtonHelp(L("shelf.share", "发送所选文件"))
    }
}

private struct FileShelfShareControl: NSViewRepresentable {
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

struct FileShelfPasteButton: View {
    var body: some View {
        Button(action: FileShelfDrop.paste) {
            Label(L("shelf.pasteImage", "粘贴图片或文件"), systemImage: "doc.on.clipboard").labelStyle(.iconOnly)
        }
        .buttonStyle(LeafToolbarButtonStyle())
        .fileShelfButtonHelp(L("shelf.pasteImage", "粘贴图片或文件"),
                            detail: L("shelf.pasteImageHint", "粘贴图片或文件。直接导入的图片保存在「图片/LeafFiles」。"))
        .accessibilityIdentifier("shelf.paste")
    }
}

struct FileShelfRecentDestinationMenu: View {
    let entries: [FileShelfEntry]
    let model: BrowserModel?
    let compact: Bool
    var showsFolderPicker = false
    @ObservedObject private var history = FileShelfDestinations.shared

    var body: some View {
        if showsFolderPicker || !history.directories.isEmpty {
            let title = showsFolderPicker ? L("shelf.sendTo", "送到文件夹") : L("shelf.recentDestinations", "近期目标")
            Menu {
                destinations(for: .copy)
                destinations(for: .move)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: showsFolderPicker ? "arrow.up.forward.square" : "clock.arrow.circlepath")
                    if !compact { Text(title) }
                }
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(entries.isEmpty || model?.canMutateFiles == false)
            .leafHelp(title).accessibilityLabel(title).accessibilityIdentifier("shelf.recentDestinations")
        }
    }

    private func destinations(for mode: FSEngine.TransferMode) -> some View {
        let title = mode == .copy ? L("shelf.copyDestinations", "复制到") : L("shelf.moveDestinations", "移动到")
        return Section(title) {
            ForEach(history.directories, id: \.path) { directory in
                Button { send(to: directory, mode: mode) } label: { Text(verbatim: directory.path) }
                    .accessibilityLabel(Text(verbatim: "\(title) \(directory.path)"))
            }
            if showsFolderPicker {
                Button(L("shelf.chooseDestination", "选择文件夹…")) {
                    let picker = NSOpenPanel()
                    picker.canChooseDirectories = true
                    picker.canChooseFiles = false
                    picker.canCreateDirectories = true
                    picker.title = title
                    picker.prompt = mode == .copy ? L("action.copy", "复制") : L("transfer.move", "移动文件")
                    NSApp.activate(ignoringOtherApps: true)
                    guard picker.runModal() == .OK, let url = picker.url else { return }
                    guard let target = WorkflowDirectory(url) else {
                        FileShelfStore.shared.message = ShelfDestinationUnavailable(path: url.path).localizedDescription
                        return
                    }
                    send(to: target, mode: mode)
                }
            }
        }
    }

    private func send(to target: WorkflowDirectory, mode: FSEngine.TransferMode) {
        if let message = FileShelfDestinations.send(entries, to: target, mode: mode, model: model) {
            FileShelfStore.shared.message = message
        }
    }
}
