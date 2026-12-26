import Foundation

/// 2.36 力量以外的运动都写回日常记：每种运动写成日常记的哪个动作、这一次单独换一档、添加运动从列表里选
/// （照 web/app.js 1.37.3 的 sportTo / guessCardio / recTo / sportPayload / addSports，coreparity 对拍）
extension FT {
    /// 没选过时写成什么（自带的运动）
    static let SPORT_DEF: [(id: String, e: JSON)] = [
        ("stairs", ["name": "爬楼梯", "met": 8, "cat": "有氧"]), ("run", ["name": "慢跑", "met": 7, "cat": "有氧"]), ("cycle", ["name": "骑行(休闲 <16km/h)", "met": 4, "cat": "有氧"]),
        ("swim", ["name": "蛙泳", "met": 5.3, "cat": "游泳"]), ("hiit", ["name": "HIIT", "met": 8, "cat": "有氧"]), ("yoga", ["name": "瑜伽", "met": 2.5, "cat": "其他"]),
        ("walk", ["name": "快走", "met": 4.3, "cat": "有氧"]), ("ball", ["name": "羽毛球", "met": 5.5, "cat": "球类"])]
    /// 自己写的名字：常见说法
    static let SAY = [("跑", "慢跑"), ("单车|骑车|自行车", "骑行(休闲 <16km/h)"), ("泳", "蛙泳"), ("爬山|登山", "登山"), ("楼", "爬楼梯"), ("走|散步", "快走"), ("舞", "跳舞"), ("拳", "拳击"), ("滑雪", "滑雪"), ("健身操|跳操", "有氧操")]
    /// 「推荐」里放相近的
    static let SPORT_LIKE = ["stairs": "爬楼|登山", "run": "跑", "cycle": "骑行|单车", "swim": "泳", "hiit": "HIIT|操|跳绳", "yoga": "瑜伽|普拉提|拉伸|太极", "walk": "走|徒步|登山", "ball": "球"]
    /// 添加运动列表：图标、是不是分组记
    static let SPORT_MORE: [(n: String, ico: String, sets: Bool)] = [("跳绳", "🪢", true), ("徒步", "🥾", false), ("登山", "⛰️", false), ("椭圆机", "🌀", false), ("划船机", "🚣", false), ("爬楼机", "🪜", false),
        ("室内单车", "🚲", false), ("动感单车课", "🚲", false), ("有氧操", "🤸", false), ("跳舞", "💃", false), ("尊巴", "💃", false), ("羽毛球", "🏸", false), ("篮球", "🏀", false), ("足球", "⚽", false),
        ("乒乓球", "🏓", false), ("网球", "🎾", false), ("排球", "🏐", false), ("高尔夫", "⛳", false), ("飞盘", "🥏", false), ("拳击", "🥊", true), ("搏击操", "🥊", false), ("攀岩", "🧗", true), ("滑雪", "⛷️", false),
        ("轮滑", "🛼", false), ("普拉提", "🧘", false), ("拉伸", "🤸", false), ("太极", "🥋", false), ("泡沫轴放松", "🧘", false)]
    static let SPORT_HOT = ["跳绳", "羽毛球", "篮球", "徒步", "椭圆机", "划船机", "拉伸", "普拉提"]

