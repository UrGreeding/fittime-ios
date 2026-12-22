import Foundation

/// 2.34 练法（照网页 1.37.0 progress.js / app.js 的 localGoal、planRest、progThen、startKg、progLadder；core.json 的 pgo 对拍）
struct ProgSet: Equatable { var reps: Double, kg: Double }
struct ProgMemo { var sig = ""; var days: [String: [String: [ProgSet]]] = [:]; var goals: [String: RcjGoal?] = [:] }
/// 编辑窗「接下来会这样」的一格：上一行、下一行、是不是现在；或者箭头（→ / …）
enum LadderStep: Equatable { case box(String, String, Bool), arrow(String) }

extension FT {
    static let PROG_KINDS: [(String, String)] = [("fix", "固定"), ("range", "次数区间"), ("same", "多组同重")]
    /// 多组同重的常用组合（照日常记）：组数、次数、休息、每次减几秒、减到多少
    static let PROG_SAME: [(name: String, sets: Int, reps: Int, rest: Int, dec: Int, min: Int)] = [("8×8", 8, 8, 60, 5, 30), ("5×5", 5, 5, 180, 0, 30), ("10×10", 10, 10, 90, 0, 30)]

    /// 日常记 progress.js 的 nextTarget：按 from 那天起练过的往后推（n 组、lo 次不变，只变重量、休息、这次做几次）
    static func nextTarget(ex: String, sets n: Int, reps: Int, kg: Double?, rest: Int?, prog p: JSON, days: [String: [String: [ProgSet]]], date: String) -> RcjGoal? {
        let k = p.s("k"); guard k == "same" || k == "range", n > 0 else { return nil }
        let r2 = { (x: Double) in (x * 100).rounded() / 100 }
        let lo = reps > 0 ? reps : 10, range = k == "range", hi = range ? max(lo, Int(p.n("hi") ?? 0) > 0 ? Int(p.d("hi")) : lo) : lo
        let inc = p.d("inc"), from = p.s("from")
        var out = RcjGoal(hi: hi, r: Double(lo), why: "", up: false, kg: (kg ?? 0) > 0 ? kg : nil, rest: (rest ?? 0) > 0 ? rest : nil)
        for d in days.keys.filter({ $0 >= from && $0 < date }).sorted() {
            let all = (days[d]?[ex] ?? []).filter { $0.reps > 0 }
            if all.isEmpty { continue }
            let top = all.map(\.kg).max() ?? 0, work = Array(all.filter { $0.kg == top }.prefix(n)), rs = work.map(\.reps)
            if top != 0 { out.kg = top }
            let bad = rs.firstIndex { $0 < Double(hi) }, full = work.count >= n && bad == nil
            out.up = false; out.r = Double(lo)
            if range {
                if full {
                    out.up = true
                    if let w = out.kg, w != 0, inc != 0 { out.kg = r2(w + inc); out.why = "上次每组都到 \(hi) 次，加 \(Fmt.n(inc)) kg" }
                    else { out.r = Double(hi); out.why = "上次每组都到 \(hi) 次了" }
                } else {
                    out.r = min(Double(hi), max(Double(lo), (rs.min() ?? 0) + (work.count >= n ? 1 : 0)))
                    out.why = work.count < n ? "上次只做了 \(work.count) 组，重量不变" : "上次 \(rs.map(Fmt.n).joined(separator: "/"))，争取多做几次"
                }
            } else if !full { out.why = bad.map { "上次第 \($0 + 1) 组没做满，先不变" } ?? "上次只做了 \(work.count) 组，先不变" }
            else if p.d("dec") > 0, let was = out.rest, let mn = p.n("min"), Double(was) > mn {
                out.rest = max(Int(mn), was - Int(p.d("dec"))); out.up = true; out.why = "上次休息 \(was) 秒全做满了，减 \(was - out.rest!) 秒"
            } else if let w = out.kg, w != 0, inc != 0 { out.kg = r2(w + inc); out.up = true; out.why = "上次全做满了，加 \(Fmt.n(inc)) kg" }
            else { out.why = "上次全做满了" }
        }
        return out
    }

