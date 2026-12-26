import Foundation

/// 一个加重建议（照 web/app.js progression / repsProgression）
struct Progress: Equatable { var w: Double, r: Double, up: Bool, text: String, short: String, cap = false }

/// 休息、预计时长、加重建议、默认填什么（照 web/app.js 876–1023、1180–1219）
extension FT {
    static let COMPOUND_RE = try! NSRegularExpression(pattern: "深蹲|硬拉|卧推|推举|划船|引体|下拉|腿举|双杠|保加利亚|臀推|弓步|箭步|俯卧撑|推胸|挺举|抓举")
    static func compound(_ ex: String) -> Bool { COMPOUND_RE.firstMatch(in: ex, range: NSRange(ex.startIndex..., in: ex)) != nil }
    static let SWAP_SEC = 15

    /// 几个人轮流：在「一起练」房间里按房间里的人数，否则按设置
    func partnerN() -> Int {
        if roomSize > 1 { return min(6, roomSize) }
        let p = Int(settings.d("partners")); return [2, 3].contains(p) ? p : 1
    }
    func suggestRest(_ ex: String, _ reps: Int?) -> Int {
        if isTimed(ex) { return 60 }
        let mu = exMuscleMap()[ex]
        if mu == "core" { return 60 }
        if mu == "full" { return 90 }
        let r = reps ?? 0
        if Self.compound(ex) { return r > 0 && r <= 6 ? 180 : r > 0 && r <= 10 ? 120 : 90 }
        return r > 0 && r <= 8 ? 90 : 60
    }
    func setWorkSec(_ it: PItem) -> Int { isTimed(it.ex) ? it.reps : min(75, max(20, it.reps * 4)) }
    func partnerWait(_ it: PItem) -> Int { Int((Double((partnerN() - 1) * (setWorkSec(it) + Self.SWAP_SEC)) / 5).rounded(.up)) * 5 }
    func itemRest(_ it: PItem) -> Int { max(planRest(it) > 0 ? planRest(it) : suggestRest(it.ex, it.reps), partnerWait(it)) }
    func gapSec(_ it: PItem) -> Int { max((it.next ?? 0) > 0 ? it.next! : itemRest(it), partnerWait(it)) }
    func restInfo(_ ex: String) -> (sec: Int, auto: Bool, partners: Bool) {
        let it = getPlan().first { $0.ex == ex }
        let pr = planRest(it), r = pr > 0 ? (sec: pr, auto: false) : (sec: suggestRest(ex, it?.reps), auto: true) // 2.34 设了练法的按练到哪了
        let wait = it.map(partnerWait) ?? 0
        return wait > r.sec ? (wait, r.auto, true) : (r.sec, r.auto, false)
    }
    func estSec(_ items: [PItem], done: (String) -> Int = { _ in 0 }) -> Int {
        var total = 0; var todo: [PItem] = []
        for it in items {
            let d = done(it.ex), left = max(0, it.sets - d); if left == 0 { continue }
            total += left * setWorkSec(it) + (d > 0 ? left : left - 1) * itemRest(it); todo.append(it)
        }
        guard let last = todo.last else { return total }
        return total + todo.dropLast().reduce(0) { $0 + gapSec($1) } + partnerWait(last)
    }
    func planEstText(_ items: [PItem]) -> String {
        items.isEmpty ? "" : "\(items.count) 个动作 · \(items.reduce(0) { $0 + $1.sets }) 组 · 预计 \(Fmt.est(Double(estSec(items))))"
    }
    /// g：日常记的次数区间写成 3×8～12；2.34 练法推到的重量（g.kg）代替计划里的
    func itemTarget(_ it: PItem, _ g: RcjGoal? = nil) -> String {
        let hi = g.map { $0.hi > it.reps ? "～\($0.hi)" : "" } ?? "", w = (g?.kg ?? 0) != 0 ? g!.kg! : it.w ?? 0
        return "\(it.sets)×\(it.reps)\(hi)\(isTimed(it.ex) ? "秒" : "")" + (w > 0 ? " · \(Fmt.n(w))kg" : "")
    }
    /// 做完这一组后该休息多久：做完这个动作最后一组、又设了换动作休息就用它
    func restAfter(_ ex: String) -> Int {
        if let it = getPlan().first(where: { $0.ex == ex }), (it.next ?? 0) > 0, doneSets(ex) >= it.sets { return max(it.next!, partnerWait(it)) }
        return restInfo(ex).sec
    }
    func restTarget() -> Int {
        guard let a = active, settings.d("restSec") != 0, isSets(a.s("type")) else { return 0 }
        let l = a.a("laps").last
        let base = a.s("type") == "strength" && !(l?.s("ex") ?? "").isEmpty ? restAfter(l!.s("ex")) : Int(settings.d("restSec"))
        return base + Int(l?.d("add") ?? 0)
    }

