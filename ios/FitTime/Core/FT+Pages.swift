import Foundation

/// 记录页、统计页、Apple 健康要的数据（照 web/native.js historyData / statsData / healthList，格式和以前网页发的一样）
extension FT {
    func typeOf(_ id: String) -> SportType { typeById[id] ?? typeById["other"] ?? FT.builtinTypes.last! }
    private func dayLabel(_ ts: Double) -> String {
        let k = Fmt.dayKey(ts), n = now()
        return k == Fmt.dayKey(n) ? "今天" : k == Fmt.dayKey(Fmt.addDays(n, -1)) ? "昨天" : "\(Fmt.md(ts)) 周\(Fmt.WD[Fmt.weekday(ts)])"
    }
    func historyRow(_ w: JSON) -> JSON {
        let t = typeOf(w.s("type")), ss = Self.setsOf(w), title = recTitle(w) // 2.21：类型 · 计划 · 细节
        var names: [String] = []; for x in ss where !names.contains(x.s("ex")) { names.append(x.s("ex")) }
        let vol = volume(ss), n = w.a("sets").count
        let meta = [timeText(w), names.isEmpty ? "" : names.prefix(3).joined(separator: "、") + (names.count > 3 ? " 等" : ""),
                    n > 0 ? "\(n) 组" : "", !ss.isEmpty && vol > 0 ? "\(Fmt.volAll(vol)) kg" : "", w.d("rpe") > 0 ? "RPE \(Fmt.n(w.d("rpe")))" : "", w.s("note")]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let rpe = Int(w.d("rpe"))
        var x: JSON = [
            "title": .str(title),
            "sub": .str("\(Fmt.md(w.d("startedAt"))) 周\(Fmt.WD[Fmt.weekday(w.d("startedAt"))]) · \(timeText(w))"),
            "stats": [["时长", .str(Fmt.clock(w.d("durationSec"))), ""], ["组数", .str(n > 0 ? "\(n) 组" : "—"), ""],
                      ["容量", .str(vol > 0 ? "\(Fmt.volAll(vol)) kg" : "—"), ""],
                      ["RPE", .str(rpe > 0 ? String(rpe) : "—"), .str(rpe > 0 && rpe < Self.RPE_LABEL.count ? Self.RPE_LABEL[rpe] : "")]],
            "ex": .arr(names.map { nm in ["n": .str(nm), "sets": .arr(ss.filter { $0.s("ex") == nm }.map { .str(fmtSet($0)) })] }),
            "note": .str(w.s("note"))]
        let parts = partRows(w); if !parts.isEmpty { x["parts"] = .arr(parts) }
        return ["id": w["id"], "ico": .str(t.ico), "t": .str(title),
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
        let list = visible.sorted { lastStart($0) > lastStart($1) } // 接着练的按最后一段排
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
                var row: JSON = ["key": .str(k), "t": .str(dayLabel(ws[0].d("startedAt"))), "sum": .str(Fmt.min(ws.reduce(0) { $0 + $1.d("durationSec") })),
                             "items": .arr(ws.map(historyRow)), "m": .str(m.k)]
                let g = dayGroups(ws); if !g.isEmpty { row["g"] = .arr(g.map(groupRow)) }
                hist.append(row)
            }
        }
        return ["months": .arr(months.map { ["key": .str($0.k), "t": .str(monthLabel($0.k)), "sum": .str("\($0.n) 次 · \(Fmt.min($0.sec))"), "open": .bool(monthOpen($0.k))] }),
                "history": .arr(hist)]
    }

    // MARK: 统计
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
            let ss = Self.setsOf(w).filter { $0.s("ex") == ex && loadW($0) > 0 }; guard !ss.isEmpty else { return nil }
            let best = ss.dropFirst().reduce(ss[0]) { FT.e1rm($1.d("w"), $1.d("r")) > FT.e1rm($0.d("w"), $0.d("r")) ? $1 : $0 }
            return (w.d("startedAt"), ss.map { $0.d("w") }.max()!, FT.e1rm(best.d("w"), best.d("r")), best.d("r"))
        }.sorted { $0.0 < $1.0 }
    }
    /// 统计页：内容在 FT+Stats.swift，这里加上训练日历
    func statsData() -> JSON {
        let n = now(), ws = Fmt.weekStart(n)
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
        var out = statsModel(net.progEx, net.progMetric)
        out["cal"] = ["note": .str("\(Self.weeksNote(WEEKS, 20)) · 颜色越深时长越长"), "weeks": .num(Double(WEEKS)), "cells": .arr(cells), "months": .arr(months)]
        return ["n": out] // 网页也放在 n 里（旁边的老字段给 2.18 以前的 App 用，这边不用）
    }
    func healthList() -> JSON {
        .arr(visible.filter { $0.d("startedAt") > 0 && $0.d("durationSec") > 0 }.map { w in
            let ss = Self.setsOf(w), t = w.s("type"), mine = !FT.builtinTypes.contains { $0.id == t }
            // 自己加的运动、球类、其他：按名字，再按日常记里写成的动作找苹果的种类（没连日常记时「球类」不猜是哪种球）
            var kd: [String] = mine ? [typeOf(t).name] : []
            if mine || t == "ball" || t == "other", rcjWriting() || w["rcjTo"].obj != nil, let to = recTo(w) { kd.append(to.s("name")) }
            var order: [String] = [], by: [String: [JSON]] = [:]
            for x in ss { if by[x.s("ex")] == nil { order.append(x.s("ex")) }; by[x.s("ex"), default: []].append(x) }
            return ["id": .str(w.s("id")), "kd": .arr(kd.map { .str($0) }), "mv": .arr(order.map { .str("\($0) \(setsLine(by[$0]!))") }), "ty": .str(typeById[w.s("type")] != nil && FT.builtinTypes.contains { $0.id == w.s("type") } ? w.s("type") : "other"),
                    "at": w["startedAt"], "sec": w["durationSec"],
                    "nm": .str(recTitle(w)),
                    "n": .num(Double(w.a("sets").count)), "vol": .num(volume(ss)), "end": partsOf(w) != nil ? w["endedAt"] : .null]
        })
    }
    func pagesData(health: Bool) -> JSON {
        var d = historyData(); d["stats"] = statsData()
        if health { d["hk"] = healthList() }
        return d
    }
    /// pagesData 用到的东西：和上次一样就不用重算（数据、哪天、展开了哪些月、统计里选的动作）
    struct PagesKey: Equatable { let ver: Int, day: String, tz: String, flip: Set<String>, need: Set<String>, ex: String, metric: String }
    func pagesKey() -> PagesKey {
        PagesKey(ver: ver, day: Fmt.dayKey(now()), tz: Fmt.tz.identifier, flip: net.histFlip, need: net.needMonths, ex: net.progEx, metric: net.progMetric)
    }
    /// 导出的文件
    func exportJSON() -> (name: String, text: String) {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let doc: JSON = ["app": "FitTime", "exportedAt": .str(iso.string(from: Date())), "workouts": .arr(visible), "templates": .arr(visibleTpls)]
        return ("fittime-\(Fmt.dayKey(now())).json", doc.pretty)
    }
}
