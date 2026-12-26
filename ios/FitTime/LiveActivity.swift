import Foundation
import ActivityKit
import UIKit

/// 开始 / 更新 / 结束锁屏和灵动岛上的实时活动（只开一个）。网页有变化才发过来（App 在前台时）；
/// 锁屏 / 小组件上点了按钮时 App 在后台自己算好再更新（set，等它做完）
enum LiveActivity {
    /// 开不起来时告诉用户为什么（每次打开 App 只说一次）：系统设置里关了，或者苹果给的错误
    static var onFail: ((String) -> Void)?
    private static var told = false

    static func apply(_ s: FitTimeAttributes.ContentState?) { _ = enqueue(s) }

    /// 2.51 一个接一个地更新：以前两次同时更新会一起看到「还没有」、开出两个，或者旧的后到、锁屏上停在旧状态
    private static let lock = NSLock()
    private static var last: Task<Void, Never>?
    private static func enqueue(_ s: FitTimeAttributes.ContentState?) -> Task<Void, Never> {
        lock.lock(); defer { lock.unlock() }
        let prev = last
        let t = Task { await prev?.value; await setNow(s) }
        last = t
        return t
    }
    static func set(_ s: FitTimeAttributes.ContentState?) async { await enqueue(s).value }

    private static func setNow(_ s: FitTimeAttributes.ContentState?) async {
        let running = Activity<FitTimeAttributes>.activities
        guard let s = s else {
            for a in running { await a.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let content = ActivityContent(state: s, staleDate: s.staleDate)
        if let a = running.first {
            let old = a.content // 2.28 看起来没变就不更新（省电）
            if !(old.state.near(s) && Self.close(old.staleDate, content.staleDate)) { await a.update(content) }
            for extra in running.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
        } else if !ActivityAuthorizationInfo().areActivitiesEnabled {
            fail("系统设置里 FitTime 的「实时活动」关着：设置 → FitTime → 实时活动 打开")
        } else {
            do { _ = try Activity.request(attributes: FitTimeAttributes(), content: content, pushType: nil); failed = false }
            catch { fail("系统没让开：\(error.localizedDescription)（\(String(describing: error))）") }
        }
    }

    @MainActor private static func tell(_ m: String) {
        guard !told else { return }
        told = true; onFail?(m)
    }
    private static func close(_ a: Date?, _ b: Date?) -> Bool { a == nil || b == nil ? a == b : abs(a!.timeIntervalSince(b!)) <= 1.5 }

    /// 上次没开起来（多半是 App 在后台，系统不让开）
    private(set) static var failed = false
    /// 2.28 在后台没开起来：先不说，等打开 App 再试一次（retry），还不行才弹提示。以前后来开成了也弹「没开起来」
    private static func fail(_ m: String) {
        failed = true
        Task { @MainActor in if tells(UIApplication.shared.applicationState) { tell(m) } }
    }
    static func tells(_ s: UIApplication.State) -> Bool { s == .active }
    @MainActor static func retry(_ s: FitTimeAttributes.ContentState?) {
        guard failed, let s = s else { return }
        failed = false; apply(s)
    }
}
