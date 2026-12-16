import Foundation

/// 结束训练 / 编辑记录 / 补录 的一份草稿（照 web/app.js openDialog / editForm submit / fDelete / rcjUpdates）
struct RecordDraft: Equatable {
    enum Mode: String { case finish, edit, new }
    var mode: Mode
    var id: String? = nil
    var type: String
    var start: Double            // 开始（毫秒）
    var durMin: Int              // 时长（分钟，界面上改的）
    var initDur: Int
    var initStart: Double
    var split: String            // "scheme:day"
    var dayNameFallback = ""     // 已不在计划里的训练日
    var rpe = 6
    var note = ""
    var sets: [JSON] = []        // 编辑 / 补录：逐组（副本）；结束训练：就是这次的组
}

/// 练完可以更新日常记计划的一项
struct RcjUpdate: Equatable { let ex: String; let body: JSON; let text: String }

extension FT {
    func openDraft(_ mode: RecordDraft.Mode, _ w: JSON? = nil) -> RecordDraft? {
        var type: String, start: Double, durSec: Double, rpe = 6, note = ""
        switch mode {
        case .finish: guard let a = active else { return nil }; type = a.s("type"); start = a.d("startedAt"); durSec = activeMs() / 1000
        case .edit: guard let w = w else { return nil }; type = w.s("type"); start = w.d("startedAt"); durSec = w.d("durationSec"); rpe = Int(w.n("rpe") ?? 6); note = w.s("note")
        case .new: type = selectedType; durSec = 3600; start = now() - durSec * 1000
        }
        let initDur = max(1, Int(Fmt.round(durSec / 60)))
        let sp: JSON = mode == .finish ? active!["split"] : mode == .edit ? w!["split"] : ["scheme": .str(scheme), "day": .str(suggestedDayId())]
        let sch = sp.s("scheme").nilIfEmpty ?? scheme, day = sp.s("day").nilIfEmpty ?? suggestedDayId()
        var d = RecordDraft(mode: mode, id: w?.s("id"), type: type, start: start, durMin: initDur, initDur: initDur, initStart: start, split: "\(sch):\(day)", rpe: rpe, note: note)
        if splitDay(sch, day) == nil { d.dayNameFallback = w?.s("dayName").nilIfEmpty ?? "（已不在计划里）" }
        d.sets = mode == .finish ? active!.a("laps") : mode == .edit ? w!.a("sets") : []
        return d
    }

    func recPlan(_ d: RecordDraft) -> [PItem] { getPlan(d.split) }
    func recSet(_ ex: String, _ w: Double, _ r: Double) -> JSON {
        var o: JSON = ["ex": .str(ex), "w": .num(w), "r": .num(r)]
        if w == 0 && isBW(ex) && bodyWeight() != 0 { o["bw"] = .num(bodyWeight()) }
        return o
    }
    /// 新加一个动作默认填几组：计划里有就照计划，没有就 3 组、照上次
    func recDefaults(_ ex: String, _ it: PItem?) -> [JSON] {
        let last = exStats(ex).last
        let w = (it?.w ?? 0) != 0 ? it!.w! : last?.d("w") ?? 0
        let r = (it?.reps ?? 0) != 0 ? Double(it!.reps) : last?.d("r").nilIfZero ?? (staticEx.contains(ex) ? 60 : 10)
        return Array(repeating: recSet(ex, w, r), count: it?.sets ?? 3)
    }
    func recSetText(_ x: JSON) -> String {
        x.d("w") == 0 && !isBW(x.s("ex")) && !staticEx.contains(x.s("ex")) ? "—×\(Fmt.n(x.d("r")))" : fmtSet(x)
    }
    static func itemsFromSets(_ sets: [JSON]) -> [PItem] {
        var order: [String] = [], by: [String: [JSON]] = [:]
        for x in sets where x.obj != nil && !x.s("ex").isEmpty { let e = x.s("ex"); if by[e] == nil { order.append(e) }; by[e, default: []].append(x) }
        return order.map { ex in let l = by[ex]!.last!; return PItem(ex: ex, sets: by[ex]!.count, reps: Int(l.d("r") != 0 ? l.d("r") : 10), w: l.d("w") != 0 ? l.d("w") : nil) }
    }

