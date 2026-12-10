import AppKit
import Darwin

/// System icons use the same bounded, coalesced image pipeline as thumbnails.
/// Keep a separate budget so media previews cannot evict every file icon.
enum FileIconService {
    /// Available on the first frame without file I/O. Match macOS's folder icon
    /// while the asynchronous pipeline resolves custom icons and aliases.
    static let folderPlaceholder = NSImage(named: NSImage.folderName)
        ?? NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)!

    static let shared = ThumbnailService(byteLimit: 12 * 1024 * 1024, concurrencyLimit: 2,
                                         generator: { url, pixels in
        await Task.detached(priority: .utility) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            var bounds = NSRect(x: 0, y: 0, width: pixels, height: pixels)
            let compact = icon.cgImage(forProposedRect: &bounds, context: nil, hints: nil).map {
                NSImage(cgImage: $0, size: NSSize(width: pixels, height: pixels))
            }
            return ImageBox(image: compact ?? icon)
        }.value
    })

    /// Compact rows have room for one icon. Prefer an explicit LeafFiles
    /// opener, while preserving the icon the user assigned to this file.
    static func icon(for url: URL, preferredApplication: URL?, size: CGFloat, version: String = "") async -> ImageBox {
        guard let app = preferredApplication, url.isFileURL, app.isFileURL,
              FileManager.default.fileExists(atPath: app.path) else {
            return await shared.thumbnail(for: url, size: size, version: version)
        }
        if hasCustomFinderIcon(url) {
            return await shared.thumbnail(for: url, size: size, version: "finder-icon|" + version)
        }
        return await shared.thumbnail(for: app, size: size)
    }

    private static func hasCustomFinderIcon(_ url: URL) -> Bool {
        // FinderInfo stores the big-endian kHasCustomIcon (0x0400) flag at
        // bytes 8–9. NSURLCustomIconKey is unimplemented on macOS.
        var info = [UInt8](repeating: 0, count: 32)
        let length = info.withUnsafeMutableBytes { bytes in
            url.withUnsafeFileSystemRepresentation { path in
                getxattr(path, "com.apple.FinderInfo", bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
            }
        }
        return length >= 10 && info[8] & 0x04 != 0
    }
}
