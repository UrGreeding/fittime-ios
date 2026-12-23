import Foundation

/// 2.32 按动作查记录（照 web/app.js 的 setsLine / exLogData / exFound，coreparity 对拍）
extension FT {
    static func exQuery(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }

    /// 几组写成一行：一样重的连着写，「60 kg × 8/8/7」「自重 × 12/10」「45/45 秒」
    func setsLine(_ sets: [JSON]) -> String {
        guard let ex = sets.first?.s("ex") else { return "" }
        var out: [(w: Double, r: [String])] = []
        for s in sets {
            let w = loadW(s), r = Fmt.n(s.d("r"))
            if let l = out.last, l.w == w { out[out.count - 1].r.append(r) } else { out.append((w, [r])) }
        }
        let timed = isTimed(ex), bw = isBW(ex)
        return out.map { x in
            let r = x.r.joined(separator: "/")
            if timed { return (x.w != 0 ? "\(Fmt.n(x.w)) kg × " : "") + "\(r) 秒" }
            return (x.w != 0 ? "\(bw ? "+" : "")\(Fmt.n(x.w)) kg" : bw ? "自重" : "0 kg") + " × \(r)"
        }.joined(separator: "，")
    }

    /// 一个动作以前每次练的（新的在前）和最佳的那次：先比最重的重量，再比这个重量一共做了几次（秒），都一样算最近那次（2.38，和网页 1.37.6 一样）
    func exLogData(_ ex: String) -> JSON {
        let list = visible.map { (w: $0, sets: Self.setsOf($0).filter { $0.s("ex") == ex }) }.filter { !$0.sets.isEmpty }.sorted { $0.w.d("startedAt") < $1.w.d("startedAt") }
        var best: (w: Double, r: Double, id: String)?
        for x in list {
            let w = x.sets.map { loadW($0) }.max()!, r = x.sets.reduce(0.0) { $0 + (loadW($1) == w ? $1.d("r") : 0) }
            if best == nil || w > best!.w || (w == best!.w && r >= best!.r) { best = (w, r, x.w.s("id")) }
        }
        let unit = isTimed(ex) ? "秒" : "次", year = { Fmt.cal.component(.year, from: Fmt.date($0)) }, y = year(now())
        return ["best": .str(best.map { ($0.w != 0 ? "\(Fmt.n($0.w)) kg，" : "") + "共 \(Fmt.n($0.r)) \(unit)" } ?? "—"),
                "n": .str("\(list.count) 次"), "last": .str(list.last.map { Fmt.relDay($0.w.d("startedAt"), now: now()) } ?? "—"),
                "list": .arr(list.reversed().map { x in
                    let at = x.w.d("startedAt")
                    return ["id": .str(x.w.s("id")), "d": .str("\(year(at) == y ? "" : "\(year(at))/")\(Fmt.md(at)) 周\(Fmt.WD[Fmt.weekday(at)])"),
                            "ago": .str(Fmt.relDay(at, now: now())), "s": .str(setsLine(x.sets)), "top": .bool(x.w.s("id") == best!.id)]
                })]
    }

    /// 搜动作名或部位（「卧推」「胸」），最近练的在前
    func exFound(_ q: String) -> JSON {
        var order: [String] = [], at: [String: (n: Int, at: Double, sets: [JSON])] = [:]
        for w in visible.sorted(by: { $0.d("startedAt") > $1.d("startedAt") }) {
            var by: [(ex: String, sets: [JSON])] = []
            for s in Self.setsOf(w) { if let i = by.firstIndex(where: { $0.ex == s.s("ex") }) { by[i].sets.append(s) } else { by.append((s.s("ex"), [s])) } }
            for x in by { if at[x.ex] != nil { at[x.ex]!.n += 1 } else { order.append(x.ex); at[x.ex] = (1, w.d("startedAt"), x.sets) } }
        }
        let map = exMuscleMap(), k = Self.exQuery(q)
        return .arr(order.filter { Self.exQuery($0).contains(k) || (map[$0].flatMap { Strength.muscleName[$0] } ?? "").contains(k) }.map { ex in
            let x = at[ex]!
            return ["ex": .str(ex), "n": .str("\(x.n) 次"), "s": .str("\(Fmt.relDay(x.at, now: now())) · \(setsLine(x.sets))")]
        })
    }
    func hasExLog(_ ex: String) -> Bool { !ex.isEmpty && exMemo(ex) { exHist(ex) }.last != nil }
}
