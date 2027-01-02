import Combine
import Foundation

struct LocalFileTransfer {
    var urls: [URL]
    let destination: URL
    let mode: FSEngine.TransferMode
    var shelf: [FileShelfEntry]?
    var clipboardGeneration: Int?
    var shelfDestination: WorkflowDirectory?
    var resolveMoveConflict: FileTransferService.MoveConflictResolver?

    func run(token: ScanCancellation, progress: @escaping (FileTransferProgress) -> Void) -> FileTransferOutcome {
        var items: [FileItem] = [], missing: [URL] = []
        for url in urls {
            if token.isCancelled { break }
            if let item = FileItem(url: url, resourceKeys: FileSystemService.resourceKeys, showHidden: true) { items.append(item) }
            else { missing.append(url) }
        }
        let references = shelf.map { Dictionary($0.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
        var result = FileTransferService.transfer(items, to: destination, mode: mode, token: token,
            shelfDestination: shelfDestination, resolveMoveConflict: resolveMoveConflict, checkSource: { file in
            guard let references else { return true }
            return references[file.url.standardizedFileURL.path]?.isCurrent == true
        }, onProgress: progress)
        result.failures += missing.map { L("operation.sourceMissing", "源文件不存在或不可读取：%@", $0.path) }
        let identified = Set(items.map(\.id))
        result.retryURLs += urls.filter { !identified.contains(FileItem.canonicalID(for: $0)) }
        result.clipboardGeneration = clipboardGeneration
        return result
    }
}

enum TransferWork {
    case files(LocalFileTransfer)
    case missing(ComparisonCopy)

    var urls: [URL] {
        switch self { case .files(let f): return f.urls; case .missing(let f): return f.urls }
    }
    var destination: URL {
        switch self { case .files(let f): return f.destination; case .missing(let f): return f.target.url }
    }
    var moving: Bool { if case .files(let f) = self { return f.mode == .move }; return false }
    var title: String {
        if case .missing = self { return L("compare.copy", "补拷缺失项") }
        return moving ? L("transfer.move", "移动文件") : L("action.copy", "复制")
    }
    func run(token: ScanCancellation, progress: @escaping (FileTransferProgress) -> Void) -> FileTransferOutcome {
        switch self {
        case .files(let f): return f.run(token: token, progress: progress)
        case .missing(let f): return f.run(token: token, progress: progress)
        }
    }
    func remaining(_ result: FileTransferOutcome) -> Self? {
        let pending = Set(result.retryURLs.map { $0.standardizedFileURL.path })
        guard !pending.isEmpty else { return nil }
        switch self {
        case .files(var f):
            f.urls = f.urls.filter { pending.contains($0.standardizedFileURL.path) }
            f.shelf = f.shelf?.filter { pending.contains($0.path) }
            return f.urls.isEmpty ? nil : .files(f)
        case .missing(var f):
            f.items = f.items.filter { pending.contains(f.source.url.appendingPathComponent($0.path).path) }
            f.targetParents.merge(result.createdParents) { first, _ in first }
            return f.items.isEmpty ? nil : .missing(f)
        }
    }
}

@MainActor
final class TransferJob: ObservableObject, Identifiable {
    let id = UUID()
    let work: TransferWork
    private let sourceDirectories: Set<URL>
    let token = ScanCancellation()
    let clipboard: FileClipboard?
    @Published var started = false
    @Published var progress: FileTransferProgress
    @Published var outcome: FileTransferOutcome?
    @Published var retried = false
    var onProgress: ((FileTransferProgress) -> Void)?
    var onFinish: ((FileTransferOutcome) -> Void)?
    init(_ work: TransferWork, clipboard: FileClipboard?) {
        self.work = work
        self.clipboard = clipboard
        switch work {
        case .files(let files): sourceDirectories = Set(files.urls.map { $0.deletingLastPathComponent().standardizedFileURL })
        case .missing(let comparison): sourceDirectories = [comparison.source.url]
        }
        progress = FileTransferProgress(total: work.urls.count, isMoving: work.moving)
    }

    var routeDescription: String {
        let source = sourceDirectories.count == 1 ? sourceDirectories.first.map(FileSystemService.abbreviate) ?? ""
            : L("transfer.sourceFolders", "%d 个来源文件夹", sourceDirectories.count)
        return source + " → " + FileSystemService.abbreviate(work.destination)
    }
}

@MainActor
final class LocalTransferCenter: ObservableObject {
    static let shared = LocalTransferCenter()
    @Published private(set) var jobs: [TransferJob] = []
    private var active: TransferJob?
    var whenIdle: (() -> Void)?
    var busy: Bool { jobs.contains { $0.outcome == nil } }

    @discardableResult
    func submit(_ work: TransferWork, clipboard: FileClipboard? = nil,
                onProgress: ((FileTransferProgress) -> Void)? = nil,
                onFinish: ((FileTransferOutcome) -> Void)? = nil) -> TransferJob {
        let job = TransferJob(work, clipboard: clipboard)
        job.onProgress = onProgress
        job.onFinish = onFinish
        jobs.append(job)
        startNext()
        return job
    }
    private func startNext() {
        guard active == nil else { return }
        guard let job = jobs.first(where: { $0.outcome == nil }) else {
            let callback = whenIdle
            whenIdle = nil
            callback?()
            return
        }
        active = job
        job.started = true
        let token = job.token, work = job.work
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                work.run(token: token) { progress in
                    Task { @MainActor in
                        guard job.outcome == nil else { return }
                        job.progress = progress
                        job.onProgress?(progress)
                    }
                }
            }.value
            finish(job, result)
            active = nil
            startNext()
        }
    }

    private func finish(_ job: TransferJob, _ result: FileTransferOutcome) {
        var result = result
        result.jobID = job.id
        if case .files(let request) = job.work {
            FileOperationHistory.shared.record(title: L("action.moved", "移动"), moves: result.moves)
            if request.mode == .move, !result.cancelled, result.failures.isEmpty, let generation = request.clipboardGeneration {
                job.clipboard?.clear(ifGeneration: generation)
            }
            if let shelf = request.shelf {
                if let directory = request.shelfDestination { FileShelfDestinations.shared.record(directory, outcome: result) }
                let moved = Set(result.moves.map { $0.original.standardizedFileURL.path })
                FileShelfStore.shared.remove(Set(shelf.filter { moved.contains($0.id) }))
                FileShelfStore.shared.refresh()
            }
        }
        job.outcome = result
        job.onFinish?(result)
        job.onProgress = nil
        job.onFinish = nil
        objectWillChange.send()
        NotificationCenter.default.post(name: .winFileFilesChanged, object: nil)
    }

    func cancel(_ job: TransferJob) {
        guard job.outcome == nil else { return }
        job.token.cancel()
        if !job.started {
            finish(job, FileTransferOutcome(cancelled: true, retryURLs: job.work.urls, destination: job.work.destination, isMoving: job.work.moving))
        }
    }
    @discardableResult
    func retry(_ job: TransferJob, onProgress: ((FileTransferProgress) -> Void)? = nil,
               onFinish: ((FileTransferOutcome) -> Void)? = nil) -> TransferJob? {
        guard !job.retried, let result = job.outcome, let work = job.work.remaining(result) else { return nil }
        job.retried = true
        return submit(work, clipboard: job.clipboard, onProgress: onProgress, onFinish: onFinish)
    }
    func clearFinished() { jobs.removeAll { $0.outcome != nil } }
}
