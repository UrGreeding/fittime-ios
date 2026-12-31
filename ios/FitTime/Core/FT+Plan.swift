import Foundation

/// 日常记算好的今天的目标：次数上限、这次建议几次、为什么、是不是加了
/// 今天的目标：日常记算好的（只有 hi / r / why / up），或者 2.34 起自己排的计划里设了练法、这边算的（还有 kg / rest）
struct RcjGoal: Equatable { var hi: Int, r: Double, why: String, up: Bool; var kg: Double? = nil, rest: Int? = nil }

/// 选计划、训练日、今天已做的组、日常记计划映射（照 web/app.js 的 getPlan / suggestedDayId / applyRcjPlan / rcjSuggest…）
extension FT {
    static let PICK_RESET_MS = 10.0 * 60 * 1000
    static let RCJ_MODE = ["carry": "循环，没练就顺延", "calendar": "循环，按日历走", "weekly": "按星期固定"]

    var scheme: String { settings.s("splitScheme") }
    func currentScheme() -> String { active?["split"].s("scheme").nilIfEmpty ?? scheme }
    func splitDay(_ scheme: String, _ day: String) -> Strength.Day? { Strength.Split.find(splits, scheme)?.days.first { $0.id == day } }
    func currentDayId() -> String { active?["split"].s("day").nilIfEmpty ?? pickedDay ?? suggestedDayId() }
    func planKey() -> String { "\(currentScheme()):\(currentDayId())" }

    func curTpl() -> JSON? {
        let id = active.map { $0.s("tpl") } ?? (pickedTpl ?? "")
        guard !id.isEmpty else { return nil }
        return templates.first { $0.s("id") == id && !$0.b("deleted") }
    }
    func customPlan(_ key: String? = nil) -> JSON? {
        let k = key ?? planKey()
        return plansList.first { $0.s("id") == k && !$0.b("deleted") }
    }
    /// 2.33 日常记的渐进练法（8×8、次数区间）今天的目标：只有照日常记的计划练才有；在 FitTime 改过的、我存的计划没有（照 web goalOf）
    func goalOf(_ ex: String, _ key: String? = nil) -> RcjGoal? {
        let k = key ?? (curTpl() != nil ? "" : planKey())
        if k.hasPrefix("rcj:"), customPlan(k) == nil, let g = rcjGoals[String(k.dropFirst(4))]?[ex] { return g }
        return localGoal((k.isEmpty ? getPlan() : getPlan(k)).first { $0.ex == ex }) // 2.34：自己排的计划里设了练法的
    }
    /// "周期 id:训练日 id" → 我的周期里的那一天（周期下标、天下标）
    func cycleDay(_ key: String) -> (ci: Int, di: Int)? {
        guard let i = key.firstIndex(of: ":") else { return nil }
        let cid = String(key[..<i]), did = String(key[key.index(after: i)...])
        guard let ci = cycles.firstIndex(where: { $0.s("id") == cid && !$0.b("deleted") }),
              let di = cycles[ci].a("days").firstIndex(where: { $0.s("id") == did }) else { return nil }
        return (ci, di)
    }
    /// 计划：模板 > 我的周期里的这一天 > 自己改过的 > 日常记 > 默认
    func getPlan(_ key: String? = nil) -> [PItem] {
        var k = key ?? ""
        if key == nil { if let t = curTpl() { return t.a("items").map(PItem.init) }; k = planKey() }
        if let cd = cycleDay(k) { return cycles[cd.ci]["days"][cd.di].a("items").map(PItem.init) }
        if let c = customPlan(k) { return c.a("items").map(PItem.init) }
        if k.hasPrefix("rcj:") { return rcjItems[String(k.dropFirst(4))] ?? [] }
        return (Strength.defaultPlans[k] ?? []).map { PItem(ex: $0.0, sets: $0.1, reps: $0.2) }
    }
    /// at：改哪份（2.21 结束训练后「加进计划」用；不给 = 今天的计划）
    func setPlan(_ list: [PItem], at: (tpl: String?, key: String)? = nil) {
        if let tid = at.map({ $0.tpl }) ?? curTpl()?.s("id") { updateTpl(tid, ["items": .arr(list.map { $0.json })]); return }
        let key = at?.key ?? planKey(), items = JSON.arr(list.map { $0.json })
        if let cd = cycleDay(key) { // 我的周期：改的就是周期里这一天
            var days = cycles[cd.ci].a("days"); days[cd.di]["items"] = items
            cycles[cd.ci]["days"] = .arr(days); cycles[cd.ci]["updatedAt"] = .num(now()); persistCycles(); return
        }
        if let i = plansList.firstIndex(where: { $0.s("id") == key }) {
            plansList[i]["items"] = items; plansList[i]["deleted"] = nil; plansList[i]["updatedAt"] = .num(now())
        } else { plansList.append(["id": .str(key), "items": items, "updatedAt": .num(now())]) }
        persistPlans()
    }
    func updateTpl(_ id: String, _ patch: [String: JSON]) {
        guard let i = templates.firstIndex(where: { $0.s("id") == id }) else { return }
        for (k, v) in patch { templates[i][k] = v }
        templates[i]["updatedAt"] = .num(now())
        if templates[i].s("source") == "rcj" { templates[i]["edited"] = true }
        persistTemplates()
    }

