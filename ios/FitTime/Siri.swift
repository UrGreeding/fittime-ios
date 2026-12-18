import Foundation
import AppIntents
import UIKit

// App 2.8：Siri / 快捷指令。「FitTime 开始训练 / 记一组 / 下一步 / 暂停 / 继续 / 还要休息多久」。
// 用的是和控制中心按钮一样的 App Intents（不用 Siri 的特别权限，免费自签也行），在 App 的进程里跑、不打开界面。
// 开始训练 Siri 先问一句，确认了才开始（防误开）；一起练、只看别的设备时只报状态，不操作（和小组件一样）。

/// Siri 说的话（纯逻辑，有单元测试）
enum SiriText {
    /// 「60×8」→「60 公斤 8 次」；「自重70×8」→「自重70 8 次」
    static func spoken(_ tgt: String) -> String {
        let p = tgt.split(separator: "×", omittingEmptySubsequences: false).map(String.init)
        if p.count == 2, Double(p[0]) != nil, Int(p[1]) != nil { return "\(p[0]) 公斤 \(p[1]) 次" }
        var t = tgt.replacingOccurrences(of: "×", with: " ")
        if t.last?.isNumber == true { t += " 次" }
        return t
    }

    static func dur(_ s: Int) -> String { s >= 60 ? (s % 60 == 0 ? "\(s / 60) 分钟" : "\(s / 60) 分 \(s % 60) 秒") : "\(s) 秒" }

    /// 现在的状态：title = 今天的训练日（网页给的标题）
    static func status(_ s: OfflineSession?, title: String = "", restDay: Bool = false, now: Date = Date()) -> String {
        let day = title.isEmpty ? (s?.name ?? "") : title
        guard let s = s, s.started, let l = s.live(now) else {
            if restDay { return "今天是休息日，还没开始训练。" }
            return day.isEmpty ? "还没开始训练。" : "今天：\(day)，还没开始。"
        }
        let side = l.lr == 1 ? "（左边）" : l.lr == 2 ? "（右边）" : ""
        let set = (l.ex.isEmpty ? "" : l.ex) + "第 \(l.setNo) 组" + side
        let tgt = l.tgt.map { "，\(spoken($0))" } ?? ""
        switch l.phase {
        case "paused": return "已暂停，下一组\(set)\(tgt)。"
        case "set": return "正在做\(set)\(tgt)。"
        case "rest":
            if let e = l.restEnd, e.timeIntervalSince(now) >= 1 {
                return "还要休息 \(dur(Int(e.timeIntervalSince(now).rounded())))，下一组\(set)\(tgt)。"
            }
            return "休息够了，开始\(set)\(tgt)。"
        case "fin": return "今天的计划做完了，可以结束训练。"
        default: return "训练开始了，下一组\(set)\(tgt)。"
        }
    }

    /// 2.23：「计划还剩 2 个动作，约 15 分钟。」（没有计划、做完了 = 空）
    static func plan(_ s: OfflineSession?, now: Date = Date()) -> String {
        guard let s = s, s.started, s.strength, !s.finished else { return "" }
        let n = Set(s.queue.filter { $0.setOf > 0 }.map { $0.ex }).count
        guard n > 0 else { return "" }
        let m = s.live(now)?.endAt.map { max(1, Int(($0.timeIntervalSince(now) / 60).rounded())) }
        return "计划还剩 \(n) 个动作" + (m.map { "，约 \($0) 分钟" } ?? "") + "。"
    }

    /// 2.23：改完重量次数说「下一组 62.5 公斤 8 次。」
    static func now(_ s: OfflineSession?) -> String {
        guard let t = s?.head?.tgt, !t.isEmpty else { return "" }
        return (s?.setAt != nil ? "这一组 " : "下一组 ") + spoken(t) + "。"
    }

    /// 做了什么（接在状态前面）
    static func did(_ act: String) -> String {
        switch act {
        case "start": return "开始了。"
        case "lap": return "记好了一组。"
        case "setstart": return "开始这一组。"
        case "side": return "换右边。"
        case "pause": return "暂停了。"
        case "resume": return "继续。"
        default: return ""
        }
    }

