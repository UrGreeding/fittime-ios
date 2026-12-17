import Foundation
import ActivityKit

/// 开始 / 更新 / 结束锁屏和灵动岛上的实时活动（只开一个）。网页有变化才发过来（App 在前台时）；
/// 锁屏 / 小组件上点了按钮时 App 在后台自己算好再更新（set，等它做完）
enum LiveActivity {
    /// 开不起来时告诉用户为什么（每次打开 App 只说一次）：系统设置里关了，或者苹果给的错误
    static var onFail: ((String) -> Void)?
    private static var told = false

    static func apply(_ s: FitTimeAttributes.ContentState?) { Task { await set(s) } }

    static func set(_ s: FitTimeAttributes.ContentState?) async {
        let running = Activity<FitTimeAttributes>.activities
        guard let s = s else {
            for a in running { await a.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let content = ActivityContent(state: s, staleDate: s.staleDate)
        if let a = running.first {
            await a.update(content)
            for extra in running.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
        } else if !ActivityAuthorizationInfo().areActivitiesEnabled {
            fail("系统设置里 FitTime 的「实时活动」关着：设置 → FitTime → 实时活动 打开")
        } else {
            do { _ = try Activity.request(attributes: FitTimeAttributes(), content: content, pushType: nil) }
            catch { fail("系统没让开：\(error.localizedDescription)（\(String(describing: error))）") }
        }
    }

    @MainActor private static func tell(_ m: String) {
        guard !told else { return }
        told = true; onFail?(m)
    }
    private static func fail(_ m: String) { Task { @MainActor in tell(m) } }
}
