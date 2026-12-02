import Foundation
import Darwin

struct ComparisonStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let kind: mode_t
    let size: Int64
    let modified: timespec
    let changed: timespec

    init(_ value: stat) {
        device = value.st_dev
        inode = value.st_ino
        kind = value.st_mode & S_IFMT
        size = value.st_size
        modified = value.st_mtimespec
        changed = value.st_ctimespec
    }
    init?(at url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        self.init(info)
    }
    func sameObject(_ other: Self) -> Bool { device == other.device && inode == other.inode && kind == other.kind }
    func sameTime(_ other: Self) -> Bool { modified.tv_sec == other.modified.tv_sec && modified.tv_nsec == other.modified.tv_nsec }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sameObject(rhs) && lhs.size == rhs.size && lhs.sameTime(rhs)
            && lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
    }
}

enum ComparisonStatus: CaseIterable {
    case leftOnly, rightOnly, changed, metadataEqual, directories, typeConflict, unavailable, contentEqual, contentDifferent
    var title: String {
        switch self {
        case .leftOnly: return L("compare.leftOnly", "仅第一栏有")
        case .rightOnly: return L("compare.rightOnly", "仅第二栏有")
        case .changed: return L("compare.changed", "大小或时间不同")
        case .metadataEqual: return L("compare.metadata", "大小和时间一致")
        case .directories: return L("compare.directories", "两侧均有此目录")
        case .typeConflict: return L("compare.conflict", "名称或类型冲突")
        case .unavailable: return L("compare.unknown", "无法核对")
        case .contentEqual: return L("compare.equal", "内容一致")
        case .contentDifferent: return L("compare.different", "内容不同")
        }
    }
}

struct ComparisonRow: Identifiable {
    let path: String
    var left: ComparisonStamp?
    var right: ComparisonStamp?
    var status: ComparisonStatus
    var detail = ""
    var emptyDirectory = false
    var id: String { path }
    var canVerify: Bool { left?.kind == S_IFREG && right?.kind == S_IFREG && status != .typeConflict && status != .unavailable }
    func canCopy(reverse: Bool) -> Bool {
        status == (reverse ? .rightOnly : .leftOnly) && ((reverse ? right : left)?.kind == S_IFREG || emptyDirectory)
    }
}

struct FolderComparison {
    let left: WorkflowDirectory
    let right: WorkflowDirectory
    var rows: [ComparisonRow]

    var distinctTrees: Bool {
        func contains(_ ancestor: WorkflowDirectory, _ child: WorkflowDirectory) -> Bool {
            var url = child.url
            while true {
                if let stamp = ComparisonStamp(at: url), stamp.device == ancestor.device && stamp.inode == ancestor.inode { return true }
                if url.path == "/" { return false }
                url.deleteLastPathComponent()
            }
        }
        return !contains(left, right) && !contains(right, left)
    }

    static func local(_ url: URL) -> Bool {
        url.isFileURL && (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
    }
    private static func names(_ folder: URL?, showHidden: Bool) throws -> [String] {
        guard let folder else { return [] }
        guard let before = ComparisonStamp(at: folder), before.kind == S_IFDIR else { throw CocoaError(.fileReadUnknown) }
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                              options: showHidden ? [] : [.skipsHiddenFiles])
        guard before == ComparisonStamp(at: folder) else { throw CocoaError(.fileReadUnknown) }
        return urls.map(\.lastPathComponent)
    }

