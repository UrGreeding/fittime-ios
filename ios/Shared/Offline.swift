import Foundation

/// 网页算好的「接下来的一组」：动作、重量、次数、分不分左右、第几组 / 共几组、做完休息几秒、大概做多久
struct QueuedSet: Codable, Hashable {
    var ex: String
    var w: Double
    var r: Double
    var lr: Bool
    var setNo: Int
    var setOf: Int      // 0 = 不在计划里：一直做这个动作，不往下跳
    var rest: Int       // 做完要休息几秒（休息提醒关了 = 0）
    var sec: Int
    var tgt: String?    // 「60kg×8」
    // App 1.7 起网页多给的（老网页没有）
    var pi: Int? = nil      // 在今天计划里排第几（换动作后剩下的按这个排）；-1 = 不在计划里
    var k: String? = nil    // "s" 静力（次数是秒）、"b" 自重动作、"" 其他：写「60×8」「自重70×8」「+10×6」用
    var rec: Int? = nil     // 记下来的建议休息（休息提醒关了也记，日常记分析用）

    static func from(_ v: Any?) -> QueuedSet? {
        guard let o = v as? [String: Any], let ex = o["ex"] as? String, !ex.isEmpty else { return nil }
        let n = { (k: String) in (o[k] as? NSNumber)?.doubleValue ?? 0 }
        return QueuedSet(ex: ex, w: max(0, n("w")), r: max(0, n("r")), lr: (o["lr"] as? Bool) ?? false,
                         setNo: max(1, Int(n("setNo"))), setOf: max(0, Int(n("setOf"))), rest: max(0, min(3600, Int(n("rest")))),
                         sec: max(5, min(600, Int(n("sec")))), tgt: o["tgt"] as? String,
                         pi: (o["pi"] as? NSNumber)?.intValue, k: o["k"] as? String, rec: (o["rec"] as? NSNumber)?.intValue)
    }
}

/// 记下来的一组（和网页 active.laps 里的一样）。t：训练里的第几秒；d：这组用时；rb：开始前休息了多久；lr：左边 / 右边各用时；
/// ex / w / r：动作、重量、次数（力量）；bw：自重动作记的体重；rest：当时的建议休息（含多休息的）；add：这次多休息了几秒
struct DoneSet: Codable, Hashable {
    var t: Int
    var at: Double
    var d: Int? = nil
    var rb: Int? = nil
    var lr: [Int]? = nil
    var ex: String? = nil
    var w: Double? = nil
    var r: Double? = nil
    var bw: Double? = nil
    var rest: Int? = nil
    var add: Int? = nil
    var k: String? = nil    // 2.15：动作类型（"s" 静力、"b" 自重、"" 器械）；老网页没有

    static func from(_ v: Any?) -> DoneSet? {
        guard let o = v as? [String: Any], let t = (o["t"] as? NSNumber)?.intValue else { return nil }
        let i = { (k: String) in (o[k] as? NSNumber)?.intValue }
        let f = { (k: String) in (o[k] as? NSNumber)?.doubleValue }
        return DoneSet(t: t, at: f("at") ?? 0, d: i("d"), rb: i("rb"), lr: (o["lr"] as? [NSNumber])?.map { $0.intValue },
                       ex: o["ex"] as? String, w: f("w"), r: f("r"), bw: f("bw"), rest: i("rest"), add: i("add"), k: o["k"] as? String)
    }
}

/// 交给网页补记的操作（锁屏 / 小组件上点的，App 1.7 起还有原生计时页上点的）。网页 ftReplay 按 at（毫秒）补记
struct PendingAct: Codable, Hashable {
    var act: String
    var at: Double
    var id: Double      // 这次训练的 startedAt（毫秒）
    var ex: String?
    var w: Double?
    var r: Double?
    var sec: Int? = nil     // rest：多休息几秒
    var on: Bool? = nil     // lrtoggle：分不分左右
    var q: Bool? = nil      // 原生计时页上点的（补记时网页不提示「已补记」）；不交给网页
    // 2.51 start 带上开始的是什么：App 被关掉时从锁屏 / 小组件 / Siri 开始的，App 打开时选择已经重置成力量，补记要照这个开始
    var type: String? = nil
    var day: String? = nil
    var tpl: String? = nil

