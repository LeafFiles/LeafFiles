import AppKit
import ColorSync
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class FileShelfPanel: ObservableObject {
    static let shared = FileShelfPanel()
    private static let presentationKey = "FileShelf.Presentation"
    private static let overlayKey = "FileShelf.OverlayEnabled"
    @Published var overlayEnabled = UserDefaults.standard.object(forKey: overlayKey) as? Bool ?? true {
        didSet {
            guard overlayEnabled != oldValue else { return }
            UserDefaults.standard.set(overlayEnabled, forKey: Self.overlayKey)
            start()
        }
    }
    private static let legacyEdgeKey = "FileShelf.ScreenEdge"
    private static let edgeKey = "FileShelf.DockEdge"
    private static let sideHoverKey = "FileShelf.SideHover"
    private static let sideHandleLengthKey = "FileShelf.SideHandleLength"
    private static let verticalKey = "FileShelf.DockVerticalPosition"
    private static let displayKey = "FileShelf.DockDisplay"
    private static let notchHoverKey = "FileShelf.NotchHover"

    @Published var presentation = FileShelfPresentation(rawValue: UserDefaults.standard.string(forKey: presentationKey) ?? "") ?? .side {
        didSet {
            guard oldValue != presentation else { return }
            UserDefaults.standard.set(presentation.rawValue, forKey: Self.presentationKey)
            hide()
            hideDropFeedback()
            start()
        }
    }
    @Published var edge = FileShelfEdge(rawValue: UserDefaults.standard.string(forKey: edgeKey) ?? "") ??
        FileShelfEdge(rawValue: UserDefaults.standard.string(forKey: legacyEdgeKey) ?? "") ?? .right {
        didSet {
            guard edge != oldValue else { return }
            UserDefaults.standard.set(edge.rawValue, forKey: Self.edgeKey)
            hideDropFeedback()
            if let sidePanel, sidePanel.isVisible, let screen = sidePanel.screen {
                placeDrawer(sidePanel, on: screen)
            }
            start()
        }
    }
    @Published var sideHover = UserDefaults.standard.object(forKey: sideHoverKey) as? Bool ??
        (FileShelfEdge(rawValue: UserDefaults.standard.string(forKey: legacyEdgeKey) ?? "") != nil) {
        didSet {
            UserDefaults.standard.set(sideHover, forKey: Self.sideHoverKey)
            start()
        }
    }
    @Published var notchHover = UserDefaults.standard.object(forKey: notchHoverKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(notchHover, forKey: Self.notchHoverKey)
            start()
        }
    }
    @Published var sideHandleLength = FileShelfEdge.handleLength(
        UserDefaults.standard.object(forKey: sideHandleLengthKey) as? Double ?? FileShelfEdge.defaultHandleLength
    ) {
        didSet {
            UserDefaults.standard.set(FileShelfEdge.handleLength(sideHandleLength), forKey: Self.sideHandleLengthKey)
            updateSideHandle(on: presentation == .side ? dockedScreen() : nil)
        }
    }

    private var sidePanel: ShelfOverlayPanel?
    private var notchPanel: ShelfOverlayPanel?
    private var sideHandle: ShelfOverlayPanel?
    private var isMovingSideHandle = false
    private var notchHandle: NSPanel?
    private var dropFeedbackPanel: ShelfOverlayPanel?
    private var dropFeedbackTimer: Timer?
    private var dropFeedbackRevision = 0
    private var dropHintVisible = false
    private let filePreview = FileShelfPreview()
    @Published private(set) var visiblePresentation: FileShelfPresentation?
    @Published var selectedIDs = Set<String>()
    @Published private(set) var searchQuery = ""
    private var timer: Timer?
    private var edgeEntered: (screen: CGRect, time: TimeInterval)?
    private var shownAtEdge = false
    private var spaceSubscription: AnyCancellable?
    private var dockVerticalPosition = UserDefaults.standard.object(forKey: verticalKey) as? Double ?? 0.5
    private var dockDisplay = UserDefaults.standard.string(forKey: displayKey)

    func start() {
        timer?.invalidate()
        timer = nil
        guard overlayEnabled else {
            spaceSubscription = nil
            hide()
            hideDropFeedback()
            sideHandle?.orderOut(nil)
            notchHandle?.orderOut(nil)
            return
        }
        if spaceSubscription == nil {
            spaceSubscription = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    guard let self else { return }
                    self.hide()
                    self.sideHandle?.orderOut(nil)
                    self.notchHandle?.orderOut(nil)
                    self.hideDropFeedback()
                    self.edgeEntered = nil
                    self.shownAtEdge = true
                }
        }
        edgeEntered = nil
        shownAtEdge = false
        updateHandles()
        let timer = Timer(timeInterval: presentation == .notch ? 0.12 : 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func toggle(_ requested: FileShelfPresentation? = nil) {
        // Explicitly choosing a presentation from the menu re-enables it.
        if requested != nil && !overlayEnabled { overlayEnabled = true }
        guard overlayEnabled else { return }
        if let requested, requested != presentation { presentation = requested }
        let shape = presentation
        let visible = shape == .notch ? notchPanel?.isVisible : sidePanel?.isVisible
        if visible == true {
            dismiss()
        } else {
            let activeScreen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ??
                screenUnderPointer(at: NSEvent.mouseLocation) ?? NSScreen.main
            let screen = shape == .side ? dockedScreen() : notchTriggerScreen() ?? activeScreen
            show(shape, on: screen, focus: true)
        }
    }

    func updateSearch(_ query: String) {
        searchQuery = query
        selectedIDs.formIntersection(FileShelfStore.shared.matchingEntries(query).map(\.id))
        dismissHover()
    }

    private func selectVisibleEntries() {
        selectedIDs = Set(FileShelfStore.shared.matchingEntries(searchQuery).map(\.id))
    }

    private func removeSelectedEntries() {
        let entries = FileShelfStore.shared.matchingEntries(searchQuery).filter { selectedIDs.contains($0.id) }
        removeEntries(entries)
    }

    func removeEntries(_ entries: [FileShelfEntry]) {
        guard !entries.isEmpty else { return }
        dismissHover()
        FileShelfStore.shared.remove(Set(entries))
    }

    private func hide() {
        isMovingSideHandle = false
        filePreview.dismiss()
        sidePanel?.resetPointerTracking()
        notchPanel?.resetPointerTracking()
        sidePanel?.orderOut(nil)
        notchPanel?.orderOut(nil)
        visiblePresentation = nil
    }

    private func dismiss() {
        hide()
        // Wait for the pointer to leave the trigger before opening again.
        shownAtEdge = true
        updateHandles()
    }

    private func screenUnderPointer(at point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func tick() {
        let screen = updateHandles()
        let pointer = NSEvent.mouseLocation
        if let visiblePresentation { panel(for: visiblePresentation)?.updateButtonHint(at: pointer) }
        if presentation == .notch {
            guard notchHover, let screen, screen.shelfNotch.containsTrigger(pointer) else {
                resetDwell()
                return
            }
            guard !shownAtEdge, !hasOpenShelf, NSApp.modalWindow == nil,
                  NSEvent.pressedMouseButtons == 0 else { return }
            shownAtEdge = true
            show(.notch, on: screen, focus: false)
            return
        }
        guard sideHover, !isMovingSideHandle, let screen,
              sideHandle?.frame.contains(pointer) == true else {
            resetDwell()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if edgeEntered?.screen != screen.frame { edgeEntered = (screen.frame, now) }
        guard !shownAtEdge, !hasOpenShelf, NSApp.modalWindow == nil, NSEvent.pressedMouseButtons == 0,
              let entry = edgeEntered, now - entry.time >= 0.6 else { return }
        shownAtEdge = true
        show(.side, on: screen, focus: false)
    }

    private func resetDwell() {
        edgeEntered = nil
        shownAtEdge = false
    }

    private var hasOpenShelf: Bool {
        sidePanel?.isVisible == true || notchPanel?.isVisible == true
    }

    func hover(_ entry: FileShelfEntry, shape: FileShelfPresentation, isInside: Bool) {
        guard isInside else { filePreview.leave(entry); return }
        guard let panel = panel(for: shape), panel.isVisible else { return }
        filePreview.enter(entry, in: panel, shape: shape)
    }

    func dismissHover() { filePreview.dismissHover() }

    func closeOverlay() {
        if hasOpenShelf { dismiss() }
    }

    @objc func openManagement() {
        closeOverlay()
        BrowserWindowCommands.shared.openFileShelf()
    }

    @objc func openSettings() {
        dismiss()
        BrowserWindowCommands.shared.openFileShelfSettings()
    }

    func dockDrawer(at pointer: CGPoint) {
        guard let sidePanel, sidePanel.isVisible,
              let screen = screenUnderPointer(at: pointer) ?? sidePanel.screen ?? NSScreen.main else { return }
        saveDockPosition(of: sidePanel, on: screen)
        edge = FileShelfEdge.nearest(to: sidePanel.frame, in: screen.visibleFrame)
        placeDrawer(sidePanel, on: screen)
    }

    private func saveDockPosition(of window: NSWindow, on screen: NSScreen) {
        dockVerticalPosition = Double(FileShelfEdge.verticalPosition(of: window.frame, in: screen.visibleFrame))
        dockDisplay = screen.shelfDisplayID
        UserDefaults.standard.set(dockVerticalPosition, forKey: Self.verticalKey)
        UserDefaults.standard.set(dockDisplay, forKey: Self.displayKey)
    }

    private func placeDrawer(_ window: NSWindow, on screen: NSScreen) {
        let frame = edge.panelFrame(size: window.frame.size, in: screen.visibleFrame,
                                    verticalPosition: CGFloat(dockVerticalPosition))
        window.setFrame(frame, display: true)
    }

    private func dockedScreen() -> NSScreen? {
        let screens = NSScreen.screens
        if screens.count == 1 { return screens.first }
        let saved = dockDisplay.flatMap { id in screens.first { $0.shelfDisplayID == id } }
        return saved ?? NSApp.mainWindow?.screen ?? screenUnderPointer(at: NSEvent.mouseLocation) ?? NSScreen.main
    }

    private func updateSideHandle(on screen: NSScreen?) {
        guard overlayEnabled, presentation == .side, !hasOpenShelf, NSApp.modalWindow == nil, let screen else {
            sideHandle?.orderOut(nil)
            return
        }
        guard !isMovingSideHandle else { return }
        let frame = edge.handleFrame(length: sideHandleLength, in: screen.visibleFrame,
                                     verticalPosition: CGFloat(dockVerticalPosition))
        let handle: ShelfOverlayPanel
        if let sideHandle { handle = sideHandle }
        else {
            handle = ShelfOverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            style(handle, transparent: true)
            handle.acceptsKeyboard = false
            handle.title = L("shelf.expand", "展开中转区")
            let grip = makeGrip(frame: frame, orientation: edge == .left ? .left : .right)
            grip.onMovement = { [weak self] in self?.isMovingSideHandle = $0 }
            grip.onDock = { [weak self, weak handle] in
                guard let self, let handle, let screen = handle.screen else { return }
                self.saveDockPosition(of: handle, on: screen)
                self.shownAtEdge = true
                self.edgeEntered = nil
                self.updateSideHandle(on: screen)
            }
            handle.contentView = grip
            sideHandle = handle
        }
        (handle.contentView as? FileShelfGripView)?.orientation = edge == .left ? .left : .right
        if handle.frame != frame { handle.setFrame(frame, display: false) }
        if !handle.isVisible { handle.orderFrontRegardless() }
    }

    func preview(_ entry: FileShelfEntry, shape: FileShelfPresentation) {
        guard let panel = panel(for: shape), panel.isVisible else { return }
        filePreview.show(entry, in: panel)
    }

    private func panel(for shape: FileShelfPresentation) -> ShelfOverlayPanel? {
        shape == .side ? sidePanel : notchPanel
    }

    private func notchTriggerScreen() -> NSScreen? {
        let main = NSApp.mainWindow?.screen ?? NSScreen.main
        if main?.shelfNotch.physicalNotchFrame != nil { return main }
        if let builtIn = NSScreen.screens.first(where: { $0.shelfNotch.physicalNotchFrame != nil }) { return builtIn }
        return NSApp.isActive ? main : nil
    }

    @discardableResult
    private func updateHandles() -> NSScreen? {
        switch presentation {
        case .side:
            notchHandle?.orderOut(nil)
            let screen = dockedScreen()
            updateSideHandle(on: screen)
            return screen
        case .notch:
            sideHandle?.orderOut(nil)
            let screen = notchTriggerScreen()
            updateNotchHandle(on: screen)
            return screen
        }
    }

    private func makeGrip(frame: CGRect, orientation: FileShelfGripView.Orientation) -> FileShelfGripView {
        let grip = FileShelfGripView(frame: CGRect(origin: .zero, size: frame.size))
        grip.orientation = orientation
        grip.isBordered = false
        grip.title = ""
        grip.configureHelp(L("shelf.grip.hint", "单击展开，上下拖动调整位置，也可拖入文件。"))
        grip.setAccessibilityLabel(L("shelf.expand", "展开中转区"))
        grip.setAccessibilityIdentifier("shelf.side.handle")
        grip.target = self
        grip.action = #selector(openSideFromGrip)
        grip.registerForDraggedTypes(FileShelfDrop.pasteboardTypes + [.init(FileShelfDrop.qtMarker.identifier)])
        grip.onPrivateDrag = { [weak self] in self?.showPrivateDragHint() }
        grip.onDropTargetChanged = { [weak self] in self?.updateDropTarget($0) }
        grip.onFileDrop = { [weak self] urls, skipped in self?.collectFiles(urls, unreadable: skipped) }
        let menu = NSMenu()
        let manage = menu.addItem(withTitle: L("shelf.manage", "管理中转区"), action: #selector(openManagement), keyEquivalent: "")
        manage.target = self
        let settings = menu.addItem(withTitle: L("shelf.settings", "中转区设置…"), action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        grip.menu = menu
        return grip
    }

    @objc private func openSideFromGrip() {
        if presentation == .side { toggle() }
    }

    private func updateNotchHandle(on screen: NSScreen?) {
        guard overlayEnabled, presentation == .notch, NSApp.modalWindow == nil, let screen else {
            notchHandle?.orderOut(nil)
            return
        }
        let placement = screen.shelfNotch
        let frame = placement.triggerFrame
        let usesPhysicalNotch = placement.physicalNotchFrame != nil
        guard usesPhysicalNotch || !hasOpenShelf else {
            notchHandle?.orderOut(nil)
            return
        }
        let level: NSWindow.Level = usesPhysicalNotch ? .statusBar : .floating
        let handle: NSPanel
        if let notchHandle, notchHandle.level == level { handle = notchHandle }
        else {
            notchHandle?.orderOut(nil)
            let new = ShelfOverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
            style(new, transparent: true)
            new.acceptsKeyboard = false
            new.title = L("shelf.expand", "展开中转区")
            new.level = level
            if usesPhysicalNotch {
                new.allowsMenuBarOverlap = true
                new.hasShadow = false
                // A nonzero background keeps the surface clickable behind the camera housing.
                new.backgroundColor = NSColor.black.withAlphaComponent(0.05)
                let button = FileShelfNotchClickArea(frame: CGRect(origin: .zero, size: frame.size))
                button.isBordered = false
                button.title = ""
                button.setAccessibilityLabel(L("shelf.expand", "展开中转区"))
                button.target = self
                button.action = #selector(openNotchFromHandle)
                button.registerForDraggedTypes(FileShelfDrop.pasteboardTypes + [.init(FileShelfDrop.qtMarker.identifier)])
                button.onPrivateDrag = { [weak self] in self?.showPrivateDragHint() }
                button.onDropTargetChanged = { [weak self] targeted in
                    self?.updateDropTarget(targeted)
                }
                button.onFileDrop = { [weak self] urls, skipped in self?.collectFiles(urls, unreadable: skipped) }
                new.contentView = button
            } else {
                let hosting = NSHostingView(rootView: FileShelfNotchHandle(
                    expand: { [weak self] in self?.openNotchFromHandle() },
                    onPrivateDrag: { [weak self] in self?.showPrivateDragHint() },
                    onDropTargetChanged: { [weak self] in self?.updateDropTarget($0) },
                    onFileDrop: { [weak self] urls, unreadable in self?.collectFiles(urls, unreadable: unreadable) }
                ).applyHoverHelpPreference())
                hosting.sizingOptions = []
                new.contentView = hosting
            }
            handle = new
            notchHandle = new
        }
        if handle.frame != frame { handle.setFrame(frame, display: false) }
        if !handle.isVisible { handle.orderFrontRegardless() }
    }

    @objc private func openNotchFromHandle() {
        guard presentation == .notch, !hasOpenShelf, NSApp.modalWindow == nil,
              let screen = notchTriggerScreen() else { return }
        shownAtEdge = true
        show(.notch, on: screen, focus: true)
    }

    private func showPrivateDragHint() {
        showDropFeedback(FileShelfDrop.privateDragHint, symbol: "doc.on.clipboard", dismissAfter: 3)
    }

    private func updateDropTarget(_ targeted: Bool) {
        if targeted {
            showDropFeedback(L("shelf.notch.drop", "松手加入中转区"), symbol: "tray.and.arrow.down.fill")
            dropHintVisible = true
        } else if dropHintVisible {
            hideDropFeedback()
        }
    }

    func collectFiles(_ urls: [URL], unreadable: Int = 0) {
        shownAtEdge = true
        showDropFeedback(L("shelf.notch.adding", "正在加入中转区…"), symbol: "tray.and.arrow.down")
        let revision = dropFeedbackRevision
        FileShelfStore.shared.add(urls, unreadable: unreadable) { [weak self] result in
            guard let self, self.dropFeedbackRevision == revision else { return }
            guard !result.cancelled else { self.hideDropFeedback(); return }
            self.showDropFeedback(result.message, symbol: result.skipped > 0 ? "exclamationmark.circle.fill" :
                                    "checkmark.circle.fill", dismissAfter: 2.6)
        }
    }

    private func showDropFeedback(_ message: String, symbol: String, dismissAfter: TimeInterval? = nil) {
        hideDropFeedback()
        guard overlayEnabled else { return }
        let size = CGSize(width: 318, height: 36)
        let frame: CGRect
        switch presentation {
        case .side:
            guard let screen = sideHandle?.screen ?? dockedScreen() else { return }
            let handleFrame = sideHandle?.frame ?? edge.handleFrame(length: sideHandleLength, in: screen.visibleFrame,
                                                                     verticalPosition: dockVerticalPosition)
            frame = edge.feedbackFrame(size: size, beside: handleFrame, in: screen.visibleFrame)
        case .notch:
            guard let screen = notchTriggerScreen() else { return }
            frame = screen.shelfNotch.panelFrame(size: size)
        }
        let panel: ShelfOverlayPanel
        if let dropFeedbackPanel { panel = dropFeedbackPanel }
        else {
            panel = ShelfOverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
            style(panel, transparent: true)
            panel.acceptsKeyboard = false
            panel.ignoresMouseEvents = true
            dropFeedbackPanel = panel
        }
        panel.level = presentation == .notch ? .statusBar : .floating
        let hosting = NSHostingView(rootView: FileShelfDropFeedback(message: message, symbol: symbol))
        hosting.sizingOptions = []
        panel.title = message
        panel.contentView = hosting
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        if let dismissAfter {
            let revision = dropFeedbackRevision
            let timer = Timer(timeInterval: dismissAfter, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.dropFeedbackRevision == revision else { return }
                    self.hideDropFeedback()
                }
            }
            dropFeedbackTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func hideDropFeedback() {
        dropFeedbackRevision += 1
        dropHintVisible = false
        dropFeedbackTimer?.invalidate()
        dropFeedbackTimer = nil
        dropFeedbackPanel?.orderOut(nil)
    }

    private func style(_ panel: NSPanel, transparent: Bool = false) {
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllApplications, .canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if transparent {
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
        }
    }

    private func show(_ shape: FileShelfPresentation, on screen: NSScreen?, focus: Bool) {
        guard overlayEnabled else { return }
        hide()
        sideHandle?.orderOut(nil)
        if shape == .side || notchHandle?.level == .floating { notchHandle?.orderOut(nil) }
        let window: NSPanel
        switch shape {
        case .side:
            if let sidePanel { window = sidePanel }
            else {
                let new = ShelfOverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 292, height: 474),
                                            styleMask: [.borderless, .resizable, .nonactivatingPanel],
                                            backing: .buffered, defer: false)
                style(new, transparent: true)
                new.contentMinSize = CGSize(width: 246, height: 254)
                new.onEscape = { [weak self] in self?.dismiss() }
                new.onSelectAll = { [weak self] in self?.selectVisibleEntries() }
                new.onRemoveSelection = { [weak self] in self?.removeSelectedEntries() }
                new.onPointerInteraction = { [weak self] in self?.dismissHover() }
                new.acceptsMouseMovedEvents = true
                let hosting = NSHostingView(rootView: shelfView(.side))
                hosting.sizingOptions = []
                new.contentView = hosting
                window = new
                sidePanel = new
            }
            if let screen { placeDrawer(window, on: screen) }
        case .notch:
            let size = CGSize(width: 580, height: 166)
            let frame = screen?.shelfNotch.panelFrame(size: size) ?? CGRect(origin: .zero, size: size)
            if let notchPanel { window = notchPanel }
            else {
                let new = ShelfOverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered, defer: false)
                style(new, transparent: true)
                new.onEscape = { [weak self] in self?.dismiss() }
                new.onSelectAll = { [weak self] in self?.selectVisibleEntries() }
                new.onRemoveSelection = { [weak self] in self?.removeSelectedEntries() }
                new.onPointerInteraction = { [weak self] in self?.dismissHover() }
                new.acceptsMouseMovedEvents = true
                let hosting = NSHostingView(rootView: shelfView(.notch))
                hosting.sizingOptions = []
                new.contentView = hosting
                window = new
                notchPanel = new
            }
            window.setFrame(frame, display: false)
        }
        window.title = L("shelf.title", "文件中转区")
        visiblePresentation = shape
        FileShelfStore.shared.refresh()
        if focus { window.makeKeyAndOrderFront(nil) }
        else { window.orderFrontRegardless() }
    }

    private func shelfView(_ shape: FileShelfPresentation) -> FileShelfView {
        FileShelfView(shape: shape, close: { [weak self] in self?.dismiss() })
    }
}

private extension NSScreen {
    var shelfDisplayID: String? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    var shelfNotch: FileShelfNotchPlacement {
        FileShelfNotchPlacement(screen: frame, visible: visibleFrame, topInset: safeAreaInsets.top,
                                topLeft: auxiliaryTopLeftArea, topRight: auxiliaryTopRightArea)
    }
}

private class FileShelfNotchClickArea: NSButton {
    var onDropTargetChanged: ((Bool) -> Void)?
    var onFileDrop: (([URL], Int) -> Void)?
    var onPrivateDrag: (() -> Void)?
    private(set) var isDropTarget = false {
        didSet {
            guard isDropTarget != oldValue else { return }
            needsDisplay = true
            onDropTargetChanged?(isDropTarget)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.availableType(from: FileShelfDrop.pasteboardTypes) == nil {
            onPrivateDrag?()
            return []
        }
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.availableType(from: FileShelfDrop.pasteboardTypes) != nil else { return [] }
        let allowed = sender.draggingSourceOperationMask
        let operation: NSDragOperation = allowed.contains(.copy) ? .copy : allowed.intersection(.generic)
        isDropTarget = !operation.isEmpty
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { isDropTarget = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { isDropTarget = false }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget = false
        guard let onFileDrop else { return false }
        return FileShelfDrop.receive(FileShelfDrop.providers(from: sender.draggingPasteboard), completion: onFileDrop)
    }
}

private final class FileShelfGripView: FileShelfNotchClickArea {
    enum Orientation { case left, right }
    var orientation = Orientation.right { didSet { if orientation != oldValue { needsDisplay = true } } }
    var onMovement: ((Bool) -> Void)?
    var onDock: (() -> Void)?
    private var drag: (pointer: CGPoint, origin: CGPoint)?
    private var moved = false
    private var helpObserver: NSObjectProtocol?

    func configureHelp(_ hint: String) {
        setAccessibilityHelp(hint)
        toolTip = LeafButtonHelpPreference.isEnabled ? hint : nil
        if let helpObserver { NotificationCenter.default.removeObserver(helpObserver) }
        helpObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                              object: UserDefaults.standard, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                let next = LeafButtonHelpPreference.isEnabled ? hint : nil
                if self?.toolTip != next { self?.toolTip = next }
            }
        }
    }

    deinit {
        if let helpObserver { NotificationCenter.default.removeObserver(helpObserver) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.031).setFill()
        NSBezierPath(rect: dirtyRect).fill()
        let width = min(8, bounds.width)
        let x = orientation == .left ? bounds.minX + 3 : bounds.maxX - width - 3
        let grip = CGRect(x: x, y: bounds.minY + 1, width: width, height: max(0, bounds.height - 2))
        let radius = min(grip.width, grip.height) / 2
        let path = NSBezierPath(roundedRect: grip.insetBy(dx: 0.4, dy: 0.4), xRadius: radius, yRadius: radius)
        (isDropTarget ? NSColor.controlAccentColor : .white.withAlphaComponent(0.68)).setFill()
        path.fill()
        NSColor.black.withAlphaComponent(0.18).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        drag = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let drag, let visible = window.screen?.visibleFrame else { return }
        let dy = window.convertPoint(toScreen: event.locationInWindow).y - drag.pointer.y
        guard moved || abs(dy) >= 3 else { return }
        if !moved { moved = true; onMovement?(true) }
        let y = min(max(drag.origin.y + dy, visible.minY), visible.maxY - window.frame.height)
        window.setFrameOrigin(CGPoint(x: drag.origin.x, y: y))
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        if moved {
            moved = false
            onMovement?(false)
            onDock?()
        } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
            performClick(nil)
        }
    }
}

final class ShelfOverlayPanel: NSPanel {
    var acceptsKeyboard = true
    var allowsMenuBarOverlap = false
    var onEscape: (() -> Void)?
    var onSelectAll: (() -> Void)?
    var onRemoveSelection: (() -> Void)?
    var onPointerInteraction: (() -> Void)?
    let itemMarkers = NSHashTable<FileShelfItemMarkerView>.weakObjects()
    let buttonHints = NSHashTable<FileShelfHelpTrackingView>.weakObjects()
    private weak var hoveredButton: FileShelfHelpTrackingView?
    private weak var hovered: FileShelfItemMarkerView?
    private weak var pressed: FileShelfItemMarkerView?
    private var pressTimer: Timer?
    private var pressOrigin = CGPoint.zero
    private var pressTime: TimeInterval = 0
    private var pressEventTime: TimeInterval = 0
    private var itemMouseDown: NSEvent?
    private let holdDelay = 0.55
    private let itemDragDistance: CGFloat = 4
    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        allowsMenuBarOverlap ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if event.charactersIgnoringModifiers == "\u{1b}", let onEscape {
                onEscape()
                return
            }
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "a", let onSelectAll {
                if let editor = firstResponder as? NSTextView { editor.selectAll(nil) }
                else { onSelectAll() }
                return
            }
            if FileKeyboardShortcuts.isDeleteShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags),
               !(firstResponder is NSTextView), !(firstResponder is NSTextField), let onRemoveSelection {
                onRemoveSelection()
                return
            }
        }
        if acceptsMouseMovedEvents {
            switch event.type {
            case .mouseMoved:
                setHovered(marker(at: event.locationInWindow))
            case .leftMouseDown:
                itemMouseDown = nil
                cancelPress()
                let item = marker(at: event.locationInWindow)
                setHovered(item)
                if event.clickCount == 2, event.modifierFlags.intersection([.command, .shift]).isEmpty, let item {
                    setHovered(nil)
                    item.onPreview?()
                    return
                }
                if let item {
                    beginPress(on: item, event: event)
                    // The panel owns the gesture so both layouts can drag the existing selection.
                    itemMouseDown = event
                    return
                }
            case .leftMouseUp:
                let elapsed = max(event.timestamp - pressEventTime, ProcessInfo.processInfo.systemUptime - pressTime)
                if let down = itemMouseDown {
                    itemMouseDown = nil
                    if elapsed >= holdDelay {
                        finishPress(elapsed: elapsed, at: convertPoint(toScreen: event.locationInWindow))
                    } else {
                        let item = pressed
                        cancelPress()
                        if let item, item.contains(windowPoint: event.locationInWindow),
                           distance(from: down, to: event) < itemDragDistance {
                            makeKey()
                            let table = item.enclosingScrollView?.documentView as? NSTableView
                            makeFirstResponder(table)
                            item.onSelect?(down.modifierFlags)
                        }
                    }
                    return
                }
                finishPress(elapsed: elapsed, at: convertPoint(toScreen: event.locationInWindow))
            case .leftMouseDragged:
                if let down = itemMouseDown {
                    guard distance(from: down, to: event) >= itemDragDistance else { return }
                    let item = pressed
                    resetPointerTracking()
                    item?.startFileDrag(from: down)
                    return
                }
                resetPointerTracking()
            case .rightMouseDown, .scrollWheel:
                resetPointerTracking()
            default:
                break
            }
        }
        super.sendEvent(event)
    }

    private func marker(at point: CGPoint) -> FileShelfItemMarkerView? {
        itemMarkers.allObjects.first { $0.window === self && $0.contains(windowPoint: point) }
    }

    private func distance(from first: NSEvent, to last: NSEvent) -> CGFloat {
        hypot(last.locationInWindow.x - first.locationInWindow.x, last.locationInWindow.y - first.locationInWindow.y)
    }

    func setHovered(_ item: FileShelfItemMarkerView?) {
        guard hovered !== item else { return }
        hovered?.onHover?(false)
        hovered = item
        item?.onHover?(true)
    }

    func clearHover(on marker: FileShelfItemMarkerView) {
        if hovered === marker { setHovered(nil) }
    }

    // The shelf may never become key. Its existing edge timer also tracks disabled buttons.
    func updateButtonHint(at screenPoint: CGPoint) {
        let point = convertPoint(fromScreen: screenPoint)
        let button = frame.contains(screenPoint) && NSEvent.pressedMouseButtons == 0
            ? buttonHints.allObjects.first { $0.contains(windowPoint: point) } : nil
        guard hoveredButton !== button else { return }
        hoveredButton?.hideHint()
        hoveredButton = button
        button?.showHint()
    }

    func resetPointerTracking() {
        hoveredButton?.hideHint()
        hoveredButton = nil
        itemMouseDown = nil
        cancelPress()
        setHovered(nil)
        onPointerInteraction?()
    }

    private func cancelPress() {
        pressTimer?.invalidate()
        pressTimer = nil
        pressed = nil
    }

    private func beginPress(on item: FileShelfItemMarkerView, event: NSEvent) {
        pressed = item
        pressOrigin = convertPoint(toScreen: event.locationInWindow)
        pressTime = ProcessInfo.processInfo.systemUptime
        pressEventTime = event.timestamp
        let timer = Timer(timeInterval: holdDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, NSEvent.pressedMouseButtons & 1 != 0 else { return }
                self.finishPress(elapsed: self.holdDelay, at: NSEvent.mouseLocation)
            }
        }
        pressTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    private func finishPress(elapsed: TimeInterval, at point: CGPoint) {
        let item = pressed
        cancelPress()
        guard elapsed >= holdDelay, let item, item.window === self, isVisible,
              hypot(point.x - pressOrigin.x, point.y - pressOrigin.y) <= 7 else { return }
        setHovered(nil)
        item.onHold?()
    }
}

