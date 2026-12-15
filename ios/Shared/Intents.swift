import Foundation
import AppIntents

/// 小组件 / 锁屏按钮按下要做的事：App 启动时设好（AppState.run）。小组件扩展里是空的：
/// LiveActivityIntent 由系统放到 App 的进程里跑（App 没开着也会在后台叫起来，不打开界面）
enum AppActions {
    static var handler: ((String) async -> Bool)?
}

/// 训练按钮：开始训练 / 开始这组 / 换右边 / 记一组，不打开 App（iOS 17 起）
@available(iOS 17.0, *)
struct TrainingActionIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "FitTime 训练按钮"
    static var isDiscoverable = false

    @Parameter(title: "动作") var act: String

    init() { act = "" }
    init(_ act: String) { self.act = act }

    func perform() async throws -> some IntentResult {
        _ = await AppActions.handler?(act)
        return .result()
    }
}
