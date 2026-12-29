import Foundation
import ActivityKit

/// 锁屏 / 灵动岛实时活动的数据：App 和小组件扩展共用。时间都是绝对时间，系统自己走秒（App 在后台也不用更新）
struct FitTimeAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var ex: String          // 当前动作（力量）或运动类型
        var phase: String       // ready 刚开始 / set 做组中 / rest 组间休息 / paused 暂停 / fin 计划做完了
        var setNo: Int          // 第几组（做组中 = 正在做的；休息 = 下一组）
        var setOf: Int          // 计划共几组，0 = 没有计划
        var startAt: Date       // 训练开始（已扣掉暂停的时间）：总用时从这里往上数
        var setAt: Date?        // 这组开始
        var restAt: Date?       // 休息开始
        var restEnd: Date?      // 休息到点
        var endAt: Date?        // 按计划预计结束
        var pausedSec: Int?     // 暂停时已练的秒数（不走）
        var tgt: String?        // 这组（下一组）的重量次数：「60kg×8」
        var lr: Int?            // 分左右的动作做组中：1 = 在做左边，2 = 在做右边
        var ok: [String]?       // 哪些按钮不用打开 App 就能点（App 那边有「接下来每一组」时）
        var arm: Date? = nil    // 2.28「开始第 N 组」点过一下：到这个时刻之前再点一下才开始
    }
}

extension FitTimeAttributes.ContentState {
    static let phases: Set<String> = ["ready", "set", "rest", "paused", "fin"]

    /// 网页 liveActivityState() 发来的对象 → 状态；null / 不对的返回 nil（= 结束实时活动）
    static func from(_ v: Any?) -> Self? {
        guard let d = v as? [String: Any], let phase = d["phase"] as? String,
              phases.contains(phase), let start = date(d["startAt"]) else { return nil }
        let num = { (k: String) in (d[k] as? NSNumber)?.intValue }
        let tgt = (d["tgt"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(40)) }
        return Self(ex: d["ex"] as? String ?? "", phase: phase, setNo: max(1, num("setNo") ?? 1), setOf: max(0, num("setOf") ?? 0),
                    startAt: start, setAt: date(d["setAt"]), restAt: date(d["restAt"]), restEnd: date(d["restEnd"]),
                    endAt: date(d["endAt"]), pausedSec: num("pausedSec"), tgt: tgt, lr: num("lr").flatMap { $0 == 1 || $0 == 2 ? $0 : nil })
            .cleaned()
    }

    /// 和阶段对不上的时间去掉、缺的补上
    func cleaned() -> Self {
        var s = self
        if phase != "set" { s.setAt = nil; s.lr = nil }
        if phase != "rest" { s.restAt = nil; s.restEnd = nil }
        if let a = s.restAt, let e = s.restEnd, e < a { s.restEnd = nil }
        if phase == "set" && s.setAt == nil { s.setAt = startAt }
        if phase == "rest" && s.restAt == nil { s.restAt = startAt }
        if phase == "paused" || phase == "fin" { s.endAt = nil }
        return s
    }

    private static func date(_ v: Any?) -> Date? {
        guard let n = v as? NSNumber, n.doubleValue.isFinite, n.doubleValue > 0 else { return nil }
        return Date(timeIntervalSince1970: n.doubleValue / 1000)
    }

    /// 休息到点以后（系统把实时活动标成过时）显示「休息够了」
    /// 2.28：点过一下「开始」时，到时间没点第二下也靠这个变回去
    var staleDate: Date? {
        let rest = phase == "rest" ? restEnd : nil
        // 2.55：已经过期的「再点一下」当没有（不然返回过去的时间，休息到点时系统不会再标一次过时）
        guard let a = arm, a > Date() else { return rest }
        if let r = rest, r > Date(), r < a { return r }
        return a
    }
    /// 标成过时是因为休息到点了（不是因为「再点一下」过了时间）
    func over(_ stale: Bool) -> Bool { stale && (arm == nil || (restEnd.map { $0 <= Date() } ?? false)) }
    func armed(_ now: Date = Date()) -> Bool { arm.map { $0 > now } ?? false }

