import Foundation

/// 统计页（2.30，照 web/app.js 的 statsModel，改一边要一起改，CoreParityTests 对拍）：按「每次怎么加量」和练的是什么分开
///  · 保持：只看有没有练到（每个部位每周 1 次）、重量有没有掉，建议偏「换换样」
///  · 加次数：同样重量能多做几次，离次数上限多远
///  · 加重量：重量涨了没有，破的纪录，最大重量的 80% 是多少
///  · 有氧：分钟数和世卫建议的每周 150 分钟，强度高的按两倍算；力量不算，设置里的总时长目标也不拿来要求有氧（2.38）
/// 数字看近 7 天，和「平时」（再往前 4 周的每周平均）比：周几练都不影响
extension FT {
    /// 一个动作一次训练：w = 最重那档，r = 那档里做得最少的一组，e = 估算最大重量
    struct ExPt { var at: Double, w: Double, r: Double, e: Double }
    /// 每个动作每次练的情况（老的在前）；keys 是第一次出现的先后（和网页 Map 的顺序一样）
    struct ExSess {
        var keys: [String] = [], h: [String: [ExPt]] = [:]
        mutating func add(_ ex: String, _ p: ExPt) { if h[ex] == nil { keys.append(ex) }; h[ex, default: []].append(p) }
        func has(_ ex: String) -> Bool { h[ex] != nil }
        func last(_ ex: String) -> Double { h[ex]?.last?.at ?? 0 }
        func n(_ ex: String) -> Int { h[ex]?.count ?? 0 }
    }
    private struct Mus { var m: String, t: String, n: Int, times: Int }
    private struct ExRow { var ex: String, v: String, c: String, st: String, pts: [Double], n: Double, cap: Double, u: String, len: Int, at: Double }

    static let cardioTypes: Set<String> = ["run", "cycle", "swim", "stairs", "hiit", "walk", "ball"], cardioWeek = 150.0
    /// 强度跟着日常记的动作（选了「不写」的看自带的）：3 以上中等、6 以上高；自己觉得吃力（RPE ≥ 7）也算高
    func recMet(_ w: JSON) -> Double { (recTo(w) ?? Self.SPORT_DEF.first { $0.id == w.s("type") }?.e)?.d("met") ?? 0 }
    func isHard(_ w: JSON) -> Bool { recMet(w) >= 6 || w.d("rpe") >= 7 }
    /// 自己加的运动：写成日常记里有氧、游泳、球类的（跳绳、椭圆机……）也算有氧
    func isCardio(_ w: JSON) -> Bool {
        if Self.cardioTypes.contains(w.s("type")) { return true }
        guard w.s("type").hasPrefix("c_"), let to = recTo(w) else { return false }
        return ["有氧", "游泳", "球类", "自定义"].contains(to.s("cat")) && recMet(w) >= 3
    }
    static let homeEx: Set<String> = ["俯卧撑", "单臂哑铃划船", "坐姿哑铃推举", "哑铃侧平举", "反向飞鸟", "阿诺德推举", "哑铃弯举", "锤式弯举", "过头臂屈伸", "凳上臂屈伸", "箭步蹲", "提踵", "靠墙静蹲", "保加利亚分腿蹲", "臀桥", "平板支撑", "侧平板支撑", "卷腹", "俄罗斯转体"]
    private static let homeWords = ["哑铃", "自重", "徒手", "弹力带", "俯卧撑"], benchWords = ["卧推", "上斜", "下斜", "凳", "牧师"]
    private static let wideWords = ["箭步", "弓步", "分腿蹲", "行走", "跳", "波比"], barWords = ["杠铃", "硬拉"]
    private static func any(_ ex: String, _ l: [String]) -> Bool { l.contains { ex.contains($0) } }
    static let statWhy: [String: (String, String)] = [
        "keep": ("2021 年的综述：年轻人每周练 1 次、每个动作 1 组，只要重量不降，力量和肌肉最长能维持 32 周；年纪大的可能要每周 2 次、每个动作 2–3 组。", "https://pubmed.ncbi.nlm.nih.gov/33629972"),
        "vary": ("2022 年的系统综述：有计划地换动作，对长肌肉和力量可能有帮助；换得太勤、换成效果重复的，反而可能不好。8 周是经验值。", "https://pubmed.ncbi.nlm.nih.gov/35438660/"),
        "vol": ("美国运动医学会（ACSM）2026 年的建议：想长肌肉，每个部位每周约 10 组。", "https://acsm.org/resistance-training-guidelines-update-2026/"),
        "freq": ("美国运动医学会（ACSM）2026 年的建议：主要肌群每周至少练 2 次。", "https://acsm.org/resistance-training-guidelines-update-2026/"),
        "stuck": ("最近 3 次都没超过以前的最好成绩就算卡住。这是经验值，不是研究结论。", ""),
        "cap": ("上限按计划的次数算（上重量 1.5 倍、自重 1.75 倍、计时 2 倍）。这是经验值，不是研究结论。", ""),
        "who": ("世界卫生组织：成年人每周 150–300 分钟中等强度有氧，或者 75–150 分钟高强度；力量另外算，每周至少 2 天。日常记里强度 6 以上的（跑步、爬楼梯……）和你自己打 7 分以上的算高强度，1 分钟顶 2 分钟。", "https://www.who.int/europe/news-room/fact-sheets/item/physical-activity"),
    ]