    // MARK: 开练前选的（训练日 / 模板）：每次打开或离开 ≥10 分钟回来，回到日常记今天要练的
    func savePick() {
        kv.set(Key.pick, ["date": .str(Fmt.dayKey(now())), "scheme": .str(scheme), "day": JSON(pickedDay), "tpl": JSON(pickedTpl)])
    }
    func restorePick() { _ = resetPick() } // 1.35.50：打开时不沿用上次点的
    @discardableResult func resetPick() -> Bool {
        if active != nil { return false }
        let was = [pickedDay ?? "", pickedTpl ?? "", selectedType].joined(separator: "|")
        pickedDay = nil; pickedTpl = nil; kv.remove(Key.pick); curExPicked = false
        if enabledTypes().contains(where: { $0.id == "strength" }) { selectedType = "strength"; kv.set(Key.lastType, .str(selectedType)) }
        return was != ["", "", selectedType].joined(separator: "|")
    }

    // MARK: 今天做了几组
    /// 同一天分几次练：今天已经练过的同一个训练日，做过的组算进计划进度
    /// tpl：按我存的计划练的只算同一个计划的（2.51，和 mergeBase 一样；以前早上按计划练的组会算进周期同一天）
    func todayCarry(_ scheme: String, _ day: String, tpl: String = "") -> [String: Int] {
        var out: [String: Int] = [:]; let today = Fmt.dayKey(now())
        for w in visible where w.s("type") == "strength" && ofScheme(w, scheme) && w["split"].s("day") == day && w.s("tplName") == tpl && Fmt.dayKey(w.d("startedAt")) == today {
            for x in Self.setsOf(w) { out[x.s("ex"), default: 0] += 1 }
        }
        return out
    }
    func carryNow() -> [String: Int] {
        if let a = active { return (a["carry"].obj ?? [:]).mapValues { $0.int ?? 0 } }
        return todayCarry(currentScheme(), currentDayId(), tpl: curTpl()?.s("name") ?? "")
    }
    func doneSets(_ ex: String) -> Int { (active?.a("laps") ?? []).filter { $0.s("ex") == ex }.count + (carryNow()[ex] ?? 0) }
    func nextPlanItem() -> PItem? { getPlan().first { doneSets($0.ex) < $0.sets } }
    func carryText() -> String { let n = carryNow().values.reduce(0, +); return n > 0 ? "　今天已练 \(n) 组，接着练剩下的" : "" }

    func lastStrength(_ scheme: String) -> JSON? {
        visible.filter { $0.s("type") == "strength" && ofScheme($0, scheme) }.max { $0.d("startedAt") < $1.d("startedAt") }
    }
    func suggestedDayId(_ sch: String? = nil) -> String {
        let scheme = sch ?? self.scheme
        if scheme == "rcj", let id = rcjSuggest() { return id }
        if let cy = cycleById(scheme) { let p = cycleToday(cy); return p >= 0 ? cy.a("days")[p].s("id") : "" }
        guard let days = Strength.Split.find(splits, scheme)?.days, !days.isEmpty else { return "" }
        guard let last = lastStrength(scheme) else { return days[0].id }
        let lastDay = last["split"].s("day")
        if Fmt.dayKey(last.d("startedAt")) == Fmt.dayKey(now()) && days.contains(where: { $0.id == lastDay }) {
            let carry = todayCarry(scheme, lastDay)
            if getPlan("\(scheme):\(lastDay)").contains(where: { (carry[$0.ex] ?? 0) < $0.sets }) { return lastDay }
        }
        let i = days.firstIndex { $0.id == lastDay } ?? -1
        return days[(i + 1) % days.count].id
    }

