import SwiftUI

struct WorkspaceRepairSheet: View {
    @State var pair: SavedPanePair
    let openPair: (SavedPanePair) -> Void
    @State private var choosingSecond: Bool?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(pair.name).font(.title2.bold())
            ForEach([false, true], id: \.self) { second in
                let ref = second ? pair.second : pair.first
                VStack(alignment: .leading) {
                    Text(second ? L("workspace.second", "第二栏") : L("workspace.first", "第一栏")).font(.headline)
                    Text(ref.path).textSelection(.enabled)
                    if !ref.available { Text(L("workspace.offline", "目录离线、已移动或已被替换")).foregroundStyle(.secondary) }
                    Button(L("workspace.relink", "重新选择目录")) { choosingSecond = second }
                }
            }
            HStack {
                Button(L("button.cancel", "取消")) { dismiss() }
                Spacer()
                Button(L("action.open", "打开")) {
                    SavedWorkflows.shared.save(pair)
                    dismiss()
                    openPair(pair)
                }.disabled(!pair.first.available || !pair.second.available)
            }
        }.padding(18).frame(minWidth: 440)
        .sheet(isPresented: Binding(get: { choosingSecond != nil }, set: { if !$0 { choosingSecond = nil } })) {
            FolderPickerSheet(initialDirectory: nil, title: L("workspace.relink", "重新选择目录")) { url in
                guard FolderComparison.local(url), let ref = WorkflowDirectory(url) else { return L("workspace.offline", "目录离线、已移动或已被替换") }
                if choosingSecond == true { pair.second = ref } else { pair.first = ref }
                return nil
            }
        }
    }
}