    private func r1(_ v: Double) -> Double { Fmt.round(v * 10) / 10 }
    private func n1(_ v: Double) -> String { Fmt.n(r1(v)) }
    private func n0(_ v: Double) -> String { Fmt.n(Fmt.round(v)) }
    /// 照 JS 的稳定排序：c < 0 排前面，一样的保持原来的先后
    private func sorted<T>(_ a: [T], _ c: (T, T) -> Double) -> [T] {
        a.enumerated().sorted { let v = c($0.element, $1.element); return v != 0 ? v < 0 : $0.offset < $1.offset }.map { $0.element }
    }
    private func byTime() -> [JSON] { sorted(visible) { $0.d("startedAt") - $1.d("startedAt") } }
    /// 一次训练里每个动作的几组（按先后）
    private func groups(_ w: JSON) -> [(ex: String, sets: [JSON])] {
        var keys: [String] = [], by: [String: [JSON]] = [:]
        for x in Self.setsOf(w) { let ex = x.s("ex"); if by[ex] == nil { keys.append(ex) }; by[ex, default: []].append(x) }
        return keys.map { ($0, by[$0]!) }
    }

    // MARK: 在哪练
    var atHome: Bool { settings.s("place") == "home" }
    /// 在家练：只推荐哑铃、自重能做的，不要卧推凳；空间小的不推荐要迈开步子的。自己练过的动作说明做得了，照样推荐
    func canDo(_ ex: String, _ sess: ExSess) -> Bool {
        if !atHome || sess.has(ex) { return true }
        return (Self.homeEx.contains(ex) || (Self.any(ex, Self.homeWords) && !Self.any(ex, Self.benchWords))) && !(settings.s("room") == "small" && Self.any(ex, Self.wideWords))
    }