    var json: [String: Any] {
        var d: [String: Any] = ["act": act, "at": at, "id": id]
        if let ex = ex { d["ex"] = ex }
        if let w = w { d["w"] = w }
        if let r = r { d["r"] = r }
        if let s = sec { d["sec"] = s }
        if let o = on { d["on"] = o }
        return d
    }

    /// 排到要交给网页的队列里：连着改同一个动作的重量次数只留最后一次（正在交的前 sending 个不动）
    static func queue(_ list: [PendingAct], add p: PendingAct, sending: Int) -> [PendingAct] {
        if p.act == "edit", let last = list.last, list.count > sending, last.act == "edit", last.ex == p.ex, last.id == p.id {
            return list.dropLast() + [p]
        }
        return list + [p]
    }
}

/// 计时页上能做的操作
enum SessionAct: Equatable {
    case start, pause, resume, setstart, side, lap
    case unset                      // 2.28 撤销「开始第 N 组」：回到休息，休息时间接着原来的算
    case rest(Int)                  // 多休息几秒
    case edit(w: Double, r: Double) // 改当前动作接下来的重量次数
    case pick(String)               // 换到计划里的另一个动作
    case lr(Bool)                   // 当前动作分不分左右

    /// 2.24 小组件 / 锁屏上的按钮刚点下去、还没做完时写什么
    static func busyText(_ act: String) -> String {
        switch act {
        case "lap": return "正在记…"
        case "side": return "正在换边…"
        case "start", "setstart": return "马上开始…"
        default: return "稍等…"
        }
    }

    /// 锁屏 / 小组件 / 通知上的按钮名
    init?(_ name: String) {
        switch name {
        case "start": self = .start
        case "pause": self = .pause
        case "resume": self = .resume
        case "setstart": self = .setstart
        case "unset": self = .unset
        case "side": self = .side
        case "lap": self = .lap
        default: return nil
        }
    }

    var name: String {
        switch self {
        case .start: return "start"
        case .pause: return "pause"
        case .resume: return "resume"
        case .setstart: return "setstart"
        case .unset: return "unset"
        case .side: return "side"
        case .lap: return "lap"
        case .rest: return "rest"
        case .edit: return "edit"
        case .pick: return "pick"
        case .lr: return "lrtoggle"
        }
    }
}

/// 训练状态机：网页 offlineSession() 给的训练状态 + 接下来每一组，App 原生照网页的规则往下走，算出计时页、锁屏、小组件要显示的。
/// 每一步交给网页（PendingAct），网页照样记一遍；两边的结果由 tests/e2e/nativeparity.mjs 生成的 parity.json 对拍。
/// 时间：毫秒（startedAt、pausedMs、pausedAt）、训练里的秒（setAt、sideAt、lastT：从开始算、扣掉暂停）。纯逻辑，单元测试直接测
struct OfflineSession: Codable, Equatable {
    var id: Double          // 这次训练的 startedAt；0 = 还没开始
    var type: String
    var name: String
    var strength: Bool
    var startedAt: Double
    var pausedMs: Double
    var setAt: Int?
    var sideAt: Int?
    var lastT: Int?
    var laps: Int
    var lastRest: Int       // 刚记的那组之后要休息几秒（含多休息的；0 = 不提醒）
    var restSec: Int        // 不是力量训练时，每组之后休息几秒
    var queue: [QueuedSet]
    var finished = false    // 计划做完了
    // App 1.7 起网页多给的（老网页没有：按原来的算）
    var pausedAt: Double? = nil
    var cont: Bool? = nil       // 连续的运动（跑步等）：一直在做，没有组间休息
    var restOn: Bool? = nil     // 休息提醒开着（多休息才算进 lastRest）
    var add: Int? = nil         // 这次休息多加了几秒
    var bw: Double? = nil       // 设置里的体重（写「自重70×8」）
    var bwKg: Double? = nil     // 现在的体重（日常记的优先）：自重动作填的重量和它差不多就按自重记
    var extra: QueuedSet? = nil // 计划做完了还想再练：照这个再来一组
    var done: [DoneSet]? = nil  // 这次已记的组
    // App 2.0 起网页多给的：只在看别的设备（什么都不能点，只能「在这台继续」）、在「一起练」（锁屏 / 小组件上不给按钮）
    var ro: Bool? = nil
    var rm: Bool? = nil
    var day: String? = nil  // 2.51 力量：开始时练哪一天、按哪个计划（补记开始时用）
    var tpl: String? = nil