private struct FileShelfView: View {
    let shape: FileShelfPresentation
    let close: () -> Void
    @ObservedObject private var store = FileShelfStore.shared
    @ObservedObject private var presenter = FileShelfPanel.shared
    @ObservedObject private var windowCommands = BrowserWindowCommands.shared
    @ObservedObject private var localization = Localization.shared
    @State private var selectionAnchor: String?
    @State private var removing: String?
    @State private var isDropTarget = false
    @State private var confirmsClear = false

    private var selected: Set<String> {
        get { presenter.selectedIDs }
        nonmutating set { presenter.selectedIDs = newValue }
    }

    private var visibleEntries: [FileShelfEntry] { store.matchingEntries(presenter.searchQuery) }

    private var searchField: some View {
        FileShelfSearchField(query: Binding(get: { presenter.searchQuery }, set: presenter.updateSearch))
    }

    private var selectionActions: some View {
        let entries = visibleEntries.filter { selected.contains($0.id) }
        return HStack(spacing: 8) {
            FileShelfPasteButton()
            FileShelfRecentDestinationMenu(entries: entries, model: nil, compact: true, showsFolderPicker: true)
            FileShelfArchiveActions(entries: entries)
            FileShelfShareButton(entries: entries.filter { !store.unavailable.contains($0.id) })
            Button { remove(entries) } label: {
                Label(L("shelf.removeSelection", "从中转区移除所选项"), systemImage: "minus.circle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(LeafToolbarButtonStyle())
            .accessibilityIdentifier("shelf.removeSelection")
            .disabled(entries.isEmpty)
            .fileShelfButtonHelp(L("shelf.removeSelection", "从中转区移除所选项"),
                                detail: L("shelf.removeHint", "只移除所选中转记录，原文件保留在原位。"))
            FileShelfClearSelectionButton(hasSelection: !selected.isEmpty) {
                selected = []
                selectionAnchor = nil
                removing = nil
            }
        }
    }

    private var browser: BrowserModel? {
        let manager = windowCommands.manager ?? NSApp.mainWindow.flatMap { windowCommands.manager(for: $0) }
        guard manager?.isShowingSettings == false else { return nil }
        return manager?.activeModel
    }

    private var destination: URL? {
        guard let browser, browser.showsFileList, !browser.isAggregatedView, !browser.isAndroidPath,
              let directory = browser.currentDirectory, directory.isFileURL else { return nil }
        return directory
    }

    var body: some View {
        Group {
            if shape == .notch { notchContent }
            else { sideDrawer }
        }
        .onExitCommand(perform: close)
        .onChange(of: store.entries) { entries in
            selected.formIntersection(entries.map(\.id))
            if !entries.contains(where: { $0.id == removing }) { removing = nil }
        }
        .onChange(of: presenter.searchQuery) { _ in
            selectionAnchor = nil
            removing = nil
        }
        .onChange(of: selected) { ids in
            if ids.isEmpty { selectionAnchor = nil }
            if let removing, !ids.contains(removing) { self.removing = nil }
        }
        .onChange(of: presenter.visiblePresentation) { if $0 != shape { removing = nil } }
        .fileShelfClearConfirmation(isPresented: $confirmsClear)
        .applyHoverHelpPreference()
    }

    private var count: String {
        selected.isEmpty ? L("shelf.items", "%d 项", visibleEntries.count) :
            L("shelf.selection", "已选 %d 项", selected.count)
    }

    private func status(_ message: String) -> some View {
        Label(message, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }

    private var sideDrawer: some View {
        let shell = FileShelfDrawerShape(onLeft: presenter.edge == .left)
        return VStack(alignment: .leading, spacing: 0) {
            drawerHeader
            HStack(spacing: 8) {
                searchField
                selectionActions
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            Divider()
            fileList
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            if let message = store.message {
                status(message).padding(.horizontal, 14).padding(.bottom, 8)
            }
        }
        .background(InterfaceStyle.chrome)
        .clipShape(shell)
        .overlay(shell.strokeBorder(InterfaceStyle.border.opacity(0.75)).allowsHitTesting(false))
    }

    private var drawerHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(L("shelf.title", "文件中转区"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Text(count).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(minHeight: 24)
            .overlay {
                FileShelfDrawerDragHandle(onDock: presenter.dockDrawer(at:))
                    .accessibilityHidden(true)
            }
            .contextMenu { shelfMenu }
            .leafHelp(L("shelf.dock.hint", "拖动抽屉标题栏，松手后吸附到最近的屏幕侧边。"))
            Button(action: presenter.openSettings) {
                Label(L("shelf.settings", "中转区设置…"), systemImage: "gearshape").labelStyle(.iconOnly)
            }
            .buttonStyle(LeafToolbarButtonStyle())
            .fileShelfButtonHelp(L("shelf.settings", "中转区设置…"))
            .accessibilityIdentifier("shelf.drawer.settings")
            Button(action: close) {
                Label(L("shelf.collapse", "收起中转区"), systemImage: "xmark")
                    .font(.system(size: 11, weight: .semibold)).labelStyle(.iconOnly)
            }
            .buttonStyle(LeafToolbarButtonStyle())
            .fileShelfButtonHelp(L("shelf.collapse", "收起中转区"))
            .accessibilityIdentifier("shelf.drawer.close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var notchContent: some View {
        let shell = RoundedRectangle(cornerRadius: 22)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: "tray.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                Text(L("shelf.title", "文件中转区")).font(.headline)
                    .contextMenu { shelfMenu }
                Text(count).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 0)
                searchField.frame(width: 172)
                selectionActions
                Button(action: close) {
                    Label(L("shelf.collapse", "收起中转区"), systemImage: "chevron.up")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(LeafToolbarButtonStyle())
                .fileShelfButtonHelp(L("shelf.collapse", "收起中转区"))
                .accessibilityIdentifier("shelf.notch.close")
            }
            notchFiles
            if let message = store.message { status(message) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.055, green: 0.06, blue: 0.07), in: shell)
        .overlay(shell.strokeBorder(.white.opacity(0.14)).allowsHitTesting(false))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var notchFiles: some View {
        let shape = RoundedRectangle(cornerRadius: 11)
        return ZStack {
            if visibleEntries.isEmpty {
                emptyResults
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(visibleEntries) { entry in notchCard(entry) }
                    }
                    .padding(7)
                }
                .accessibilityIdentifier("shelf.notch.files")
            }
        }
        .background(.white.opacity(0.055), in: shape)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(isDropTarget ? Color.accentColor : .white.opacity(0.10),
                               lineWidth: isDropTarget ? 2 : 1).allowsHitTesting(false)
        }
        .onDrop(of: FileShelfDrop.types, isTargeted: $isDropTarget, perform: receiveShelfDrop)
    }

    @ViewBuilder
    private var shelfMenu: some View {
        Button(L("shelf.manage", "管理中转区"), action: presenter.openManagement)
        Button(L("shelf.settings", "中转区设置…"), action: presenter.openSettings)
        Divider()
        Button(L("shelf.clear", "清空中转区"), role: .destructive) { confirmsClear = true }
            .disabled(store.entries.isEmpty)
    }

    private func notchCard(_ entry: FileShelfEntry) -> some View {
        let unavailable = store.unavailable.contains(entry.id)
        let picked = selected.contains(entry.id)
        let shape = RoundedRectangle(cornerRadius: 9)
        let card = VStack(spacing: 4) {
            FileShelfNotchArtwork(entry: entry, unavailable: unavailable, active: presenter.visiblePresentation == .notch)
            HStack(spacing: 4) {
                Text(entry.url.lastPathComponent)
                    .font(.caption.weight(.medium)).truncationMode(.middle).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.caption).foregroundStyle(picked ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(5)
        .frame(width: 102)
        .frame(maxHeight: .infinity)
        .background(picked ? Color.accentColor.opacity(0.19) : .white.opacity(0.07), in: shape)
        .overlay(shape.strokeBorder(picked ? Color.accentColor : .white.opacity(0.1)).allowsHitTesting(false))
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.url.lastPathComponent)
        .accessibilityValue(unavailable ? L("shelf.unavailable", "源已移动、被替换或暂时无法访问") : "")
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selectEntry(entry, modifiers: []) }
        return fileInteractions(for: entry) {
            card.overlay(alignment: .topTrailing) {
                if removing == entry.id { removeButton(entry).padding(3) }
            }
        }
    }

    private func toggleSelection(_ id: String) {
        if removing != id { removing = nil }
        if selected.remove(id) == nil { selected.insert(id) }
    }

    private func selectEntry(_ entry: FileShelfEntry, modifiers: NSEvent.ModifierFlags) {
        let entries = visibleEntries
        if modifiers.contains(.shift),
           let anchor = selectionAnchor ?? entries.first(where: { selected.contains($0.id) })?.id,
           let first = entries.firstIndex(where: { $0.id == anchor }),
           let last = entries.firstIndex(of: entry) {
            let range = entries[min(first, last)...max(first, last)].map(\.id)
            selected = modifiers.contains(.command) ? selected.union(range) : Set(range)
            selectionAnchor = anchor
        } else {
            if shape == .notch || modifiers.contains(.command) { toggleSelection(entry.id) }
            else { selected = [entry.id] }
            selectionAnchor = entry.id
        }
    }

    @ViewBuilder
    private var emptyResults: some View {
        if store.entries.isEmpty {
            InterfaceStateView(symbol: "tray.and.arrow.down", title: L("shelf.empty", "拖入文件或文件夹"))
                .allowsHitTesting(false)
        } else {
            InterfaceStateView(symbol: "magnifyingglass", title: L("shelf.noMatches", "没有匹配的文件"))
                .allowsHitTesting(false)
        }
    }

    private var fileList: some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        return ZStack {
            List(selection: $presenter.selectedIDs) {
                ForEach(visibleEntries) { entry in
                    fileInteractions(for: entry) {
                        FileShelfSideCard(entry: entry, unavailable: store.unavailable.contains(entry.id),
                                          selected: selected.contains(entry.id))
                            .overlay(alignment: .topTrailing) {
                                if removing == entry.id { removeButton(entry).padding(6) }
                            }
                    }
                    .tag(entry.id)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(TableDoubleClickInstaller { table in
                table.selectionHighlightStyle = .none
            }.frame(width: 0, height: 0))
            .accessibilityIdentifier("shelf.list")
            if visibleEntries.isEmpty { emptyResults }
        }
        .background(isDropTarget ? Color.accentColor.opacity(0.09) : .clear, in: shape)
        .overlay {
            if isDropTarget { shape.strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false) }
        }
        .onDrop(of: FileShelfDrop.types, isTargeted: $isDropTarget, perform: receiveShelfDrop)
    }

    private func fileInteractions<Content: View>(for entry: FileShelfEntry,
                                                @ViewBuilder content: () -> Content) -> some View {
        content()
            .background(FileShelfItemMarker(
                reservedTrailingWidth: removing == entry.id ? 32 : 0,
                onHover: { inside in
                    let canPreview = removing != entry.id && !store.unavailable.contains(entry.id)
                    presenter.hover(entry, shape: shape, isInside: inside && canPreview)
                },
                onPreview: { preview(entry) },
                onHold: {
                    presenter.dismissHover()
                    removing = entry.id
                },
                onSelect: { selectEntry(entry, modifiers: $0) },
                dragEntries: { store.dragEntries(startingWith: entry, selection: selected) }
            ))
            .contextMenu { fileMenu(entry) }
            .accessibilityAction(named: Text(L("action.quickLook", "快速预览"))) { preview(entry) }
    }

    private func removeButton(_ entry: FileShelfEntry) -> some View {
        Button { remove([entry]) } label: {
            Image(systemName: "xmark.circle.fill").font(.system(size: 15))
                .foregroundStyle(.primary).frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .background(.regularMaterial, in: Circle())
        .accessibilityIdentifier("shelf.item.remove")
        .fileShelfButtonHelp(L("shelf.remove", "移出中转区"))
    }

    @ViewBuilder
    private func fileMenu(_ entry: FileShelfEntry) -> some View {
        let entries = selected.contains(entry.id) ? store.entries.filter { selected.contains($0.id) } : [entry]
        let available = entries.filter { !store.unavailable.contains($0.id) }
        Button(L("action.quickLook", "快速预览")) { preview(entry) }
            .disabled(store.unavailable.contains(entry.id))
        if let destination {
            Section {
                Button(L("shelf.copyHere", "复制到目标")) { transfer(.copy, entries: available) }
                Button(L("shelf.moveHere", "移动到目标")) { transfer(.move, entries: available) }
            } header: {
                Text(L("shelf.destination", "目标：%@", destination.path))
            }
            .disabled(browser?.canMutateFiles != true || available.isEmpty)
        }
        Divider()
        Button(L("shelf.remove", "移出中转区")) { remove(entries) }
    }

    private func remove(_ entries: [FileShelfEntry]) {
        presenter.removeEntries(entries)
        removing = nil
    }

    private func preview(_ entry: FileShelfEntry) {
        guard !store.unavailable.contains(entry.id) else { return }
        removing = nil
        presenter.preview(entry, shape: shape)
    }

    private func transfer(_ mode: FSEngine.TransferMode, entries: [FileShelfEntry]) {
        guard let browser, browser.canMutateFiles, let destination else { return }
        presenter.dismissHover()
        if let error = browser.transferShelfEntries(entries, to: destination, mode: mode) { store.message = error }
    }
}

private struct FileShelfDropFeedback: View {
    let message: String
    let symbol: String

    var body: some View {
        Label(message, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(Color(red: 0.09, green: 0.10, blue: 0.13), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct FileShelfNotchHandle: View {
    let expand: () -> Void
    let onPrivateDrag: () -> Void
    let onDropTargetChanged: (Bool) -> Void
    let onFileDrop: ([URL], Int) -> Void
    @ObservedObject private var store = FileShelfStore.shared
    @State private var isDropTarget = false

    var body: some View {
        Button(action: expand) {
            HStack(spacing: 8) {
                Image(systemName: "tray.fill")
                Text(L("shelf.items", "%d 项", store.entries.count)).monospacedDigit()
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isDropTarget ? Color.accentColor : .black, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("shelf.title", "文件中转区"))
        .accessibilityValue(L("shelf.items", "%d 项", store.entries.count))
        .leafHelp(L("shelf.expand", "展开中转区"))
        .contextMenu {
            Button(L("shelf.manage", "管理中转区")) { FileShelfPanel.shared.openManagement() }
            Button(L("shelf.settings", "中转区设置…")) { FileShelfPanel.shared.openSettings() }
        }
        .onChange(of: isDropTarget, perform: onDropTargetChanged)
        .onDrop(of: FileShelfDrop.types, isTargeted: $isDropTarget) { providers in
            if FileShelfDrop.isPrivateOnly(providers) {
                onPrivateDrag()
                return false
            }
            return FileShelfDrop.receive(providers, completion: onFileDrop)
        }
    }
}

@MainActor
func receiveShelfDrop(_ providers: [NSItemProvider]) -> Bool {
    if FileShelfDrop.isPrivateOnly(providers) {
        FileShelfStore.shared.message = FileShelfDrop.privateDragHint
        return false
    }
    return FileShelfDrop.receive(providers) { urls, failed in FileShelfStore.shared.add(urls, unreadable: failed) }
}

private struct FileShelfDrawerDragHandle: NSViewRepresentable {
    let onDock: (CGPoint) -> Void

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.onDock = onDock
        return view
    }

    func updateNSView(_ view: Handle, context: Context) { view.onDock = onDock }

    final class Handle: NSView {
        var onDock: ((CGPoint) -> Void)?
        private var drag: (pointer: CGPoint, origin: CGPoint)?
        private var moved = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            drag = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
            moved = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let drag else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            let dx = pointer.x - drag.pointer.x
            let dy = pointer.y - drag.pointer.y
            guard moved || hypot(dx, dy) >= 3 else { return }
            moved = true
            window.setFrameOrigin(CGPoint(x: drag.origin.x + dx, y: drag.origin.y + dy))
        }

        override func mouseUp(with event: NSEvent) {
            drag = nil
            defer { moved = false }
            guard moved, let window else { return }
            onDock?(window.convertPoint(toScreen: event.locationInWindow))
        }
    }
}

private struct FileShelfDrawerShape: InsettableShape {
    let onLeft: Bool
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let bounds = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let radius = max(0, min(16 - insetAmount, bounds.width / 2, bounds.height / 2))
        let left = onLeft ? 0 : radius
        let right = onLeft ? radius : 0
        let x = bounds.minX
        let endX = bounds.maxX
        let y = bounds.minY
        let endY = bounds.maxY
        return Path { path in
            path.move(to: CGPoint(x: x + left, y: y))
            path.addLine(to: CGPoint(x: endX - right, y: y))
            path.addQuadCurve(to: CGPoint(x: endX, y: y + right), control: CGPoint(x: endX, y: y))
            path.addLine(to: CGPoint(x: endX, y: endY - right))
            path.addQuadCurve(to: CGPoint(x: endX - right, y: endY), control: CGPoint(x: endX, y: endY))
            path.addLine(to: CGPoint(x: x + left, y: endY))
            path.addQuadCurve(to: CGPoint(x: x, y: endY - left), control: CGPoint(x: x, y: endY))
            path.addLine(to: CGPoint(x: x, y: y + left))
            path.addQuadCurve(to: CGPoint(x: x + left, y: y), control: CGPoint(x: x, y: y))
            path.closeSubpath()
        }
    }

    func inset(by amount: CGFloat) -> Self {
        FileShelfDrawerShape(onLeft: onLeft, insetAmount: insetAmount + amount)
    }
}

private extension FileShelfEntry {
    var isShelfMedia: Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .video)
    }

    func shelfThumbnail(size: CGFloat) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let version = await Task.detached(priority: .utility) { () -> String? in
            guard self.isCurrent,
                  let values = try? self.url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return "\(self.device):\(self.inode):\(values.contentModificationDate?.timeIntervalSince1970 ?? 0):\(values.fileSize ?? 0)"
        }.value
        guard !Task.isCancelled, let version else { return nil }
        let thumbnail = await ThumbnailService.shared.thumbnail(for: url, size: size, version: version).image
        guard !Task.isCancelled, let thumbnail, isCurrent else { return nil }
        return thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

private struct FileShelfNotchArtwork: View {
    let entry: FileShelfEntry
    let unavailable: Bool
    let active: Bool
    @State private var preview: (entry: FileShelfEntry, image: CGImage)?

    var body: some View {
        let request = active && !unavailable ? entry : nil
        Color.clear.overlay {
            if let preview, preview.entry == request {
                Image(decorative: preview.image, scale: 1)
                    .resizable().interpolation(.high).scaledToFit()
            } else {
                FileShelfIcon(entry: entry, unavailable: unavailable, size: 32, draggable: false)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: request) {
            preview = nil
            guard let request, let image = await request.shelfThumbnail(size: 96), !Task.isCancelled else { return }
            preview = (request, image)
        }
    }
}

private struct FileShelfSideCard: View {
    let entry: FileShelfEntry
    let unavailable: Bool
    let selected: Bool
    @State private var preview: (entry: FileShelfEntry, image: CGImage?)?

    private var mediaEntry: FileShelfEntry? {
        !unavailable && entry.isShelfMedia ? entry : nil
    }

    private var previewImage: CGImage? {
        return preview?.entry == entry ? preview?.image : nil
    }

    private var displaysMedia: Bool {
        mediaEntry != nil && (preview?.entry != entry || previewImage != nil)
    }

    var body: some View {
        let shell = RoundedRectangle(cornerRadius: 11)
        VStack(alignment: .leading, spacing: 0) {
            if displaysMedia {
                previewArea
                Divider()
            }
            HStack(spacing: 9) {
                FileShelfIcon(entry: entry, unavailable: unavailable, size: displaysMedia ? 17 : 26, draggable: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.url.lastPathComponent).font(.callout.weight(.medium))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .lineLimit(1).truncationMode(.middle)
                    if unavailable {
                        Text(L("shelf.unavailable", "源已移动、被替换或暂时无法访问"))
                            .font(.caption).foregroundStyle(Color.orange).lineLimit(1)
                    }
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 34)
            .padding(.vertical, displaysMedia ? 7 : 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(selected ? Color.accentColor.opacity(0.18) : InterfaceStyle.canvas, in: shell)
        .clipShape(shell)
        .overlay {
            shell.strokeBorder(selected ? Color.accentColor : InterfaceStyle.border.opacity(0.55),
                               lineWidth: selected ? 1.5 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(shell)
        .task(id: mediaEntry) {
            guard let entry = mediaEntry else { return }
            let image = await entry.shelfThumbnail(size: 260)
            guard !Task.isCancelled else { return }
            preview = (entry, image)
        }
    }

    private var previewArea: some View {
        InterfaceStyle.softAccent.aspectRatio(1.65, contentMode: .fit)
            .overlay {
                if let image = previewImage {
                    GeometryReader { geometry in
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                } else {
                    ProgressView().controlSize(.small).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .clipped()
    }

}

struct FileShelfIcon: View {
    let entry: FileShelfEntry
    let unavailable: Bool
    let size: CGFloat
    var draggable = true
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if unavailable {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.orange)
                    .frame(width: size, height: size)
            } else if draggable {
                fileIcon
                    .onDrag { NSItemProvider(object: entry.url as NSURL) }
            } else {
                fileIcon
            }
        }
        .accessibilityHidden(true)
        .task(id: unavailable ? nil : entry) {
            guard !unavailable else { return }
            let loaded = await FileIconService.shared.thumbnail(for: entry.url, size: size,
                                                                 version: "\(entry.device):\(entry.inode)")
            if !Task.isCancelled { icon = loaded.image }
        }
    }

    private var fileIcon: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable().scaledToFit() }
            else { Image(systemName: "doc").foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
    }
}