    // MARK: 每个动作
    func exSessions() -> ExSess {
        var out = ExSess()
        for w in byTime() {
            for (ex, ss) in groups(w) {
                let top = ss.map(loadW).max()!, work = ss.filter { loadW($0) == top }
                out.add(ex, ExPt(at: w.d("startedAt"), w: top, r: work.map { $0.d("r") }.min()!, e: ss.map { Self.e1rm(loadW($0), $0.d("r")) }.max()!))
            }
        }
        return out
    }
    /// 当前周期里给这个动作定的次数（哪天的都行）；没排进计划 = 0
    private func exTarget(_ ex: String) -> Double {
        let k = currentScheme()
        for d in Strength.Split.find(splits, k)?.days ?? [] { if let it = getPlan("\(k):\(d.id)").first(where: { $0.ex == ex }), it.reps > 0 { return Double(it.reps) } }
        return 0
    }
    /// 「平时」：近 7 天之前的最多 4 周，每周平均；记录不满一周就不比（0）
    private func usualDays(_ l: [JSON], _ from7: Double) -> Int {
        guard let first = l.map({ $0.d("startedAt") }).min() else { return 0 }
        let d = min(28, Int(Fmt.round((from7 - Fmt.dayStart(first)) / Fmt.DAY))); return d >= 7 ? d : 0
    }
    private func loadOf(_ l: [JSON], _ a: Double, _ b: Double = .infinity) -> (n: Double, sets: Double, min: Double) {
        let ws = l.filter { $0.d("startedAt") >= a && $0.d("startedAt") < b }
        return (Double(ws.count), Double(ws.reduce(0) { $0 + Self.setsOf($1).count }), ws.reduce(0) { $0 + $1.d("durationSec") } / 60)
    }
    private func usualNote(_ d: Int) -> String { d == 28 ? "平时 = 再往前 4 周的每周平均" : d > 0 ? "平时 = 之前的每周平均" : "" }
    private func statWeeks() -> [(a: Double, b: Double, l: String, r: String)] {
        let N = statsWeeks(12), ws = Fmt.weekStart(now())
        return (0..<N).map { i in
            let a = Fmt.addDays(ws, -7 * (N - 1 - i)); return (a, Fmt.addDays(a, 7), i == N - 1 ? "本周" : Fmt.md(a), "\(Fmt.md(a))–\(Fmt.md(Fmt.addDays(a, 6)))")
        }
    }
    private func exRows(_ sess: ExSess, _ mode: String, _ today: Double) -> [ExRow] {
        var out: [ExRow] = []
        for ex in sess.keys {
            let all = sess.h[ex]!, last = all[all.count - 1]; if last.at < Fmt.addDays(today, -41) { continue }
            let timed = isTimed(ex), kg = !timed && last.w > 0, u = timed ? "秒" : "次"
            var h = all
            if mode == "reps" { var i = all.count; while i > 0 && all[i - 1].w == last.w { i -= 1 }; h = Array(all[i...]) } // 换了重量就从头比
            let score = { (p: ExPt) in mode == "progress" && kg ? p.e : p.r }
            let before = h.dropLast(3), stuck = before.count >= 3 && h.suffix(3).allSatisfy { score($0) <= before.map(score).max()! + 0.01 }
            let base = h.last { $0.at <= last.at - 27 * Fmt.DAY } ?? h[0]
            let target = mode == "reps" ? exTarget(ex) : 0, cap = target > 0 ? repsCap(target, timed, isBW(ex)) : 0
            let dw = r1(last.w - base.w), dr = last.r - base.r, d = score(last) - score(base)
            var st = ("flat", "持平")
            if cap > 0 && last.r >= cap { st = ("cap", "该换难度") }
            else if h.count < 2 { st = ("new", all.count > 1 ? "刚换重量" : "刚开始") }
            else if stuck { st = ("stuck", "卡住") }
            else if d > 0.01 {
                if mode == "progress" && kg && dw > 0 { st = ("up", "+\(Fmt.n(dw)) kg") } else if dr > 0 { st = ("up", "+\(Fmt.n(dr)) \(u)") } else { st = ("up", "在涨") }
            } else if d < -0.01 { st = ("down", "低了点") }
            let wt = last.w > 0 ? "\(isBW(ex) ? "+" : "")\(Fmt.n(last.w)) kg" : ""
            out.append(ExRow(ex: ex, v: kg ? "\(wt) × \(Fmt.n(last.r))" : "\(wt.isEmpty ? "" : wt + " · ")每组 \(Fmt.n(last.r)) \(u)", c: st.0, st: st.1,
                             pts: h.suffix(8).map { r1(score($0)) }, n: last.r, cap: cap, u: u, len: h.count, at: last.at))
        }
        let ord: [String: Double] = ["cap": 0, "stuck": 1, "down": 2, "flat": 3, "new": 4, "up": 5]
        return sorted(out) { (a: ExRow, b: ExRow) -> Double in
            let o = ord[a.c]! - ord[b.c]!; if o != 0 { return o }
            return a.len != b.len ? Double(b.len - a.len) : b.at - a.at
        }
    }