    /// 力量记录按天、按动作整理（记录变了、过了一天才重算）
    func progLog() -> [String: [String: [ProgSet]]] {
        let ws = visible.filter { $0.s("type") == "strength" }
        let sig = "\(ws.count):\(ws.map { $0.d("updatedAt") }.max() ?? 0):\(Fmt.dayKey(now()))"
        if progMemo.sig == sig { return progMemo.days }
        var days: [String: [String: [ProgSet]]] = [:]
        for w in ws {
            let d = Fmt.dayKey(w.d("startedAt"))
            for s in Self.setsOf(w) where s.d("r") > 0 { days[d, default: [:]][s.s("ex"), default: []].append(ProgSet(reps: s.d("r"), kg: s.d("w"))) }
        }
        progMemo = ProgMemo(sig: sig, days: days, goals: [:])
        return days
    }
    /// 计划里一个设了练法的动作今天的目标（没设、计时的：nil）
    func localGoal(_ it: PItem?) -> RcjGoal? {
        guard let it = it, let p = it.prog, !isTimed(it.ex), ["same", "range"].contains(p.s("k")) else { return nil }
        let days = progLog(), key = "\(it.ex)|\(it.sets)|\(it.reps)|\(it.w ?? 0)|\(it.rest ?? 0)|\(p.text)"
        if let g = progMemo.goals[key] { return g }
        let g = Self.nextTarget(ex: it.ex, sets: it.sets, reps: it.reps, kg: it.w, rest: it.rest, prog: p, days: days, date: Fmt.dayKey(now()))
        progMemo.goals[key] = .some(g); return g
    }
    /// 组间休息：设了练法的按练到哪了（多组同重会一点点减）
    func planRest(_ it: PItem?) -> Int {
        if let it = it, it.prog != nil, let r = localGoal(it)?.rest, r > 0 { return r }
        return (it?.rest ?? 0) > 0 ? it!.rest! : 0
    }
    /// 编辑计划里动作下面那行：做满以后怎么办
    func progThen(_ it: PItem) -> String {
        guard let p = it.prog, !isTimed(it.ex) else { return "" }
        let rest = localGoal(it)?.rest ?? ((it.rest ?? 0) > 0 ? it.rest! : 0)
        if p.s("k") == "range" { return "次数区间：都到 \(Fmt.n(p.d("hi"))) 次加 \(Fmt.n(p.d("inc"))) kg" }
        return p.d("dec") > 0 && p.n("min").map { Double(rest) > $0 } == true ? "多组同重：做满先减休息，再加重" : "多组同重：做满加 \(Fmt.n(p.d("inc"))) kg"
    }
    /// 编辑计划列表里那一行的写法（次数区间没练过也写出 8～12）
    func itemSum(_ it: PItem) -> String {
        let g = localGoal(it)
        if let p = it.prog, p.s("k") == "range", !isTimed(it.ex) { return itemTarget(it, RcjGoal(hi: Int(p.d("hi")), r: 0, why: "", up: false, kg: g?.kg)) }
        return itemTarget(it, g)
    }
    /// 起始重量：最近一次练这个动作、同样多组同样次数做到了的用那次；不然按能做的最大重量折算，多组短休息的再轻四成（照日常记 startKg）
    func startKg(_ ex: String, _ n: Int, _ r: Int, light: Bool = false) -> Double {
        guard let w = visible.filter({ Self.setsOf($0).contains { $0.s("ex") == ex } }).max(by: { $0.d("startedAt") < $1.d("startedAt") }) else { return 0 }
        let ss = Self.setsOf(w).filter { $0.s("ex") == ex && $0.d("w") > 0 && $0.d("r") > 0 }
        guard !ss.isEmpty else { return 0 }
        let top = ss.map { $0.d("w") }.max()!
        if ss.filter({ $0.d("w") == top && $0.d("r") >= Double(r) }).count >= n { return top }
        let mx = ss.map { $0.d("w") * (1 + $0.d("r") / 30) }.max()!, step = increment(ex)
        return max(step, (mx / (1 + Double(r) / 30) * (light ? 0.6 : 0.85) / step).rounded() * step)
    }
    /// 「接下来会这样」：照网页 progLadder（it 是编辑窗里的草稿：k、sets、reps、hi、w、rest、dec、min、inc）
    func progLadder(ex: String, k: String, reps: Int, hi: Int, w: Double, rest: Int, dec: Int, min mn: Int, inc: Double) -> [LadderStep] {
        let r2 = { (x: Double) in (x * 100).rounded() / 100 }
        let kg = w > 0 ? "\(Fmt.n(w)) kg" : isBW(ex) ? "自重" : "起始重量", up = w > 0 ? "\(Fmt.n(r2(w + inc))) kg" : "加 \(Fmt.n(inc)) kg"
        if k == "range" { return [.box("\(reps)～\(hi) 次", kg, true), .arrow("→"), .box("每组 \(hi) 次", kg, false), .arrow("→"), .box("\(reps) 次起", up, false)] }
        let rs = rest > 0 ? rest : 60
        if !(dec > 0 && rs > mn) { return [.box(kg, "休息 \(rs) 秒", true), .arrow("→"), .box(up, "休息 \(rs) 秒", false)] }
        let a = max(mn, rs - dec)
        var out: [LadderStep] = [.box("\(rs) 秒", kg, true), .arrow("→")]
        if a > mn { out += [.box("\(a) 秒", kg, false), .arrow(a - dec > mn ? "…" : "→")] }
        return out + [.box("\(mn) 秒", kg, false), .arrow("→"), .box("\(mn) 秒", up, false)]
    }
    static func progMoreText(k: String, dec: Int, min mn: Int, inc: Double) -> String {
        k == "range" ? "加 \(Fmt.n(inc)) kg" : dec > 0 ? "减 \(dec) 秒，到 \(mn) 秒再加 \(Fmt.n(inc)) kg" : "加 \(Fmt.n(inc)) kg"
    }
}
