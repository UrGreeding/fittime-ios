import Foundation

/// 2.35 同一天接着练同一个训练日算一个记录、爬楼梯按天写回日常记、日常记里有同名的动作问一次
/// （照 web/app.js 1.37.1 / 1.37.2 的 mergeBase / partsOf / mergeInto / dayRows / climbPayload / askSame，coreparity 对拍）
extension FT {
    // MARK: 接着练

    /// 今天练过的同一个训练日（计划和天都一样、已经结束了）：结束时并进这一次。没有 = nil
    func mergeBase(_ split: JSON, _ tplName: String, _ startedAt: Double) -> JSON? {
        guard split.obj != nil else { return nil }
        let sch = recSchemeOf(split.s("scheme")), day = split.s("day"), dk = Fmt.dayKey(startedAt)
        return visible.filter { w in
            w.s("type") == "strength" && w["split"].obj != nil && recSchemeOf(w["split"].s("scheme")) == sch && w["split"].s("day") == day
                && w.s("tplName") == tplName && Fmt.dayKey(w.d("startedAt")) == dk && endOf(w) <= startedAt + 60_000
        }.max { endOf($0) < endOf($1) }
    }
    /// 分几段练的：[{ s 开始, e 结束, d 练了几秒, n 几组 }…]，只有一段 = nil。时长、开始时间在老版本里改过、对不上了也当一段
    func partsOf(_ w: JSON) -> [JSON]? {
        let l = w.a("parts")
        guard l.count > 1, l.allSatisfy({ $0.n("s") != nil && $0.n("e") != nil && $0.n("d") != nil }),
              l[0].d("s") == w.d("startedAt"), l.reduce(0, { $0 + $1.d("d") }) == w.d("durationSec") else { return nil }
        return l
    }
    /// 把这一段接到今天那次后面：组的时间（开练后第几秒）接着往后排，中间歇的时间不算进时长
    func mergeInto(_ w: inout JSON, start: Double, end: Double, sec: Double, sets: [JSON]) {
        let off = w.d("durationSec"), old = w.a("sets")
        let first: JSON = ["s": w["startedAt"], "e": .num(endOf(w)), "d": .num(off), "n": JSON(old.count)]
        let seg: JSON = ["s": .num(start), "e": .num(end), "d": .num(sec), "n": JSON(sets.count)]
        let parts: [JSON] = (partsOf(w) ?? [first]) + [seg]
        w["parts"] = .arr(parts)
        w["sets"] = .arr(old + sets.map { (x: JSON) -> JSON in
            guard x.obj != nil, let t = x.n("t") else { return x }
            var o = x; o["t"] = .num(t + off); return o
        })
        w["durationSec"] = .num(off + sec); w["endedAt"] = .num(end)
    }
    /// 结束弹窗里现在选的计划、开始时间会不会并进今天哪一次
    func draftMergeBase(_ d: RecordDraft) -> JSON? {
        guard d.mode == .finish, active != nil, d.type == "strength" else { return nil }
        let (k, id) = Self.splitVal(d.split)
        if k == "free" { return nil }
        let tpl = k == "tpl" ? templates.first { $0.s("id") == id }?.s("name") ?? "" : k == "tpln" ? id : ""
        return mergeBase(tpl.isEmpty ? ["scheme": .str(k), "day": .str(id)] : d.origSplit, tpl, d.start)
    }
    /// 结束弹窗最上面那句：（和哪次合、合起来多少）
    func mergeNote(_ d: RecordDraft) -> (title: String, text: String)? {
        guard let w = draftMergeBase(d) else { return nil }
        let n = (partsOf(w)?.count ?? 1) + 1, sec = w.d("durationSec") + Double(d.durMin * 60)
        return ("和今天 \(Fmt.hm(w.d("startedAt"))) 那次合成一个记录",
                "分 \(n) 段练，一共 \(Fmt.min(sec)) · \(w.a("sets").count + (active?.a("laps").count ?? 0)) 组；中间歇的时间不算")
    }

    // MARK: 记录里怎么写

    func lastStart(_ w: JSON) -> Double { partsOf(w)?.last?.d("s") ?? w.d("startedAt") }
    func spanText(_ x: JSON) -> String { "\(Fmt.hm(x.d("s")))–\(Fmt.hm(x.d("e")))" }
    /// 给人看的时间：分两段练的写两段，更多的写头尾 + 几段
    func timeText(_ w: JSON) -> String {
        guard let l = partsOf(w) else { return timeRange(w) }
        return l.count == 2 ? l.map(spanText).joined(separator: "、") : "\(timeRange(w))（\(l.count) 段）"
    }
    /// 详情「分 N 段练」：每段的时间、多久、几组（组数改过、对不上了就不写）
    func partRows(_ w: JSON) -> [JSON] {
        guard let l = partsOf(w) else { return [] }
        let same = l.reduce(0) { $0 + $1.d("n") } == Double(w.a("sets").count)
        return l.map { x in ["t": .str(spanText(x)), "s": .str(Fmt.min(x.d("d")) + (same ? " · \(Fmt.n(x.d("n"))) 组" : ""))] }
    }
    /// 爬楼梯、跑步这些不按计划练的，一天分几次：每次还是单独的记录，列表里合成一行。ws = 同一天的记录；每组早的在前
    func dayGroups(_ ws: [JSON]) -> [(type: String, ws: [JSON])] {
        var order: [String] = [], by: [String: [JSON]] = [:]
        for w in ws where w.s("type") != "strength" { let t = w.s("type"); if by[t] == nil { order.append(t) }; by[t, default: []].append(w) }
        var out: [(type: String, ws: [JSON])] = []
        for t in order where by[t]!.count > 1 { out.append((type: t, ws: by[t]!.sorted { $0.d("startedAt") < $1.d("startedAt") })) }
        return out
    }
    func groupRow(_ g: (type: String, ws: [JSON])) -> JSON {
        let t = typeOf(g.type)
        return ["k": .str("\(Fmt.dayKey(g.ws[0].d("startedAt")))|\(g.type)"), "ico": .str(t.ico), "t": .str("\(t.name) · \(g.ws.count) 次"),
                "s": .str(g.ws.map { Fmt.hm($0.d("startedAt")) }.joined(separator: "、")), "d": .str(Fmt.clock(g.ws.reduce(0) { $0 + $1.d("durationSec") })),
                "subs": .arr(g.ws.enumerated().map { (i, w) -> JSON in
                    let n = w.a("sets").count
                    let meta = [n > 0 ? "\(n) 组" : "", w.d("rpe") > 0 ? "RPE \(Fmt.n(w.d("rpe")))" : "", w.s("note")].filter { !$0.isEmpty }.joined(separator: " · ")
                    return ["id": w["id"], "t": .str("第 \(i + 1) 次　\(timeRange(w))"), "s": .str(meta), "d": .str(Fmt.clock(w.d("durationSec")))]
                })]
    }