    var started: Bool { id > 0 }
    var paused: Bool { pausedAt != nil }
    var isCont: Bool { cont ?? false }
    /// 当前的一组：接下来的第一组；计划做完了就是「再来一组」
    var current: QueuedSet? { queue.first }
    var head: QueuedSet? { queue.first ?? extra }

    /// 网页发来的对象；不对的返回 nil
    static func from(_ v: Any?) -> OfflineSession? {
        guard let d = v as? [String: Any], let type = d["type"] as? String, !type.isEmpty else { return nil }
        let num = { (k: String) in (d[k] as? NSNumber)?.doubleValue }
        let int = { (k: String) in (d[k] as? NSNumber).map { $0.intValue } }
        let queue = (d["queue"] as? [Any] ?? []).prefix(60).compactMap { QueuedSet.from($0) }
        let id = max(0, num("id") ?? 0)
        let strength = (d["strength"] as? Bool) ?? false
        let done = (d["done"] as? [Any]).map { $0.compactMap { DoneSet.from($0) } }
        var s = OfflineSession(id: id, type: type, name: d["name"] as? String ?? "", strength: strength,
                               startedAt: id > 0 ? (num("startedAt") ?? id) : 0, pausedMs: max(0, num("pausedMs") ?? 0),
                               setAt: int("setAt"), sideAt: int("sideAt"), lastT: int("lastT"), laps: max(0, int("laps") ?? 0),
                               lastRest: max(0, int("lastRest") ?? 0), restSec: max(0, int("restSec") ?? 0), queue: queue)
        s.pausedAt = id > 0 ? num("pausedAt") : nil
        s.cont = d["cont"] as? Bool
        s.restOn = d["restOn"] as? Bool
        s.add = int("add")
        s.bw = num("bw")
        s.bwKg = num("bwKg")
        s.extra = QueuedSet.from(d["extra"])
        s.done = done
        s.ro = d["ro"] as? Bool
        s.rm = d["rm"] as? Bool
        s.day = d["day"] as? String
        s.tpl = d["tpl"] as? String
        s.finished = strength && id > 0 && s.laps > 0 && queue.isEmpty && s.extra != nil
        return s
    }

    /// 训练里的第几秒（扣掉暂停；暂停中停在暂停那一刻）
    func sec(_ now: Date) -> Int { max(0, Int((((pausedAt ?? now.timeIntervalSince1970 * 1000) - startedAt - pausedMs) / 1000).rounded())) }
    /// 训练里第 s 秒是哪个时刻
    func at(_ s: Int) -> Date { Date(timeIntervalSince1970: (startedAt + pausedMs + Double(s) * 1000) / 1000) }

