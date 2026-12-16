import Foundation

/// 记录页、统计页、Apple 健康要的数据（照 web/native.js historyData / statsData / healthList，格式和以前网页发的一样）
extension FT {
    func typeOf(_ id: String) -> SportType { typeById[id] ?? typeById["other"] ?? FT.builtinTypes.last! }
    private func dayLabel(_ ts: Double) -> String {
        let k = Fmt.dayKey(ts), n = now()
        return k == Fmt.dayKey(n) ? "今天" : k == Fmt.dayKey(Fmt.addDays(n, -1)) ? "昨天" : "\(Fmt.md(ts)) 周\(Fmt.WD[Fmt.weekday(ts)])"
    }
    private func dayNameOf(_ w: JSON) -> String {
        w.s("type") == "strength" ? (splitDay(w["split"].s("scheme"), w["split"].s("day"))?.name ?? w.s("dayName")) : ""
    }
    func historyRow(_ w: JSON) -> JSON {
        let t = typeOf(w.s("type")), ss = Self.setsOf(w), dn = dayNameOf(w)
        var names: [String] = []; for x in ss where !names.contains(x.s("ex")) { names.append(x.s("ex")) }
        let vol = volume(ss), n = w.a("sets").count
        let meta = [timeRange(w), names.isEmpty ? "" : names.prefix(3).joined(separator: "、") + (names.count > 3 ? " 等" : ""),
                    n > 0 ? "\(n) 组" : "", !ss.isEmpty && vol > 0 ? "\(Fmt.vol(vol)) kg" : "", w.d("rpe") > 0 ? "RPE \(Fmt.n(w.d("rpe")))" : "", w.s("note")]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let rpe = Int(w.d("rpe"))
        let x: JSON = [
            "title": .str([t.name, dn.isEmpty ? "" : "\(dn)日", w.s("tplName")].filter { !$0.isEmpty }.joined(separator: " · ")),
            "sub": .str("\(Fmt.md(w.d("startedAt"))) 周\(Fmt.WD[Fmt.weekday(w.d("startedAt"))]) · \(timeRange(w))"),
            "stats": [["时长", .str(Fmt.clock(w.d("durationSec"))), ""], ["组数", .str(n > 0 ? "\(n) 组" : "—"), ""],
                      ["容量", .str(vol > 0 ? "\(Fmt.vol(vol)) kg" : "—"), ""],
                      ["RPE", .str(rpe > 0 ? String(rpe) : "—"), .str(rpe > 0 && rpe < Self.RPE_LABEL.count ? Self.RPE_LABEL[rpe] : "")]],
            "ex": .arr(names.map { nm in ["n": .str(nm), "sets": .arr(ss.filter { $0.s("ex") == nm }.map { .str(fmtSet($0)) })] }),
            "note": .str(w.s("note"))]
        return ["id": w["id"], "ico": .str(t.ico), "t": .str(t.name + (dn.isEmpty ? "" : " · \(dn)日") + (w.s("tplName").isEmpty ? "" : " · \(w.s("tplName"))")),
                "s": .str(meta), "d": .str(Fmt.clock(w.d("durationSec"))), "at": w["startedAt"], "x": x]
    }
    func monthLabel(_ k: String) -> String {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 2 else { return k }
        return p[0] == Fmt.cal.component(.year, from: Fmt.date(now())) ? "\(p[1])月" : "\(p[0])年\(p[1])月"
    }
    func monthOpenDefault(_ k: String) -> Bool {
        let d = Fmt.date(now()), prev = Fmt.cal.date(byAdding: .month, value: -1, to: d)!
        return k == Fmt.monthKey(now()) || k == Fmt.monthKey(Fmt.ms(prev))
    }
    func monthOpen(_ k: String) -> Bool { monthOpenDefault(k) != net.histFlip.contains(k) }
    func toggleMonth(_ k: String) { if net.histFlip.contains(k) { net.histFlip.remove(k) } else { net.histFlip.insert(k) } }
    func historyData() -> JSON {
        let list = visible.sorted { $0.d("startedAt") > $1.d("startedAt") }
        var months: [(k: String, n: Int, sec: Double, days: [(String, [JSON])])] = []
        for w in list {
            let mk = Fmt.monthKey(w.d("startedAt")), dk = Fmt.dayKey(w.d("startedAt"))
            if months.last?.k != mk { months.append((mk, 0, 0, [])) }
            months[months.count - 1].n += 1; months[months.count - 1].sec += w.d("durationSec")
            if months[months.count - 1].days.last?.0 != dk { months[months.count - 1].days.append((dk, [])) }
            let i = months.count - 1, j = months[i].days.count - 1
            months[i].days[j].1.append(w)
        }
        var hist: [JSON] = []
        for m in months where monthOpen(m.k) || net.needMonths.contains(m.k) {
            for (k, ws) in m.days {
                hist.append(["key": .str(k), "t": .str(dayLabel(ws[0].d("startedAt"))), "sum": .str(Fmt.min(ws.reduce(0) { $0 + $1.d("durationSec") })),
                             "items": .arr(ws.map(historyRow)), "m": .str(m.k)])
            }
        }
        return ["months": .arr(months.map { ["key": .str($0.k), "t": .str(monthLabel($0.k)), "sum": .str("\($0.n) 次 · \(Fmt.min($0.sec))"), "open": .bool(monthOpen($0.k))] }),
                "history": .arr(hist)]
    }