    /// 为什么不能做：nil = 能做
    static func blocked(_ s: OfflineSession?) -> String? {
        guard let s = s else { return "FitTime 还没准备好，先打开一次 App。" }
        if s.ro == true { return "这台手机在看别的设备上的训练，Siri 不能操作。" }
        if s.rm == true { return "一起练时 Siri 只报状态，请在 App 里点。" }
        return nil
    }
}

/// 在 App 进程里做一步，返回 Siri 要说的话
@MainActor
enum SiriRun {
    static func act(_ name: String) async -> String {
        let app = AppState.shared
        if let why = SiriText.blocked(app.session) { return why + status() }
        let act = name == "next" ? (app.session?.nextAct?.name ?? "") : name
        guard !act.isEmpty, await app.run(act) else { return "现在做不了这一步。" + status() }
        return SiriText.did(act) + status()
    }

    /// 2.23：多休息、加减重量次数、换动作。no = 做不了时说什么
    static func act(_ a: (OfflineSession) -> SessionAct?, no: String, done: (OfflineSession?) -> String) async -> String {
        let app = AppState.shared
        if let why = SiriText.blocked(app.session) { return why }
        guard let s = app.session, s.started else { return "还没开始训练。" }
        guard let x = a(s), await app.run(x) else { return no }
        return done(app.session)
    }

    static func status() -> String {
        let app = AppState.shared
        return SiriText.status(app.session, title: app.dayTitle, restDay: app.widget.rest && app.session?.started != true)
    }
}

struct SiriStartIntent: AppIntent {
    static var title: LocalizedStringResource = "开始训练"
    static var description = IntentDescription("按今天的计划开始训练（先问一句再开始）")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(try await startFlow())") }
}

extension AppIntent {
    /// 开始训练：Siri 先问一句（开始 推（胸、肩）？共 7 个动作），确认了才开始；返回要说的话
    @MainActor
    func startFlow() async throws -> String {
        let app = AppState.shared
        if let why = SiriText.blocked(app.session) { return why }
        if app.session?.started == true { return "已经在练了。" + SiriRun.status() }
        guard app.session?.can("start") == true else { return "现在开始不了，打开 FitTime 看看。" }
        let name = app.dayTitle.isEmpty ? (app.session?.name ?? "训练") : app.dayTitle
        let n = app.widget.items.count
        try await requestConfirmation(result: .result(dialog: "\("开始\(name)？" + (n > 0 ? "共 \(n) 个动作。" : ""))"),
                                      confirmationActionName: .start)
        return await SiriRun.act("start")
    }
}

struct SiriLapIntent: AppIntent {
    static var title: LocalizedStringResource = "记一组"
    static var description = IntentDescription("按现在的重量次数记一组")
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(await SiriRun.act("lap"))") }
}

struct SiriNextIntent: AppIntent {
    static var title: LocalizedStringResource = "下一步"
    static var description = IntentDescription("做现在该做的那一步：开始这组 / 换右边 / 记一组 / 继续")
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // 没开始时「下一步」= 开始训练：也要先问
        if AppState.shared.session?.started != true { return .result(dialog: "\(try await startFlow())") }
        return .result(dialog: "\(await SiriRun.act("next"))")
    }
}

struct SiriPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "暂停训练"
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(await SiriRun.act("pause"))") }
}

struct SiriResumeIntent: AppIntent {
    static var title: LocalizedStringResource = "继续训练"
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(await SiriRun.act("resume"))") }
}

struct SiriStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "训练状态"
    static var description = IntentDescription("只说不做：还要休息多久、下一组是什么")
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(SiriRun.status() + SiriText.plan(AppState.shared.session))") }
}

// MARK: 2.23 训练中多几句

enum SiriRestSec: String, AppEnum {
    case s10 = "10", s20 = "20", s30 = "30"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "多休息几秒"
    static var caseDisplayRepresentations: [SiriRestSec: DisplayRepresentation] = [.s10: "10 秒", .s20: "20 秒", .s30: "30 秒"]
}

struct SiriRestIntent: AppIntent {
    static var title: LocalizedStringResource = "多休息一会"
    static var description = IntentDescription("这次休息加 10 / 20 / 30 秒（不说就是 30 秒）")
    static var openAppWhenRun = false
    @Parameter(title: "多休息", default: .s30) var sec: SiriRestSec
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let n = Int(sec.rawValue) ?? 30
        let t = await SiriRun.act({ _ in .rest(n) }, no: "现在没在休息，加不了。") { _ in "好，多休息 \(n) 秒。" + SiriRun.status() }
        return .result(dialog: "\(t)")
    }
}

