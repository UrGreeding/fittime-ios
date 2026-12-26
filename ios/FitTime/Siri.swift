import Foundation
import AppIntents
import UIKit

// App 2.8：Siri / 快捷指令。全部口令见 SiriText.guide。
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

    /// 2.26：听到「开始」「做完了」该做什么（按现在的状态）。ask = 先问一句，确认了再做
    enum Step: Equatable { case act(String), ask(String, String), say(String) }

    /// 「开始」（训练已经开始了）：绝不会记一组
    static func begin(_ s: OfflineSession?) -> Step {
        guard let s = s, s.started else { return .say("还没开始训练。") }
        if s.paused { return .act("resume") }
        if s.setAt != nil { return .say("已经在做第 \(s.live()?.setNo ?? 1) 组了，做完说「做完了」。") }
        if s.can("setstart") { return .act("setstart") }
        return .say(s.finished ? "今天的计划做完了，可以说「结束训练」。" : "已经在练了。")
    }
    /// 「做完了」：正在做一组才直接记；没在做的先问（「下一组」听错了也不会多记一组）
    static func finish(_ s: OfflineSession?) -> Step {
        guard let s = s, s.started else { return .say("还没开始训练。") }
        if s.paused { return .say("已暂停，先说「开始」接着练。") }
        if s.setAt != nil { return s.can("side") ? .act("side") : s.can("lap") ? .act("lap") : .say("这组还没填次数，在 App 里填一下再记。") }
        if s.isCont { return .act("lap") }
        guard s.can("lap") else { return .say(s.finished ? "今天的计划做完了，可以说「结束训练」。" : "现在没有能记的组。") }
        return .ask(s.laps > 0 ? "现在在休息，要直接记一组吗？" : "这组还没点开始，要直接记一组吗？", "lap")
    }

    /// 设置 → Siri 语句：全部口令（要和最下面 FitTimeShortcuts 里登记的一样）
    static let guide: [(title: String, rows: [(say: String, what: String)])] = [
        ("训练中", [("开始", "没开始训练：问一句再开始；休息时：开始下一组；暂停时：继续。也可以说「开始训练」「开始下一组」「下一组」"),
                  ("做完了", "记下这组；分左右的先换右边；没在做组时先问你。也可以说「这组做完了」"),
                  ("暂停", "暂停训练"), ("继续", "接着练"),
                  ("换动作", "先练计划里的下一个动作，正在做一组时不能换。也可以说「换下一个动作」")]),
        ("休息", [("还要休息多久", "只报情况，不操作。也可以说「状态」「现在练到哪了」"),
                ("多休息一会", "多休息 30 秒"), ("多休息 10 秒", "也可以说 20 秒、30 秒")]),
        ("改重量次数", [("重一点", "重量加一档"), ("轻一点", "重量减一档"),
                   ("多做一次", "次数加 1；计时的动作加 5 秒"), ("少做一次", "次数减 1；计时的动作减 5 秒")]),
        ("结束", [("结束训练", "打开 App 到结束页，自己点保存")]),
    ]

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
    /// 2.47 这句话是做成了、没做成，还是只报情况（App 里提示时震动不一样）
    enum Kind { case done, fail, info }
    /// 上一步 act 的结果，say 用完复位
    static var last: Kind = .info

    static func act(_ name: String) async -> String {
        let app = AppState.shared
        last = .fail
        if let why = SiriText.blocked(app.session) { return why + status() }
        let act = name == "next" ? (app.session?.nextAct?.name ?? "") : name
        guard !act.isEmpty, await app.run(act) else { return "现在做不了这一步。" + status() }
        last = .done
        return SiriText.did(act) + status()
    }

    /// 2.47：App 开着时 Siri 的回复只在顶上一闪，看不出做没做成 → App 里再出一次提示条（写同一句话）+ 震一下。
    /// App 在后台时什么都不做（Siri 照常说，锁屏实时活动会变）。返回原话给 Siri 说
    @discardableResult
    static func say(_ t: String, _ kind: Kind? = nil, active: Bool? = nil, root: RootController? = nil) -> String {
        let k = kind ?? last; last = .info
        let on = active ?? (UIApplication.shared.applicationState == .active)
        guard on, !t.isEmpty, let r = root ?? AppState.shared.hub?.root else { return t }
        r.toast("Siri：" + t, keep: 4)
        switch k {
        case .done: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .fail: UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .info: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        return t
    }

    /// 2.23：多休息、加减重量次数、换动作。no = 做不了时说什么
    static func act(_ a: (OfflineSession) -> SessionAct?, no: String, done: (OfflineSession?) -> String) async -> String {
        let app = AppState.shared
        last = .fail
        if let why = SiriText.blocked(app.session) { return why }
        guard let s = app.session, s.started else { return "还没开始训练。" }
        guard let x = a(s), await app.run(x) else { return no }
        last = .done
        return done(app.session)
    }

    static func status() -> String {
        let app = AppState.shared
        return SiriText.status(app.session, title: app.dayTitle, restDay: app.widget.rest && app.session?.started != true)
    }
}