    /// 现在能不能做这个（锁屏 / 小组件上的按钮名）
    /// 控制中心 / 操作按钮的「下一步」（App 2.6）：没开始 → 开始；暂停 → 继续；做组中 → 换右边 / 记一组；休息中 → 开始这组
    var nextAct: SessionAct? {
        if ro == true { return nil }
        if !started { return can(.start) ? .start : nil }
        if paused { return .resume }
        for a in setAt != nil ? [SessionAct.side, .lap] : [.setstart, .lap] where can(a) { return a }
        return nil
    }

    func can(_ act: String) -> Bool { SessionAct(act).map { can($0) } ?? false }

    func can(_ a: SessionAct) -> Bool {
        if ro == true { return false }
        let going = started && !paused
        let haveSet = !strength || head != nil
        switch a {
        case .start: return !started && (!strength || current != nil)
        case .pause: return going
        case .resume: return started && paused
        case .setstart: return going && !isCont && setAt == nil && (finished ? extra != nil : haveSet)
        case .unset: return going && !isCont && setAt != nil && sideAt == nil
        case .side: return going && setAt != nil && sideAt == nil && (strength && head?.lr == true)
        case .lap: return going && (!strength || (head?.r ?? 0) > 0) && (!finished || extra != nil)
        case .rest(let n): return going && n > 0 && setAt == nil && lastT != nil
        case .edit(let w, let r): return started && strength && head != nil && w >= 0 && r >= 0 && w <= 1000 && r <= 1000
        case .pick(let ex): return started && strength && ex != head?.ex && queue.contains { $0.ex == ex }
        case .lr: return started && strength && head != nil && head?.k != "s"
        }
    }

    /// 重量 / 次数 ＋ − 一档（重量一档 ws；次数一次 1，静力 5 秒）；做不了返回 nil
    func bump(weight: Bool, up: Bool, ws: Double) -> SessionAct? {
        guard let h = head else { return nil }
        let d: Double = up ? 1 : -1
        let w = weight ? max(0, ((h.w + d * ws) * 100).rounded() / 100) : h.w
        let r = weight ? h.r : max(0, h.r + d * (h.k == "s" ? 5 : 1))
        if w == h.w && r == h.r { return nil }
        let a = SessionAct.edit(w: w, r: r)
        return can(a) ? a : nil
    }

    /// 2.23「换下一个动作」：计划里排在现在这个后面、还没做完的；后面没有了就从头找。正在做一组时不能换
    var nextEx: String? {
        guard started, strength, setAt == nil, let h = head else { return nil }
        let others = queue.filter { $0.ex != h.ex && $0.setOf > 0 }.sorted { ($0.pi ?? 0) < ($1.pi ?? 0) }
        return (others.first { ($0.pi ?? 0) > (h.pi ?? -1) } ?? others.first)?.ex
    }

    /// 锁屏 / 小组件上可以不打开 App 点的
    var okActs: [String] { rm == true ? [] : ["start", "setstart", "side", "lap"].filter { can($0) } }

    /// 锁屏 / 小组件上的按钮
    mutating func apply(_ act: String, now: Date = Date()) -> PendingAct? {
        guard let a = SessionAct(act) else { return nil }
        return apply(a, now: now)
    }

