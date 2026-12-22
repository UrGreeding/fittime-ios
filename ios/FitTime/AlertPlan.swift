import Foundation

/// 2.28 这一刻起要出哪几条通知（纯逻辑，单元测试直接测）。训练状态一变就重算、重排：
/// App 里点、锁屏 / 小组件点、Siri 说的都走这里。
/// 2.39 每次休息只排「休息够了」一条：「还剩 10 秒」不再发通知（一组接一组一直弹，太烦），App 开着时照样响、震
enum AlertPlan {
    /// pre 2.39 起不再排；留着是为了换成新版时能清掉旧版排好的那条
    enum Key: String, CaseIterable { case pre, done, late, long }
    struct Item: Equatable {
        var key: Key, at: Date, title: String, body: String
        /// 时间差一秒多是重算时四舍五入的，算同一条
        func same(_ o: Item) -> Bool { key == o.key && title == o.title && body == o.body && abs(at.timeIntervalSince(o.at)) <= 1.5 }
    }
    /// 一组做了多久提醒「忘了记」：力量最少 3 分钟；2.41 爬楼梯、HIIT 这些一组本来就长，最少 10 分钟（以前也按 3 分钟，爬楼第一组做到一半就响）
    static let lateSec = 120.0, longMin = 180.0, longMinOther = 600.0

    /// remind = 忘了开始 / 忘了记时再提醒一次；last = 上次同一种运动最长的一组几秒（不是力量才用，lastSet 算）
    static func make(_ s: OfflineSession?, remind: Bool, last: Int = 0, now: Date = Date()) -> [Item] {
        guard let s = s, s.started, !s.paused, s.ro != true, !s.isCont, let l = s.live(now) else { return [] }
        let n = "第 \(l.setNo) 组", what = l.ex.isEmpty || !s.strength ? n : "\(l.ex) \(n)"
        var out: [Item] = []
        if l.phase == "rest", let e = l.restEnd {
            out.append(Item(key: .done, at: e, title: "休息够了", body: "开始\(what)" + (l.tgt.map { " \($0)" } ?? "")))
            // 一起练要等别人做完，不催
            if remind, s.rm != true { out.append(Item(key: .late, at: e.addingTimeInterval(lateSec), title: "还没开始\(n)", body: "已经多休息了 2 分钟")) }
        } else if l.phase == "set", let a = l.setAt, remind {
            let prev = (s.done ?? []).last { $0.d != nil && (!s.strength || $0.ex == s.head?.ex) }?.d ?? 0
            let hold = s.head?.k == "s" ? Int(s.head?.r ?? 0) : 0 // 计时的动作：本来就要撑这么久
            // 参考多久：这次上一组、计时动作要撑的；不是力量再看上次最长的一组。×3 和最少的比，取长的
            let ref = max(prev, hold, s.strength ? 0 : last)
            let min = Int((max(s.strength ? longMin : longMinOther, Double(ref) * 3) / 60).rounded(.up))
            // 2.41 说一下按什么算的，一看就知道是不是真忘了
            let why = ref <= 0 ? "" : ref == prev ? "上一组 \(Fmt.rest(prev))，" : ref == hold ? "这组要撑 \(Fmt.rest(hold))，" : "上次最长一组 \(Fmt.rest(last))，"
            out.append(Item(key: .long, at: a.addingTimeInterval(Double(min) * 60), title: "\(n)已经 \(min) 分钟了", body: why + "是不是忘了记，或者点错了？"))
        }
        return out.filter { $0.at.timeIntervalSince(now) > 0.5 }
    }

    /// 2.41 上次同一种运动（不是力量）最长的一组几秒：before 之前最近的一次里记了用时的组；没有就 0
    static func lastSet(_ ws: [JSON], type: String, before: Double) -> Int {
        let w = ws.filter { !$0.b("deleted") && $0.s("type") == type && $0.d("startedAt") < before && $0.a("sets").contains { $0.d("d") > 0 } }
            .max { $0.d("startedAt") < $1.d("startedAt") }
        return Int(w?.a("sets").map { $0.d("d") }.max() ?? 0)
    }

    /// 和上次排的一样（已经响过的不算）：不用重排
    static func same(_ old: [Item], _ new: [Item], now: Date = Date()) -> Bool {
        let a = old.filter { $0.at.timeIntervalSince(now) > 0.5 }
        return a.count == new.count && zip(a, new).allSatisfy { $0.same($1) }
    }
}
