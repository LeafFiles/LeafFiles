import AppKit
import SwiftUI

enum FileReturnAction: String, CaseIterable {
    case rename, open

    static let preferenceKey = "FileShortcuts.ReturnAction.v1"
    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? .rename
    }

    var title: String {
        switch self {
        case .rename: return L("settings.shortcuts.return.rename", "重命名（访达）")
        case .open: return L("settings.shortcuts.return.open", "打开所选项目")
        }
    }
}

/// Local monitor is scoped to this content window and leaves text editing to AppKit.
struct FileKeyboardShortcuts: NSViewRepresentable {
    let model: BrowserModel
    var removeShelfSelection: (() -> Void)? = nil

    static func isDeleteShortcut(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let relevant = modifiers.intersection([.command, .option, .control, .shift])
        return (keyCode == 51 || keyCode == 117) && (relevant.isEmpty || relevant == .command)
    }

    static func fileAction(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags,
                           returnAction: FileReturnAction) -> FileReturnAction? {
        let relevant = modifiers.intersection([.command, .option, .control, .shift])
        if relevant == .command, keyCode == 125 || characters?.lowercased() == "o" { return .open }
        guard relevant.isEmpty else { return nil }
        switch keyCode {
        case 36, 76: return returnAction // Return and keypad Enter
        case 120: return .rename // F2
        default: return nil
        }
    }

    func makeNSView(context: Context) -> Installer { Installer() }
    func updateNSView(_ view: Installer, context: Context) {
        view.model = model
        view.removeShelfSelection = removeShelfSelection
    }
    final class Installer: NSView {
        weak var model: BrowserModel?
        var removeShelfSelection: (() -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // AppKit can deliver an event to its window while updating key-window status.
                guard let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil,
                      let model = self.model,
                      let manager = BrowserWindowCommands.shared.manager(for: window),
                      !manager.isShowingSettings, manager.activeModel === model else { return event }
                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                let isSelectAll = modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == "a"
                if let editor = window.firstResponder as? NSTextView {
                    if isSelectAll { editor.selectAll(nil); return nil }
                    return event
                }
                if window.firstResponder is NSTextField { return event }
                let isDelete = FileKeyboardShortcuts.isDeleteShortcut(keyCode: event.keyCode, modifiers: modifiers)
                if model.isFileShelfView {
                    guard isDelete, let removeShelfSelection = self.removeShelfSelection else { return event }
                    removeShelfSelection()
                    return nil
                }
                guard model.showsFileList || model.isCleanupView || model.isAndroidPath else { return event }
                // A cached table can receive the key before the menu has
                // switched windows. Route creation to the event's own pane.
                if modifiers == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "n" {
                    if !event.isARepeat, model.supportsDirectoryCreation, model.canMutateFiles {
                        NotificationCenter.default.post(name: .winFileNewFolder, object: manager)
                    }
                    return nil
                }
                if isSelectAll {
                    if !event.isARepeat { model.selectAll() }
                    return nil
                }
                if let action = FileKeyboardShortcuts.fileAction(keyCode: event.keyCode,
                        characters: event.charactersIgnoringModifiers, modifiers: modifiers, returnAction: .current),
                   model.selectedCount > 0 {
                    guard !event.isARepeat else { return nil }
                    switch action {
                    case .rename:
                        if model.selectedCount == 1 {
                            NotificationCenter.default.post(name: .winFileBeginRename, object: manager)
                        }
                    case .open: model.openSelection()
                    }
                    return nil
                }
                if isDelete, !model.selectedIDs.isEmpty {
                    NotificationCenter.default.post(name: .winFileDeleteSelection, object: model.tabManager)
                    return nil
                }
                if event.keyCode == 49, modifiers.isEmpty, !model.selectedIDs.isEmpty {
                    model.previewSelection()
                    return nil
                }
                return event
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

extension Notification.Name {
    static let winFileDeleteSelection = Notification.Name("WinFileDeleteSelection")
    static let winFileBeginRename = Notification.Name("WinFileBeginRename")
    static let winFileNewFolder = Notification.Name("WinFileNewFolder")
}
