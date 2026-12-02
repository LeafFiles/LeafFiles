import CoreFoundation
import Darwin
import Foundation
import UniformTypeIdentifiers

struct EditableTextFile {
    static let sizeLimit = 2 * 1024 * 1024
    private static let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    let url: URL
    let text: String
    private let identity: FileMoveRecord
    private let contents: Data
    private let encoding: String.Encoding
    private let bom: Data

    var encodingName: String {
        if encoding == .utf8 { return "UTF-8" }
        if encoding == .utf16LittleEndian { return "UTF-16 LE" }
        if encoding == .utf16BigEndian { return "UTF-16 BE" }
        return "GB18030"
    }

    static func supports(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        if let type = UTType(filenameExtension: ext), type.conforms(to: .plainText) { return true }
        return ["csv", "tsv", "md", "json", "xml", "yaml", "yml", "toml", "ini", "log", "conf", "config", "sh",
                "py", "js", "ts", "swift", "cmd", "bat", "ps1", "html", "css"].contains(ext)
    }

    static func open(_ url: URL) throws -> Self {
        guard supports(url), let identity = FileMoveRecord(original: url, current: url)
        else { throw FileProcessingError.unsupportedText }
        let data = try read(url)
        guard identity.stillExists else { throw FileProcessingError.changedText }
        let decoded = try decode(data)
        return Self(url: url, text: decoded.text, identity: identity, contents: data, encoding: decoded.encoding, bom: decoded.bom)
    }

    /// The search scanner keeps only a small excerpt around the first match.
    static func matchingExcerpt(in url: URL, query: String) throws -> String? {
        matchingExcerpt(in: try decode(read(url)).text, query: query)
    }

    static func matchingExcerpt(in text: String, query: String) -> String? {
        guard let match = text.range(of: query, options: .caseInsensitive, locale: .current) else { return nil }
        let start = text.index(match.lowerBound, offsetBy: -24, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(match.lowerBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
        let excerpt = text[start..<end].split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return (start == text.startIndex ? "" : "…") + excerpt + (end == text.endIndex ? "" : "…")
    }

    private static func decode(_ data: Data) throws -> (text: String, encoding: String.Encoding, bom: Data) {
        let boms: [(Data, String.Encoding)] = [(Data([0xEF, 0xBB, 0xBF]), .utf8),
                                               (Data([0xFF, 0xFE]), .utf16LittleEndian),
                                               (Data([0xFE, 0xFF]), .utf16BigEndian)]
        let match = boms.first { data.starts(with: $0.0) }
        let bom = match?.0 ?? Data()
        let payload = data.dropFirst(bom.count)
        let candidates: [String.Encoding] = match.map { [$0.1] } ?? [.utf8, gb18030]
        for encoding in candidates {
            guard let text = String(data: payload, encoding: encoding),
                  !text.unicodeScalars.contains(where: { $0.value < 32 && ![9, 10, 12, 13].contains($0.value) })
            else { continue }
            return (text, encoding, bom)
        }
        throw FileProcessingError.unsupportedText
    }

    private static func read(_ url: URL) throws -> Data {
        // Check the opened descriptor so a replaced path cannot redirect a scan to a link or FIFO.
        let fd = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard attributes.st_mode & S_IFMT == S_IFREG else { throw FileProcessingError.unsupportedText }
        guard attributes.st_size <= sizeLimit else { throw FileProcessingError.largeText }
        let data = try handle.read(upToCount: sizeLimit + 1) ?? Data()
        guard data.count <= sizeLimit else { throw FileProcessingError.largeText }
        return data
    }

    func save(_ draft: String) throws {
        guard let encoded = draft.data(using: encoding, allowLossyConversion: false)
        else { throw FileProcessingError.encodingFailed }
        guard (bom.count + encoded.count) <= Self.sizeLimit else { throw FileProcessingError.largeText }
        var coordinationError: NSError?
        var writeResult: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { coordinatedURL in
            writeResult = Result {
                guard identity.stillExists, let current = try? Self.read(coordinatedURL), current == contents,
                      identity.stillExists else { throw FileProcessingError.changedText }
                try (bom + encoded).write(to: coordinatedURL, options: .atomic)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let writeResult else { throw FileProcessingError.exportFailed }
        try writeResult.get()
    }
}