    // MARK: 动作统计
    func exStats(_ name: String) -> (last: JSON?, best: Double) {
        var (last, best) = exMemo(name) { exHist(name) }
        for st in active?.a("laps") ?? [] where st.s("ex") == name { last = st; best = max(best, loadW(st)) }
        return (last, best)
    }
    func exHist(_ name: String) -> (last: JSON?, best: Double) {
        var last: JSON? = nil, lastAt = 0.0, best = 0.0
        for w in visible { for st in Self.setsOf(w) where st.s("ex") == name {
            best = max(best, loadW(st))
            let at = w.d("startedAt") + (st.n("t") ?? 0) * 1000
            if at >= lastAt { lastAt = at; last = st }
        } }
        return (last, best)
    }
    /// 这个时间以前，最近一次练了这个动作的记录
    func lastWith(_ ex: String, _ before: Double) -> JSON? {
        lastMemo(ex, before) {
            visible.filter { $0.d("startedAt") < before && Self.setsOf($0).contains { $0.s("ex") == ex } }.max { $0.d("startedAt") < $1.d("startedAt") }
        }
    }
    func increment(_ ex: String) -> Double { !Self.compound(ex) && ex.contains("哑铃") ? 1 : 2.5 }
    func progression(_ ex: String, mode m: String? = nil) -> Progress? {
        if let g = goalOf(ex) { // 日常记算好了今天的目标：照它的，不再另给一套建议
            if g.why.isEmpty { return nil } // 还没练过
            let d = setDefaults(ex, fresh: true)
            return Progress(w: d.w, r: d.r, up: g.up, text: "\(g.why) → 这次\(d.w != 0 ? " \(Fmt.n(d.w)) kg，" : "")每组 \(Fmt.n(d.r)) 次", short: g.why)
        }
        let mode = m ?? settings.s("fillMode")
        if mode == "plan" { return nil }
        var before = active?.d("startedAt") ?? .infinity
        // 同一天接着练（结束时并进早上那次）：早上那次不算「上次」，不然练到一半就叫你加重
        if let a = active, selectedType == "strength",
           let mb = mergeBase(a["split"], curTpl()?.s("name") ?? "", a.d("startedAt")) { before = min(before, mb.d("startedAt")) }
        guard let w = lastWith(ex, before) else { return nil }
        let sets = Self.setsOf(w).filter { $0.s("ex") == ex }
        let top = sets.map(loadW).max() ?? 0, work = sets.filter { loadW($0) == top }
        let rs = work.map { $0.d("r") }
        let target = Double(getPlan().first { $0.ex == ex }?.reps ?? 0) > 0 ? Double(getPlan().first { $0.ex == ex }!.reps) : (rs.max() ?? 0)
        let minR = rs.min() ?? 0, isH = isTimed(ex)
        let repsTxt = rs.map { Fmt.n($0) }.joined(separator: "/") + (isH ? " 秒" : "")
        let lastTxt = "\(Fmt.relDay(w.d("startedAt"), now: now()))\(top != 0 ? " \(Fmt.n(top))kg" : "") \(work.count) 组 \(repsTxt)"
        let sh = { (p: Progress, s: String) -> Progress in var q = p; q.short = "上次 \(repsTxt) \(s)"; return q }
        if mode == "reps" {
            var p = repsProgression(ex, top: top, target: target, minR: minR, maxR: rs.max() ?? 0, isH: isH, lastTxt: lastTxt)
            p.short = "上次 \(repsTxt) \(p.short)"; return p
        }
        let topKg = top != 0 ? " \(Fmt.n(top)) kg" : ""
        if minR >= target {
            if isH { return sh(Progress(w: top, r: minR + 5, up: true, text: "上次（\(lastTxt)）都撑满了 → 这次试试 \(Fmt.n(minR + 5)) 秒", short: ""), "撑满 → 试试 \(Fmt.n(minR + 5)) 秒") }
            if top == 0 { return sh(Progress(w: 0, r: minR + 1, up: true, text: "上次（\(lastTxt)）都做满了 → 这次每组 \(Fmt.n(minR + 1)) 次", short: ""), "做满 → 每组 \(Fmt.n(minR + 1)) 次") }
            let nw = Fmt.round((top + increment(ex)) * 100) / 100
            return sh(Progress(w: nw, r: target, up: true, text: "上次（\(lastTxt)）都做满了 → 建议加到 \(Fmt.n(nw)) kg", short: ""), "做满 → 加到 \(Fmt.n(nw)) kg")
        }
        if minR <= target - 2 {
            return sh(Progress(w: top, r: target, up: false, text: "上次（\(lastTxt)）没做满 \(Fmt.n(target)) 次 → 先保持\(topKg)", short: ""), "没做满 → 先保持\(top != 0 ? topKg : " \(Fmt.n(target)) 次")")
        }
        return sh(Progress(w: top, r: target, up: false, text: "上次（\(lastTxt)）差一点 → 保持\(topKg)，争取每组 \(Fmt.n(target)) 次", short: ""), "差一点 → 争取每组 \(Fmt.n(target)) 次")
    }
    func repsCap(_ target: Double, _ isH: Bool, _ bw: Bool) -> Double {
        isH ? target * 2 : min(bw ? 30 : 25, max(target + 2, Fmt.round(target * (bw ? 1.75 : 1.5))))
    }
    /// 加次数：重量不动，一次只多 1 次（静力 5 秒），到上限就换别的加法；short 只放后半句
    func repsProgression(_ ex: String, top: Double, target: Double, minR: Double, maxR: Double, isH: Bool, lastTxt: String) -> Progress {
        let unit = isH ? " 秒" : " 次", step = isH ? 5.0 : 1, cap = repsCap(target, isH, isBW(ex)), kg = top != 0 ? "（\(Fmt.n(top)) kg 不变）" : ""
        let T = Fmt.n(target)
        if minR <= target - 2 * step { return Progress(w: top, r: target, up: false, text: "上次（\(lastTxt)）没做满 \(T)\(unit) → 先保持每组 \(T)\(unit)", short: "没做满 → 先保持 \(T)\(unit)") }
        if minR < target { return Progress(w: top, r: target, up: false, text: "上次（\(lastTxt)）差一点 → 保持，争取每组都做到 \(T)\(unit)", short: "差一点 → 争取每组 \(T)\(unit)") }
        if minR >= cap { return Progress(w: top, r: minR, up: true, text: "上次（\(lastTxt)）已经能做 \(Fmt.n(minR))\(unit)了 → 次数够多了，下次可以多做一组、放慢下放（3 秒）或者组间少休息 15 秒；有更重的再加重", short: "够多了 → 多做一组 / 放慢 / 少休息", cap: true) }
        if maxR > minR { let r = min(maxR, cap); return Progress(w: top, r: r, up: true, text: "上次（\(lastTxt)）→ 先把每组都做到 \(Fmt.n(r))\(unit)\(kg)", short: "→ 每组都做到 \(Fmt.n(r))\(unit)") }
        let r = min(cap, minR + step)
        return Progress(w: top, r: r, up: true, text: "上次（\(lastTxt)）都做满了 → 这次试着每组 \(Fmt.n(r))\(unit)\(kg)，做不到的组保持 \(Fmt.n(minR))\(unit)就行", short: "做满 → 这次每组 \(Fmt.n(r))\(unit)")
    }
    static func e1rm(_ w: Double, _ r: Double) -> Double { w == 0 || r == 0 ? 0 : r == 1 ? w : w * (1 + r / 30) }

