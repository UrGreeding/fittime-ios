import Foundation

/// 计时：开始 / 暂停 / 记一组 / 左右 / 改组删组、换动作、换训练日（照 web/app.js runAct / replayOne / editLap / deleteLap / pickDay）
extension FT {
    func pausedSec(_ t: Double? = nil) -> Double {
        guard let a = active else { return 0 }
        let now = t ?? self.now(), p = a.n("pausedAt")
        return (a.d("pausedMs") + (p != nil ? now - p! : 0)) / 1000
    }
    func activeMs(_ t: Double? = nil) -> Double {
        guard let a = active else { return 0 }
        return (a.n("pausedAt") ?? (t ?? now())) - a.d("startedAt") - a.d("pausedMs")
    }
    func viewing() -> Bool { guard let o = active?["owner"], o.obj != nil else { return false }; return o.s("dev") != devId }

    /// 计时页上当前动作：训练中按记下的，没开始按计划下一个
    func syncCurEx() {
        guard (active?.s("type") ?? selectedType) == "strength", !restBlocked("strength") else { return }
        if let c = active?.s("curEx"), !c.isEmpty { curEx = c; return }
        if !curExPicked || curEx.isEmpty {
            let plan = getPlan()
            let day = splitDay(currentScheme(), currentDayId()) ?? Strength.Split.find(splits, currentScheme())?.days.first
            curEx = (nextPlanItem() ?? plan.first)?.ex ?? exercisesFor(day?.muscles.first ?? "chest").first ?? ""
        }
    }

    /// 训练控制按钮做的事。v = 这一组的 { ex, w, r }（App 上点的都带着）
    @discardableResult
    func runAct(_ act: String, at: Double? = nil, ex: String? = nil, w: Double? = nil, r: Double? = nil, replay: Bool = false) -> Bool {
        let t = at ?? now()
        if act == "start" {
            if active != nil { return false }
            // 2.51 补记锁屏 / 小组件 / Siri 上已经开始的：不再拦休息日（以前拦下后后面记的组全对不上，整次训练丢了）
            // 2.60 休息日只挡力量训练；别的运动（跑步、骑行…）看设置「休息日也能练别的」
            if restBlocked() && !replay {
                onToast?(selectedType != "strength" ? "日常记今天休息。设置 › 运动类型 里可以给「\(typeById[selectedType]?.name ?? selectedType)」打开「休息日也能开始」"
                    : (scheme == "rcj" ? "日常记今天休息。想练的话点「换」选一天" : "今天是休息日。想练的话点「跳过休息」或「换」"))
                return false
            }
            syncCurEx()
            let split: JSON = ["scheme": .str(scheme), "day": .str(currentDayId())], tplId = curTpl()?.s("id"), tplName = curTpl()?.s("name") ?? ""
            let base = selectedType == "strength" ? mergeBase(split, curTpl()?.s("name") ?? "", t) : nil
            var a: JSON = ["type": .str(selectedType), "startedAt": .num(t), "pausedMs": 0, "pausedAt": .null, "laps": []]
            a["pausedAt"] = .null
            if selectedType == "strength" {
                let carry = todayCarry(split.s("scheme"), split.s("day"), tpl: tplName)
                a["split"] = split; a["curEx"] = .str(curEx); a["tpl"] = JSON(tplId)
                if !carry.isEmpty { a["carry"] = .obj(carry.mapValues { JSON($0) }) }
                pickedDay = nil; pickedTpl = nil
            }
            active = a
            if selectedType == "strength" { savePick() }
            saveActive(); roomStatus("rest")
            if let b = base { onToast?("接着 \(Fmt.hm(b.d("startedAt"))) 那次练，算同一次训练 💪") }
            return true
        }
        guard var a = active else { return false }
        switch act {
        case "pause":
            if a.has("pausedAt") { return false }
            a["pausedAt"] = .num(t)
        case "resume":
            guard let p = a.n("pausedAt") else { return false }
            a["pausedMs"] = .num(a.d("pausedMs") + t - p); a["pausedAt"] = nil; a["finishHold"] = nil
        case "setstart":
            a["setAt"] = .num(Fmt.round(activeMs(t) / 1000)); a["sideAt"] = nil
            active = a; saveActive(); roomStatus("set"); return true
        case "unset": // 2.28 撤销「开始第 N 组」（网页 runAct 的 unset）
            guard a.has("setAt") else { return false }
            a["setAt"] = nil; a["sideAt"] = nil
            active = a; saveActive(); roomStatus("rest"); return true
        case "side":
            guard a.has("setAt") else { return false }
            a["sideAt"] = .num(Fmt.round(activeMs(t) / 1000))
        case "lap":
            var lap: JSON = ["t": .num(Fmt.round(activeMs(t) / 1000)), "at": .num(t)]
            if isSets(a.s("type")), let setAt = a.n("setAt") {
                let laps = a.a("laps"), lt = lap.d("t")
                lap["d"] = .num(max(0, lt - setAt))
                if let prevT = laps.last?.n("t") { lap["rb"] = .num(max(0, setAt - prevT)) }
                if let sideAt = a.n("sideAt") { lap["lr"] = [.num(max(0, sideAt - setAt)), .num(max(0, lt - sideAt))] }
            }
            if a.s("type") == "strength" {
                let e = ex ?? curEx, reps = r ?? 0
                var wt = w ?? 0
                if e.isEmpty { onToast?("先选择一个动作"); return false }
                if reps == 0 { onToast?("请填写次数"); return false }
                if wt != 0 && isBW(e) && loadW(["ex": .str(e), "w": .num(wt)]) == 0 { wt = 0 } // 自重动作填了自己的体重：按自重记
                let best = exStats(e).best
                lap["ex"] = .str(e); lap["w"] = .num(wt); lap["r"] = .num(reps)
                if wt == 0 && isBW(e) && bodyWeight() != 0 { lap["bw"] = .num(bodyWeight()) }
                a["laps"] = .arr(a.a("laps") + [lap]); a["setAt"] = nil; a["sideAt"] = nil
                active = a; forgetTyped(e)
                var l = lap; l["rest"] = .num(Double(restAfter(e)))
                a["laps"] = .arr(a.a("laps").dropLast() + [l]); active = a
                var msgs: [String] = []
                if wt > 0 && best > 0 && wt > best { msgs.append("🎉 \(e) 新纪录 \(Fmt.n(wt)) kg") }
                var planDone = false
                if let item = getPlan().first(where: { $0.ex == e }), doneSets(e) == item.sets {
                    if let next = nextPlanItem() { curEx = next.ex; a["curEx"] = .str(next.ex); curExPicked = false; msgs.append("✅ \(e) 完成，下一个：\(next.ex)") }
                    else { planDone = true }
                }
                active = a; saveActive()
                if !msgs.isEmpty { onToast?(msgs.joined(separator: " · ")) }
                roomDone(e)
                if planDone { onPlanDone?() }
                return true
            }
            a["laps"] = .arr(a.a("laps") + [lap]); a["setAt"] = nil
        case "finish":
            if !a.has("pausedAt") { a["pausedAt"] = .num(t); a["finishHold"] = true }
        default: return false
        }
        active = a; saveActive(); return true
    }

