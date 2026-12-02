import Foundation
import Darwin

private enum ComparisonCopyError: LocalizedError {
    case volumeChanged, parentChanged, sourceChanged
    var errorDescription: String? {
        switch self {
        case .volumeChanged: return L("compare.volumeChanged", "目录离线或已被替换，请重新比较")
        case .parentChanged: return L("compare.parentChanged", "父目录在预览后已变化，请重新比较")
        case .sourceChanged: return L("compare.sourceChanged", "源文件在预览后已变化，请重新比较")
        }
    }
}

/// Parent descriptors keep late renames and symlinks from redirecting a copy.
private final class CopyDescriptor {
    let fd: Int32
    init(_ fd: Int32) throws {
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        self.fd = fd
    }
    deinit { close(fd) }
    func stamp() throws -> ComparisonStamp {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw POSIXError(.EIO) }
        return ComparisonStamp(info)
    }
}

struct ComparisonCopy {
    let source: WorkflowDirectory
    let target: WorkflowDirectory
    let reverse: Bool
    var items: [ComparisonRow]
    private var sourceParents: [String: ComparisonStamp]
    var targetParents: [String: ComparisonStamp]

    init?(comparison: FolderComparison, selected: Set<String>, reverse: Bool) {
        guard comparison.distinctTrees else { return nil }
        self.reverse = reverse
        source = reverse ? comparison.right : comparison.left
        target = reverse ? comparison.left : comparison.right
        items = comparison.rows.filter { selected.contains($0.id) && $0.canCopy(reverse: reverse) }
        guard !items.isEmpty else { return nil }
        var sources: [String: ComparisonStamp] = [:], targets: [String: ComparisonStamp] = [:]
        for row in comparison.rows {
            if let s = reverse ? row.right : row.left, s.kind == S_IFDIR { sources[row.path] = s }
            if let t = reverse ? row.left : row.right, t.kind == S_IFDIR { targets[row.path] = t }
        }
        sourceParents = sources
        targetParents = targets
    }

    var urls: [URL] { items.map { source.url.appendingPathComponent($0.path) } }
    var bytes: Int64 { items.reduce(0) { $0 + size($1) } }
    private func size(_ row: ComparisonRow) -> Int64 {
        let stamp = reverse ? row.right : row.left
        return stamp?.kind == S_IFREG ? stamp?.size ?? 0 : 0
    }
    private func root(_ ref: WorkflowDirectory) throws -> CopyDescriptor {
        guard ref.available else { throw ComparisonCopyError.volumeChanged }
        let handle = try CopyDescriptor(open(ref.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
        let s = try handle.stamp()
        guard s.device == ref.device, s.inode == ref.inode, ref.available else { throw ComparisonCopyError.volumeChanged }
        return handle
    }
    private func parent(of parts: [String], root: CopyDescriptor, expected: inout [String: ComparisonStamp],
                        create: Bool) throws -> CopyDescriptor {
        var folder = root, relative = ""
        for part in parts.dropLast() {
            relative = relative.isEmpty ? part : relative + "/" + part
            var made = false
            if expected[relative] == nil {
                guard create, sourceParents[relative] != nil else { throw ComparisonCopyError.parentChanged }
                guard mkdirat(folder.fd, part, 0o755) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                made = true
            }
            folder = try CopyDescriptor(openat(folder.fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
            let stamp = try folder.stamp()
            if made { expected[relative] = stamp }
            guard expected[relative]?.sameObject(stamp) == true else { throw ComparisonCopyError.parentChanged }
        }
        return folder
    }

    func run(token: ScanCancellation, progress: @escaping (FileTransferProgress) -> Void) -> FileTransferOutcome {
        var outcome = FileTransferOutcome(destination: target.url)
        var update = FileTransferProgress(total: items.count, isMoving: false, totalBytes: bytes)
        var sources = sourceParents, targets = targetParents
        var completed = Set<String>()
        progress(update)
        for row in items {
            if token.isCancelled { break }
            let parts = row.path.components(separatedBy: "/")
            update.currentName = row.path
            progress(update)
            do {
                guard let name = parts.last, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                      let expected = reverse ? row.right : row.left else { throw CocoaError(.fileReadUnknown) }
                let fromRoot = try root(source), toRoot = try root(target)
                let from = try parent(of: parts, root: fromRoot, expected: &sources, create: false)
                let input = try CopyDescriptor(openat(from.fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC))
                guard try input.stamp() == expected else { throw ComparisonCopyError.sourceChanged }
                let to = try parent(of: parts, root: toRoot, expected: &targets, create: true)
                func validate() throws {
                    if token.isCancelled { throw CancellationError() }
                    let currentFrom = try parent(of: parts, root: root(source), expected: &sources, create: false)
                    let currentTo = try parent(of: parts, root: root(target), expected: &targets, create: false)
                    var info = stat()
                    guard try currentTo.stamp().sameObject(to.stamp()) else { throw ComparisonCopyError.parentChanged }
                    guard fstatat(currentFrom.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                          ComparisonStamp(info) == expected else { throw ComparisonCopyError.sourceChanged }
                }
                if expected.kind == S_IFDIR {
                    try validate()
                    guard mkdirat(to.fd, name, 0o755) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                } else {
                    var info = stat()
                    if fstatat(to.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { throw POSIXError(.EEXIST) }
                    guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                    let temporary = ".LeafFiles-copy-" + UUID().uuidString
                    let output = try CopyDescriptor(openat(to.fd, temporary, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC, 0o600))
                    defer { unlinkat(to.fd, temporary, 0) }
                    var last = Date.distantPast
                    let baseline = update
                    try FileTransferService.copyFile(from: input.fd, to: output.fd, token: token) { bytes, _ in
                        guard Date().timeIntervalSince(last) >= 0.1 else { return }
                        var p = baseline
                        p.completedBytes += bytes
                        progress(p)
                        last = Date()
                    }
                    try validate()
                    guard renameatx_np(to.fd, temporary, to.fd, name, UInt32(RENAME_EXCL)) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                }
                completed.insert(row.path)
                outcome.completed.append(target.url.appendingPathComponent(row.path))
                update.completed += 1
                update.completedBytes += size(row)
                progress(update)
            } catch {
                if token.isCancelled { break }
                if (error as? POSIXError)?.code == .EEXIST { outcome.conflicts.append(row.path) }
                else { outcome.failures.append(row.path + " · " + error.localizedDescription) }
            }
        }
        outcome.cancelled = token.isCancelled
        outcome.retryURLs = items.filter { !completed.contains($0.path) }.map { source.url.appendingPathComponent($0.path) }
        outcome.createdParents = targets.filter { targetParents[$0.key] == nil }
        return outcome
    }
}