enum SiriAdjust: String, AppEnum {
    case heavier, lighter, more, fewer
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "改重量次数"
    static var caseDisplayRepresentations: [SiriAdjust: DisplayRepresentation] = [.heavier: "加重", .lighter: "减重", .more: "加次数", .fewer: "减次数"]
}

struct SiriAdjustIntent: AppIntent {
    static var title: LocalizedStringResource = "加减重量次数"
    static var description = IntentDescription("下一组的重量或次数加减一档，和计时页上的 ＋ − 一样")
    static var openAppWhenRun = false
    @Parameter(title: "改什么") var what: SiriAdjust
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        Hub.shared.start() // 在后台被叫起来的还没启动：要先有「每次加减多少」
        let ws = AppState.shared.hub?.root?.model.info.ws ?? 2.5, w = what
        let t = await SiriRun.act({ $0.bump(weight: w == .heavier || w == .lighter, up: w == .heavier || w == .more, ws: ws) }, no: "现在改不了。") { SiriText.now($0) }
        return .result(dialog: "\(t)")
    }
}

struct SiriSwitchIntent: AppIntent {
    static var title: LocalizedStringResource = "换下一个动作"
    static var description = IntentDescription("先练计划里的下一个动作（正在做一组时不能换）")
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let doing = AppState.shared.session?.setAt != nil
        let t = await SiriRun.act({ s in s.nextEx.map { SessionAct.pick($0) } }, no: doing ? "正在做一组，做完再换。" : "计划里没有别的动作了。") { _ in "换好了。" + SiriRun.status() }
        return .result(dialog: "\(t)")
    }
}

/// 打开 App 到结束面板，自己点保存（不让 Siri 直接结束）
struct SiriFinishIntent: AppIntent {
    static var title: LocalizedStringResource = "结束训练"
    static var description = IntentDescription("打开 FitTime 到结束面板，确认后才保存")
    static var openAppWhenRun = true
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppState.shared
        for _ in 0..<20 where app.hub?.root == nil || UIApplication.shared.applicationState != .active { try? await Task.sleep(nanoseconds: 150_000_000) }
        guard app.session?.started == true else { return .result(dialog: "还没开始训练。") }
        if app.session?.ro == true { return .result(dialog: "这台手机在看别的设备上的训练，请在那台上结束。") }
        guard let hub = app.hub, hub.root != nil else { return .result(dialog: "FitTime 还没准备好，请在 App 里点结束。") }
        if hub.stack.isEmpty { hub.go("timer", sec: ""); hub.timer(.finish) }
        return .result(dialog: "看一下，没问题就点保存。")
    }
}

/// 不用设置就能说的短语（系统最多 10 条，现在正好 10 条）（每句都要带 App 名字）
struct FitTimeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SiriStartIntent(), phrases: ["\(.applicationName) 开始训练", "用 \(.applicationName) 开始训练", "\(.applicationName) 开始"])
        AppShortcut(intent: SiriLapIntent(), phrases: ["\(.applicationName) 记一组", "用 \(.applicationName) 记一组"])
        AppShortcut(intent: SiriNextIntent(), phrases: ["\(.applicationName) 下一步"])
        AppShortcut(intent: SiriPauseIntent(), phrases: ["\(.applicationName) 暂停", "暂停 \(.applicationName)"])
        AppShortcut(intent: SiriResumeIntent(), phrases: ["\(.applicationName) 继续", "继续 \(.applicationName)"])
        AppShortcut(intent: SiriStatusIntent(), phrases: ["\(.applicationName) 还要休息多久", "\(.applicationName) 状态", "\(.applicationName) 现在练到哪了"])
        AppShortcut(intent: SiriRestIntent(), phrases: ["\(.applicationName) 多休息 \(\.$sec)", "\(.applicationName) 多休息一会"])
        AppShortcut(intent: SiriAdjustIntent(), phrases: ["\(.applicationName) \(\.$what)"])
        AppShortcut(intent: SiriSwitchIntent(), phrases: ["\(.applicationName) 换下一个动作", "\(.applicationName) 换动作"])
        AppShortcut(intent: SiriFinishIntent(), phrases: ["\(.applicationName) 结束训练", "\(.applicationName) 结束"])
    }
}