    // MARK: 建议
    /// 维持时想换换样：同部位、同样记法、做得了、最近 12 周没练过的第一个
    func swapFor(_ ex: String, _ sess: ExSess, _ today: Double) -> (name: String, mu: String)? {
        guard let mu = exMuscleMap()[ex] else { return nil }
        let alt = exercisesFor(mu).first { x in
            x != ex && exKind(x) == exKind(ex) && Self.compound(x) == Self.compound(ex) && canDo(x, sess) && !(sess.has(x) && sess.last(x) >= Fmt.addDays(today, -83))
        }
        return (alt ?? "", Strength.muscleName[mu] ?? "")
    }
    /// 哪个部位少了：举一个做得了的动作，优先自己最近练过的
    func pickFor(_ mu: String, _ sess: ExSess) -> String {
        let l = exercisesFor(mu).filter { canDo($0, sess) }
        return sorted(l.filter { sess.has($0) }) { Double(sess.n($1) - sess.n($0)) }.first ?? l.first ?? ""
    }
    private func tip(_ c: String, _ i: String, _ t: String, _ s: String, _ why: String = "") -> JSON {
        let w = Self.statWhy[why] ?? ("", ""); return ["c": .str(c), "i": .str(i), "t": .str(t), "s": .str(s), "b": .str(w.0), "u": .str(w.1)]
    }
    private func keepTips(_ sess: ExSess, _ mus: [Mus], _ today: Double) -> [JSON] {
        var out: [JSON] = []; let miss = mus.filter { $0.times == 0 }
        if let m0 = miss.first {
            let eg = pickFor(m0.m, sess)
            out.append(tip("w", "!", "\(miss.prefix(3).map { $0.t }.joined(separator: "、"))\(miss.count > 3 ? "等" : "")近 7 天没练", "每周练 1 次、重量不降，一般就能维持\(eg.isEmpty ? "" : "，比如\(eg)")", "keep"))
        }
        var drop: (ex: String, k: Double, t: String, kg: Bool)?, long: (ex: String, weeks: Int, n: Int)?
        for ex in sess.keys {
            let h = sess.h[ex]!, last = h[h.count - 1]; if last.at < Fmt.addDays(today, -13) { continue }
            let timed = isTimed(ex), kg = !timed && last.w > 0
            if h.count >= 3 {
                let peak = h.suffix(6).map { kg ? $0.w : $0.r }.max()!, v = kg ? last.w : last.r, k = peak > 0 ? v / peak : 1
                if k < (kg ? 0.95 : 0.8) && (drop == nil || k < drop!.k) { drop = (ex, k, kg ? "轻了 \(n1(peak - v)) kg" : "少了 \(Fmt.n(peak - v)) \(timed ? "秒" : "次")", kg) }
            }
            var i = h.count - 1; while i > 0 && h[i].at - h[i - 1].at <= 21 * Fmt.DAY { i -= 1 }
            let weeks = Int(((last.at - h[i].at) / (7 * Fmt.DAY)).rounded(.down)), n = h.count - i
            if weeks >= 8 && n >= 6 && (long == nil || weeks > long!.weeks || (weeks == long!.weeks && n > long!.n)) { long = (ex, weeks, n) }
        }
        if let d = drop { out.append(tip("w", "!", "\(d.ex)比平时\(d.t)", d.kg ? "维持时组数可以少，重量尽量别降" : "维持时组数可以少，每组尽量做到平时那么多", "keep")) }
        if let l = long {
            let a = swapFor(l.ex, sess, today), has = !(a?.name ?? "").isEmpty
            out.append(tip("a", "↻", "\(l.ex)连着练了 \(l.weeks) 周", has ? "想换换样，可以试试\(a!.name)（也是练\(a!.mu)），一次换一两个就行" : "想换换样，可以放慢下放、改一改角度或握距", "vary"))
        }
        return out
    }
    private func growTips(_ rows: [ExRow], _ mus: [Mus], _ mode: String, _ sess: ExSess) -> [JSON] {
        var out: [JSON] = []
        if let x = rows.first(where: { $0.c == "cap" }) { out.append(tip("a", "↑", "\(x.ex)每组能做 \(Fmt.n(x.n)) \(x.u)了", "够多了：可以换更难的做法、放慢下放，或者多做一组", "cap")) }
        if let x = rows.first(where: { $0.c == "stuck" }) {
            out.append(tip("w", "!", "\(x.ex)连续 3 次没进步", mode == "reps" ? "重量先不动，组间多歇 30 秒，先把每组都做齐"
                : atHome ? "先加次数、放慢下放，做满了再加一档重量" : "可以先加次数、组间多歇一会，或者减一点重量再往上加", "stuck"))
        }
        if let low = mus.first(where: { $0.n < 10 }) {
            let eg = pickFor(low.m, sess)
            out.append(tip("a", "+", low.n > 0 ? "\(low.t)近 7 天 \(low.n) 组，还差 \(10 - low.n) 组" : "\(low.t)近 7 天没练", "想长肌肉，一般每个部位每周约 10 组\(eg.isEmpty ? "" : "，可以加\(eg)")", "vol"))
        }
        if let o = mus.first(where: { $0.n >= 10 && $0.times == 1 }) { out.append(tip("a", "+", "\(o.t)近 7 天只练了 1 次", "同样的组数，分成两次练更好", "freq")) }
        return Array(out.prefix(3))
    }

