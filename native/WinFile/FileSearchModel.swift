import Combine
import Foundation

private extension FileScanReport {
    /// Keep the latest copy of a match when a larger scan revisits a previously visible path.
    func retainingMatches(from previous: Self) -> Self {
        guard !previous.items.isEmpty else { return self }
        var combined = self
        let latest = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let visible = Set(previous.items.map(\.id))
        combined.items = previous.items.map { latest[$0.id] ?? $0 }
        combined.items.append(contentsOf: items.filter { !visible.contains($0.id) })
        for item in previous.items where latest[item.id] == nil {
            combined.excerpts[item.id] = previous.excerpts[item.id]
            if previous.imageTextMatches.contains(item.id) { combined.imageTextMatches.insert(item.id) }
        }
        return combined
    }
}

struct FileSearchRequest: Codable, Equatable {
    var root: URL
    var query: String
    var criteria = FileSearchCriteria()
    var recursive = true
    var showHidden = false
    var includeText = false
    var includeImageText = false

    var isValid: Bool {
        root.isFileURL && criteria.isValid
            && (!query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || criteria.isActive)
    }
}

/// The search sheet owns its scan: navigating or closing it never changes a browser tab's search state.
@MainActor
final class FileSearchModel: ObservableObject {
    @Published private(set) var report = FileScanReport() {
        didSet { sortedCache = nil }
    }
    @Published private(set) var isSearching = false
    @Published private(set) var visited = 0
    @Published private(set) var request: FileSearchRequest?
    @Published private(set) var error: String?
    private var cancellation: ScanCancellation?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var resultLimit = 400
    private var entryLimit = 100_000
    private var sortedCache: (field: SortField, ascending: Bool, foldersFirst: Bool, items: [FileItem])?

    func sortedItems(by field: SortField, ascending: Bool, foldersFirst: Bool) -> [FileItem] {
        if let cached = sortedCache, cached.field == field, cached.ascending == ascending,
           cached.foldersFirst == foldersFirst { return cached.items }
        let items = FileSystemService.sort(report.items, field: field, ascending: ascending, foldersFirst: foldersFirst)
        sortedCache = (field, ascending, foldersFirst, items)
        return items
    }

    var canExpand: Bool {
        !isSearching && ((report.limitReached && resultLimit < 5_000)
            || (report.visitLimitReached && entryLimit < 1_000_000) || report.cancelled)
    }

    func search(_ request: FileSearchRequest, expanding: Bool = false) {
        guard request.isValid else { return }
        cancellation?.cancel(); task?.cancel()
        let id = UUID(); generation = id
        self.request = request
        if !expanding { resultLimit = 400; entryLimit = 100_000 }
        error = nil
        if !expanding { report = FileScanReport() }
        visited = 0; isSearching = true
        let token = ScanCancellation(); cancellation = token
        let limit = resultLimit, budget = entryLimit
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                FileSystemService.searchReport(under: request.root,
                    matching: request.query.trimmingCharacters(in: .whitespacesAndNewlines),
                    limit: limit, entryLimit: budget, showHidden: request.showHidden,
                    criteria: request.criteria, recursive: request.recursive, includeText: request.includeText, includeImageText: request.includeImageText,
                    progress: { count in
                        Task { @MainActor [weak self] in
                            guard let self, self.generation == id, self.isSearching else { return }
                            self.visited = max(self.visited, count)
                        }
                    }, partial: { matches in
                        Task { @MainActor [weak self] in
                            guard let self, self.generation == id, self.isSearching else { return }
                            self.visited = max(self.visited, matches.visited)
                            self.report = matches.retainingMatches(from: self.report)
                        }
                    }, cancelled: { token.isCancelled })
            }.value
            guard let self, self.generation == id, !Task.isCancelled else { return }
            self.report = expanding && result.cancelled ? result.retainingMatches(from: self.report) : result
            self.visited = result.visited; self.isSearching = false
            if result.inaccessibleCount > 0 {
                self.error = L("search.unreadable", "%d 个位置无法读取，结果可能不完整。", result.inaccessibleCount)
            }
            self.task = nil; self.cancellation = nil
        }
    }

    func expand() {
        guard canExpand, let request else { return }
        if report.limitReached { resultLimit = min(5_000, resultLimit * 2) }
        if report.visitLimitReached { entryLimit = min(1_000_000, entryLimit * 2) }
        search(request, expanding: true)
    }

    /// A stopped scan returns the matches collected so far; dismissal discards all pending callbacks.
    func stop() { cancellation?.cancel() }
    func close() {
        generation = UUID(); cancellation?.cancel(); task?.cancel(); task = nil
        cancellation = nil; isSearching = false
    }
    func resetResults() {
        close()
        report = FileScanReport()
        request = nil
        error = nil
        visited = 0
    }

    deinit { cancellation?.cancel(); task?.cancel() }
}
