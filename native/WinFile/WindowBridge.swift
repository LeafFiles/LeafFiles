import AppKit

/// 当前窗口的 UI 接口（引用类型，供自动化测试调用；不参与界面逻辑）
@MainActor
final class WindowBridge {
    static let shared = WindowBridge()
    weak var tabManager: TabManager?
    var navigate: ((SidebarSelection) -> Void)?
    var navigationCount = 0
    /// 当前地址栏应显示的位置标识（由界面层计算并登记，用于验证）
    var currentAddressIdentity: String = ""
    /// 各关键视图的求值次数（用于定位"哪一层没有重绘"）
    var pathBarEvaluations = 0

    // MARK: 页签高亮验证
    private var chipActiveThisPass: [Bool] = []
    private var chipPassInProgress = true
    /// 最近一次完整界面重绘中，各页签的高亮状态
    private(set) var lastChipActiveStates: [Bool] = []
    /// 含高亮的重绘次数（用于判断切换后是否发生了重绘）
    private(set) var chipRenderPasses = 0

    /// 内容区当前渲染的视图类型（供自动化验证）
    private(set) var lastContentKind = "-"
    private(set) var contentRenderCount = 0

    /// 各页签在窗口中的位置（供自动化精确点击）
    private(set) var chipFrames: [UUID: CGRect] = [:]
    private(set) var chipOrder: [(id: UUID, title: String)] = []

    func registerChip(id: UUID, title: String) {
        if let index = chipOrder.firstIndex(where: { $0.id == id }) {
            chipOrder[index] = (id, title)
        } else {
            chipOrder.append((id, title))
        }
    }

    func setChipFrame(id: UUID, frame: CGRect) {
        chipFrames[id] = frame
    }

    /// 按顺序返回页签的位置
    func orderedChipFrames() -> [(title: String, frame: CGRect)] {
        chipOrder.compactMap { entry in
            guard let frame = chipFrames[entry.id] else { return nil }
            return (entry.title, frame)
        }
    }

    func recordContentKind(_ kind: String) {
        if lastContentKind != kind {
            TabDiagnostics.shared.record("content", detail: "渲染=\(kind)")
        }
        lastContentKind = kind
        contentRenderCount += 1
    }

    func beginChipPass() {
        chipActiveThisPass = []
        chipPassInProgress = true
    }

    func recordChipActive(_ active: Bool) {
        chipActiveThisPass.append(active)
    }

    /// 一次运行循环后收尾：保存这一轮的高亮状态
    func finishChipPass() {
        guard chipPassInProgress else { return }
        chipPassInProgress = false
        if !chipActiveThisPass.isEmpty {
            lastChipActiveStates = chipActiveThisPass
            chipRenderPasses += 1
        }
    }
    var modelObjectID: String = ""
}