    // MARK: 纪录：更重，或者同样重量做得更多；一次训练里一个动作只算一条。第一次练的不算
    private func exRecords(_ today: Double) -> [JSON] {
        var best: [String: [Double: Double]] = [:], out: [(at: Double, j: JSON)] = []
        for w in byTime() {
            let at = w.d("startedAt")
            for (ex, ss) in groups(w) {
                let timed = isTimed(ex), u = timed ? "秒" : "次", pre = isBW(ex) ? "+" : ""
                var now: [Double: Double] = [:]
                for x in ss { let k = loadW(x); now[k] = max(now[k] ?? 0, x.d("r")) }
                let ws = now.keys.sorted(by: >)
                if let b = best[ex] {
                    let bw = b.keys.max()!, name = { (x: Double) in x > 0 ? "\(pre)\(Fmt.n(x)) kg × \(Fmt.n(now[x]!))\(timed ? " 秒" : "")" : "\(Fmt.n(now[x]!)) \(u)" }
                    let add = { (v: Double, c: String) in out.append((at, ["ex": .str(ex), "d": .str(Fmt.md(at)), "v": .str(name(v)), "c": .str(c)])) }
                    if ws[0] > bw { add(ws[0], "+\(n1(ws[0] - bw)) kg") }
                    else if let k = ws.first(where: { b[$0] != nil && now[$0]! > b[$0]! }) { add(k, "+\(Fmt.n(now[k]! - b[k]!)) \(u)") }
                }
                for (k, r) in now { best[ex, default: [:]][k] = max(best[ex]?[k] ?? 0, r) }
            }
        }
        return out.filter { $0.at >= Fmt.addDays(today, -59) }.reversed().prefix(5).map { $0.j }
    }

