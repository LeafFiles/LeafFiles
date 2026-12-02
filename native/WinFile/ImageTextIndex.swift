import CryptoKit
import Foundation
import ImageIO
import Vision

/// Search still walks the requested directory. Cached text only accelerates recognition of a current file.
final class ImageTextIndex: @unchecked Sendable {
    static let shared = ImageTextIndex(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LeafFiles/ImageText.v1", isDirectory: true))
    private let directory: URL
    private let lock = NSLock()
    private var generation = UUID()
    private struct Record: Codable { let revision: String; let text: String }

    init(directory: URL) { self.directory = directory }
    var currentGeneration: UUID { lock.withLock { generation } }

    func clear() throws {
        try lock.withLock {
            generation = UUID()
            if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        }
    }

    private func revision(_ info: stat) -> String {
        "\(info.st_dev)|\(info.st_ino)|\(info.st_size)|\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)|\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
    }

    func text(for url: URL, generation requested: UUID, cancelled: () -> Bool) throws -> String? {
        guard ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()), !cancelled(),
              try url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 32 * 1024 * 1024 else { return nil }
        let expected = revision(info)
        let key = SHA256.hash(data: Data(url.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let recordURL = directory.appendingPathComponent(key)
        func isCurrent() -> Bool {
            var now = stat()
            return lstat(url.path, &now) == 0 && revision(now) == expected && !cancelled()
        }
        let cached = lock.withLock { () -> String? in
            guard generation == requested, let data = try? Data(contentsOf: recordURL),
                  let record = try? JSONDecoder().decode(Record.self, from: data), record.revision == expected else { return nil }
            return record.text
        }
        if let cached { return isCurrent() ? cached : nil }
        guard !cancelled(), let data = try handle.read(upToCount: 32 * 1024 * 1024 + 1), data.count == info.st_size else { return nil }
        let recognized: String = try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2600
                  ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
        guard isCurrent() else { return nil }
        lock.withLock {
            guard generation == requested, !cancelled() else { return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let data = try JSONEncoder().encode(Record(revision: expected, text: recognized))
                try data.write(to: recordURL, options: .atomic)
            } catch { /* Recognition also works when cache storage is unavailable. */ }
        }
        return recognized
    }
}
