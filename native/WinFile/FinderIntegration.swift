import AppKit
import UniformTypeIdentifiers

@MainActor
enum FinderIntegration {
    private static let viewerKey = "NSFileViewer" as CFString
    private static let finderID = "com.apple.finder"

    enum Setting: String {
        case reveal = "FinderIntegration.PreviousViewer"
        case folders = "FinderIntegration.PreviousFolderApp"

        var title: String {
            switch self {
            case .reveal: return L("settings.finder.reveal", "用 LeafFiles 处理「在访达中显示」")
            case .folders: return L("settings.finder.folders", "默认用 LeafFiles 打开文件夹")
            }
        }

        var errorTitle: String {
            switch self {
            case .reveal: return L("settings.finder.reveal.error", "无法更改系统文件定位设置")
            case .folders: return L("settings.finder.folders.error", "无法更改文件夹默认打开方式")
            }
        }
    }

    private static var fileViewerID: String? {
        CFPreferencesCopyValue(viewerKey, kCFPreferencesAnyApplication,
                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
    }

    private static var folderAppID: String? {
        NSWorkspace.shared.urlForApplication(toOpen: UTType.folder).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    static func isEnabled(_ setting: Setting) -> Bool {
        guard let appID = Bundle.main.bundleIdentifier else { return false }
        return (setting == .reveal ? fileViewerID : folderAppID) == appID
    }

    static func setEnabled(_ enabled: Bool, for setting: Setting) async throws {
        guard let appID = Bundle.main.bundleIdentifier else { throw CocoaError(.featureUnsupported) }
        let current = setting == .reveal ? fileViewerID : folderAppID
        try await change(enabled, for: setting, appID: appID, current: current, defaults: .standard) { identifier in
            switch setting {
            case .reveal:
                try setFileViewer(identifier)
            case .folders:
                let workspace = NSWorkspace.shared
                let application = identifier == appID ? Bundle.main.bundleURL :
                    workspace.urlForApplication(withBundleIdentifier: identifier ?? finderID)
                    ?? workspace.urlForApplication(withBundleIdentifier: finderID)
                guard let application, let expected = Bundle(url: application)?.bundleIdentifier else {
                    throw CocoaError(.fileNoSuchFile)
                }
                try await applyFolderHandler(expected: expected, read: { folderAppID }) {
                    try await workspace.setDefaultApplication(at: application, toOpen: UTType.folder)
                }
            }
        }
    }

    /// The completion and Launch Services' effective handler can change at different times.
    /// Only read back the result, never repeat a system confirmation request.
    static func applyFolderHandler(expected: String, read: () -> String?,
                                   request: () async throws -> Void) async throws {
        var failure: Error?
        do { try await request() }
        catch { failure = error }
        for delay in [0, 100, 300, 600] {
            if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000) }
            if read() == expected { return }
        }
        throw failure ?? CocoaError(.fileWriteUnknown)
    }

    static func change(_ enabled: Bool, for setting: Setting, appID: String, current: String?,
                       defaults: UserDefaults, apply: (String?) async throws -> Void) async throws {
        guard enabled != (current == appID) else { return }
        try await apply(enabled ? appID : defaults.string(forKey: setting.rawValue))
        if enabled { defaults.set(current, forKey: setting.rawValue) }
        else { defaults.removeObject(forKey: setting.rawValue) }
    }

    private static func setFileViewer(_ identifier: String?) throws {
        // NSWorkspace uses this per-user global preference for Reveal in Finder.
        CFPreferencesSetValue(viewerKey, identifier as CFString?, kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                       kCFPreferencesAnyHost), fileViewerID == identifier else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    static func revealInFinder(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        if let viewer = fileViewerID, viewer.caseInsensitiveCompare(finderID) != .orderedSame {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.setPropertyList(files.map(\.path), forType: .init("NSFilenamesPboardType"))
            if !NSPerformService("Finder/Reveal", board) { NSSound.beep() }
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(files)
        }
    }
}