    /// 做一个操作；做不了返回 nil。返回的要交给网页补记
    mutating func apply(_ a: SessionAct, now: Date = Date()) -> PendingAct? {
        guard can(a) else { return nil }
        let ms = (now.timeIntervalSince1970 * 1000).rounded()
        var p = PendingAct(act: a.name, at: ms, id: id)
        switch a {
        case .start:
            id = ms; startedAt = ms; pausedMs = 0; pausedAt = nil; setAt = nil; sideAt = nil; lastT = nil; laps = 0; lastRest = 0; add = 0
            finished = false; done = []; p.id = ms
            p.type = type; p.day = day; p.tpl = tpl
        case .pause:
            pausedAt = ms
        case .resume:
            pausedMs += ms - (pausedAt ?? ms); pausedAt = nil
        case .setstart:
            setAt = sec(now); sideAt = nil
        case .unset:
            setAt = nil
        case .side:
            sideAt = sec(now)
        case .lap:
            p = lap(now, ms: ms, p)
        case .rest(let n):
            let was = add ?? 0, total = min(1800, was + n), more = total - was
            add = total
            if restOn ?? true { lastRest += more }
            if var l = done?.last {
                l.add = total
                if let r = l.rest { l.rest = r + more }
                done![done!.count - 1] = l
            }
            p.sec = n
        case .edit(let w, let r):
            let ex = head!.ex
            for i in queue.indices where queue[i].ex == ex { queue[i].w = w; queue[i].r = r; queue[i].tgt = label(queue[i]) }
            if var e = extra, e.ex == ex { e.w = w; e.r = r; e.tgt = label(e); extra = e }
            p.ex = ex; p.w = w; p.r = r
        case .pick(let ex):
            // 照网页：选的动作放最前面，剩下的按计划的顺序；不在计划里的那个动作（一直做的）不要了
            let mine = queue.filter { $0.ex == ex }
            let rest = queue.enumerated().filter { $0.element.ex != ex && $0.element.setOf > 0 }
                .sorted { ($0.element.pi ?? 0, $0.offset) < ($1.element.pi ?? 0, $1.offset) }.map { $0.element }
            queue = mine + rest
            p.ex = ex
        case .lr(let on):
            let ex = head!.ex
            for i in queue.indices where queue[i].ex == ex { queue[i].lr = on }
            if var e = extra, e.ex == ex { e.lr = on; extra = e }
            p.ex = ex; p.on = on
        }
        return p
    }

    /// 记一组：照网页 runAct('lap')
    private mutating func lap(_ now: Date, ms: Double, _ p0: PendingAct) -> PendingAct {
        var p = p0
        let t = sec(now)
        var d = DoneSet(t: t, at: ms)
        if !isCont, let s = setAt { // 点过「开始」：这组用了多久、开始前实际休息了多久、左右各用了多久
            d.d = max(0, t - s)
            if let prev = lastT { d.rb = max(0, s - prev) }
            if let sd = sideAt { d.lr = [max(0, sd - s), max(0, t - sd)] }
        }
        if strength, let item = head {
            var w = item.w
            let kg = bwKg ?? 0
            if w > 0, item.k == "b", kg > 0, abs(w - kg) <= 3 { w = 0 } // 自重动作填了自己的体重：按自重记
            d.ex = item.ex; d.w = w; d.r = item.r; d.k = item.k
            if w == 0, item.k == "b", kg > 0 { d.bw = kg } // 2.15：只有自重动作记体重（器械 0 kg 就是 0）
            d.rest = item.rec ?? item.rest
            lastRest = item.rest
            if !queue.isEmpty {
                if item.setOf > 0 {
                    queue.removeFirst()
                    if queue.isEmpty { finished = true; var e = item; e.setNo += 1; extra = e }
                } else {
                    queue[0].setNo += 1
                }
            } else {
                extra?.setNo += 1
            }
            p.ex = item.ex; p.w = item.w; p.r = item.r
        } else {
            lastRest = restSec
        }
        lastT = t; laps += 1; setAt = nil; sideAt = nil; add = 0
        done = (done ?? []) + [d]
        return p
    }