    static func scan(left: WorkflowDirectory, right: WorkflowDirectory, showHidden: Bool, token: ScanCancellation,
                     publish: ([ComparisonRow]) -> Void = { _ in }) throws -> Self {
        guard left.available, right.available, local(left.url), local(right.url) else { throw CocoaError(.fileReadNoSuchFile) }
        let sensitive = [left.url, right.url].allSatisfy {
            (try? $0.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) == true
        }
        func key(_ name: String) -> String {
            let normalized = name.precomposedStringWithCanonicalMapping
            return sensitive ? normalized : normalized.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        }
        var rows: [ComparisonRow] = []
        var sent = 0, lastPublish = Date.distantPast
        var stack: [(String, URL?, URL?, ComparisonStamp?, ComparisonStamp?)] =
            [("", left.url, right.url, ComparisonStamp(at: left.url), ComparisonStamp(at: right.url))]
        while let (path, a, b, aStamp, bStamp) = stack.popLast() {
            if token.isCancelled { throw CancellationError() }
            var row = ComparisonRow(path: path, left: aStamp, right: bStamp,
                                    status: a == nil ? .rightOnly : b == nil ? .leftOnly : .directories)
            do {
                if let a, aStamp != ComparisonStamp(at: a) || aStamp == nil { throw CocoaError(.fileReadUnknown) }
                if let b, bStamp != ComparisonStamp(at: b) || bStamp == nil { throw CocoaError(.fileReadUnknown) }
                let stamps = [aStamp, bStamp].compactMap { $0 }
                if stamps.contains(where: { $0.kind != S_IFDIR && $0.kind != S_IFREG }) {
                    row.status = .unavailable
                    row.detail = L("compare.special", "已跳过符号链接或特殊文件")
                } else if aStamp?.device != nil && aStamp?.device != left.device || bStamp?.device != nil && bStamp?.device != right.device {
                    row.status = .unavailable
                    row.detail = L("compare.mount", "已跳过嵌套挂载的卷")
                } else if let aStamp, let bStamp, aStamp.kind != bStamp.kind {
                    row.status = .typeConflict
                } else if stamps.first?.kind == S_IFDIR {
                    let folders = [a,b].compactMap { $0 }
                    if try folders.contains(where: { try $0.resourceValues(forKeys: [.isPackageKey]).isPackage == true }) {
                        row.status = .unavailable
                        row.detail = L("compare.package", "已跳过文件包")
                    } else {
                        let lhs = Dictionary(grouping: try names(a, showHidden: showHidden), by: key)
                        let rhs = Dictionary(grouping: try names(b, showHidden: showHidden), by: key)
                        row.emptyDirectory = lhs.isEmpty && rhs.isEmpty
                        for k in Set(lhs.keys).union(rhs.keys).sorted().reversed() {
                            if token.isCancelled { throw CancellationError() }
                            let l = lhs[k] ?? [], r = rhs[k] ?? []
                            let name = (l.first ?? r.first)!
                            let relative = path.isEmpty ? name : path + "/" + name
                            if l.count > 1 || r.count > 1 || (l.first != nil && r.first != nil && Array(l[0].utf8) != Array(r[0].utf8)) {
                                rows.append(ComparisonRow(path: relative, status: .typeConflict, detail: (l + r).joined(separator: " / ")))
                                continue
                            }
                            let lu = l.first.flatMap { a?.appendingPathComponent($0) }
                            let ru = r.first.flatMap { b?.appendingPathComponent($0) }
                            stack.append((relative, lu, ru, lu.flatMap(ComparisonStamp.init(at:)), ru.flatMap(ComparisonStamp.init(at:))))
                        }
                    }
                } else if let aStamp, let bStamp {
                    row.status = aStamp.size == bStamp.size && aStamp.sameTime(bStamp) ? .metadataEqual : .changed
                }
            } catch is CancellationError { throw CancellationError() }
            catch { row.status = .unavailable; row.detail = error.localizedDescription }
            if !path.isEmpty || row.status == .unavailable { rows.append(row) }
            if rows.count > sent && Date().timeIntervalSince(lastPublish) > 0.15 {
                publish(Array(rows[sent...])); sent = rows.count; lastPublish = Date()
            }
        }
        guard left.available, right.available else { throw CocoaError(.fileReadNoSuchFile) }
        if sent < rows.count { publish(Array(rows[sent...])) }
        return Self(left: left, right: right, rows: rows)
    }

    func verify(_ row: ComparisonRow, token: ScanCancellation) throws -> ComparisonStatus {
        guard row.canVerify, left.available, right.available else { throw CocoaError(.fileReadUnknown) }
        let a = left.url.appendingPathComponent(row.path), b = right.url.appendingPathComponent(row.path)
        func readFile(_ url: URL, _ expected: ComparisonStamp?) throws -> FileHandle {
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            guard fstat(fd, &info) == 0, ComparisonStamp(info) == expected else { throw CocoaError(.fileReadUnknown) }
            return handle
        }
        let x = try readFile(a, row.left), y = try readFile(b, row.right)
        var status = ComparisonStatus.contentEqual
        while true {
            if token.isCancelled { throw CancellationError() }
            let chunk = try x.read(upToCount: 262144) ?? Data()
            if try chunk != (y.read(upToCount: 262144) ?? Data()) { status = .contentDifferent; break }
            if chunk.isEmpty { break }
        }
        guard ComparisonStamp(at: a) == row.left, ComparisonStamp(at: b) == row.right else { throw CocoaError(.fileReadUnknown) }
        return status
    }
}
