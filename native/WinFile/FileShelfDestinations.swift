import Combine
import Foundation

struct ShelfDestinationUnavailable: LocalizedError {
    let path: String
    var errorDescription: String? {
        L("shelf.destinationUnavailable", "目标文件夹已离线、移动或被替换。请重新连接或另选文件夹。\n%@", path)
    }
}

@MainActor
final class FileShelfDestinations: ObservableObject {
    static let shared = FileShelfDestinations()
    static let limit = 5
    private static let key = "FileShelf.Destinations.v1"
    private let defaults: UserDefaults
    @Published private(set) var directories: [WorkflowDirectory]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([WorkflowDirectory].self, from: $0) } ?? []
        directories = Array(saved.prefix(Self.limit))
    }

    func record(_ directory: WorkflowDirectory, outcome: FileTransferOutcome) {
        guard !outcome.completed.isEmpty, !outcome.cancelled, outcome.failures.isEmpty, outcome.conflicts.isEmpty,
              outcome.retryURLs.isEmpty, directory.available else { return }
        directories = [directory] + directories.filter { $0.path != directory.path }.prefix(Self.limit - 1)
        defaults.set(try? JSONEncoder().encode(directories), forKey: Self.key)
    }

    /// Both shelf surfaces submit the same identity-checked request, including when no browser window is open.
    @discardableResult
    static func send(_ entries: [FileShelfEntry], to target: WorkflowDirectory, mode: FSEngine.TransferMode,
                     model: BrowserModel? = nil) -> String? {
        let store = FileShelfStore.shared
        guard target.available else { return ShelfDestinationUnavailable(path: target.path).localizedDescription }
        let queued = Set(store.entries)
        guard !entries.isEmpty, entries.allSatisfy({ queued.contains($0) && !store.unavailable.contains($0.id) }) else {
            return L("shelf.unavailable", "源已移动、被替换或暂时无法访问")
        }
        let request = LocalFileTransfer(urls: entries.map(\.url), destination: target.url, mode: mode, shelf: entries,
                                        shelfDestination: target)
        if let model {
            guard model.canMutateFiles else { return L("shelf.transferBusy", "请等待当前文件操作完成。") }
            store.message = nil
            model.observeShelfTransfer(request)
        } else {
            store.message = mode == .copy
                ? L("shelf.copyQueued", "已将 %d 项加入复制队列，目标为 %@", entries.count, target.path)
                : L("shelf.moveQueued", "已将 %d 项加入移动队列，目标为 %@", entries.count, target.path)
            LocalTransferCenter.shared.submit(.files(request), onFinish: { outcome in
                store.message = [outcome.summary, target.path, outcome.failures.first].compactMap { $0 }.joined(separator: " · ")
            })
        }
        return nil
    }
}