    /// 多休息一会：只把这次休息加长
    @discardableResult func addRest(_ sec: Int) -> Bool {
        guard var a = active, var laps = a.arr("laps"), var l = laps.last, !a.has("pausedAt"), !a.has("setAt") else { return false }
        l["add"] = .num(min(1800, l.d("add") + Double(sec)))
        if l.has("rest") { l["rest"] = .num(Double(restAfter(l.s("ex"))) + l.d("add")) }
        laps[laps.count - 1] = l; a["laps"] = .arr(laps); active = a; saveActive(); return true
    }

    /// 原生计时页 / 锁屏 / 小组件上点的，按点的时间记（网页 ftReplay / replayOne）
    static let replayActs: Set<String> = ["start", "setstart", "unset", "side", "lap", "pause", "resume", "rest", "edit", "pick", "lrtoggle"]
    static let replayPaused: Set<String> = ["resume", "edit", "pick", "lrtoggle"]
    @discardableResult
    func replay(_ list: [PendingAct]) -> Int {
        var n = 0
        for p in list where Self.replayActs.contains(p.act) && p.at > 0 && !viewing() {
            if p.act == "start" ? active != nil : (active == nil || active!.d("startedAt") != p.id || (active!.has("pausedAt") && !Self.replayPaused.contains(p.act))) { continue }
            if replayOne(p, at: min(now(), p.at)) { n += 1 }
        }
        return n
    }
    /// 2.51 练到一半换了计划（我存的计划 ↔ 周期那天）：「今天已练」按新的重算（同网页 refreshCarry）
    func refreshCarry() {
        guard var a = active, a["split"].obj != nil else { return }
        let c = todayCarry(a["split"].s("scheme"), a["split"].s("day"), tpl: curTpl()?.s("name") ?? "")
        a["carry"] = c.isEmpty ? nil : .obj(c.mapValues { JSON($0) })
        active = a
    }
    func replayOne(_ p: PendingAct, at: Double) -> Bool {
        switch p.act {
        case "rest": let before = active?.a("laps").last?.d("add") ?? 0; addRest(max(1, min(1800, p.sec ?? 0))); return (active?.a("laps").last?.d("add") ?? 0) != before
        case "edit":
            guard let ex = p.ex, !ex.isEmpty else { return false }
            rememberTyped(ex, w: max(0, p.w ?? 0), r: max(0, p.r ?? 0)); changed(sync: false); return true
        case "pick":
            guard let ex = p.ex, !ex.isEmpty, ex != curEx else { return false }
            curEx = ex; curExPicked = true; active?["curEx"] = .str(ex); saveActive(); return true
        case "lrtoggle":
            guard let ex = p.ex, !ex.isEmpty, !isTimed(ex) else { return false }
            setLR(ex, p.on ?? false); return true
        case "lap": return runAct("lap", at: at, ex: p.ex, w: p.w, r: p.r)
        case "start":
            // 照锁屏上开始的那个补记：App 打开时选择已经重置成力量 / 建议的那天了
            if active == nil, let t = p.type, typeById[t] != nil {
                selectedType = t
                if t == "strength" {
                    if let d = p.day, (Strength.Split.find(splits, scheme)?.days ?? []).contains(where: { $0.id == d && !$0.rest }) { pickedDay = d }
                    if let id = p.tpl, templates.contains(where: { $0.s("id") == id && !$0.b("deleted") }) { pickedTpl = id }
                }
            }
            return runAct("start", at: at, replay: true)
        default: return runAct(p.act, at: at, replay: true)
        }
    }

