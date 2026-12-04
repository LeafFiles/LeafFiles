import SwiftUI

@MainActor
private final class ComparisonModel: ObservableObject {
    @Published var rows: [ComparisonRow] = []
    @Published var snapshot: FolderComparison?
    @Published var busy = false
    @Published var message: String?
    private var token: ScanCancellation?
    func stop() { token?.cancel() }
    func close() { stop(); token = nil }

    func scan(_ left: WorkflowDirectory, _ right: WorkflowDirectory, hidden: Bool) {
        stop()
        let current = ScanCancellation()
        token = current
        rows = []; snapshot = nil; message = nil; busy = true
        Task {
            do {
                let found = try await Task.detached(priority: .userInitiated) {
                    try FolderComparison.scan(left: left, right: right, showHidden: hidden, token: current) { batch in
                        Task { @MainActor [weak self] in
                            guard let self, self.token === current, self.busy, !current.isCancelled else { return }
                            self.rows.append(contentsOf: batch)
                        }
                    }
                }.value
                guard token === current, !current.isCancelled else { throw CancellationError() }
                snapshot = found
                rows = found.rows
            } catch {
                guard token === current else { return }
                message = current.isCancelled ? L("compare.stopped", "比较已停止，可重新扫描") : error.localizedDescription
            }
            busy = false
            token = nil
        }
    }

    func verify(_ ids: Set<String>) {
        guard let snapshot, !busy else { return }
        let current = ScanCancellation()
        token = current; busy = true; message = nil
        Task {
            let updates = await Task.detached(priority: .userInitiated) {
                var result: [String: ComparisonRow] = [:]
                for var row in snapshot.rows where ids.contains(row.id) && row.canVerify {
                    if current.isCancelled { break }
                    do { row.status = try snapshot.verify(row, token: current) }
                    catch is CancellationError { break }
                    catch { row.status = .unavailable; row.detail = error.localizedDescription }
                    result[row.id] = row
                }
                return result
            }.value
            guard token === current else { return }
            rows = snapshot.rows.map { updates[$0.id] ?? $0 }
            self.snapshot?.rows = rows
            busy = false
            if current.isCancelled { message = L("compare.stopped", "比较已停止，可重新扫描") }
            token = nil
        }
    }
}