/// 「开始」：没开始训练 → 问一句再开始；休息 → 开始下一组；暂停 → 继续；正在做一组 → 只说一声，不会记
struct SiriStartIntent: AppIntent {
    static var title: LocalizedStringResource = "开始"
    static var description = IntentDescription("没开始训练：先问一句再开始；休息时：开始下一组；暂停时：继续")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(SiriRun.say(try await startFlow()))") }
}

extension AppIntent {
    /// 开始训练：Siri 先问一句（开始 推（胸、肩）？共 7 个动作），确认了才开始；返回要说的话
    @MainActor
    func startFlow() async throws -> String {
        let app = AppState.shared
        SiriRun.last = .fail
        if let why = SiriText.blocked(app.session) { return why }
        if app.session?.started == true {
            switch SiriText.begin(app.session) {
            case .act(let a): return await SiriRun.act(a)
            case .say(let t), .ask(let t, _): SiriRun.last = .info; return t
            }
        }
        guard app.session?.can("start") == true else { return "现在开始不了，打开 FitTime 看看。" }
        guard app.startFresh else { return "打开 FitTime 更新一下今天的计划，再开始。" } // 2.51 过了半夜还是昨天的计划
        let name = app.dayTitle.isEmpty ? (app.session?.name ?? "训练") : app.dayTitle
        let n = app.widget.items.count
        try await requestConfirmation(result: .result(dialog: "\("开始\(name)？" + (n > 0 ? "共 \(n) 个动作。" : ""))"),
                                      confirmationActionName: .start)
        return await SiriRun.act("start")
    }
}

/// 「做完了」：记下这组；分左右的先换右边；休息时先问一句（听错了也不会多记一组）
struct SiriLapIntent: AppIntent {
    static var title: LocalizedStringResource = "做完了"
    static var description = IntentDescription("记下正在做的这组；分左右的先换右边；没在做组时先问一句再记")
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = AppState.shared.session
        if let why = SiriText.blocked(s) { return .result(dialog: "\(SiriRun.say(why + SiriRun.status(), .fail))") }
        switch SiriText.finish(s) {
        case .say(let t): return .result(dialog: "\(SiriRun.say(t, .info))")
        case .ask(let q, let act):
            try await requestConfirmation(result: .result(dialog: "\(q)"), confirmationActionName: .log)
            return .result(dialog: "\(SiriRun.say(await SiriRun.act(act)))")
        case .act(let act): return .result(dialog: "\(SiriRun.say(await SiriRun.act(act)))")
        }
    }
}

/// 只在「快捷指令」App 里用（以前建好的照样能跑），2.26 起没有口令：「下一步」和「记一组」听着像
struct SiriNextIntent: AppIntent {
    static var title: LocalizedStringResource = "下一步"
    static var description = IntentDescription("做现在该做的那一步：开始这组 / 换右边 / 记一组 / 继续")
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // 没开始时「下一步」= 开始训练：也要先问
        if AppState.shared.session?.started != true { return .result(dialog: "\(SiriRun.say(try await startFlow()))") }
        return .result(dialog: "\(SiriRun.say(await SiriRun.act("next")))")
    }
}

struct SiriPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "暂停训练"
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(SiriRun.say(await SiriRun.act("pause")))") }
}

struct SiriResumeIntent: AppIntent {
    static var title: LocalizedStringResource = "继续训练"
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(SiriRun.say(await SiriRun.act("resume")))") }
}

struct SiriStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "训练状态"
    static var description = IntentDescription("只说不做：还要休息多久、下一组是什么")
    static var openAppWhenRun = false
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(SiriRun.say(SiriRun.status() + SiriText.plan(AppState.shared.session), .info))") }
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
        return .result(dialog: "\(SiriRun.say(t))")
    }
}