    // MARK: 输入框默认填什么
    func typedToday() -> JSON {
        let t = kv.get(Key.typed) ?? .null, today = Fmt.dayKey(now())
        return t.s("date") == today ? t : ["date": .str(today), "ex": [:]]
    }
    func rememberTyped(_ ex: String, w: Double, r: Double) {
        guard !ex.isEmpty else { return }
        var t = typedToday(); t["ex"][ex] = ["w": .num(w), "r": .num(r)]; kv.set(Key.typed, t)
    }
    func forgetTyped(_ ex: String) { var t = typedToday(); if t["ex"].has(ex) { t["ex"][ex] = nil; kv.set(Key.typed, t) } }
    /// fresh：不管今天改过、做过的，只看计划
    func setDefaults(_ ex: String, fresh: Bool = false) -> (w: Double, r: Double) {
        let target = getPlan().first { $0.ex == ex }, g = goalOf(ex)
        let goal = { (g: RcjGoal) -> (w: Double, r: Double) in (w: (g.kg ?? 0) != 0 ? g.kg! : (target?.w ?? 0) != 0 ? target!.w! : self.exStats(ex).last.map(self.loadW) ?? 0, r: g.r) }
        if fresh, let g = g { return goal(g) }
        let mine = active?.a("laps").last { $0.s("ex") == ex }
        let typed = typedToday()["ex"][ex]; if !typed.isNull { return (typed.d("w"), typed.d("r")) }
        if let m = mine { return (m.d("w"), m.d("r")) }
        if let g = g { return goal(g) } // 日常记算好的目标：每次怎么加量选了哪种都照它
        let last = exStats(ex).last, mode = settings.s("fillMode")
        let tw = target?.w ?? 0, tr = Double(target?.reps ?? 0)
        if mode == "plan" { return (tw > 0 ? tw : last.map(loadW) ?? 0, tr != 0 ? tr : last?.d("r") ?? 0) }
        if mode == "reps" { if let p = progression(ex) { return (p.w, p.r) } }
        else if tw > 0 { return (tw, tr) }
        if let p = progression(ex) { return (p.w, p.r) }
        if let l = last { return (loadW(l), l.d("r") != 0 ? l.d("r") : tr) }
        return (tw, tr)
    }
}
