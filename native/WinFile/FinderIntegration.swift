import AppKit
import UniformTypeIdentifiers

@MainActor
enum FinderIntegration {
    private static let viewerKey = "NSFileViewer" as CFString
    private static let previousViewerKey = "FinderIntegration.PreviousViewer"
    private static let previousFolderAppKey = "FinderIntegration.PreviousFolderApp"
    private static let finderID = "com.apple.finder"

    private static var fileViewerID: String? {
        CFPreferencesCopyValue(viewerKey, kCFPreferencesAnyApplication,
                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
    }

    private static var folderAppID: String? {
        NSWorkspace.shared.urlForApplication(toOpen: UTType.folder).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    static var isEnabled: Bool {
        guard let appID = Bundle.main.bundleIdentifier else { return false }
        return fileViewerID == appID || folderAppID == appID
    }

    static func setEnabled(_ enabled: Bool) async throws {
        guard let appID = Bundle.main.bundleIdentifier else { throw CocoaError(.featureUnsupported) }
        let workspace = NSWorkspace.shared
        let defaults = UserDefaults.standard
        let viewer = fileViewerID
        let folderApp = folderAppID

        if enabled {
            if folderApp != appID {
                try await workspace.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: UTType.folder)
                defaults.set(folderApp, forKey: previousFolderAppKey)
            }
            if viewer != appID {
                defaults.set(viewer, forKey: previousViewerKey)
                try setFileViewer(appID)
            }
        } else {
            if folderApp == appID {
                let previous = defaults.string(forKey: previousFolderAppKey) ?? finderID
                guard let url = workspace.urlForApplication(withBundleIdentifier: previous)
                    ?? workspace.urlForApplication(withBundleIdentifier: finderID) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                try await workspace.setDefaultApplication(at: url, toOpen: UTType.folder)
            }
            if viewer == appID {
                try setFileViewer(defaults.string(forKey: previousViewerKey))
            }
            defaults.removeObject(forKey: previousFolderAppKey)
            defaults.removeObject(forKey: previousViewerKey)
        }
    }

    private static func setFileViewer(_ identifier: String?) throws {
        // NSWorkspace uses this per-user global preference for Reveal in Finder.
        CFPreferencesSetValue(viewerKey, identifier as CFString?, kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                       kCFPreferencesAnyHost) else {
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
