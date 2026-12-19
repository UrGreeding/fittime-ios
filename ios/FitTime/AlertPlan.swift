import Foundation

/// 2.28 这一刻起要出哪几条通知（纯逻辑，单元测试直接测）。训练状态一变就重算、重排：
/// App 里点、锁屏 / 小组件点、Siri 说的都走这里，以前在锁屏上记一组时漏了「还剩 10 秒」那条
enum AlertPlan {
    enum Key: String, CaseIterable { case pre, done, late, long }
    struct Item: Equatable {
        var key: Key, at: Date, title: String, body: String
        /// 时间差一秒多是重算时四舍五入的，算同一条
        func same(_ o: Item) -> Bool { key == o.key && title == o.title && body == o.body && abs(at.timeIntervalSince(o.at)) <= 1.5 }
    }
    static let lateSec = 120.0, longMin = 180.0

    /// pre = 还剩 10 秒先提醒；remind = 忘了开始 / 忘了记时再提醒一次
    static func make(_ s: OfflineSession?, pre: Bool, remind: Bool, now: Date = Date()) -> [Item] {
        guard let s = s, s.started, !s.paused, s.ro != true, !s.isCont, let l = s.live(now) else { return [] }
        let n = "第 \(l.setNo) 组", what = l.ex.isEmpty || !s.strength ? n : "\(l.ex) \(n)"
        var out: [Item] = []
        if l.phase == "rest", let a = l.restAt, let e = l.restEnd {
            if pre, e.timeIntervalSince(a) >= 20 { out.append(Item(key: .pre, at: e.addingTimeInterval(-10), title: "休息还剩 10 秒", body: "准备：\(what)")) }
            out.append(Item(key: .done, at: e, title: "休息够了", body: "开始\(what)" + (l.tgt.map { " \($0)" } ?? "")))
            // 一起练要等别人做完，不催
            if remind, s.rm != true { out.append(Item(key: .late, at: e.addingTimeInterval(lateSec), title: "还没开始\(n)", body: "已经多休息了 2 分钟")) }
        } else if l.phase == "set", let a = l.setAt, remind {
            let prev = (s.done ?? []).last { $0.d != nil && (!s.strength || $0.ex == s.head?.ex) }?.d ?? 0
            let hold = s.head?.k == "s" ? Int(s.head?.r ?? 0) : 0 // 计时的动作：本来就要撑这么久
            let min = Int((max(longMin, Double(max(prev, hold)) * 3) / 60).rounded(.up))
            out.append(Item(key: .long, at: a.addingTimeInterval(Double(min) * 60), title: "\(n)已经 \(min) 分钟了", body: "是不是忘了记，或者点错了？"))
        }
        return out.filter { $0.at.timeIntervalSince(now) > 0.5 }
    }

    /// 和上次排的一样（已经响过的不算）：不用重排
    static func same(_ old: [Item], _ new: [Item], now: Date = Date()) -> Bool {
        let a = old.filter { $0.at.timeIntervalSince(now) > 0.5 }
        return a.count == new.count && zip(a, new).allSatisfy { $0.same($1) }
    }
}
