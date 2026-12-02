import AppKit
import Combine

/// Native hosting views have independent SwiftUI focus scopes. Resolve menu
/// commands through the actual key window, including when focus is in a cached
/// table, and forward selection changes so menu validation stays current.
@MainActor
final class BrowserWindowCommands: ObservableObject {
    static let shared = BrowserWindowCommands()
    static let settingsPaneKey = "Settings.SelectedPane"
    static let fileShelfPane = "fileShelf"
    private let managers = NSMapTable<NSWindow, TabManager>.weakToWeakObjects()
    private var detachedManagers: [UUID: TabManager] = [:]
    var openNewWindow: (() -> Void)?
    private var onNextBrowser: ((NSWindow, TabManager) -> Void)?
    private var settingsRequestedForNextWindow = false
    private var fileShelfRequestedForNextWindow = false
    private weak var observedManager: TabManager?
    private var modelSubscription: AnyCancellable?
    private var notifications = Set<AnyCancellable>()

    init() {
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didBecomeMainNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] note in
                    if name == NSWindow.willCloseNotification, let window = note.object as? NSWindow {
                        if let manager = self?.managers.object(forKey: window) {
                            self?.detachedManagers = self?.detachedManagers.filter { $0.value !== manager } ?? [:]
                        }
                        self?.managers.removeObject(forKey: window)
                    }
                    DispatchQueue.main.async { self?.refresh() }
                }
                .store(in: &notifications)
        }
    }

    var manager: TabManager? {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return nil }
        return manager(for: window)
    }

    func manager(for window: NSWindow) -> TabManager? { managers.object(forKey: window) }

    /// Only real windows and a pending detached window participate in session saving.
    /// SwiftUI may construct temporary MainView values that never become a window.
    func sessionManagers(including candidate: TabManager) -> [TabManager] {
        var result: [TabManager] = []
        var seen = Set<ObjectIdentifier>()
        for window in NSApp.windows {
            if let manager = managers.object(forKey: window), seen.insert(ObjectIdentifier(manager)).inserted {
                result.append(manager)
            }
        }
        for manager in detachedManagers.values where seen.insert(ObjectIdentifier(manager)).inserted {
            result.append(manager)
        }
        if WindowBridge.shared.tabManager === candidate, seen.insert(ObjectIdentifier(candidate)).inserted {
            result.append(candidate)
        }
        return result
    }

    func register(_ manager: TabManager, for window: NSWindow) {
        guard managers.object(forKey: window) !== manager else { return }
        managers.setObject(manager, forKey: window)
        ExternalFileRequests.shared.register(manager, window: window)
        if let action = onNextBrowser {
            onNextBrowser = nil
            DispatchQueue.main.async { self.raise(window); action(window, manager) }
        }
        if settingsRequestedForNextWindow {
            settingsRequestedForNextWindow = false
            // Registration may happen during a SwiftUI view update.
            DispatchQueue.main.async { [weak manager] in manager?.isShowingSettings = true }
        }
        if fileShelfRequestedForNextWindow {
            fileShelfRequestedForNextWindow = false
            DispatchQueue.main.async { [weak manager] in manager?.activeModel.selectSidebarDestination(.fileShelf) }
        }
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func presentBrowser(_ action: @escaping (NSWindow, TabManager) -> Void) {
        if let (window, manager) = browserWindowForShelf() {
            raise(window)
            action(window, manager)
        } else if let openNewWindow, onNextBrowser == nil {
            onNextBrowser = action
            openNewWindow()
        }
    }

    func openSettings() {
        if let manager {
            manager.isShowingSettings = true
        } else if let openNewWindow {
            settingsRequestedForNextWindow = true
            openNewWindow()
        }
    }

    func openFileShelfSettings() {
        UserDefaults.standard.set(Self.fileShelfPane, forKey: Self.settingsPaneKey)
        if let (window, manager) = browserWindowForShelf() {
            manager.isShowingSettings = true
            raise(window)
        } else {
            openSettings()
        }
    }

    func openFileShelf() {
        if let (window, manager) = browserWindowForShelf() {
            manager.isShowingSettings = false
            manager.activeModel.selectSidebarDestination(.fileShelf)
            raise(window)
        } else if let openNewWindow {
            fileShelfRequestedForNextWindow = true
            openNewWindow()
        }
    }

    private func browserWindowForShelf() -> (NSWindow, TabManager)? {
        let windows = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 } + NSApp.orderedWindows
        for window in windows {
            if let manager = manager(for: window) { return (window, manager) }
        }
        return nil
    }

    private func raise(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func prepareDetachedWindow(from source: TabManager, tab: WinFileTab, engine: FSEngine) -> UUID? {
        guard source.count > 1 else { return nil }
        let destination = TabManager(engine: engine, startDirectory: nil, persistSession: true)
        guard source.transfer(tab, to: destination, replacePlaceholder: true) else { return nil }
        let id = UUID()
        detachedManagers[id] = destination
        return id
    }

    /// A new window starts with its own tab instead of restoring the existing session again.
    func prepareNewWindow(engine: FSEngine, startDirectory: URL?) -> UUID {
        let id = UUID()
        detachedManagers[id] = TabManager(engine: engine, startDirectory: startDirectory, persistSession: true)
        return id
    }

    func detachedManager(for id: UUID?) -> TabManager? {
        guard let id else { return nil }
        return detachedManagers[id]
    }

    func mergeOtherWindows(into destination: TabManager) {
        let windows = NSApp.windows.filter { window in
            guard let manager = managers.object(forKey: window) else { return false }
            return manager !== destination
        }
        for window in windows {
            guard let manager = managers.object(forKey: window) else { continue }
            manager.mergeAll(into: destination)
            window.close()
        }
    }

    var hasOtherWindows: Bool {
        guard let current = manager else { return false }
        return NSApp.windows.contains { window in
            guard let other = managers.object(forKey: window) else { return false }
            return other !== current
        }
    }

    private func refresh() {
        if let window = NSApp.keyWindow, window.isVisible, let owner = manager(for: window),
           !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) {
            owner.presentShelfGuideIfNeeded()
        }
        let next = manager
        guard observedManager !== next else { return }
        observedManager = next
        modelSubscription = next?.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        objectWillChange.send()
    }
}
