import AppKit
import SwiftUI

/// One operation is shared by the management tab, drawer and notch.
@MainActor
final class FileShelfArchive: ObservableObject {
    static let shared = FileShelfArchive()
    @Published private(set) var busy = false
    @Published private(set) var result: URL?
    private var cancellation: ScanCancellation?

    func start(_ entries: [FileShelfEntry]) {
        guard !busy, !entries.isEmpty else { return }
        busy = true
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.prompt = L("shelf.zip.save", "在此打包")
        picker.title = L("shelf.zip", "打包为 ZIP…")
        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK, let directory = picker.url else { busy = false; return }
        let token = ScanCancellation()
        cancellation = token
        result = nil
        Task {
            defer { busy = false; cancellation = nil }
            let queued = Set(FileShelfStore.shared.entries)
            let available = await Task.detached {
                entries.filter { queued.contains($0) && $0.isCurrent }
            }.value
            guard !token.isCancelled else { return }
            let missing = entries.filter { !available.contains($0) }
            if !missing.isEmpty {
                let alert = NSAlert()
                alert.messageText = L("shelf.zip.unavailable", "以下文件已移出、被替换或无法访问")
                alert.informativeText = missing.map(\.path).joined(separator: "\n")
                alert.addButton(withTitle: L("button.cancel", "取消"))
                if !available.isEmpty { alert.addButton(withTitle: L("shelf.zip.remaining", "仅打包可用文件")) }
                guard alert.runModal() == .alertSecondButtonReturn else { return }
            }
            do {
                let archive = try await Task.detached(priority: .userInitiated) {
                    let urls = available.map(\.url)
                    return try FileShelfEntry.compress(available, to: directory, name: ArchiveService.defaultArchiveName(for: urls),
                                                       cancellation: token)
                }.value
                result = archive
                FileShelfStore.shared.message = L("status.compressed", "已压缩为 %@", archive.lastPathComponent)
            } catch ArchiveError.cancelled {
                FileShelfStore.shared.message = L("archive.compressCancelled", "已停止压缩。")
            } catch {
                FileShelfStore.shared.message = error.localizedDescription
                let alert = NSAlert(error: error)
                alert.runModal()
            }
        }
    }

    func stop() { cancellation?.cancel() }
}

struct FileShelfArchiveActions: View {
    let entries: [FileShelfEntry]
    @ObservedObject private var archive = FileShelfArchive.shared
    var body: some View {
        HStack(spacing: 6) {
            if archive.busy {
                ProgressView().controlSize(.small)
                Button { archive.stop() } label: { Label(L("shelf.zip.stop", "停止打包"), systemImage: "stop.circle") }
                    .fileShelfButtonHelp(L("shelf.zip.stop", "停止打包"))
            } else {
                Button { archive.start(entries) } label: { Label(L("shelf.zip", "打包为 ZIP…"), systemImage: "archivebox") }
                    .disabled(entries.isEmpty)
                    .fileShelfButtonHelp(L("shelf.zip", "打包为 ZIP…"))
                    .accessibilityIdentifier("shelf.zip")
            }
            if let url = archive.result {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                    Label(L("shelf.zip.reveal", "显示压缩包"), systemImage: "magnifyingglass")
                }.fileShelfButtonHelp(L("shelf.zip.reveal", "显示压缩包"))
            }
        }.labelStyle(.iconOnly).buttonStyle(LeafToolbarButtonStyle())
    }
}
