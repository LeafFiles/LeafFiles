import SwiftUI

struct TransferCenterButton: View {
    @ObservedObject private var center = LocalTransferCenter.shared
    let open: () -> Void

    var body: some View {
        let count = center.jobs.filter { $0.outcome == nil }.count
        let title = count == 0 ? L("transfer.center", "传输中心")
            : L("transfer.activeCount", "传输中心 · %d 项未完成", count)
        Button(action: open) {
            Label {
                Text(title)
            } icon: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.arrow.down.circle")
                    if count > 0 { Text(String(count)).font(.caption.monospacedDigit()) }
                }
            }
        }
        .leafButtonHelp(title, detail: L("toolbar.transfers.detail", "查看本地文件复制和移动的进度与结果。"))
        .accessibilityIdentifier("transfer.center")
    }
}

struct TransferCenterSheet: View {
    var focus: UUID?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var center = LocalTransferCenter.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("transfer.center", "传输中心")).font(.title2.bold())
                Spacer()
                Button(L("transfer.clear", "清除已结束记录")) { center.clearFinished() }
                    .disabled(!center.jobs.contains { $0.outcome != nil })
                Button(L("button.close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if center.jobs.isEmpty {
                Text(L("transfer.empty", "当前会话没有本地传输记录")).foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    List(Array(center.jobs.reversed())) { job in TransferJobRow(job: job).id(job.id) }
                        .onAppear { if let focus { proxy.scrollTo(focus) } }
                }
            }
        }.padding(18).frame(minWidth: 600, minHeight: 360)
    }
}

private struct TransferJobRow: View {
    @ObservedObject var job: TransferJob
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(job.work.title).font(.headline)
                Spacer()
                if let result = job.outcome {
                    Text(result.summary)
                    if !job.retried && !result.retryURLs.isEmpty {
                        Button(L("transfer.retry", "重试未完成项")) { LocalTransferCenter.shared.retry(job) }
                    }
                } else {
                    Text(job.started ? L("transfer.running", "传输中") : L("transfer.queued", "等待中"))
                    Button(L("button.cancel", "取消")) { LocalTransferCenter.shared.cancel(job) }
                }
            }
            Text(job.routeDescription).foregroundStyle(.secondary).textSelection(.enabled)
                .accessibilityIdentifier("transfer.route")
            if job.started && job.outcome == nil {
                if let total = job.progress.totalBytes, total > 0 {
                    ProgressView(value: Double(min(total, job.progress.completedBytes)), total: Double(total))
                } else { ProgressView().controlSize(.small) }
                Text(job.progress.currentName).lineLimit(1)
            }
            DisclosureGroup(L("transfer.details", "源文件与执行结果"), isExpanded: $expanded) {
                if expanded {
                    VStack(alignment: .leading) {
                        ForEach(Array(job.work.urls.enumerated()), id: \.offset) { _, url in Text(url.path) }
                        if let result = job.outcome {
                            ForEach(result.completed, id: \.path) { url in
                                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                                    Label(url.path, systemImage: "checkmark.circle")
                                }.buttonStyle(.link)
                            }
                            ForEach(result.conflicts, id: \.self) { Text(L("compare.conflict", "名称或类型冲突") + " · " + $0) }
                            ForEach(Array(result.failures.enumerated()), id: \.offset) { _, message in Text(message).foregroundStyle(.red) }
                            ForEach(result.retryURLs, id: \.path) { Text(L("transfer.unfinished", "未完成") + " · " + $0.path) }
                        }
                    }.font(.caption).textSelection(.enabled)
                }
            }
        }.padding(.vertical, 4)
    }
}
