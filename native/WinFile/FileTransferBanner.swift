import SwiftUI

struct FileTransferBanner: View {
    @ObservedObject var job: TransferJob
    let cancel: () -> Void
    var body: some View {
        let progress = job.progress
        HStack(spacing: 12) {
            if let total = progress.totalBytes {
                ProgressView(value: Double(min(progress.completedBytes, total)), total: Double(max(total, 1))).frame(width: 110)
            } else { ProgressView().controlSize(.small) }
            VStack(alignment: .leading, spacing: 2) {
                Text(job.started ? job.work.title : L("transfer.waitingFor", "等待%@ · %d 项", job.work.title, progress.total))
                    .font(.callout.weight(.semibold))
                Text(job.routeDescription).font(.caption).lineLimit(1).truncationMode(.middle).leafHelp(job.routeDescription)
                if job.started {
                    Text(L("operation.progress", "已完成 %d / %d 项：%@", progress.completed, progress.total, progress.currentName))
                        .font(.caption).lineLimit(1)
                    Text(progress.totalBytes.map { L("operation.bytes", "%@ / %@", FileItem.formatSize(progress.completedBytes), FileItem.formatSize($0)) }
                         ?? L("operation.calculating", "正在统计文件大小…"))
                        .font(.caption).monospacedDigit()
                }
            }
            Spacer()
            Button(L("button.cancel", "取消"), action: cancel)
                .leafHelp(L("operation.cancelStreaming", "复制可在传输中取消；移动在当前项目完成后停止，已完成项目会保留。"))
        }.padding(10).background(.regularMaterial)
    }
}
