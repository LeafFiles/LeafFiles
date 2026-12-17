import AppKit
import CoreServices

/// Open and reveal requests wait for a browser window. Collecting references
/// from Finder works as soon as macOS registers the Services provider.
@MainActor
final class ExternalFileRequests: NSObject {
    static let shared = ExternalFileRequests()
    enum Intent { case open, openWithoutPreview, reveal }
    private var pending: [(urls: [URL], intent: Intent)] = []
    var collectFiles: ([URL]) -> Void = { FileShelfStore.shared.add($0) }

    static func revealLink(for path: String) -> URL? {
        guard localURL(for: path) != nil else { return nil }
        var components = URLComponents()
        components.scheme = "leaffiles"
        components.host = "reveal"
        components.queryItems = [URLQueryItem(name: "path", value: path)]
        return components.url
    }

    static func fileURL(fromRevealLink link: URL) -> URL? {
        guard let components = URLComponents(url: link, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "leaffiles", components.host?.lowercased() == "reveal",
              components.path.isEmpty, components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil,
              let items = components.queryItems, items.count == 1, let item = items.first,
              item.name == "path", let path = item.value else { return nil }
        return localURL(for: path)
    }

    private static func localURL(for path: String) -> URL? {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func launchReveal(at path: String) -> Bool {
        guard let link = revealLink(for: path) else { return false }
        // Pass a reveal action to this bundle even when the app is already running.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", Bundle.main.bundlePath, link.absoluteString]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    func receiveOpenEvents(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty {
            // Capture the sender while AppKit is dispatching the event, before a
            // cold launch can queue it until the first browser window appears.
            let pid = NSAppleEventManager.shared().currentAppleEvent?
                .attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
            let sender = pid.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
            receive(files, intent: Self.openIntent(isFileViewer: FinderIntegration.isEnabled(.reveal),
                                                   senderBundleID: sender))
        }
        receive(urls.compactMap(Self.fileURL(fromRevealLink:)), intent: .reveal)
    }

    // macOS can deliver "Show in Finder" to a replacement viewer as an ordinary
    // open-documents event. Prefer selection unless Finder explicitly opened it.
    static func openIntent(isFileViewer: Bool, senderBundleID: String?) -> Intent {
        isFileViewer && senderBundleID != "com.apple.finder" ? .openWithoutPreview : .open
    }

    func registerRevealHandler() {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleReveal(_:withReply:)),
            forEventClass: AEEventClass(kAEMiscStandards), andEventID: AEEventID(kAEMakeObjectsVisible))
    }

    @objc private func handleReveal(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        receive(Self.revealedURLs(in: event), intent: .reveal)
    }

    static func revealedURLs(in event: NSAppleEventDescriptor) -> [URL] {
        guard let object = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return [] }
        let items = object.descriptorType == DescType(typeAEList)
            ? (0..<object.numberOfItems).compactMap { object.atIndex($0 + 1) }
            : [object]
        return items.compactMap { $0.coerce(toDescriptorType: DescType(typeFileURL))?.fileURLValue }
    }

    private static func distinctFiles(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { $0.isFileURL && seen.insert($0.standardizedFileURL.path).inserted }
    }

    func receive(_ urls: [URL], intent: Intent) {
        let files = Self.distinctFiles(urls)
        guard !files.isEmpty else { return }
        pending.append((files, intent))
        drain()
    }

    func drain() {
        guard !pending.isEmpty, let (window, manager) = BrowserWindowCommands.shared.preferredBrowser() else { return }
        let requests = pending
        pending.removeAll()
        manager.isShowingSettings = false
        for request in requests {
            Self.apply(request.urls, intent: request.intent, to: manager)
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Never passes an incoming file back to its default app: LeafFiles itself
    /// may be that app, which would otherwise cause an Apple-event loop.
    static func apply(_ urls: [URL], intent: Intent, to manager: TabManager) {
        for url in urls where url.isFileURL {
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                if values.isDirectory == true && (intent != .reveal || values.isPackage != true) {
                    manager.newTab(startDirectory: url)
                } else {
                    let tab = manager.newTab(startDirectory: url.deletingLastPathComponent())
                    tab.model.pendingSelectionID = FileItem.canonicalID(for: url)
                    if intent == .open, ArchiveService.isArchive(url) {
                        tab.model.previewArchive(url)
                    }
                }
            } catch {
                manager.activeModel.errorMessage = error.localizedDescription
                TabDiagnostics.shared.recordFileError(error, operation: "externalOpen", url: url)
            }
        }
    }

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { return urls.filter(\.isFileURL) }
        // Older file providers still send the filenames property-list flavor.
        let paths = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] ?? []
        return paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
    }

    @objc(showInLeafFiles:userData:error:)
    func showInLeafFiles(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = Self.fileURLs(from: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = L("external.noFiles", "未收到可定位的本地文件或文件夹。") as NSString
            return
        }
        receive(urls, intent: .reveal)
    }

    @objc(addToLeafFilesShelf:userData:error:)
    func addToLeafFilesShelf(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = Self.distinctFiles(Self.fileURLs(from: pasteboard))
        guard !urls.isEmpty else {
            error.pointee = L("external.noFiles", "未收到可定位的本地文件或文件夹。") as NSString
            return
        }
        collectFiles(urls)
    }
}