    /// 看起来是不是一样（时间差一秒多、预计结束差一分钟内都算一样）：一样就不重刷锁屏、小组件（省电）
    func near(_ o: Self) -> Bool {
        func d(_ a: Date?, _ b: Date?, _ t: Double) -> Bool { a == nil || b == nil ? a == b : abs(a!.timeIntervalSince(b!)) <= t }
        return ex == o.ex && phase == o.phase && setNo == o.setNo && setOf == o.setOf && pausedSec == o.pausedSec && tgt == o.tgt && lr == o.lr && ok == o.ok && arm == o.arm
            && d(startAt, o.startAt, 1.5) && d(setAt, o.setAt, 1.5) && d(restAt, o.restAt, 1.5) && d(restEnd, o.restEnd, 1.5) && d(endAt, o.endAt, 60)
    }

    /// 「杠铃卧推 · 第 2/4 组 · 60kg×8」
    var subtitle: String {
        if phase == "fin" { return "打开 FitTime 点「结束」保存" }
        let n = setOf > 0 ? "第 \(setNo)/\(setOf) 组" : "第 \(setNo) 组"
        return [ex, n, tgt ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func title(stale: Bool) -> String {
        switch phase {
        case "set": return lr == 1 ? "第 \(setNo) 组 · 左边" : lr == 2 ? "第 \(setNo) 组 · 右边" : "第 \(setNo) 组进行中"
        case "rest": return stale || (restEnd.map { $0 <= Date() } ?? false) ? "休息够了，开始第 \(setNo) 组" : "组间休息"
        case "paused": return "已暂停"
        case "fin": return "今天的计划做完了 🎉"
        default: return "准备好了就开始第 \(setNo) 组"
        }
    }

    /// 现在能点的按钮（最多两个，第一个是最该点的）：休息 / 刚开始 → 只有「开始这组」（一般都按步骤来，
    /// 忘了点开始要直接记一组的很少，在 App 里点）；做组中 → 分左右的先「换右边」，再「两边都做完」；计划做完 → 打开 App 结束
    var buttons: [(title: String, act: String)] {
        switch phase {
        case "rest", "ready": return [("开始第 \(setNo) 组", "setstart")]
        case "set": return lr == 1 ? [("换右边", "side"), ("两边都做完", "lap")] : [("做完，记一组", "lap")]
        case "fin": return [("打开 FitTime 结束", "open")]
        default: return []
        }
    }

    /// 熄屏显示（按了电源键、屏幕变暗）用的三行：系统大约一分钟才刷新一次，走秒的计时看不了，
    /// 只用不走也看得懂的——几点休息完 / 这组几点开始、下一组做什么、几点开始训练和预计几点结束
    func dimLines(stale: Bool, now: Date = Date()) -> [String] {
        let next = [ex, setOf > 0 ? "第 \(setNo)/\(setOf) 组" : "第 \(setNo) 组", tgt ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let restOver = stale || (restEnd.map { $0 <= now } ?? false)
        let side = lr == 1 ? " · 左边" : lr == 2 ? " · 右边" : ""
        let head: String, second: String
        switch phase {
        case "rest":
            head = restOver ? "休息够了，开始第 \(setNo) 组" : restEnd.map { "休息到 \(Self.hm($0))" } ?? "组间休息"
            second = "下一组：" + next
        case "set":
            head = "第 \(setNo) 组进行中" + side + (setAt.map { " · \(Self.hm($0)) 开始" } ?? "")
            second = [ex, tgt ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        case "paused":
            head = "已暂停 · 已练 \(Self.clockText(pausedSec ?? 0))"
            second = next
        case "fin":
            head = "今天的计划做完了 🎉"
            second = "打开 FitTime 点「结束」保存"
        default:
            head = "准备开始第 \(setNo) 组"
            second = next
        }
        let third = "\(Self.hm(startAt)) 开始训练" + (endAt.map { " · 预计 \(Self.hm($0)) 结束" } ?? "")
        return [head, second, third].filter { !$0.isEmpty }
    }

    /// 「21:35」（24 小时制，本地时区）
    static func hm(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
    static func clockText(_ sec: Int) -> String {
        sec >= 3600 ? String(format: "%d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60) : String(format: "%d:%02d", sec / 60, sec % 60)
    }

    /// 这个按钮能不能不打开 App 就点（不能的用链接打开 App 再点）
    func offline(_ act: String) -> Bool { ok?.contains(act) ?? false }
}