    /// 「60×8」「自重70×8」「+10×6」「30秒」：照网页 fmtSet
    func label(_ q: QueuedSet) -> String {
        guard q.r > 0 else { return "" }
        let f = { (v: Double) in v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v) }
        if q.k == "s" { return (q.w > 0 ? "\(f(q.w))kg " : "") + "\(f(q.r))秒" }
        let setBw = bw ?? 0
        var load = q.w
        if load > 0, q.k == "b" {
            let b = setBw > 0 ? setBw : (bwKg ?? 0)
            if b > 0, abs(load - b) <= 3 { load = 0 }
        }
        if load > 0 { return (q.k == "b" ? "+" : "") + "\(f(q.w))×\(f(q.r))" }
        if q.k != "b" { return "0×\(f(q.r))" } // 2.15：器械动作 0 kg 写「0×8」
        let who = setBw > 0 ? f(setBw) : q.w > 0 ? f(q.w) : ""
        return "自重\(who)×\(f(q.r))"
    }

    /// 锁屏 / 小组件 / 计时页要显示的（和网页 liveActivityState() 一样）
    func live(_ now: Date = Date()) -> FitTimeAttributes.ContentState? {
        guard started else { return nil }
        let setSec = setAt ?? (isCont ? (lastT ?? 0) : nil)
        let phase = paused ? "paused" : setSec != nil ? "set" : finished ? "fin" : laps > 0 ? "rest" : "ready"
        let cur = strength ? head : nil
        var endAt: Date?
        if strength, !finished, !paused, queue.contains(where: { $0.setOf > 0 }) {
            let plan = queue.filter { $0.setOf > 0 }
            var left = plan.reduce(0) { $0 + $1.sec + $1.rest } - (plan.last?.rest ?? 0)
            if let s = setAt { left -= min(plan.first?.sec ?? 0, sec(now) - s) }
            else if phase == "rest", let t = lastT { left += max(0, t + lastRest - sec(now)) }
            endAt = now.addingTimeInterval(Double(max(0, left)))
        }
        let tgt = phase == "fin" ? nil : cur?.tgt.flatMap { $0.isEmpty ? nil : $0 }
        var s = FitTimeAttributes.ContentState(
            ex: strength ? (cur?.ex ?? "") : name, phase: phase,
            setNo: strength ? (cur?.setNo ?? laps + 1) : laps + 1, setOf: cur?.setOf ?? 0,
            startAt: at(0), setAt: setSec.map { at($0) }, restAt: lastT.map { at($0) },
            restEnd: lastT.flatMap { t in lastRest > 0 ? at(t + lastRest) : nil }, endAt: endAt, pausedSec: paused ? sec(now) : nil,
            tgt: tgt, lr: phase == "set" && (cur?.lr ?? false) ? (sideAt == nil ? 1 : 2) : nil)
        s = s.cleaned()
        s.ok = okActs
        return s
    }
}

/// 休息日、没在训练时小组件上多给的信息：本周练了多少、连续几天、上次练的什么
struct WidgetInfo: Codable, Hashable {
    var weekMin: Int
    var goalMin: Int
    var streak: Int
    var lastAt: Date?
    var lastName: String?
    var lastMin: Int?

    static func from(_ v: Any?) -> WidgetInfo? {
        guard let d = v as? [String: Any] else { return nil }
        let n = { (k: String, o: [String: Any]) in (o[k] as? NSNumber)?.intValue }
        let last = d["last"] as? [String: Any]
        let at = last.flatMap { ($0["at"] as? NSNumber)?.doubleValue }.map { Date(timeIntervalSince1970: $0 / 1000) }
        return WidgetInfo(weekMin: max(0, n("weekMin", d) ?? 0), goalMin: max(0, n("goalMin", d) ?? 0), streak: max(0, n("streak", d) ?? 0),
                          lastAt: at, lastName: last?["name"] as? String, lastMin: last.flatMap { n("min", $0) })
    }

    /// 「上次：昨天 推 · 45 分钟」
    func lastText(_ now: Date = Date()) -> String? {
        guard let at = lastAt else { return nil }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: at), to: cal.startOfDay(for: now)).day ?? 0
        let when = days <= 0 ? "今天" : days == 1 ? "昨天" : days == 2 ? "前天" : "\(days) 天前"
        let parts = [lastName ?? "", lastMin.map { "\($0) 分钟" } ?? ""].filter { !$0.isEmpty }
        return "上次：\(when)" + (parts.isEmpty ? "" : " " + parts.joined(separator: " · "))
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