struct ComparisonSheet: View {
    let left: WorkflowDirectory
    let right: WorkflowDirectory
    @StateObject private var model = ComparisonModel()
    @Environment(\.dismiss) private var dismiss
    @State private var hidden = false
    @State private var reverse = false
    @State private var filter: ComparisonStatus?
    @State private var differencesOnly = true
    @State private var chosen = Set<String>()
    @State private var preview: ComparisonCopy?
    @State private var job: TransferJob?
    private var visible: [ComparisonRow] {
        if let filter { return model.rows.filter { $0.status == filter } }
        if differencesOnly { return model.rows.filter { ![.metadataEqual, .contentEqual, .directories].contains($0.status) } }
        return model.rows
    }
    private var source: WorkflowDirectory { reverse ? right : left }
    private var destination: WorkflowDirectory { reverse ? left : right }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("compare.title", "比较两栏")).font(.title2.bold())
                Spacer()
                Button(L("button.close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(L("workspace.first", "第一栏") + " · " + left.path + "\n" + L("workspace.second", "第二栏") + " · " + right.path)
                .font(.callout).textSelection(.enabled)
            HStack {
                Toggle(L("compare.hidden", "包括隐藏项"), isOn: $hidden)
                    .onChange(of: hidden) { _ in scan() }
                Menu(filter?.title ?? (differencesOnly ? L("compare.diffs", "仅看差异") : L("compare.all", "所有项目"))) {
                    Button(L("compare.diffs", "仅看差异")) { filter = nil; differencesOnly = true; chosen.removeAll() }
                    Button(L("compare.all", "所有项目")) { filter = nil; differencesOnly = false; chosen.removeAll() }
                    Divider()
                    ForEach(ComparisonStatus.allCases, id: \.self) { status in
                        Button(status.title) { filter = status; chosen.removeAll() }
                    }
                }.fixedSize()
                Spacer()
                if model.busy {
                    ProgressView().controlSize(.small)
                    Button(L("compare.stop", "停止比较")) { model.stop() }
                } else { Button(L("compare.rescan", "重新比较")) { scan() } }
            }
            if let message = model.message { Text(message).foregroundStyle(.secondary) }
            List(visible) { row in
                HStack {
                    Toggle("", isOn: Binding(get: { chosen.contains(row.id) }, set: { checked in
                        if checked { chosen.insert(row.id) } else { chosen.remove(row.id) }
                    })).labelsHidden().toggleStyle(.checkbox)
                        .disabled(model.busy || model.snapshot == nil || !(row.canVerify || row.canCopy(reverse: reverse)))
                    Text(row.path.isEmpty ? "/" : row.path).lineLimit(1).truncationMode(.middle).leafHelp(row.path)
                    Spacer()
                    Text(row.status.title).foregroundStyle(.secondary)
                    if !row.detail.isEmpty { Image(systemName: "info.circle").leafHelp(row.detail).accessibilityLabel(row.detail) }
                }
            }
            HStack {
                Button(L("compare.selectMissing", "选中可补拷项")) {
                    chosen = Set(visible.filter { $0.canCopy(reverse: reverse) }.map(\.id))
                }
                .accessibilityIdentifier("compare.selectMissing")
                Button(L("compare.verify", "核对所选文件内容")) { model.verify(chosen) }
                    .disabled(!model.rows.contains { chosen.contains($0.id) && $0.canVerify })
                Spacer()
                Text(L("compare.count", "%d 项", visible.count))
            }.disabled(model.busy || model.snapshot == nil)
            Divider()
            HStack {
                Text(source.path + " → " + destination.path).lineLimit(1).truncationMode(.middle)
                    .leafHelp(source.path + " → " + destination.path)
                Button { reverse.toggle(); chosen.removeAll() } label: {
                    Label(L("compare.reverse", "交换方向"), systemImage: "arrow.left.arrow.right")
                }
                Spacer()
                Button(L("compare.preview", "预览补拷")) {
                    if let snapshot = model.snapshot { preview = ComparisonCopy(comparison: snapshot, selected: chosen, reverse: reverse) }
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("compare.preview")
                    .disabled(model.busy || model.snapshot?.distinctTrees != true || !model.rows.contains { chosen.contains($0.id) && $0.canCopy(reverse: reverse) })
            }
            if model.snapshot?.distinctTrees == false { Text(L("compare.overlap", "两个目录相同或相互包含，只能查看差异。")).foregroundStyle(.secondary) }
        }.padding(18).frame(minWidth: 700, minHeight: 490)
        .onAppear { scan() }.onDisappear { model.close() }
        .sheet(isPresented: Binding(get: { preview != nil || job != nil }, set: { showing in
            if !showing { preview = nil; job = nil }
        }), onDismiss: scan) {
            if let job { TransferCenterSheet(focus: job.id) }
            else if let plan = preview {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("compare.preview", "预览补拷")).font(.title2.bold())
                    Text(plan.source.path + " → " + plan.target.path).textSelection(.enabled)
                    Text(L("compare.count", "%d 项", plan.items.count) + " · " + FileItem.formatSize(plan.bytes))
                    List(plan.items) { Text($0.path) }
                    HStack {
                        Button(L("button.cancel", "取消")) { preview = nil }
                        Spacer()
                        Button(L("compare.copy", "补拷缺失项")) {
                            let submitted = LocalTransferCenter.shared.submit(.missing(plan))
                            preview = nil
                            job = submitted
                        }.buttonStyle(.borderedProminent).accessibilityIdentifier("compare.execute")
                    }
                }.padding(18).frame(minWidth: 520, minHeight: 340)
            }
        }
    }

    private func scan() {
        chosen.removeAll()
        model.scan(left, right, hidden: hidden)
    }
}
