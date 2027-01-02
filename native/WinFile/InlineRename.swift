import AppKit
import SwiftUI

/// A row can be reused, scrolled offscreen, or belong to a different split pane.
/// Only a visible name in the requesting browser may claim the edit.
struct RenameAnchor: NSViewRepresentable {
    let model: BrowserModel
    let item: FileItem

    func makeNSView(context: Context) -> InlineRenameHost { InlineRenameHost() }
    func updateNSView(_ view: InlineRenameHost, context: Context) {
        view.configure(model: model, id: item.id)
    }
}

final class InlineRenameHost: NSView, NSTextFieldDelegate {
    private static let hosts = NSHashTable<InlineRenameHost>.weakObjects()
    private weak var model: BrowserModel?
    private var itemID: String?
    private var editing: FileItem?
    private var field: NSTextField?
    private weak var previousResponder: NSResponder?

    func configure(model: BrowserModel, id: String) {
        if self.model !== model || itemID != id { finish() }
        self.model = model
        itemID = id
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { Self.hosts.add(self) }
        else { Self.hosts.remove(self); finish() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        field == nil ? nil : super.hitTest(point)
    }

    static func begin(_ item: FileItem, in model: BrowserModel) -> Bool {
        // The watcher can still be refreshing a newly created row. Editing is
        // local, and BrowserModel.rename checks mutation eligibility on commit.
        guard let host = hosts.allObjects.first(where: {
            $0.model === model && $0.itemID == item.id && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty
        }), let window = host.window else { return false }
        if host.editing != nil { return true }
        let field = NSTextField(string: item.name)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.setAccessibilityLabel(WLocalizedString("dialog.rename.title", comment: "重命名"))
        field.frame = host.bounds
        field.autoresizingMask = [.width, .height]
        host.previousResponder = window.firstResponder
        host.editing = item
        host.field = field
        host.addSubview(field)
        model.beginNaming()
        field.delegate = host
        guard window.makeFirstResponder(field), let editor = field.currentEditor() else {
            host.finish()
            return false
        }
        editor.selectedRange = item.renameSelection
        return true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.cancelOperation(_:)):
            finish()
        case #selector(NSResponder.insertNewline(_:)):
            commit(textView.string, keepEditingOnFailure: true)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if let field { commit(field.stringValue, keepEditingOnFailure: false) }
    }

    private func commit(_ text: String, keepEditingOnFailure: Bool) {
        guard let model, let item = editing else { finish(); return }
        do {
            if text != item.name { try model.rename(item, to: text) }
            finish()
        } catch {
            model.statusMessage = error.localizedDescription
            if keepEditingOnFailure {
                field?.toolTip = error.localizedDescription
                field?.textColor = .systemRed
                NSSound.beep()
            } else {
                finish()
                model.errorMessage = error.localizedDescription
            }
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        field?.textColor = .labelColor
        field?.toolTip = nil
    }

    private func finish() {
        guard let field else { return }
        self.field = nil
        editing = nil
        field.delegate = nil
        if let window, field.currentEditor() === window.firstResponder {
            window.makeFirstResponder(previousResponder)
        }
        field.removeFromSuperview()
        model?.endNaming()
    }
}
