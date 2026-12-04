import Carbon
import SwiftUI

@MainActor
final class GlobalFileSearch: ObservableObject {
    static let shared = GlobalFileSearch()
    static let requested = Notification.Name("LeafFiles.globalFileSearch")
    struct Shortcut: Codable, Equatable {
        var keyCode = UInt32(kVK_ANSI_F)
        var modifiers = UInt32(controlKey | optionKey)
        var label = "⌃⌥F"
    }

    @Published private(set) var shortcut: Shortcut
    @Published private(set) var enabled = false
    @Published private(set) var error: String?
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var previousApp: NSRunningApplication?
    private weak var owner: TabManager?
    private var shouldRestoreFocus = false
    private static let signature: OSType = 0x4C465351
    private let enabledKey = "GlobalFileSearch.enabled"
    private let shortcutKey = "GlobalFileSearch.shortcut"

    private init() {
        shortcut = UserDefaults.standard.data(forKey: shortcutKey)
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? Shortcut()
    }

    func start() { if UserDefaults.standard.bool(forKey: enabledKey) { setEnabled(true) } }

    func setEnabled(_ value: Bool) {
        if value { register(shortcut) }
        else {
            if let registered { UnregisterEventHotKey(registered) }
            registered = nil
            enabled = false
            error = nil
            UserDefaults.standard.set(false, forKey: enabledKey)
        }
    }

    func register(_ candidate: Shortcut) {
        if enabled, shortcut == candidate { error = nil; return }
        let target = GetApplicationEventTarget()
        if handler == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(target, { _, event, _ in
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout.size(ofValue: id), nil, &id) == noErr,
                      id.signature == 0x4C465351, id.id == 1 else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async { GlobalFileSearch.shared.present() }
                return noErr
            }, 1, &eventType, nil, &handler)
            guard status == noErr else { error = L("globalSearch.unavailable", "无法注册全局快捷键"); return }
        }
        var newRef: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        guard RegisterEventHotKey(candidate.keyCode, candidate.modifiers, id, target, 0, &newRef) == noErr else {
            error = L("globalSearch.conflict", "此快捷键不可用，请录制其他组合。")
            return
        }
        if let registered { UnregisterEventHotKey(registered) }
        registered = newRef
        shortcut = candidate
        enabled = true
        error = nil
        UserDefaults.standard.set(try? JSONEncoder().encode(candidate), forKey: shortcutKey)
        UserDefaults.standard.set(true, forKey: enabledKey)
    }

    private func present() {
        guard enabled else { return }
        let front = NSWorkspace.shared.frontmostApplication
        BrowserWindowCommands.shared.presentBrowser { [weak self] window, manager in
            guard window.attachedSheet == nil else { return }
            self?.previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
            self?.owner = manager
            self?.shouldRestoreFocus = true
            manager.isShowingSettings = false
            NotificationCenter.default.post(name: Self.requested, object: manager)
        }
    }

    func keepFocusForResult() { shouldRestoreFocus = false }

    func didDismiss(in manager: TabManager) {
        guard owner === manager else { return }
        let app = shouldRestoreFocus ? previousApp : nil
        previousApp = nil
        owner = nil
        shouldRestoreFocus = false
        guard let app, !app.isTerminated else { return }
        // AppKit reactivates the presenting window as a sheet ends.
        DispatchQueue.main.async {
            guard NSApp.isActive else { return }
            if #available(macOS 14.0, *) {
                NSApp.yieldActivation(to: app)
                app.activate(from: .current, options: [])
            } else {
                app.activate(options: [.activateIgnoringOtherApps])
            }
        }
    }
}

struct GlobalSearchShortcutControl: View {
    @ObservedObject private var service = GlobalFileSearch.shared
    var body: some View {
        VStack(alignment: .trailing) {
            HStack {
                Toggle(L("globalSearch.enable", "启用全局搜索"), isOn: Binding(get: { service.enabled }, set: service.setEnabled))
                Recorder(service: service).fixedSize()
            }
            if let error = service.error { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private struct Recorder: NSViewRepresentable {
        let service: GlobalFileSearch
        @Environment(\.leafHoverHelpEnabled) private var showsHoverHelp
        func makeNSView(context: Context) -> ShortcutButton {
            let button = ShortcutButton()
            button.bezelStyle = .rounded
            button.target = button
            button.action = #selector(ShortcutButton.beginRecording)
            return button
        }
        func updateNSView(_ button: ShortcutButton, context: Context) {
            button.currentTitle = service.shortcut.label
            if !button.recording { button.title = service.shortcut.label }
            let hint = L("globalSearch.record", "录制全局搜索快捷键")
            button.toolTip = showsHoverHelp ? hint : nil
            button.setAccessibilityHelp(hint)
        }
    }

    final class ShortcutButton: NSButton {
        var currentTitle = ""
        var recording = false
        override var acceptsFirstResponder: Bool { true }
        @objc func beginRecording() {
            window?.makeFirstResponder(self)
            recording = true
            title = L("globalSearch.press", "按下组合键…")
        }
        override func resignFirstResponder() -> Bool {
            recording = false; title = currentTitle
            return super.resignFirstResponder()
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard recording else { return super.performKeyEquivalent(with: event) }
            keyDown(with: event)
            return true
        }
        override func keyDown(with event: NSEvent) {
            guard recording else { super.keyDown(with: event); return }
            defer { title = GlobalFileSearch.shared.shortcut.label }
            recording = false
            guard event.keyCode != kVK_Escape else { return }
            let flags = event.modifierFlags
            let modifiers = (flags.contains(.control) ? controlKey : 0) | (flags.contains(.option) ? optionKey : 0)
                | (flags.contains(.shift) ? shiftKey : 0) | (flags.contains(.command) ? cmdKey : 0)
            guard modifiers & (cmdKey | optionKey | controlKey) != 0,
                  let key = event.charactersIgnoringModifiers?.uppercased(), !key.isEmpty else { NSSound.beep(); return }
            let prefix = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
                + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
            GlobalFileSearch.shared.register(.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers),
                                                   label: prefix + (event.keyCode == kVK_Space ? "Space" : key)))
        }
    }
}
