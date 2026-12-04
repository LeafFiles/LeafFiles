import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Import encoded images without rendering them, so animation and transparency survive.
enum FileShelfDrop {
    static let qtMarker = UTType(importedAs: "com.trolltech.qt.MimeTypeName")
    static let types: [UTType] = [.fileURL, .image, qtMarker]
    static var privateDragHint: String {
        L("shelf.privateDrag", "这个表情没有随拖动提供图片。请先复制表情，再点中转区的粘贴按钮；也可另存为图片后拖入。")
    }
    private static let imageTypes: [UTType] = [.gif, .webP, .png, .heic, .heif, .jpeg, .tiff, .bmp]
    private static let representations = imageTypes + [.image]
    static let pasteboardTypes = [.fileURL] + representations.map { NSPasteboard.PasteboardType($0.identifier) }
    private static let maxBytes = 64 * 1024 * 1024

    static func saveImage(_ data: Data, in directory: URL) throws -> URL {
        guard !data.isEmpty, data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let id = CGImageSourceGetType(source) as String?,
              let type = imageTypes.first(where: { $0.identifier == id }),
              let ext = type.preferredFilenameExtension, CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil else { throw CocoaError(.fileReadCorruptFile) }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let url = directory.appendingPathComponent("Sticker-" + hash.prefix(20) + "." + ext)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: .withoutOverwriting)
        } catch CocoaError.fileWriteFileExists {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == data.count,
                  try Data(contentsOf: url) == data else { throw CocoaError(.fileWriteFileExists) }
        }
        return url
    }

    // Snapshot only the formats we support while the drag pasteboard is still valid.
    @MainActor static func providers(from board: NSPasteboard) -> [NSItemProvider] {
        (board.pasteboardItems ?? []).enumerated().map { index, item in
            let provider = NSItemProvider()
            // Preserve the skipped count without reading image data beyond the shelf limit.
            guard index < FileShelfStore.limit else { return provider }
            if let raw = item.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL {
                provider.registerObject(url as NSURL, visibility: .all)
            }
            for type in representations {
                let flavor = NSPasteboard.PasteboardType(type.identifier)
                if item.types.contains(flavor), let data = item.data(forType: flavor), data.count <= maxBytes {
                    provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { done in
                        done(data, nil)
                        return nil
                    }
                    break
                }
            }
            return provider
        }
    }

    private static func read(_ provider: NSItemProvider, directory: URL) async -> URL? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let url: URL? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
            }
            if let url, url.isFileURL, FileManager.default.fileExists(atPath: url.path) { return url }
        }
        // Request the exact advertised format before asking for a converted representation.
        for type in representations where provider.registeredTypeIdentifiers.contains(type.identifier) {
            // A promised image may be materialized only for the duration of this callback.
            let imported: URL? = await withCheckedContinuation { done in
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, _ in
                    guard let file, let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                          values.isRegularFile == true, let size = values.fileSize, size <= maxBytes,
                          let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
                        done.resume(returning: nil)
                        return
                    }
                    done.resume(returning: try? saveImage(data, in: directory))
                }
            }
            if let imported { return imported }
            let data: Data? = await withCheckedContinuation { done in
                provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                    done.resume(returning: data)
                }
            }
            if let data, let url = try? saveImage(data, in: directory) { return url }
        }
        return nil
    }

    static func load(_ providers: [NSItemProvider], directory: URL) async -> ([URL], Int) {
        var urls = [URL]()
        for provider in providers.prefix(FileShelfStore.limit) {
            if let url = await read(provider, directory: directory) { urls.append(url) }
        }
        return (urls, providers.count - urls.count)
    }

    @MainActor @discardableResult
    static func receive(_ providers: [NSItemProvider], store: FileShelfStore? = nil, completion: @escaping ([URL], Int) -> Void) -> Bool {
        guard !providers.isEmpty else { return false }
        let directory = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LeafFiles", isDirectory: true)
        let store = store ?? .shared
        let generation = store.clearGeneration
        Task {
            let (urls, skipped) = await load(providers, directory: directory)
            guard generation == store.clearGeneration else { return }
            completion(urls, skipped)
        }
        return true
    }

    static func isPrivateOnly(_ providers: [NSItemProvider]) -> Bool {
        providers.contains { $0.hasItemConformingToTypeIdentifier(qtMarker.identifier) } &&
            !providers.contains(where: offersFileOrImage)
    }

    private static func offersFileOrImage(_ provider: NSItemProvider) -> Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) ||
            provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
    }

    @MainActor static func paste() {
        paste(to: .all)
    }

    @MainActor static func paste(to scope: FileShelfScope, store: FileShelfStore? = nil) {
        let providers = providers(from: .general)
        let store = store ?? .shared
        guard providers.contains(where: offersFileOrImage) else {
            store.message = L("shelf.noPasteImage", "剪贴板里没有可导入的图片或文件。可先将表情另存为图片，再拖入。")
            return
        }
        receive(providers, store: store) { urls, skipped in store.add(urls, unreadable: skipped, in: scope) }
    }
}