    // MARK: 改已记的组
    @discardableResult func editLap(_ i: Int, w: Double, r: Double) -> Bool {
        guard var a = active, var laps = a.arr("laps"), i >= 0, i < laps.count else { return false }
        var l = laps[i]
        if !l.s("ex").isEmpty {
            l["w"] = .num(w); l["r"] = .num(r)
            if w == 0 && isBW(l.s("ex")) && bodyWeight() != 0 { l["bw"] = .num(bodyWeight()) } else { l["bw"] = nil }
        }
        laps[i] = l; a["laps"] = .arr(laps); active = a; saveActive(); return true
    }
    @discardableResult func deleteLap(_ i: Int) -> Bool {
        guard var a = active, var laps = a.arr("laps"), i >= 0, i < laps.count else { return false }
        let gone = laps.remove(at: i)
        if !gone.s("id").isEmpty { a["gone"] = .arr(a.a("gone") + [gone["id"]]) }
        a["laps"] = .arr(laps); active = a; saveActive(); return true
    }
    /// 2.27 去掉计划外的动作（照网页 dropExtra）：这次练的几组一起删，回到计划里下一个没练完的；存的计划不变
    struct Dropped { let ex: String, cur: Bool, laps: [JSON], at: Double }
    func dropExtra(_ ex: String) -> Dropped {
        let cur = ex == curEx, laps = (active?.a("laps") ?? []).filter { $0.s("ex") == ex }, at = active?.d("startedAt") ?? 0
        if var a = active, !laps.isEmpty {
            a["laps"] = .arr(a.a("laps").filter { $0.s("ex") != ex })
            a["gone"] = .arr(a.a("gone") + laps.filter { !$0.s("id").isEmpty }.map { $0["id"] }) // 跨设备合并时别又加回来
            active = a
        }
        if cur {
            let next = (nextPlanItem() ?? getPlan().first)?.ex ?? ""
            curEx = next; curExPicked = false
            if active != nil { active?["curEx"] = next.isEmpty ? .null : .str(next) }
        }
        if active != nil { saveActive(); resetAlerts(passed: true) } else { changed(sync: false) }
        return Dropped(ex: ex, cur: cur, laps: laps, at: at)
    }
    @discardableResult func undoDropExtra(_ u: Dropped) -> Bool {
        guard (active?.d("startedAt") ?? 0) == u.at, !viewing() else { return false }
        if var a = active, !u.laps.isEmpty {
            // 换新编号：旧编号已经记成删掉的，服务器不会再收
            let back = u.laps.map { l in var l = l; l["id"] = nil; return l }
            a["laps"] = .arr((a.a("laps") + back).sorted { $0.d("t") < $1.d("t") }); active = a
        }
        if u.cur, !(active?.has("setAt") ?? false) { curEx = u.ex; curExPicked = true; if active != nil { active?["curEx"] = .str(u.ex) } }
        if active != nil { saveActive(); resetAlerts(passed: true) } else { changed(sync: false) }
        return true
    }
    /// 改一组的时间：开始 = 上一组结束 + 组前休息，结束 = 开始 + 用时；后面那组开始的时刻不动
    static func retimeLap(_ laps: inout [JSON], _ i: Int, d d0: Double, rb: Double?, lr: [Double]? = nil, nowT: Double = .infinity) -> Bool {
        guard i >= 0, i < laps.count, laps[i].has("d") else { return false }
        var l = laps[i], d = d0
        let prevT: Double? = i > 0 ? laps[i - 1].n("t") : nil
        let next: JSON? = i + 1 < laps.count ? laps[i + 1] : nil
        let nextStart: Double = next.map { n in n.has("rb") ? l.d("t") + n.d("rb") : (n.n("t").map { $0 - n.d("d") } ?? .infinity) } ?? nowT
        if let lr = lr { d = lr[0] + lr[1] }
        var start = l.has("rb") && prevT != nil && rb != nil ? prevT! + max(0, rb!) : l.d("t") - l.d("d")
        let end = min(start + max(0, d), nextStart); start = min(start, end)
        if l.d("at") != 0 { l["at"] = .num(l.d("at") + (end - l.d("t")) * 1000) }
        l["t"] = .num(end); l["d"] = .num(end - start)
        if l.has("rb"), let p = prevT { l["rb"] = .num(start - p) }
        if let lr = lr { let a = min(lr[0], l.d("d")); l["lr"] = [.num(a), .num(l.d("d") - a)] }
        laps[i] = l
        if var n = next, n.has("rb") { n["rb"] = .num(max(0, nextStart - end)); laps[i + 1] = n }
        return true
    }