    // MARK: 力量、有氧两页
    private func strengthStats(_ sess: ExSess) -> JSON {
        let today = Fmt.dayStart(now()), from7 = Fmt.addDays(today, -6), fm = settings.s("fillMode"), mode = ["plan", "reps"].contains(fm) ? fm : "progress", keep = mode == "plan"
        let V = visible.filter { $0.s("type") == "strength" }, cur = loadOf(V, from7), days = usualDays(V, from7), old = loadOf(V, Fmt.addDays(from7, -days), from7)
        let avg = { (v: Double) in v / (Double(days) / 7) }, s = { (v: String) -> JSON in .str(days > 0 ? "平时 \(v)" : "") }
        let sum: JSON = ["tiles": [["v": .str(Fmt.n(cur.n)), "u": "次", "s": s(n1(avg(old.n)))], ["v": .str(Fmt.n(cur.sets)), "u": "组", "s": s(n0(avg(old.sets)))],
                                   ["v": .str(n0(cur.min)), "u": "分钟", "s": s(n0(avg(old.min)))]], "note": .str(usualNote(days))]
        let map = exMuscleMap(), sets7 = muscleSets(from7), recent = muscleSets(Fmt.addDays(today, -41)), names = Strength.muscles.filter { $0.id != "full" }
        var times: [String: Int] = [:]
        for w in V where w.d("startedAt") >= from7 { for m in Set(Self.setsOf(w).compactMap { map[$0.s("ex")] }) { times[m, default: 0] += 1 } }
        let mus = sorted(names.filter { (recent[$0.id] ?? 0) > 0 }.map { Mus(m: $0.id, t: $0.name, n: sets7[$0.id] ?? 0, times: times[$0.id] ?? 0) }) { Double(keep ? $0.times - $1.times : $0.n - $1.n) }
        let never = names.filter { (recent[$0.id] ?? 0) == 0 }.map { $0.name }, top = max(keep ? 1 : 16, mus.map { $0.n }.max() ?? 0)
        let rowsM: [JSON] = mus.map { m in
            let ok = keep ? m.times > 0 : m.n >= 10
            return ["t": .str(m.t), "n": JSON(m.n), "ok": .bool(ok), "v": .str(keep ? "\(m.times) 次" : "\(m.n) 组"), "s": .str(ok ? "够了" : keep || m.n == 0 ? "没练" : "差 \(10 - m.n) 组")]
        }
        let note = mus.isEmpty ? "记几次力量训练，这里会显示各部位练了多少"
            : (keep ? "维持：每个部位每周练到 1 次就算够" : "竖线是每周 10 组，练得少的排前面") + (never.isEmpty ? "" : "\n近 6 周没练过：\(never.joined(separator: "、"))")
        let rows = keep ? [] : exRows(sess, mode, today)
        var tips = mus.isEmpty ? [tip("g", "✓", "最近没有力量记录", "练几次，这里就会给建议")] : keep ? keepTips(sess, mus, today) : growTips(rows, mus, mode, sess)
        if tips.isEmpty { tips = [tip("g", "✓", keep ? "练得够了，保持就好" : "没有要改的地方，照着练", keep ? "部位都练到了，重量也没掉" : "各部位都够量，动作也没卡住")] }
        // 最大重量的 80%：只算杠铃、器械的大动作（杠铃的排前面），在家练不显示
        var ref: [JSON] = []
        if mode == "progress" && !atHome {
            let big = sess.keys.filter { ex in exKind(ex) == "w" && Self.compound(ex) && !ex.contains("哑铃") && sess.last(ex) >= Fmt.addDays(today, -41) && sess.h[ex]!.last!.w > 0 }
            let bar = { (ex: String) in Self.any(ex, Self.barWords) ? 1 : 0 }
            let top5 = sorted(big) { (a: String, b: String) -> Double in
                if bar(a) != bar(b) { return Double(bar(b) - bar(a)) }
                return sess.n(a) != sess.n(b) ? Double(sess.n(b) - sess.n(a)) : sess.last(b) - sess.last(a)
            }.prefix(5)
            ref = top5.map { (ex: String) -> JSON in
                let e = sess.h[ex]!.suffix(3).map { $0.e }.max()!
                return ["ex": .str(ex), "m": .str("\(n0(e)) kg"), "w": .str("\(Fmt.n(Fmt.round((e * 0.8) / 2.5) * 2.5)) kg")]
            }
        }
        return ["mode": .str(mode), "name": .str(["plan": "保持", "reps": "加次数", "progress": "加重量"][mode]!), "sum": sum, "tips": .arr(tips),
                "rows": .arr(rows.map { ["ex": .str($0.ex), "v": .str($0.v), "c": .str($0.c), "st": .str($0.st), "pts": .arr($0.pts.map { .num($0) }), "n": .num($0.n), "cap": .num($0.cap)] }),
                "muscle": ["top": JSON(top), "mark": keep ? 0 : 10, "rows": .arr(rowsM), "note": .str(note)],
                "rec": .arr(keep ? [] : exRecords(today)), "ref": .arr(ref),
                "bars": .arr(statWeeks().map { w in let x = loadOf(V, w.a, w.b); return ["l": .str(w.l), "r": .str(w.r), "sets": .num(x.sets), "m": .num(Fmt.round(x.min)), "n": .num(x.n)] })]
    }
    private func cardioStats() -> JSON {
        let today = Fmt.dayStart(now()), from7 = Fmt.addDays(today, -6), G = Self.cardioWeek
        let C = visible.filter { $0.s("type") != "strength" }, A = C.filter { isCardio($0) }, real = A.contains { $0.d("startedAt") >= Fmt.addDays(today, -89) }
        let mins = { (w: JSON) in w.d("durationSec") / 60 }, hard = { (w: JSON) in self.isHard(w) }
        let eff = { (l: [JSON]) in Fmt.round(l.reduce(0) { $0 + mins($1) * (hard($1) ? 2 : 1) }) }, avg = { (l: [JSON]) in Fmt.round(l.reduce(0) { $0 + mins($1) } / Double(l.count)) }
        let T = real ? A : C // 2.51 标题是「近 7 天有氧」时只算有氧（照网页 1.37.28）
        let cur = loadOf(T, from7), days = usualDays(T, from7), old = loadOf(T, Fmt.addDays(from7, -days), from7), wk = Double(days) / 7
        let s = { (v: String) -> JSON in .str(days > 0 ? "平时 \(v)" : "") }
        let sum: JSON = ["tiles": [["v": .str(Fmt.n(cur.n)), "u": "次", "s": s(n1(old.n / wk))], ["v": .str(n0(cur.min)), "u": "分钟", "s": s(n0(old.min / wk))],
                                   ["v": .str(n0(max(0, T.filter { $0.d("startedAt") >= from7 }.map(mins).max() ?? 0))), "u": "分钟", "s": "最长一次"]], "note": .str(usualNote(days))]
        let f4 = Fmt.addDays(today, -27), f8 = Fmt.addDays(today, -55)
        var keys: [String] = [], by: [String: [JSON]] = [:]
        for w in C where w.d("startedAt") >= f4 { let t = w.s("type"); if by[t] == nil { keys.append(t) }; by[t, default: []].append(w) }
        let sport: [JSON] = sorted(keys) { Double(by[$1]!.count - by[$0]!.count) }.map { (t: String) -> JSON in
            let l = by[t]!, ty = typeOf(t), p = C.filter { $0.s("type") == t && $0.d("startedAt") >= f8 && $0.d("startedAt") < f4 }, d = p.isEmpty ? 0 : avg(l) - avg(p)
            let st = p.isEmpty ? "新练的" : d > 0 ? "+\(Fmt.n(d)) 分钟" : d < 0 ? "\(Fmt.n(d)) 分钟" : "持平", c = p.isEmpty ? "new" : d > 0 ? "up" : "flat"
            return ["t": .str("\(ty.ico) \(ty.name)"), "s": .str("\(l.count) 次 · 最长 \(n0(l.map(mins).max()!)) 分钟"), "v": .str("平均 \(Fmt.n(avg(l))) 分钟"), "c": .str(c), "st": .str(st)]
        }
        let a7 = A.filter { $0.d("startedAt") >= from7 }, e = eff(a7), h = Fmt.round(a7.filter(hard).reduce(0) { $0 + mins($1) }), a4 = A.filter { $0.d("startedAt") >= f4 }
        let head = "建议每周 \(Fmt.n(G)) 分钟，已有 \(Fmt.n(e)) 分钟，"
        var names: [String] = []; for w in a7 where hard(w) { let n = typeOf(w.s("type")).name; if !names.contains(n) { names.append(n) } }
        let lift = visible.contains { $0.s("type") == "strength" && $0.d("startedAt") >= from7 }
        let how = [h > 0 ? "\(names.joined(separator: "、"))强度高，\(Fmt.n(h)) 分钟算 \(Fmt.n(h * 2)) 分钟" : "", lift ? "力量另外看" : ""].filter { !$0.isEmpty }.joined(separator: "；")
        var goal: JSON = .null
        if real { goal = ["p": .num(min(1, e / G)), "ok": .bool(e >= G), "t": .str(head + (e >= G ? "够了" : "还差 \(Fmt.n(G - e)) 分钟")), "s": .str(how)] }
        let one = a4.isEmpty ? 0 : max(1, avg(a4)), each = a4.isEmpty ? 1 : max(1, eff(a4) / Double(a4.count))
        var tips: [JSON] = []
        if real && e >= G { tips = [tip("g", "✓", "近 7 天有氧够了", "照这样练就行", "who")] }
        else if real {
            let more = one > 0 ? "照平时那样（一次 \(Fmt.n(one)) 分钟），再练 \(Fmt.n(((G - e) / each).rounded(.up))) 次就够" : "快走、骑车都算"
            tips = [tip("a", "+", "有氧还差 \(Fmt.n(G - e)) 分钟", more, "who")]
        }
        let other = keys.filter { !by[$0]!.contains { isCardio($0) } }.map { typeOf($0).name }
        return ["name": .str(real ? "有氧" : "其他运动"), "sum": sum, "goal": goal, "tips": .arr(tips), "sport": .arr(sport),
                "sportNote": .str(sport.isEmpty ? "近 4 周没有练" : real && !other.isEmpty ? "\(other.joined(separator: "、"))不算有氧" : ""), "G": .num(real ? G : 0),
                "bars": .arr(statWeeks().map { w in
                    let l = C.filter { $0.d("startedAt") >= w.a && $0.d("startedAt") < w.b }
                    return ["l": .str(w.l), "r": .str(w.r), "m": .num(real ? eff(l.filter { isCardio($0) }) : eff(l)), "n": JSON(l.count)]
                })]
    }

