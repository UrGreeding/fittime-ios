import Foundation

/// 网页算好的「接下来的一组」：动作、重量、次数、分不分左右、第几组 / 共几组、做完休息几秒、大概做多久
struct QueuedSet: Codable, Hashable {
    var ex: String
    var w: Double
    var r: Double
    var lr: Bool
    var setNo: Int
    var setOf: Int      // 0 = 不在计划里：一直做这个动作，不往下跳
    var rest: Int
    var sec: Int
    var tgt: String?    // 「60kg×8」
}

/// 锁屏 / 小组件上点过、还没交给网页的操作。网页下次打开时 ftReplay 按 at（毫秒）补记
struct PendingAct: Codable, Hashable {
    var act: String
    var at: Double
    var id: Double      // 这次训练的 startedAt（毫秒）
    var ex: String?
    var w: Double?
    var r: Double?

    var json: [String: Any] {
        var d: [String: Any] = ["act": act, "at": at, "id": id]
        if let ex = ex { d["ex"] = ex }
        if let w = w { d["w"] = w }
        if let r = r { d["r"] = r }
        return d
    }
}

/// 不打开 App 也能点按钮：网页 offlineSession() 给的训练状态 + 接下来每一组，App 原生照网页的规则往下走
/// （开始训练、开始这组、换右边、记一组），算出锁屏 / 小组件要显示的。时间：毫秒（startedAt、pausedMs）、
/// 训练里的秒（setAt、sideAt、lastT：从开始算、扣掉暂停）。纯逻辑，单元测试直接测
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
    var lastRest: Int       // 刚记的那组之后要休息几秒（0 = 不提醒）
    var restSec: Int        // 不是力量训练时，每圈之后休息几秒
    var queue: [QueuedSet]
    var finished = false    // 计划做完了

    var started: Bool { id > 0 }
    var current: QueuedSet? { queue.first }

    /// 网页发来的对象；不对的返回 nil
    static func from(_ v: Any?) -> OfflineSession? {
        guard let d = v as? [String: Any], let type = d["type"] as? String, !type.isEmpty else { return nil }
        let num = { (k: String) in (d[k] as? NSNumber)?.doubleValue }
        let int = { (k: String) in (d[k] as? NSNumber).map { $0.intValue } }
        let queue: [QueuedSet] = (d["queue"] as? [Any] ?? []).prefix(60).compactMap { x in
            guard let o = x as? [String: Any], let ex = o["ex"] as? String, !ex.isEmpty else { return nil }
            let n = { (k: String) in (o[k] as? NSNumber)?.doubleValue ?? 0 }
            return QueuedSet(ex: ex, w: max(0, n("w")), r: max(0, n("r")), lr: (o["lr"] as? Bool) ?? false,
                             setNo: max(1, Int(n("setNo"))), setOf: max(0, Int(n("setOf"))), rest: max(0, min(3600, Int(n("rest")))),
                             sec: max(5, min(600, Int(n("sec")))), tgt: o["tgt"] as? String)
        }
        let id = max(0, num("id") ?? 0)
        return OfflineSession(id: id, type: type, name: d["name"] as? String ?? "", strength: (d["strength"] as? Bool) ?? false,
                              startedAt: id > 0 ? (num("startedAt") ?? id) : 0, pausedMs: max(0, num("pausedMs") ?? 0),
                              setAt: int("setAt"), sideAt: int("sideAt"), lastT: int("lastT"), laps: max(0, int("laps") ?? 0),
                              lastRest: max(0, int("lastRest") ?? 0), restSec: max(0, int("restSec") ?? 0), queue: queue)
    }

    /// 训练里的第几秒（扣掉暂停）
    func sec(_ now: Date) -> Int { max(0, Int(((now.timeIntervalSince1970 * 1000 - startedAt - pausedMs) / 1000).rounded())) }
    /// 训练里第 s 秒是哪个时刻
    func at(_ s: Int) -> Date { Date(timeIntervalSince1970: (startedAt + pausedMs + Double(s) * 1000) / 1000) }

    /// 现在能不能不打开 App 做这个
    func can(_ act: String) -> Bool {
        let haveSet = !strength || current != nil
        switch act {
        case "start": return !started && haveSet
        case "setstart": return started && !finished && setAt == nil && haveSet
        case "side": return started && setAt != nil && sideAt == nil && (current?.lr ?? false)
        case "lap": return started && !finished && haveSet
        default: return false
        }
    }

    /// 控制中心 / 操作按钮的「下一步」（App 1.6.6）：没开始 → 开始；休息中 → 开始这组；做组中 → 换右边 / 记一组
    var nextAct: String? {
        for a in (!started ? ["start"] : setAt != nil ? ["side", "lap"] : ["setstart", "lap"]) where can(a) { return a }
        return nil
    }

    var okActs: [String] { ["start", "setstart", "side", "lap"].filter { can($0) } }

    /// 做一个操作；做不了返回 nil。返回的要交给网页补记
    mutating func apply(_ act: String, now: Date = Date()) -> PendingAct? {
        guard can(act) else { return nil }
        let ms = (now.timeIntervalSince1970 * 1000).rounded()
        switch act {
        case "start":
            id = ms; startedAt = ms; pausedMs = 0; setAt = nil; sideAt = nil; lastT = nil; laps = 0; lastRest = 0; finished = false
            return PendingAct(act: act, at: ms, id: id)
        case "setstart":
            setAt = sec(now); sideAt = nil
            return PendingAct(act: act, at: ms, id: id)
        case "side":
            sideAt = sec(now)
            return PendingAct(act: act, at: ms, id: id)
        default: // lap
            let item = strength ? current : nil
            lastT = sec(now); laps += 1; setAt = nil; sideAt = nil
            if let it = item {
                if it.setOf > 0 { queue.removeFirst() }
                finished = queue.isEmpty
                lastRest = finished ? 0 : it.rest
            } else {
                lastRest = restSec
            }
            return PendingAct(act: act, at: ms, id: id, ex: item?.ex, w: item?.w, r: item?.r)
        }
    }

    /// 锁屏 / 小组件要显示的（和网页 liveActivityState() 一样的意思）
    func live(_ now: Date = Date()) -> FitTimeAttributes.ContentState? {
        guard started else { return nil }
        let phase = setAt != nil ? "set" : finished ? "fin" : laps > 0 ? "rest" : "ready"
        let cur = strength && !finished ? current : nil
        var endAt: Date?
        if strength, !finished, queue.contains(where: { $0.setOf > 0 }) {
            let plan = queue.filter { $0.setOf > 0 }
            var left = plan.reduce(0) { $0 + $1.sec + $1.rest } - (plan.last?.rest ?? 0)
            if let s = setAt { left -= min(plan.first?.sec ?? 0, sec(now) - s) }
            else if phase == "rest", let t = lastT { left += max(0, t + lastRest - sec(now)) }
            endAt = now.addingTimeInterval(Double(max(0, left)))
        }
        var s = FitTimeAttributes.ContentState(
            ex: strength ? (cur?.ex ?? "") : name, phase: phase,
            setNo: strength ? (cur?.setNo ?? laps + 1) : laps + 1, setOf: cur?.setOf ?? 0,
            startAt: at(0), setAt: setAt.map { at($0) }, restAt: lastT.map { at($0) },
            restEnd: lastT.flatMap { t in lastRest > 0 ? at(t + lastRest) : nil }, endAt: endAt, pausedSec: nil,
            tgt: cur?.tgt, lr: setAt != nil && (cur?.lr ?? false) ? (sideAt == nil ? 1 : 2) : nil)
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