    // MARK: 爬楼梯写回日常记

    /// 一天几趟合成一条（队列里是 climb:日期）
    func queueClimb(_ ts: [Double]) { if rcjWriting() { for d in Set(ts.map { Fmt.dayKey($0) }).sorted() { queueRcjLog("climb:\(d)") } } }
    /// 只算在爬的时间（组的用时），中间休息不算；那天没有了 = 删掉
    func climbPayload(_ id: String) -> JSON {
        let date = String(id.dropFirst(6))
        var trips: [(at: Double, sec: Double)] = []
        for w in visible.filter({ $0.s("type") == "stairs" && Fmt.dayKey($0.d("startedAt")) == date }).sorted(by: { $0.d("startedAt") < $1.d("startedAt") }) {
            let l = w.a("sets").filter { $0.obj != nil && $0.d("d") > 0 }
            if l.isEmpty { trips.append((w.d("startedAt"), w.d("durationSec"))) }
            else { for x in l { trips.append((w.d("startedAt") + (x.d("t") - x.d("d")) * 1000, x.d("d"))) } }
        }
        if trips.isEmpty { return ["id": .str(id), "date": .str(date), "deleted": true] }
        let min = max(1, Fmt.round(trips.reduce(0) { $0 + $1.sec } / 60))
        let note = "FitTime \(trips.count) 趟：" + trips.map { "\(Fmt.hm($0.at)) \(Fmt.clock(Fmt.round($0.sec)))" }.joined(separator: "、")
        var o: JSON = ["id": .str(id), "date": .str(date), "ask": true, "items": [["type": "c", "name": "爬楼梯", "min": .num(min), "note": .str(note)]]]
        o["same"] = rcjSame[id]
        return o
    }

    // MARK: 日常记里有同名的动作

    func saveRcjAsk() { kv.set(Key.rcjAsk, rcjAsk); kv.set(Key.rcjSame, rcjSame) }
    /// 还有几个没选
    var rcjAskN: Int { (rcjAsk.obj ?? [:]).values.reduce(0) { $0 + $1.a("list").count } }
    /// 一边写成一行：「40 kg × 8/8/8」「20 分钟」「没填组数」
    func clashSets(_ l: [JSON], _ type: String, _ min: Double?) -> String {
        if let m = min, m > 0 { return "\(Fmt.n(m)) 分钟" }
        if l.isEmpty { return "没填组数" }
        let s = setsLine(l.map { x in ["w": .num(x.d("kg")), "r": .num(x.d(type == "h" ? "sec" : "reps"))] })
        return s.hasPrefix("0 kg × ") ? "自重 × \(s.dropFirst(7))" : s
    }
    /// 问的那句：最多列 3 个，几天的前面写日期
    func rcjClash() -> (title: String, text: String)? {
        var all: [(at: Double, c: JSON)] = []
        for x in (rcjAsk.obj ?? [:]).values.sorted(by: { $0.d("at") < $1.d("at") }) { for c in x.a("list") { all.append((at: x.d("at"), c: c)) } }
        if all.isEmpty { return nil }
        let days = Set(all.map { Fmt.dayKey($0.at) }).count > 1
        let lines = all.prefix(3).map { x -> String in
            let c = x.c, m = c.a("min")
            return "\(days ? Fmt.md(x.at) + " " : "")\(c.s("name"))\n日常记：\(clashSets(c.a("own"), c.s("type"), m.first?.num))\nFitTime：\(clashSets(c.a("ft"), c.s("type"), m.last?.num))"
        }
        return ("日常记里已经有\(all.count > 1 ? "这 \(all.count) 个动作" : "这个动作")",
                lines.joined(separator: "\n\n") + (all.count > 3 ? "\n\n还有 \(all.count - 3) 个，选了一起算" : ""))
    }
    /// 选了 ft 用 FitTime 的 / both 两份都留 / keep 日常记的不动：重新发一次
    func answerRcjClash(_ how: String) {
        let ids = (rcjAsk.obj ?? [:]).keys.sorted()
        for id in ids { rcjSame[id] = .str(how); if !rcjQueue.contains(id) { rcjQueue.append(id) } }
        saveRcjAsk(); saveRcjQueue()
        Task { await flushRcjQueue() }
    }
}