    // MARK: 日常记计划 → 分化方案 rcj
    func applyRcjPlan() {
        rcjItems = [:]; rcjGoals = [:]
        var days: [Strength.Day] = []
        let P = rcjPlan?["program"]
        if let P = P, P.obj != nil {
            let map = exMuscleMap()
            for d in P.a("days") {
                if d.b("rest") || d.a("items").isEmpty { continue }
                let items = d.a("items").map(PItem.init)
                for it in d.a("items") where it.b("static") { staticEx.insert(it.s("ex")) }
                rcjItems[d.s("id")] = items
                rcjGoals[d.s("id")] = (d["goals"].obj ?? [:]).mapValues { RcjGoal(hi: Int($0.d("hi")), r: $0.d("r"), why: $0.s("why"), up: $0.b("up")) }
                var mus: [String] = []
                for it in items { if let m = map[it.ex], !mus.contains(m) { mus.append(m) } }
                let name = d.s("name"), short = name.replacingOccurrences(of: "（.*?）|\\(.*?\\)", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                days.append(Strength.Day(id: d.s("id"), name: short.isEmpty ? name : short, muscles: mus.isEmpty ? ["full"] : mus))
            }
        }
        rcjSplits = days.isEmpty ? [] : [Strength.Split(id: "rcj", name: "日常记 · \(P?.s("name") ?? "")", days: days)]
        rebuildSplits()
        if Strength.Split.find(splits, scheme) == nil { settings["splitScheme"] = .str(visCycles.first?.s("id") ?? "ppl"); kv.set(Key.settings, settings) }
    }
    func rcjSuggest() -> String? {
        guard let P = rcjPlan?["program"], P.obj != nil, let t = rcjPlan?["today"], let idx0 = t.n("idx").map({ Int($0) }) else { return nil }
        let days = P.a("days"), n = days.count, today = Fmt.dayKey(now())
        guard t.s("date") == today, idx0 >= 0, idx0 < n else { return nil }
        func trainable(_ j: Int) -> Bool { !days[j].b("rest") && rcjItems[days[j].s("id")] != nil }
        func nextTrain(_ i: Int) -> Int { for k in 1...max(1, n) { let j = (i + k) % n; if trainable(j) { return j } }; return i }
        var idx = idx0
        if P.s("mode") == "carry", t.s("status") != "done", let last = lastStrength("rcj"), Fmt.dayKey(last.d("startedAt")) < today, last["split"].s("day") == days[idx].s("id") { idx = nextTrain(idx) }
        if !trainable(idx) { idx = nextTrain(idx) }
        return days[idx].s("id")
    }
    func rcjRestToday() -> Bool {
        guard let P = rcjPlan?["program"], P.obj != nil, let t = rcjPlan?["today"], let idx = t.n("idx").map({ Int($0) }), t.s("date") == Fmt.dayKey(now()) else { return false }
        return t.b("rest") || P["days"][idx].b("rest") || t.s("status") == "rest" || t.s("status") == "skipped"
    }
    /// 留空：跟着日常记的计划 / 我的周期、今天休息、还没开始、今天也没自己选天或模板
    func restMode() -> Bool {
        guard active == nil, pickedDay == nil, pickedTpl == nil else { return false }
        let s = currentScheme()
        return s == "rcj" ? rcjRestToday() : isCycle(s) && splitDay(s, suggestedDayId(s))?.rest == true
    }
    /// 2.60 休息日能开始哪些运动：设置 › 运动类型 里每个运动自己一个「休息日也能开始」，不选的记在 restOff
    func restOff(_ type: String) -> Bool { settings.a("restOff").contains { $0.str == type } }
    /// 这个运动休息日能不能开始：力量训练始终按日常记的计划停；别的默认能开始（练完照样写回日常记），单独关掉的除外
    func restAllowed(_ type: String) -> Bool { type != "strength" && !restOff(type) }
    /// 今天休息日挡不挡这个运动（补记锁屏上已经开始的不走这里）
    func restBlocked(_ type: String? = nil) -> Bool {
        guard restMode() else { return false }
        return !restAllowed(type ?? active?.s("type") ?? selectedType)
    }
    func rcjRestWhy() -> String {
        let t = rcjPlan?["today"] ?? .null, d = rcjPlan?["program"]["days"][Int(t.d("idx"))] ?? .null
        return t.s("status") == "rest" ? "改成休息，原计划\(d.s("name"))" : t.s("status") == "skipped" ? "跳过了\(d.s("name"))" : "休息日"
    }
    func rcjTodayText() -> String {
        guard let P = rcjPlan?["program"], P.obj != nil, let t = rcjPlan?["today"], t.s("date") == Fmt.dayKey(now()) else { return "" }
        guard let idx = t.n("idx").map({ Int($0) }) else { return "　日常记计划从 \(P.s("start")) 开始" }
        let d = P["days"][idx], st = t.s("status")
        return "　日常记今天：\(d.b("rest") ? "休息日" : d.s("name"))" + (st == "done" ? "（已练）" : st == "skipped" ? "（已跳过）" : st == "rest" ? "（改成休息）" : "")
    }
}

extension Strength.Split {
    static func find(_ list: [Strength.Split], _ id: String) -> Strength.Split? { list.first { $0.id == id } }
}
extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
