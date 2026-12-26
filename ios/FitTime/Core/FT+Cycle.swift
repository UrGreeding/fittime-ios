import Foundation

/// 1.36.0（App 2.20）：我的周期、动作的记法、同步的偏好（照 web/app.js 同名函数；coreparity.mjs 对拍）
/// 周期 = 自己排的一串训练日（可以有休息日），按顺序轮；内置的 4 套是样板（只能看、复制）；日常记那套（rcj）跟着日常记走
extension FT {
    static let SAMPLE_IDS = ["ppl", "ul", "bro", "full"]
    static let SAMPLE_SHORT = ["ppl": "推拉腿", "ul": "上下肢", "bro": "五分化", "full": "全身"]
    static let KIND_NAMES = ["w": "重量", "bw": "自重", "time": "计时"]
    static let KIND_TIPS = ["w": "不填重量会提醒你补上", "bw": "不填 = 自重，填了是负重", "time": "次数那栏是秒"]

    // MARK: 同步的偏好：{ id: 'cur', scheme } 当前周期；{ id: 'ex', kinds, custom }

    func prefOf(_ id: String) -> JSON? { prefs.first { $0.s("id") == id } }
    func setPref(_ id: String, _ patch: [String: JSON]) {
        var p = prefOf(id) ?? ["id": .str(id)]
        for (k, v) in patch { p[k] = v }
        p["updatedAt"] = .num(now())
        if let i = prefs.firstIndex(where: { $0.s("id") == id }) { prefs[i] = p } else { prefs.append(p) }
        persistPrefs()
    }
    func persistPrefs() { kv.set(Key.prefs, .arr(prefs)); changed(sync: true) }

    // MARK: 动作的记法：w 上重量（0 = 还没填）/ bw 自重（0 = 自重，填了是负重）/ time 计时（次数那栏是秒）

    var exPrefs: JSON { prefOf("ex") ?? [:] }
    /// 自己加的动作（同步的；以前存在这台设备设置里的也认）
    func customExList() -> [JSON] {
        let p = exPrefs["custom"].arr ?? settings["customEx"].arr ?? []
        return p.filter { !$0.b("deleted") }
    }
    func exDefaultKind(_ ex: String) -> String {
        staticEx.contains(ex) ? "time" : Strength.bwEx.contains(ex) || ex.contains("自重") ? "bw" : "w"
    }
    func exKind(_ ex: String) -> String { exPrefs["kinds"][ex].str.flatMap { $0.isEmpty ? nil : $0 } ?? exDefaultKind(ex) }
    func isTimed(_ ex: String) -> Bool { exKind(ex) == "time" }
    func setExKind(_ ex: String, _ k: String) {
        var kinds = exPrefs["kinds"].obj ?? [:]
        if k == exDefaultKind(ex) { kinds.removeValue(forKey: ex) } else { kinds[ex] = .str(k) }
        setPref("ex", ["kinds": .obj(kinds)])
    }
    /// 以前自定义动作存在这台设备的设置里：搬到同步的偏好里（只搬一次）；当前周期跟着同步的偏好
    func applyPrefs() {
        if prefOf("ex")?["custom"].arr == nil, let old = settings["customEx"].arr, !old.isEmpty { setPref("ex", ["custom": .arr(old)]) }
        let cur = prefOf("cur")?.s("scheme") ?? ""
        if !cur.isEmpty && cur != settings.s("splitScheme") && Strength.Split.find(splits, cur) != nil {
            settings["splitScheme"] = .str(cur); kv.set(Key.settings, settings)
        }
        let g = prefOf("goal")?.d("min") ?? 0
        if g > 0 && g != settings.d("goalMin") { settings["goalMin"] = .num(g); kv.set(Key.settings, settings) }
    }
    /// 2.30 每周目标跟账号同步（以前只存在这台设备）
    func setGoal(_ v: Double) {
        guard v != settings.d("goalMin") else { return }
        settings["goalMin"] = .num(v); kv.set(Key.settings, settings); setPref("goal", ["min": .num(v)])
    }
    /// 升级后先同步一次：服务器上还没有，才把这台改过的传上去（没改过的 150 不传，免得盖掉别的设备设的）
    func seedGoal() { if prefOf("goal") == nil && settings.d("goalMin") != 150 { setPref("goal", ["min": settings["goalMin"]]) } }
    /// 分左右的动作名单（2.21 起在设置 →「动作」里加 / 移除，同步；训练里不再有开关）
    func setLR(_ ex: String, _ on: Bool) {
        var lr = exPrefs["lr"].obj ?? [:]; lr[ex] = .bool(on)
        setPref("ex", ["lr": .obj(lr)])
    }
    /// 名单里的动作：k = bw / time / lr
    func ekMembers(_ k: String) -> [String] {
        var seen = Set<String>()
        return Strength.muscles.flatMap { exercisesFor($0.id) }.filter { seen.insert($0).inserted && (k == "lr" ? isLR($0) : exKind($0) == k) }
    }
    /// 加一个自定义动作（名字、部位），同步。2.21 起不问记法：要算自重 / 计时，到名单里加
    func addCustomEx(_ name: String, muscle: String) {
        var custom = exPrefs["custom"].arr ?? settings["customEx"].arr ?? []
        custom.append(["name": .str(name), "muscle": .str(muscle)])
        setPref("ex", ["custom": .arr(custom)])
    }
    func renameCustomEx(_ ex: String, to name: String) {
        var custom = exPrefs["custom"].arr ?? settings["customEx"].arr ?? []
        guard let i = custom.firstIndex(where: { $0.s("name") == ex && !$0.b("deleted") }) else { return }
        custom[i]["name"] = .str(name)
        var kinds = exPrefs["kinds"].obj ?? [:], lr = exPrefs["lr"].obj ?? [:]
        if let k = kinds[ex] { kinds.removeValue(forKey: ex); kinds[name] = k }
        if let k = lr[ex] { lr.removeValue(forKey: ex); lr[name] = k }
        setPref("ex", ["custom": .arr(custom), "kinds": .obj(kinds), "lr": .obj(lr)])
    }
    func deleteCustomEx(_ ex: String) {
        var custom = exPrefs["custom"].arr ?? settings["customEx"].arr ?? []
        guard let i = custom.firstIndex(where: { $0.s("name") == ex && !$0.b("deleted") }) else { return }
        custom[i]["deleted"] = true
        setPref("ex", ["custom": .arr(custom)])
    }