    static func has(_ s: String, _ re: String) -> Bool { s.range(of: re, options: .regularExpression) != nil }
    static func nameKey(_ x: String) -> String { x.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).lowercased() }
    /// 去掉括号：跳绳(慢) → 跳绳
    static func baseName(_ x: String) -> String { nameKey(x).replacingOccurrences(of: "[(（].*$", with: "", options: .regularExpression) }

    /// 日常记里能记分钟的动作（跟着计划一起取回来）；还没取到时至少有默认那几个
    func cardioList() -> [JSON] {
        let l = rcjPlan?.a("cardio") ?? []
        return l + Self.SPORT_DEF.map { $0.e }.filter { d in !l.contains { $0.s("name") == d.s("name") } }
    }
    var sportMap: [String: JSON] { prefOf("rcj")?["map"].obj ?? [:] }
    /// 从没选过（不是「选了不写」）
    func sportUnset(_ type: String) -> Bool { !sportMap.keys.contains(type) }
    /// 这种运动写成什么；nil = 不写
    func sportTo(_ type: String) -> JSON? {
        let l = cardioList()
        if let m = sportMap[type] { // JSON? 后面别写 ? : nil（会变成 JSON.null），一律分开 return
            if m.isNull { return nil }
            return l.first { $0.s("name") == m.s("name") } ?? m
        }
        if let d = Self.SPORT_DEF.first(where: { $0.id == type }) { return l.first { $0.s("name") == d.e.s("name") } }
        if type == "other" { return nil }
        return guessCardio(typeById[type]?.name ?? "")
    }
    /// 自己加的运动按名字找：一模一样 → 去掉括号一样 → 名字里带着（取最长的）→ 常见说法
    func guessCardio(_ name: String) -> JSON? {
        let k = Self.nameKey(name), l = cardioList(); if k.isEmpty { return nil }
        if let e = l.first(where: { Self.nameKey($0.s("name")) == k }) { return e }
        if let e = l.first(where: { Self.baseName($0.s("name")) == Self.baseName(k) }) { return e }
        var best: JSON?, len = 1
        for e in l { let b = Self.baseName(e.s("name")); if b.count > len, k.contains(b) { best = e; len = b.count } }
        if let b = best { return b }
        guard let say = Self.SAY.first(where: { Self.has(k, $0.0) })?.1 else { return nil }
        return l.first { $0.s("name") == say }
    }
    /// 选好的存成 { name, met, cat }
    static func sportPick(_ e: JSON) -> JSON { ["name": e["name"], "met": e["met"], "cat": e["cat"]] }
    /// 设置里选：to = nil 不写。今天写过的跟着改，以前的不动
    func setSportTo(_ type: String, _ to: JSON?) {
        var m = sportMap; if let t = to { m[type] = Self.sportPick(t) } else { m[type] = JSON.null }
        setPref("rcj", ["map": .obj(m)])
        if visible.contains(where: { $0.s("type") == type && Fmt.dayKey($0.d("startedAt")) == Fmt.dayKey(now()) }) { queueSport(type, [now()]) }
    }
    /// 设置里列哪些：开着的、以前练过的，练得多的排前面
    func sportRows() -> (list: [SportType], sum: String) {
        var n: [String: Int] = [:]; for w in visible { n[w.s("type"), default: 0] += 1 }
        let on = Set(settings.a("types").compactMap { $0.str })
        let gone = typeById.values.filter { t in !types.contains { $0.id == t.id } }.sorted { $0.id < $1.id }
        let l = (types + gone).filter { $0.id != "strength" && (on.contains($0.id) || n[$0.id] != nil) }
        let s = l.enumerated().sorted { a, b in let x = n[a.element.id] ?? 0, y = n[b.element.id] ?? 0; return x != y ? x > y : a.offset < b.offset }.map { $0.element }
        let ok = l.filter { sportTo($0.id) != nil }.count, off = l.filter { sportMap[$0.id]?.isNull == true }.count
        let todo = l.count - ok - off - l.filter { $0.id == "other" && sportUnset("other") }.count
        let sum = [ok > 0 ? "\(ok) 种会写" : "", off > 0 ? "\(off) 种不写" : "", todo > 0 ? "\(todo) 种没选" : ""].filter { !$0.isEmpty }.joined(separator: "，")
        return (s, l.isEmpty ? "现在只开了力量" : sum)
    }
    /// 按体重练这么多分钟大约多少千卡（扣掉躺着不动也会消耗的）
    func sportKcal(_ met: Double, _ min: Double) -> Int { Int(Fmt.round((met - 1) * (bodyWeight() > 0 ? bodyWeight() : 70) * min / 60)) }
    /// 「推荐」：现在选的 + 相近的
    func sportLike(_ type: String, _ cur: String) -> [JSON] {
        let l = cardioList(), n = Self.nameKey(typeOf(type).name), re = Self.SPORT_LIKE[type]
        return l.filter { $0.s("name") == cur } + l.filter { e in
            e.s("name") != cur && ((re.map { Self.has(e.s("name"), $0) } ?? false) || Self.nameKey(e.s("name")).contains(n)) }
    }

    // MARK: 写回

    /// 只算在练的组；HIIT 的强度连休息一起算，用整段
    static func recTimes(_ type: String, _ sets: [JSON]) -> [JSON] { type == "hiit" ? [] : sets.filter { $0.obj != nil && $0.d("d") > 0 } }
    /// 这条记录写成什么：单独选过的（rcjTo，null = 这次不写）优先，不然用设置里的
    func recTo(_ type: String, _ own: JSON?) -> JSON? {
        guard let o = own else { return sportTo(type) }
        if o.isNull { return nil }
        return cardioList().first { $0.s("name") == o.s("name") } ?? o
    }
    func recTo(_ w: JSON) -> JSON? { recTo(w.s("type"), w.obj?["rcjTo"]) }
    /// 队列里的编号：爬楼 climb:日期（2.35 起就是它），别的 sport:运动:日期
    static func sportId(_ type: String, _ ts: Double) -> String { "\(type == "stairs" ? "climb" : "sport:\(type)"):\(Fmt.dayKey(ts))" }
    static func isSportId(_ id: String) -> Bool { has(id, "^(climb|sport:.+):\\d{4}-\\d\\d-\\d\\d$") }
    func queueSport(_ type: String, _ ts: [Double]) {
        guard type != "strength", rcjWriting() else { return }
        for id in Set(ts.map { Self.sportId(type, $0) }).sorted() { queueRcjLog(id) }
    }
    /// 一天同一种运动：写成同一个动作的合成一条，不同档的各一条；nil = 不用发
    func sportPayload(_ id: String) -> JSON? {
        let date = String(id.suffix(10)), type = id.hasPrefix("climb:") ? "stairs" : String(id.dropFirst(6).dropLast(11))
        let all = visible.filter { $0.s("type") == type && Fmt.dayKey($0.d("startedAt")) == date }.sorted { $0.d("startedAt") < $1.d("startedAt") }
        var by: [(to: JSON, trips: [(at: Double, sec: Double)])] = []
        for w in all {
            guard let to = recTo(w) else { continue }
            let l = Self.recTimes(type, w.a("sets"))
            let trips = l.isEmpty ? [(at: w.d("startedAt"), sec: w.d("durationSec"))] : l.map { (at: recEndMs(w, $0, start: w.d("startedAt")) - $0.d("d") * 1000, sec: $0.d("d")) }
            if let i = by.firstIndex(where: { $0.to.s("name") == to.s("name") }) { by[i].trips += trips } else { by.append((to: to, trips: trips)) }
        }
        // 设置里改成不写：今天的拿掉，以前写过的不动
        if by.isEmpty, !all.isEmpty, date != Fmt.dayKey(now()), !all.contains(where: { $0.obj?["rcjTo"]?.isNull == true }) { return nil }
        if by.isEmpty { return ["id": .str(id), "date": .str(date), "deleted": true] }
        let items: [JSON] = by.map { x in
            let min = max(1, Fmt.round(x.trips.reduce(0) { $0 + $1.sec } / 60))
            let note = "FitTime \(x.trips.count) \(type == "stairs" ? "趟" : "次")：" + x.trips.map { "\(Fmt.hm($0.at)) \(Fmt.clock(Fmt.round($0.sec)))" }.joined(separator: "、")
            return ["type": "c", "name": x.to["name"], "met": x.to["met"], "cat": x.to["cat"], "min": .num(min), "note": .str(note)]
        }
        var o: JSON = ["id": .str(id), "date": .str(date), "ask": true, "items": .arr(items)]
        o["same"] = rcjSame[id]
        return o
    }
    /// 「把以前的训练写入日常记」：要写哪些、问的那句
    func pushAllPlan() -> (ids: [String], text: String, no: [String]) {
        let lift = workouts.filter { rcjLoggable($0) }.map { $0.s("id") }
        var order: [String] = [], days: [String: [String]] = [:], no: [String] = []
        for w in visible where w.s("type") != "strength" && w.obj?["rcjTo"]?.isNull != true {
            let t = w.s("type")
            if recTo(w) != nil {
                if days[t] == nil { order.append(t) }
                let id = Self.sportId(t, w.d("startedAt")); if !(days[t] ?? []).contains(id) { days[t, default: []].append(id) }
            } else if !no.contains(typeOf(t).name) { no.append(typeOf(t).name) }
        }
        let what = ((lift.isEmpty ? [] : ["力量 \(lift.count) 次"]) + order.map { "\(typeOf($0).name) \(days[$0]!.count) 天" }).joined(separator: "、")
        let text = "一共：\(what)。\(no.isEmpty ? "" : "\n不写：\(no.joined(separator: "、"))（没选写成什么）。")\n\n已经写过的按现在的内容更新，不会重复；日常记里有同名的会先问你。"
        return (lift + order.flatMap { days[$0]! }, text, no)
    }

    // MARK: 添加运动

    struct AddSport: Equatable { let name: String, cat: String, to: JSON?, ico: String, sets: Bool }
    /// 能加的：日常记里有的（自带的几种不同速度不当成新运动、已经加过的不列）；没连日常记时用自带的一份
    func addSports() -> [AddSport] {
        let have = Set(types.map { Self.baseName($0.name) }), own = Set(Self.SPORT_DEF.map { $0.e.s("name") }.filter { $0 != "羽毛球" })
        var out: [AddSport] = []
        func add(_ n: String, _ cat: String, _ to: JSON?) {
            if have.contains(Self.baseName(n)) || out.contains(where: { $0.name == n }) { return }
            let m = Self.SPORT_MORE.first { $0.n == n }
            out.append(AddSport(name: n, cat: cat, to: to, ico: m?.ico ?? "✨", sets: m?.sets ?? false))
        }
        if !(rcjPlan?.a("cardio") ?? []).isEmpty {
            for e in cardioList() where !own.contains(e.s("name")) && e.s("cat") != "游泳" {
                add(e.s("name").replacingOccurrences(of: "\\s*[(（].*$", with: "", options: .regularExpression), e.s("cat"), e)
            }
        } else { for m in Self.SPORT_MORE { add(m.n, "常见", nil) } }
        return out
    }
    func addSport(_ x: AddSport) {
        let id = "c_" + String(Self.uid().prefix(8))
        settings["customTypes"] = .arr(settings.a("customTypes") + [["id": .str(id), "name": .str(Self.cleanName(x.name, 12)), "ico": .str(x.ico), "sets": .bool(x.sets)]])
        settings["types"] = .arr((settings.a("types").isEmpty ? [.str("strength")] : settings.a("types")) + [.str(id)])
        if let to = x.to { var m = sportMap; m[id] = Self.sportPick(to); setPref("rcj", ["map": .obj(m)]) }
        saveSettings(); applyCustomTypes()
    }
}