    /// 2.44 改一组的开始、用时（训练里第几秒）：不能和前后的组重叠——开始最早到上一组结束，结束最晚到下一组开始 / 现在；
    /// 下一组开始的时刻不动，它的组前休息跟着变。第 1 组可以早于训练开始：所有组往后挪，shift = 训练开始要提前几秒。
    /// keep：只改这组、不挪（编辑记录：保存时开始时间改了再一起挪）。照网页 spanLap
    @discardableResult
    static func spanLap(_ laps: inout [JSON], _ i: Int, start s0: Double, d d0: Double, lr: [Double]? = nil, nowT: Double = .infinity, keep: Bool = false) -> (lo: Bool, hi: Bool, shift: Double)? {
        guard i >= 0, i < laps.count, laps[i].obj != nil, laps[i].has("d") else { return nil }
        var l = laps[i]
        let prevT: Double = i > 0 ? (laps[i - 1].num ?? laps[i - 1].n("t") ?? -.infinity) : -.infinity
        let next: JSON? = i + 1 < laps.count ? laps[i + 1] : nil
        let nextStart: Double = next.map { n in n.num ?? (n.has("rb") ? l.d("t") + n.d("rb") : (n.n("t").map { $0 - n.d("d") } ?? .infinity)) } ?? nowT
        let start = s0.rounded(), d = max(0, (lr.map { $0[0] + $0[1] } ?? d0).rounded())
        // 结束 = 填的开始 + 用时；开始碰到上一组结束就停在那，结束不跟着往后推（改开始 = 结束不动）
        let e = min(max(start + d, prevT), nextStart), s = min(max(start, prevT), e)
        let r = (lo: start < prevT, hi: start + d > nextStart, shift: s < 0 && !keep ? -s : 0)
        if l.d("at") != 0 { l["at"] = .num(l.d("at") + (e - l.d("t")) * 1000) }
        l["t"] = .num(e); l["d"] = .num(e - s)
        if l.has("rb") && prevT > -.infinity { l["rb"] = .num(s - prevT) }
        if let lr = lr { let a = min(lr[0], e - s); l["lr"] = [.num(a), .num(e - s - a)] }
        laps[i] = l
        if var n = next, n.obj != nil, n.has("rb") { n["rb"] = .num(max(0, nextStart - e)); laps[i + 1] = n }
        if r.shift > 0 { shiftLaps(&laps, r.shift) }
        return r
    }
    /// 所有组往后挪 sec 秒（训练开始提前了，钟点不变）
    static func shiftLaps(_ laps: inout [JSON], _ sec: Double) {
        for k in laps.indices { if let v = laps[k].num { laps[k] = .num(v + sec) } else if let t = laps[k].n("t") { laps[k]["t"] = .num(t + sec) } }
    }
    /// 2.44 改训练开始（结束不动）：所有组往后挪 shift 秒；开练就点了「开始第 1 组」的（开练后 10 秒内），第 1 组跟着一起提前
    static func moveSets(_ sets: inout [JSON], _ shift: Double) {
        guard shift != 0 else { return }
        let f = sets.first, s0 = f.map { $0.d("t") - $0.d("d") } ?? -1
        let early = shift > 0 && f?.obj != nil && f!.has("d") && s0 >= 0 && s0 <= 10
        shiftLaps(&sets, shift)
        if early, var x = sets.first {
            let d = x.d("t")
            if let lr = x["lr"].arr, lr.count == 2 { let r = lr[1].num ?? 0; x["lr"] = [.num(d - r), .num(r)] }
            x["d"] = .num(d); sets[0] = x
        }
    }
    /// 训练开始提前 sec 秒（第 1 组开始改得比训练开始早）：按「第几秒」记的跟着往后挪，钟点不变（组自己另挪）
    func shiftActive(_ sec: Double) {
        guard sec > 0, var a = active else { return }
        a["startedAt"] = .num(a.d("startedAt") - sec * 1000)
        if let v = a.n("setAt") { a["setAt"] = .num(v + sec) }
        if let v = a.n("sideAt") { a["sideAt"] = .num(v + sec) }
        active = a
    }
    /// 2.44 正在做的这组开始晚了：改到第 start 秒（最早到上一组结束，最晚到现在 / 换边那一刻）。照网页 moveSetStart
    @discardableResult
    func moveSetStart(_ start: Double) -> (lo: Bool, shift: Double)? {
        guard var a = active, a.n("setAt") != nil else { return nil }
        var laps = a.a("laps")
        let prevT = laps.last.map { $0.num ?? $0.d("t") } ?? -.infinity
        let nowS = (activeMs() / 1000).rounded(.down)
        let s = min(max(start.rounded(), prevT), a.n("sideAt") ?? nowS)
        let r = (lo: start.rounded() < prevT, shift: s < 0 ? -s : 0)
        a["setAt"] = .num(s)
        if r.shift > 0 { FT.shiftLaps(&laps, r.shift); a["laps"] = .arr(laps) }
        active = a
        shiftActive(r.shift)
        resetAlerts(passed: true); saveActive()
        return r
    }