    /// 编辑记录里每组的方块：「自重 × 10」「+10kg × 6」「60kg × 8」「45 秒」；上重量的动作没填重量写「? × 8」
    func recSetText(_ x: JSON) -> String {
        let r = Fmt.n(x.d("r")), w = x.d("w"), ex = x.s("ex")
        if isTimed(ex) { return (w != 0 ? "\(Fmt.n(w))kg · " : "") + "\(r) 秒" }
        if isBW(ex) { let l = loadW(x); return l != 0 ? "+\(Fmt.n(l))kg × \(r)" : "自重 × \(r)" }
        return w != 0 ? "\(Fmt.n(w))kg × \(r)" : "? × \(r)"
    }

    // MARK: 我的周期

    var visCycles: [JSON] { cycles.filter { !$0.b("deleted") } }
    /// 2.21：记录里的计划 —— 记的是样板（比如 ppl）就算到从它复制来的那个周期
    func recSchemeOf(_ scheme: String) -> String { cycleById(scheme) != nil ? scheme : visCycles.first { $0.s("src") == scheme }?.s("id") ?? scheme }
    func schemeName(_ scheme: String) -> String {
        scheme == "rcj" ? "日常记" : cycleById(scheme)?.s("name").nilIfEmpty ?? Strength.Split.find(splits, scheme)?.name ?? ""
    }
    /// 2.21 记录标题「类型 · 计划 · 细节」的后两级（同 web recTitleParts）：周期 → 推拉腿 · 推；我存的计划 → 周末胸背；没按计划 → 自由练；不是力量 → 空
    func recTitleParts(_ w: JSON) -> [String] {
        if w.s("type") != "strength" { return [] }
        if !w.s("tplName").isEmpty { return [w.s("tplName")] }
        guard w["split"].obj != nil else { return ["自由练"] }
        let sc = recSchemeOf(w["split"].s("scheme")), plan = schemeName(sc).nilIfEmpty ?? w.s("planName")
        let day = splitDay(sc, w["split"].s("day"))?.name ?? splitDay(w["split"].s("scheme"), w["split"].s("day"))?.name ?? w.s("dayName")
        return [plan, day].filter { !$0.isEmpty }
    }
    func recTitle(_ w: JSON) -> String { ([typeOf(w.s("type")).name] + recTitleParts(w)).joined(separator: " · ") }
    func cycleById(_ id: String) -> JSON? { id.isEmpty ? nil : cycles.first { $0.s("id") == id && !$0.b("deleted") } }
    func isCycle(_ scheme: String) -> Bool { cycleById(scheme) != nil }
    func persistCycles() { kv.set(Key.cycles, .arr(cycles)); applyCycles(); fixScheme(); changed(sync: true) }
    /// 改一个周期（按 id），存、同步
    func updateCycle(_ id: String, _ f: (inout JSON) -> Void) {
        guard let i = cycles.firstIndex(where: { $0.s("id") == id }) else { return }
        f(&cycles[i]); cycles[i]["updatedAt"] = .num(now())
        persistCycles()
    }
    static func keyAdd(_ k: String, _ n: Int) -> String {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Fmt.cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2] + n, hour: 12)) else { return k }
        return Fmt.dayKey(Fmt.ms(d))
    }
    func dayMuscles(_ items: [JSON]) -> [String] {
        let map = exMuscleMap(); var m: [String] = []
        for it in items { if let x = map[it.s("ex")], !m.contains(x) { m.append(x) } }
        return m.isEmpty ? ["full"] : m
    }
    /// 周期登记成分化方案（记录、统计、补录里认得它）
    func applyCycles() {
        cycleSplits = visCycles.map { c in
            for d in c.a("days") { for it in d.a("items") where it.b("static") { staticEx.insert(it.s("ex")) } }
            return Strength.Split(id: c.s("id"), name: c.s("name"), days: c.a("days").map { d in
                Strength.Day(id: d.s("id"), name: d.s("name"), muscles: d.b("rest") ? [] : dayMuscles(d.a("items")), rest: d.b("rest"))
            }, cycle: true)
        }
        rebuildSplits()
    }
    func rebuildSplits() { splits = rcjSplits + Strength.splits + cycleSplits }
    /// 2.51 正在用的周期删了（这台或者另一台删的、同步过来）：换成还在的（同网页 1.37.28），以前计划卡、训练日都空了
    func fixScheme() {
        guard scheme != "rcj", Strength.Split.find(splits, scheme) == nil else { return }
        settings["splitScheme"] = .str(visCycles.first?.s("id") ?? "ppl"); kv.set(Key.settings, settings)
    }
    static func nextTrainIdx(_ days: [JSON], _ i: Int) -> Int {
        let n = days.count
        for k in stride(from: 1, through: n, by: 1) { let j = (i + k) % n; if !days[j].b("rest") { return j } }
        return i
    }
    /// 从样板复制（升级迁移）来的周期：还没升级的设备按样板记的也算
    func ofScheme(_ w: JSON, _ scheme: String) -> Bool {
        let s = w["split"].s("scheme")
        if s == scheme { return true }
        guard w["split"].obj != nil, let src = cycleById(scheme)?.s("src"), !src.isEmpty else { return false }
        return s == src
    }
    /// 这个周期上次练的（套我存的计划练的不算）
    func cycleLast(_ c: JSON) -> JSON? {
        let id = c.s("id"), dayIds = Set(c.a("days").map { $0.s("id") })
        return visible.filter { $0.s("type") == "strength" && ofScheme($0, id) && !$0.b("tplName") && dayIds.contains($0["split"].s("day")) }
            .max { $0.d("startedAt") < $1.d("startedAt") }
    }
    /// 今天轮到第几天：上次练的那天往后一天，或手动定的「下次轮到」（更晚的那个）；中间过去的日子遇到休息日就跳过
    func cycleToday(_ c: JSON) -> Int {
        let days = c.a("days"), n = days.count
        guard n > 0 else { return -1 }
        let today = Fmt.dayKey(now())
        let idx = { (id: String) in days.firstIndex { $0.s("id") == id } ?? -1 }
        var next = 0, from = today
        let last = cycleLast(c), a = c["anchor"]
        let useA = a.obj != nil && idx(a.s("next")) >= 0
            && (last == nil || (a.n("at").map { $0 > last!.d("startedAt") } ?? (a.s("from") > Fmt.dayKey(last!.d("startedAt")))))
        if let last = last, !useA {
            let i = idx(last["split"].s("day")), lk = Fmt.dayKey(last.d("startedAt"))
            if lk == today {
                let carry = todayCarry(c.s("id"), last["split"].s("day"))
                if days[i].a("items").contains(where: { (carry[$0.s("ex")] ?? 0) < Int($0.d("sets")) }) { return i }
            }
            next = (i + 1) % n; from = Self.keyAdd(lk, 1)
        }
        if useA { next = idx(a.s("next")); from = a.s("from") }
        var pos = next, k = from, g = 0
        while k < today && days[pos].b("rest") && g < n { pos = (pos + 1) % n; k = Self.keyAdd(k, 1); g += 1 }
        return pos
    }
    /// 「增肌 A · 第 2 / 5 天」
    func cyclePosText(_ scheme: String, _ dayId: String) -> String {
        guard let c = cycleById(scheme) else { return "" }
        let days = c.a("days"), i = days.firstIndex { $0.s("id") == dayId }
        return i.map { "\(c.s("name")) · 第 \($0 + 1) / \(days.count) 天" } ?? c.s("name")
    }
    /// 休息日的下一个训练日（「跳过休息，练：xx」）
    func restNext(_ scheme: String) -> (id: String, name: String)? {
        if let c = cycleById(scheme) {
            let p = cycleToday(c); guard p >= 0 else { return nil }
            let d = c.a("days")[Self.nextTrainIdx(c.a("days"), p)]
            return (d.s("id"), d.s("name"))
        }
        guard scheme == "rcj", let P = rcjPlan?["program"], P.obj != nil, let ti = rcjPlan?["today"].n("idx") else { return nil }
        let days = P.a("days"), t = Int(ti)
        for k in stride(from: 1, through: days.count, by: 1) {
            let d = days[(t + k) % days.count]
            if !d.b("rest") && rcjItems[d.s("id")] != nil { return (d.s("id"), splitDay("rcj", d.s("id"))?.name ?? d.s("name")) }
        }
        return nil
    }
    /// 跳过（我的周期）：训练日 → 轮到下一个训练日（中间的休息日一起跳过）；休息日 → 今天就练下一个训练日。
    /// 返回（跳过的那天、轮到的那天、撤销用的旧 anchor）；不能跳返回 nil
    func cycleSkipPlan() -> (from: String, to: String, rest: Bool)? {
        let s = currentScheme()
        guard let c = cycleById(s), active == nil else { return nil }
        let rest = restMode(), days = c.a("days")
        let cur = rest ? cycleToday(c) : (days.firstIndex { $0.s("id") == currentDayId() } ?? -1)
        guard cur >= 0 else { return nil }
        return (days[cur].s("name"), days[Self.nextTrainIdx(days, cur)].s("name"), rest)
    }
    @discardableResult func cycleSkip() -> JSON? {
        let s = currentScheme()
        guard let c = cycleById(s), active == nil else { return nil }
        let rest = restMode(), days = c.a("days")
        let cur = rest ? cycleToday(c) : (days.firstIndex { $0.s("id") == currentDayId() } ?? -1)
        guard cur >= 0 else { return nil }
        let to = days[Self.nextTrainIdx(days, cur)], prev = c["anchor"]
        updateCycle(s) { $0["anchor"] = ["next": .str(to.s("id")), "from": .str(Fmt.dayKey(now())), "at": .num(now())] }
        pickedDay = nil; pickedTpl = nil; savePick(); curExPicked = false
        return prev
    }
    func cycleUndoSkip(_ scheme: String, _ prev: JSON) { updateCycle(scheme) { $0["anchor"] = prev } }

    /// 复制样板 / 周期 → 我的周期（深拷贝）。from：样板 id 或周期
    @discardableResult func copyCycle(sample: String? = nil, cycle: JSON? = nil, name: String, id: String? = nil) -> JSON {
        var days: [JSON]
        if let sid = sample {
            days = (Strength.Split.find(splits, sid)?.days ?? []).map { d in
                var o: JSON = ["id": .str(d.id), "name": .str(d.name)]
                if d.rest { o["rest"] = true } else { o["items"] = .arr(getPlan("\(sid):\(d.id)").map { $0.json }) }
                return o
            }
        } else { days = cycle?.a("days") ?? [] }
        var ids = Set<String>()
        for i in days.indices {
            var id = days[i].s("id")
            while ids.contains(id) { id = days[i].s("id") + String(UUID().uuidString.lowercased().prefix(3)) }
            ids.insert(id); days[i]["id"] = .str(id)
        }
        let nm = String(name.prefix(30))
        var c: JSON = ["id": .str(id ?? "c" + String(Self.uid().replacingOccurrences(of: "-", with: "").prefix(12))), "name": .str(nm.isEmpty ? "我的周期" : nm),
                       "days": .arr(days), "createdAt": .num(now()), "updatedAt": .num(now())]
        if let sid = sample { c["src"] = .str(sid) }
        cycles.append(c); persistCycles()
        return c
    }
    func setCurScheme(_ id: String) {
        guard Strength.Split.find(splits, id) != nil, active == nil else { return }
        settings["splitScheme"] = .str(id); kv.set(Key.settings, settings); setPref("cur", ["scheme": .str(id)])
        pickedDay = nil; pickedTpl = nil; savePick(); curExPicked = false
    }
    /// 1.36.0 升级：以前在用的那套（和改过动作的那几套）各复制一份成「我的周期」，接着上次练到的那天往后轮。只做一次
    func migrateCycles() {
        if settings.b("cyclesV1") { return }
        settings["cyclesV1"] = 1
        if visCycles.isEmpty {
            let live = plansList.filter { !$0.b("deleted") }
            var used = Set(live.map { String($0.s("id").split(separator: ":").first ?? "") }.filter { Self.SAMPLE_IDS.contains($0) })
            if Self.SAMPLE_IDS.contains(settings.s("splitScheme")) { used.insert(settings.s("splitScheme")) }
            if used.isEmpty && settings.s("splitScheme") != "rcj" { used.insert("ppl") }
            for sid in Self.SAMPLE_IDS where used.contains(sid) {
                let edited = live.contains { $0.s("id").hasPrefix(sid + ":") }
                let c = copyCycle(sample: sid, name: (Self.SAMPLE_SHORT[sid] ?? sid) + (edited ? "（我改过的）" : ""), id: "cm-\(sid)")
                if let last = lastStrength(sid) {
                    let days = c.a("days")
                    if let i = days.firstIndex(where: { $0.s("id") == last["split"].s("day") }) {
                        let q = (i + 1) % days.count
                        updateCycle(c.s("id")) { $0["anchor"] = ["next": .str(days[q].s("id")), "from": .str(Self.keyAdd(Fmt.dayKey(last.d("startedAt")), 1))] }
                    }
                }
                if sid == settings.s("splitScheme") { settings["splitScheme"] = .str(c.s("id")); setPref("cur", ["scheme": .str(c.s("id"))]) }
            }
            persistCycles()
        } else if Strength.Split.find(splits, settings.s("splitScheme")) == nil || Self.SAMPLE_IDS.contains(settings.s("splitScheme")) {
            let cur = prefOf("cur")?.s("scheme") ?? ""
            settings["splitScheme"] = .str(!cur.isEmpty && Strength.Split.find(splits, cur) != nil ? cur : visCycles[0].s("id"))
        }
        kv.set(Key.settings, settings)
    }
}