    // MARK: 一个动作的曲线、个人最佳
    private func exCurve(_ sess: ExSess, _ pick: String, _ metric: String) -> JSON {
        let exs = sorted(sess.keys) { sess.last($1) - sess.last($0) }, list: JSON = .arr(exs.map { .str($0) })
        guard let first = exs.first else {
            return ["exs": list, "ex": "", "kg": true, "metric": .str(metric), "unit": "kg", "sum": "记几次力量训练，这里会显示各动作的曲线", "pts": [], "best": -1, "note": ""]
        }
        let ex = exs.contains(pick) ? pick : first, timed = isTimed(ex), hw = timed ? [] : exHistory(ex), kg = !hw.isEmpty, unit = kg ? "kg" : timed ? "秒" : "次"
        var pts: [(at: Double, v: Double, tip: String)]
        if kg {
            pts = hw.map { ($0.at, metric == "top" ? $0.top : $0.e1rm, "最大 \(Fmt.n($0.top)) kg · 估算 1RM \(n1($0.e1rm)) kg（\(Fmt.n($0.reps)) 次那组）") }
        } else {
            pts = byTime().compactMap { w in
                let rs = Self.setsOf(w).filter { $0.s("ex") == ex }.map { $0.d("r") }; guard let m = rs.max() else { return nil }
                return (w.d("startedAt"), m, "每组 \(rs.map { Fmt.n($0) }.joined(separator: "/")) \(unit)")
            }
        }
        let vals = pts.map { $0.v }, bi = vals.firstIndex(of: vals.max()!)!, diff = vals.last! - vals[0]
        return ["exs": list, "ex": .str(ex), "kg": .bool(kg), "metric": .str(metric), "unit": .str(unit), "best": JSON(bi), "note": .str(pts.count < 2 ? "再练一次这个动作就能看到曲线" : ""),
                "sum": .str("最好 \(n1(vals[bi])) \(unit)（\(Fmt.md(pts[bi].at))）" + (pts.count > 1 ? " · 比第一次 \(diff >= 0 ? "+" : "")\(n1(diff)) \(unit)" : "")),
                "pts": .arr(pts.map { ["at": .num($0.at), "v": .num(r1($0.v)), "d": .str(Fmt.md($0.at)), "tip": .str($0.tip)] })]
    }
    private func bestList() -> JSON {
        var keys: [String] = [], best: [String: (w: Double, r: Double, at: Double)] = [:]
        for w in visible { for x in Self.setsOf(w) {
            let k = loadW(x), ex = x.s("ex"); if k <= 0 { continue }
            if best[ex] == nil { keys.append(ex) }
            if best[ex] == nil || k > best[ex]!.w || (k == best[ex]!.w && x.d("r") > best[ex]!.r) { best[ex] = (k, x.d("r"), w.d("startedAt")) }
        } }
        return .arr(sorted(keys) { best[$1]!.at - best[$0]!.at }.prefix(8).map { ex in let b = best[ex]!; return ["ex": .str(ex), "t": .str("\(Fmt.n(b.w)) kg × \(Fmt.n(b.r))"), "d": .str(Fmt.md(b.at))] })
    }

    func statsModel(_ pick: String, _ metric: String) -> JSON {
        let all = visible, since = Fmt.addDays(Fmt.dayStart(now()), -89), S = all.filter { $0.s("type") == "strength" }, C = all.filter { $0.s("type") != "strength" }, sess = exSessions()
        var kinds: [String] = [] // 近 90 天练过的才出现
        if S.contains(where: { $0.d("startedAt") >= since }) { kinds.append("s") }
        if C.contains(where: { $0.d("startedAt") >= since }) { kinds.append("c") }
        if kinds.isEmpty { kinds = [!C.isEmpty && S.isEmpty ? "c" : "s"] }
        return ["kinds": .arr(kinds.map { .str($0) }), "s": kinds.contains("s") ? strengthStats(sess) : .null, "c": kinds.contains("c") ? cardioStats() : .null,
                "curve": exCurve(sess, pick, metric), "prs": bestList()]
    }
}