enum SiriAdjust: String, AppEnum {
    case heavier, lighter, more, fewer
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "改重量次数"
    static var caseDisplayRepresentations: [SiriAdjust: DisplayRepresentation] = [.heavier: "重一点", .lighter: "轻一点", .more: "多做一次", .fewer: "少做一次"]
}

struct SiriAdjustIntent: AppIntent {
    static var title: LocalizedStringResource = "加减重量次数"
    static var description = IntentDescription("下一组的重量或次数加减一档，和计时页上的 ＋ − 一样")
    static var openAppWhenRun = false
    @Parameter(title: "改什么") var what: SiriAdjust
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        Hub.shared.start() // 在后台被叫起来的还没启动：要先有「每次加减多少」
        // 2.51 按现在这组的动作算一档（以前取界面上的：在后台被叫起来时没有界面，一律 2.5；用 Siri 换了动作后也是旧的）
        let ex = AppState.shared.session?.head?.ex ?? "", ws = ex.isEmpty ? 2.5 : FT.shared.increment(ex), w = what
        let t = await SiriRun.act({ $0.bump(weight: w == .heavier || w == .lighter, up: w == .heavier || w == .more, ws: ws) }, no: "现在改不了。") { SiriText.now($0) }
        return .result(dialog: "\(SiriRun.say(t))")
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
        return .result(dialog: "\(SiriRun.say(t))")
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
        // 2.51 开着别的窗口（计划、改一组、设置）时结束面板出不来：照实说，不说「点保存」
        else if !hub.stack.contains(where: { $0.id == "editDialog" }) { return .result(dialog: "App 里开着别的窗口，关掉后点结束。") }
        return .result(dialog: "看一下，没问题就点保存。")
    }
}

/// 不用设置就能说的短语（系统最多 10 条，每句都要带 App 名字）。改了这里，上面的 SiriText.guide 一起改。
/// 2.26：避开只差一个字的：「记一组 / 下一组」→「做完了 / 开始」，「加重 / 减重」→「重一点 / 轻一点」，「继续 / 结束」只留「结束训练」
struct FitTimeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SiriStartIntent(), phrases: ["\(.applicationName) 开始", "\(.applicationName) 开始训练", "用 \(.applicationName) 开始训练", "\(.applicationName) 开始下一组", "\(.applicationName) 下一组"])
        AppShortcut(intent: SiriLapIntent(), phrases: ["\(.applicationName) 做完了", "\(.applicationName) 这组做完了"])
        AppShortcut(intent: SiriPauseIntent(), phrases: ["\(.applicationName) 暂停", "暂停 \(.applicationName)"])
        AppShortcut(intent: SiriResumeIntent(), phrases: ["\(.applicationName) 继续", "继续 \(.applicationName)"])
        AppShortcut(intent: SiriStatusIntent(), phrases: ["\(.applicationName) 还要休息多久", "\(.applicationName) 状态", "\(.applicationName) 现在练到哪了"])
        AppShortcut(intent: SiriRestIntent(), phrases: ["\(.applicationName) 多休息 \(\.$sec)", "\(.applicationName) 多休息一会"])
        AppShortcut(intent: SiriAdjustIntent(), phrases: ["\(.applicationName) \(\.$what)"])
        AppShortcut(intent: SiriSwitchIntent(), phrases: ["\(.applicationName) 换下一个动作", "\(.applicationName) 换动作"])
        AppShortcut(intent: SiriFinishIntent(), phrases: ["\(.applicationName) 结束训练"])
    }
}

// MARK: 2.28 会改训练状态的口令声明「会用到实时活动」：App 在后台时系统才让新开锁屏实时活动（iOS 17 起）。
// 以前没声明：对 Siri 说「开始」时第一次开被拒绝，弹「没开起来」，打开 App 后才补开
@available(iOS 17.0, *) extension SiriStartIntent: LiveActivityIntent {}
@available(iOS 17.0, *) extension SiriLapIntent: LiveActivityIntent {}
@available(iOS 17.0, *) extension SiriNextIntent: LiveActivityIntent {}
@available(iOS 17.0, *) extension SiriPauseIntent: LiveActivityIntent {}
@available(iOS 17.0, *) extension SiriResumeIntent: LiveActivityIntent {}
@available(iOS 17.0, *) extension SiriRestIntent: LiveActivityIntent {}
@available(iOS 17.0, *) extension SiriAdjustIntent: LiveActivityIntent {}
@available(iOS 17.0, *) extension SiriSwitchIntent: LiveActivityIntent {}