    // MARK: 没开始时选的
    func pickType(_ id: String) -> Bool {
        guard active == nil, typeById[id] != nil, enabledTypes().contains(where: { $0.id == id }) else { return false }
        selectedType = id; kv.set(Key.lastType, .str(id)); changed(sync: false); return true
    }
    func pickDay(_ id: String) -> Bool {
        guard (active?.s("type") ?? selectedType) == "strength", Strength.Split.find(splits, currentScheme())?.days.contains(where: { $0.id == id }) == true else { return false }
        curExPicked = false
        if var a = active {
            a["split"]["day"] = .str(id); a["curEx"] = nil; a["tpl"] = nil
            let c = todayCarry(a["split"].s("scheme"), id)
            a["carry"] = c.isEmpty ? nil : .obj(c.mapValues { JSON($0) })
            active = a; curEx = ""; syncCurEx(); active?["curEx"] = .str(curEx); saveActive()
        } else { pickedDay = id; pickedTpl = nil; savePick(); curEx = ""; syncCurEx(); changed(sync: false) }
        return true
    }
    func pickTpl(_ id: String?) {
        guard active == nil else { return }
        pickedTpl = id; savePick(); curExPicked = false; curEx = ""; syncCurEx(); changed(sync: false)
    }
    func pickEx(_ ex: String) {
        curEx = ex; curExPicked = true
        if active != nil { active?["curEx"] = .str(ex); saveActive() } else { changed(sync: false) }
    }
}

extension JSON {
    /// 取数组字段（取不到就 nil，用来 guard var）
    func arr(_ k: String) -> [JSON]? { self[k].arr }
}