// MARK: 日常记的周期：跳过写回日常记（把今天改成练下一个训练日），日常记照它的规则往后排
extension FT {
    /// 跳过的那天、轮到的那天（名字和 id）；不能跳返回 nil
    func rcjSkipPlan() -> (from: String, to: String, toId: String, rest: Bool)? {
        guard let P = rcjPlan?["program"], P.obj != nil, active == nil else { return nil }
        let rest = restMode(), days = P.a("days")
        let ci = rest ? (rcjPlan?["today"].n("idx").map { Int($0) } ?? -1) : (days.firstIndex { $0.s("id") == currentDayId() } ?? -1)
        guard ci >= 0, !days.isEmpty else { return nil }
        let name = { [self] (d: JSON) in splitDay("rcj", d.s("id"))?.name ?? d.s("name") }
        for k in stride(from: 1, through: days.count, by: 1) {
            let d = days[(ci + k) % days.count]
            if !d.b("rest") && rcjItems[d.s("id")] != nil { return (name(days[ci]), name(d), d.s("id"), rest) }
        }
        return nil
    }
    /// 写回日常记；返回错误说明（nil = 好了）
    func rcjSkip(to day: String) async -> String? {
        do { _ = try await rcjApi("POST", "/today", ["day": .str(day)]) } catch { return (error as? APIError)?.message ?? error.localizedDescription }
        pickedDay = nil; pickedTpl = nil; savePick(); curExPicked = false
        _ = await loadRcjPlan()
        return nil
    }
}