    /// 保存草稿：返回给用户看的提示
    @discardableResult
    func saveDraft(_ d: RecordDraft) -> String {
        let t = now(), parts = d.split.split(separator: ":", maxSplits: 1).map(String.init)
        var base: JSON = ["type": .str(d.type), "startedAt": .num(d.start), "rpe": JSON(d.rpe), "note": .str(String(d.note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))), "updatedAt": .num(t)]
        if let ct = typeById[d.type], ct.custom { base["typeName"] = .str(ct.name); base["typeIco"] = .str(ct.ico); base["typeSets"] = .bool(ct.sets) }
        if d.type == "strength", parts.count == 2 {
            base["split"] = ["scheme": .str(parts[0]), "day": .str(parts[1])]
            base["dayName"] = JSON(splitDay(parts[0], parts[1])?.name)
        }
        func put(_ w: inout JSON) { for (k, v) in base.obj! { w[k] = v } }
        var msg = ""
        switch d.mode {
        case .finish:
            guard let a = active else { return "" }
            let exact = Fmt.round(activeMs() / 1000), durationSec = d.durMin == d.initDur ? exact : Double(d.durMin * 60)
            var w: JSON = ["id": .str(Self.uid())]; put(&w)
            if !(d.type == "strength") { w["split"] = nil; w["dayName"] = nil }
            if d.type == "strength", let tpl = curTpl() { w["tplName"] = tpl["name"] }
            w["durationSec"] = .num(durationSec); w["endedAt"] = a["pausedAt"]
            w["sets"] = .arr(a.a("laps").map { l in
                var o = l; o["at"] = nil; o["id"] = nil
                return !o.s("ex").isEmpty || o.has("d") ? o : o["t"]
            })
            w["createdAt"] = .num(t)
            workouts.append(w)
            if rcjWriting() && rcjLoggable(w) { queueRcjLog(w.s("id")) }
            active = nil; saveActive()
            msg = "已保存：\(Fmt.min(durationSec))，今日累计 \(Int(Fmt.round(sumMin(Fmt.dayStart(t))))) 分钟"
        case .edit:
            guard let i = workouts.firstIndex(where: { $0.s("id") == d.id }) else { return "" }
            var w = workouts[i]; let wasStrength = w.s("type") == "strength"
            let endedAt = d.durMin == d.initDur ? endOf(w) + (d.start - w.d("startedAt")) : d.start + Double(d.durMin) * 60_000
            if d.durMin != d.initDur { w["durationSec"] = .num(Double(d.durMin * 60)) }
            put(&w); w["endedAt"] = .num(endedAt)
            if d.type != "strength" { w["split"] = nil; w["dayName"] = nil }
            if d.type == "strength" { w["sets"] = .arr(d.sets) }
            workouts[i] = w
            if rcjWriting() && (wasStrength || rcjLoggable(w)) { queueRcjLog(w.s("id")) }
        case .new:
            let sets = d.type == "strength" ? Self.setsOf(["sets": .arr(d.sets)]) : []
            var w: JSON = ["id": .str(Self.uid())]; put(&w)
            if d.type != "strength" { w["split"] = nil; w["dayName"] = nil }
            w["durationSec"] = .num(Double(d.durMin * 60)); w["endedAt"] = .num(d.start + Double(d.durMin) * 60_000); w["sets"] = .arr(sets); w["createdAt"] = .num(t)
            workouts.append(w)
            if rcjWriting() && rcjLoggable(w) { queueRcjLog(w.s("id")) }
            msg = sets.isEmpty ? "已补录" : "已补录（\(sets.count) 组）"
        }
        persistWorkouts()
        return msg
    }
    /// 放弃这次训练
    func discardActive() { active = nil; saveActive() }
    /// 结束面板点「继续训练」：结束时停的表接着走
    func cancelFinish() {
        guard var a = active else { return }
        if a.b("finishHold"), let p = a.n("pausedAt") { a["pausedMs"] = .num(a.d("pausedMs") + now() - p); a["pausedAt"] = nil }
        a["finishHold"] = nil; active = a; saveActive()
    }
    func deleteWorkout(_ id: String) {
        guard let i = workouts.firstIndex(where: { $0.s("id") == id }) else { return }
        workouts[i]["deleted"] = true; workouts[i]["updatedAt"] = .num(now()); persistWorkouts()
        if rcjWriting() && workouts[i].s("type") == "strength" { queueRcjLog(id) }
    }

    /// 1.35.51 练完更新日常记的计划：这次每组都超过计划的动作
    func rcjUpdates() -> [RcjUpdate] {
        guard let a = active, a.s("type") == "strength", a["split"].s("scheme") == "rcj", a.s("tpl").isEmpty,
              Strength.Split.find(splits, "rcj") != nil, customPlan() == nil else { return [] }
        var out: [RcjUpdate] = []
        for p in getPlan() {
            let ss = a.a("laps").filter { $0.s("ex") == p.ex }; if ss.count < p.sets { continue }
            let isH = p.isStatic == true || staticEx.contains(p.ex), top = ss.map { $0.d("w") }.max() ?? 0, planW = p.w ?? 0
            let work = planW > 0 || top > 0 ? ss.filter { $0.d("w") == top } : ss
            if work.count < p.sets { continue }
            let minR = work.map { $0.d("r") }.min() ?? 0, u = isH ? " 秒" : " 次", reps = Double(p.reps)
            var body: JSON = [:], parts: [String] = []
            if planW > 0 && top > planW && minR >= reps { body["kg"] = .num(top); parts.append("\(Fmt.n(planW)) kg → \(Fmt.n(top)) kg") }
            else if (planW == 0 || top == planW) && minR > reps { body[isH ? "sec" : "reps"] = .num(minR); parts.append("\(p.reps)\(u) → \(Fmt.n(minR))\(u)") }
            else if minR < reps { continue }
            if work.count > p.sets { body["sets"] = JSON(work.count); parts.append("\(p.sets) 组 → \(work.count) 组") }
            if parts.isEmpty { continue }
            let keep = body.has("kg") ? "每组 \(p.reps)\(u)" : planW > 0 ? "\(Fmt.n(planW)) kg" : ""
            out.append(RcjUpdate(ex: p.ex, body: body, text: parts.joined(separator: "，") + (keep.isEmpty ? "" : "（\(keep)）")))
        }
        return out
    }
    /// 把勾选的写回日常记计划：返回（更新了几个，错误）
    func applyRcjUpdates(_ pick: [RcjUpdate], day: String) async -> (ok: Int, err: String) {
        var ok = 0, err = ""
        for u in pick {
            var b = u.body; b["day"] = .str(day); b["name"] = .str(u.ex)
            do { _ = try await rcjApi("POST", "/plan/item", b); ok += 1 } catch { err = (error as? APIError)?.message ?? "\(error)"; break }
        }
        if ok > 0 { await loadRcjPlan() }
        return (ok, err)
    }
}

extension Double { var nilIfZero: Double? { self == 0 ? nil : self } }