    // MARK: 统计
    func weekLoad(_ from: Double, _ to: Double) -> (n: Int, sets: Int, vol: Double) {
        let ws = visible.filter { $0.d("startedAt") >= from && $0.d("startedAt") < to }, sets = ws.flatMap(Self.setsOf)
        return (ws.count, sets.count, Fmt.round(volume(sets.filter { !staticEx.contains($0.s("ex")) })))
    }
    func muscleSets(_ from: Double, _ to: Double = .infinity) -> [String: Int] {
        let map = exMuscleMap(); var out: [String: Int] = [:]
        for w in visible where w.s("type") == "strength" && w.d("startedAt") >= from && w.d("startedAt") < to {
            for x in Self.setsOf(w) { if let m = map[x.s("ex")] { out[m, default: 0] += 1 } }
        }
        return out
    }
    func statsWeeks(_ mx: Int) -> Int {
        let all = visible; guard let first = all.map({ $0.d("startedAt") }).min() else { return 1 }
        return max(1, min(mx, Int(Fmt.round((Fmt.weekStart(now()) - Fmt.weekStart(first)) / (7 * Fmt.DAY))) + 1))
    }
    static func weeksNote(_ n: Int, _ mx: Int) -> String { n < mx ? "从第一次记录起 \(n) 周" : "近 \(mx) 周" }
    func exHistory(_ ex: String) -> [(at: Double, top: Double, e1rm: Double, reps: Double)] {
        visible.compactMap { w -> (Double, Double, Double, Double)? in
            let ss = Self.setsOf(w).filter { $0.s("ex") == ex && $0.d("w") > 0 }; guard !ss.isEmpty else { return nil }
            let best = ss.dropFirst().reduce(ss[0]) { FT.e1rm($1.d("w"), $1.d("r")) > FT.e1rm($0.d("w"), $0.d("r")) ? $1 : $0 }
            return (w.d("startedAt"), ss.map { $0.d("w") }.max()!, FT.e1rm(best.d("w"), best.d("r")), best.d("r"))
        }.sorted { $0.0 < $1.0 }
    }
    func statsData() -> JSON {
        let n = now(), all = visible, goal = settings.d("goalMin"), week = sumMin(Fmt.weekStart(n))
        let monthStart = Fmt.ms(Fmt.cal.date(from: Fmt.cal.dateComponents([.year, .month], from: Fmt.date(n)))!)
        let ws = Fmt.weekStart(n), cur = weekLoad(ws, .infinity), prev = weekLoad(Fmt.addDays(ws, -7), ws)
        let recent = all.filter { $0.d("startedAt") >= Fmt.addDays(Fmt.dayStart(n), -29) }
        let avg = recent.isEmpty ? 0 : Int(Fmt.round(recent.reduce(0) { $0 + $1.d("durationSec") } / Double(recent.count) / 60))
        let fv = { (v: Double) in Fmt.vol(v) }
        let tiles: [JSON] = [
            ["k": "本周目标", "v": .str(String(Int(Fmt.round(week)))), "u": .str("/ \(Fmt.n(goal)) 分"), "p": .num(min(1, week / max(1, goal)))],
            ["k": "连续达标", "v": .str(String(goalWeeks())), "u": "周", "s": .str("每周 ≥ \(Fmt.n(goal)) 分钟")],
            ["k": "本周训练", "v": .str(String(cur.n)), "u": "次", "s": .str("上周 \(prev.n) 次 · 本月 \(all.filter { $0.d("startedAt") >= monthStart }.count) 次")],
            ["k": "本周组数", "v": .str(String(cur.sets)), "u": "组", "s": .str("上周 \(prev.sets) 组")],
            ["k": "本周容量", "v": .str(fv(cur.vol)), "u": "kg", "s": .str("上周 \(fv(prev.vol)) kg")],
            ["k": "平均每次", "v": .str(String(avg)), "u": "分钟", "s": .str("近 30 天 \(recent.count) 次")]]
        let N = statsWeeks(12)
        let bars: [JSON] = (0..<N).map { i in
            let s = Fmt.addDays(ws, -7 * (N - 1 - i)), e = Fmt.addDays(s, 7), items = all.filter { $0.d("startedAt") >= s && $0.d("startedAt") < e }
            return ["l": .str(i == N - 1 ? "本周" : Fmt.md(s)), "m": .num(Fmt.round(items.reduce(0) { $0 + $1.d("durationSec") } / 60)), "n": .num(Double(items.count)),
                    "r": .str("\(Fmt.md(s))–\(Fmt.md(Fmt.addDays(s, 6)))")]
        }
        let WEEKS = statsWeeks(20), days = minutesByDay(), start = Fmt.addDays(ws, -7 * (WEEKS - 1)), today = Fmt.dayStart(n)
        var cells: [JSON] = [], months: [JSON] = [], lastMonth = -1, lastLabel = -9
        for wk in 0..<WEEKS {
            let w0 = Fmt.addDays(start, wk * 7), mo = Fmt.cal.component(.month, from: Fmt.date(w0))
            if mo != lastMonth { if wk - lastLabel >= 3 { months.append(["w": .num(Double(wk)), "t": .str("\(mo)月")]); lastLabel = wk }; lastMonth = mo }
            for d in 0..<7 {
                let ts = Fmt.addDays(w0, d); if ts > today { break }
                let m = Int(Fmt.round(days[Fmt.dayKey(ts)] ?? 0))
                cells.append(["k": .str(Fmt.dayKey(ts)), "t": .str("\(Fmt.md(ts)) 周\(Fmt.WD[Fmt.weekday(ts)])"), "m": .num(Double(m)),
                              "l": .num(Double(m == 0 ? 0 : m < 20 ? 1 : m < 45 ? 2 : m < 75 ? 3 : 4))])
            }
        }
        let since = Fmt.addDays(Fmt.dayStart(n), -29)
        var by: [(String, Double)] = []
        for w in all where w.d("startedAt") >= since {
            if let i = by.firstIndex(where: { $0.0 == w.s("type") }) { by[i].1 += w.d("durationSec") / 60 } else { by.append((w.s("type"), w.d("durationSec") / 60)) }
        }
        let types: [JSON] = by.sorted { $0.1 > $1.1 }.map { let t = typeOf($0.0); return ["t": .str("\(t.ico) \(t.name)"), "m": .num(Fmt.round($0.1))] }
        let cw = muscleSets(ws), pw = muscleSets(Fmt.addDays(ws, -7), ws), parts = Strength.muscles.filter { $0.id != "full" }
        let low = parts.filter { (cw[$0.id] ?? 0) > 0 && cw[$0.id]! < 10 }.map { $0.name }
        let wd = Fmt.weekday(n)
        let mWeek: JSON = ["rows": .arr(parts.map { ["t": .str($0.name), "n": .num(Double(cw[$0.id] ?? 0)), "s": .str("上周 \(pw[$0.id] ?? 0)"), "ok": .bool((cw[$0.id] ?? 0) >= 10)] }),
                           "top": .num(Double(max(20, cw.values.max() ?? 0, pw.values.max() ?? 0))), "mark": 10,
                           "note": "竖线是 10 组：增肌一般建议每个部位每周 10–20 组，绿色表示已达到",
                           "warn": .str(!low.isEmpty && [4, 5, 6, 0].contains(wd) ? "本周还偏少：\(low.joined(separator: "、"))" : "")]
        let map = exMuscleMap(), s30 = muscleSets(since); var lastAt: [String: Double] = [:]
        for w in all where w.s("type") == "strength" {
            let ss = Self.setsOf(w); var hit = Set(ss.compactMap { map[$0.s("ex")] })
            if ss.isEmpty { splitDay(w["split"].s("scheme"), w["split"].s("day"))?.muscles.forEach { hit.insert($0) } }
            for m in hit { lastAt[m] = max(lastAt[m] ?? 0, w.d("startedAt")) }
        }
        let m30: JSON = ["rows": .arr(Strength.muscles.map { ["t": .str($0.name), "n": .num(Double(s30[$0.id] ?? 0)), "s": .str(lastAt[$0.id].map { Fmt.relDay($0, now: n) } ?? "未练"), "ok": false] }),
                         "top": .num(Double(max(1, s30.values.max() ?? 0))), "mark": 0, "note": "近 30 天每个部位的组数和上次练的时间", "warn": ""]
        var best: [String: (w: Double, r: Double, at: Double)] = [:], last: [String: Double] = [:], seen: [String: Int] = [:]
        for w in all { for x in Self.setsOf(w) where x.d("w") > 0 {
            let ex = x.s("ex")
            if seen[ex] == nil { seen[ex] = seen.count }   // 第一次出现的先后：时间一样时照网页（稳定排序）排
            if best[ex] == nil || x.d("w") > best[ex]!.w { best[ex] = (x.d("w"), x.d("r"), w.d("startedAt")) }
            last[ex] = max(last[ex] ?? 0, w.d("startedAt"))
        } }
        let prs: [JSON] = best.sorted { $0.value.at != $1.value.at ? $0.value.at > $1.value.at : seen[$0.key]! < seen[$1.key]! }.prefix(8).map { ["ex": .str($0.key), "t": .str("\(Fmt.n($0.value.w)) kg × \(Fmt.n($0.value.r))"), "d": .str(Fmt.md($0.value.at))] }
        let exs = last.sorted { $0.value != $1.value ? $0.value > $1.value : seen[$0.key]! < seen[$1.key]! }.map { $0.key }
        let metric = net.progMetric
        var prog: JSON = ["exs": .arr(exs.map { .str($0) }), "ex": "", "metric": .str(metric), "sum": "记录力量训练的重量后，这里会显示各动作的进步曲线", "pts": [], "best": -1, "note": ""]
        if !exs.isEmpty {
            if !exs.contains(net.progEx) { net.progEx = exs[0] }
            let pts = exHistory(net.progEx), vals = pts.map { metric == "top" ? $0.top : $0.e1rm }, r1 = { (v: Double) in Fmt.round(v * 10) / 10 }
            let mx = vals.max() ?? 0, bi = vals.firstIndex(of: mx) ?? 0, diff = (vals.last ?? 0) - (vals.first ?? 0)
            prog = ["exs": prog["exs"], "ex": .str(net.progEx), "metric": .str(metric), "best": .num(Double(bi)), "note": .str(pts.count < 2 ? "再练一次这个动作就能看到曲线" : ""),
                    "sum": .str("最好 \(Fmt.n(r1(vals[bi]))) kg（\(Fmt.md(pts[bi].at))）" + (pts.count > 1 ? " · 比第一次 \(diff >= 0 ? "+" : "")\(Fmt.n(r1(diff))) kg" : "")),
                    "pts": .arr(pts.enumerated().map { i, p in ["at": .num(p.at), "v": .num(r1(vals[i])), "d": .str(Fmt.md(p.at)),
                                                                "tip": .str("最大 \(Fmt.n(p.top)) kg · 估算 1RM \(Fmt.n(r1(p.e1rm))) kg（\(Fmt.n(p.reps)) 次那组）")] })]
        }
        return ["tiles": .arr(tiles), "week": ["note": .str(Self.weeksNote(N, 12)), "goal": .num(goal), "bars": .arr(bars)],
                "cal": ["note": .str("\(Self.weeksNote(WEEKS, 20)) · 颜色越深时长越长"), "weeks": .num(Double(WEEKS)), "cells": .arr(cells), "months": .arr(months)],
                "types": .arr(types), "muscle": ["week": mWeek, "d30": m30], "prs": .arr(prs), "prog": prog]
    }
    func healthList() -> JSON {
        .arr(visible.filter { $0.d("startedAt") > 0 && $0.d("durationSec") > 0 }.map { w in
            let t = typeOf(w.s("type")), ss = Self.setsOf(w), dn = dayNameOf(w)
            return ["id": .str(w.s("id")), "ty": .str(typeById[w.s("type")] != nil && FT.builtinTypes.contains { $0.id == w.s("type") } ? w.s("type") : "other"),
                    "at": w["startedAt"], "sec": w["durationSec"],
                    "nm": .str([t.name, dn.isEmpty ? "" : "\(dn)日", w.s("tplName")].filter { !$0.isEmpty }.joined(separator: " · ")),
                    "n": .num(Double(w.a("sets").count)), "vol": .num(volume(ss))]
        })
    }
    func pagesData(health: Bool) -> JSON {
        var d = historyData(); d["stats"] = statsData()
        if health { d["hk"] = healthList() }
        return d
    }
    /// 导出的文件
    func exportJSON() -> (name: String, text: String) {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let doc: JSON = ["app": "FitTime", "exportedAt": .str(iso.string(from: Date())), "workouts": .arr(visible), "templates": .arr(visibleTpls)]
        return ("fittime-\(Fmt.dayKey(now())).json", doc.pretty)
    }
}
