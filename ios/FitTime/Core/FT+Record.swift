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
    var split: String            // 2.21「计划 › 细节」：周期:天 / tpl:计划 id / tpln:计划名（找不到的老计划）/ free:（自由练）
    var origSplit: JSON = .null  // 选了我存的计划时，记录里的 split 照原来的
    var rpe = 6
    var note = ""
    var preNote = ""             // 2.35 接着今天那次练：先填上的那次的备注
    var to: JSON? = nil          // 2.36 这一次写成日常记的哪个动作：nil = 设置里选的，.null = 这次不写
    var sets: [JSON] = []        // 编辑 / 补录：逐组（副本）；结束训练：就是这次的组
    var initSec: Double = 0      // 2.44 打开时的精确时长（秒）
    var autoDur: Int? = nil      // 2.44 同一天里改了开始：时长框自动算出来的分钟数（没再手动改 = 结束不动）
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
        // 2.21：用我存的计划练的 → tpl:id（找不到这个计划了就按名字）；没记周期的力量记录 = 自由练
        let tplName = mode == .edit ? w!.s("tplName") : ""
        let tpl = mode == .finish ? curTpl() : !tplName.isEmpty ? visibleTpls.first { $0.s("name") == tplName } : nil
        let v = tpl != nil ? "tpl:\(tpl!.s("id"))" : !tplName.isEmpty ? "tpln:\(tplName)" : mode == .edit && type == "strength" && w!["split"].obj == nil ? "free:" : "\(sch):\(day)"
        // 2.35 接着今天那次练的：强度、备注先填那次的
        let into = mode == .finish && type == "strength" ? mergeBase(sp, tpl?.s("name") ?? "", start) : nil
        if let b = into { rpe = Int(b.n("rpe") ?? 6); note = b.s("note") }
        var d = RecordDraft(mode: mode, id: w?.s("id"), type: type, start: start, durMin: initDur, initDur: initDur, initStart: start, split: v, rpe: rpe, note: note)
        d.preNote = into?.s("note") ?? ""
        d.initSec = durSec
        d.origSplit = mode == .new ? .null : sp
        if mode == .edit { d.to = w?.obj?["rcjTo"] }
        d.sets = mode == .finish ? active!.a("laps") : mode == .edit ? w!.a("sets") : []
        return d
    }

    static func splitVal(_ v: String) -> (k: String, id: String) {
        guard let i = v.firstIndex(of: ":") else { return (v, "") }
        return (String(v[..<i]), String(v[v.index(after: i)...]))
    }
    /// 「计划」那行写的名字
    func recPlanName(_ v: String) -> String {
        let (k, id) = Self.splitVal(v)
        switch k {
        case "free": return "自由练"
        case "tpl": return visibleTpls.first { $0.s("id") == id }?.s("name") ?? "我存的计划"
        case "tpln": return id
        default: return schemeName(recSchemeOf(k))
        }
    }
    /// 「细节」那排：周期里的训练日（我存的计划、自由练没有）
    /// 2.51 记录改成了不是力量的（结束时选了跑步、编辑时改了类型）：力量的组（有动作名的）不留（同网页 keepSetsFor）
    static func keepSets(_ type: String, _ l: [JSON]) -> [JSON] { type == "strength" ? l : l.filter { $0.obj == nil || $0.s("ex").isEmpty } }
    func recDays(_ v: String) -> [Strength.Day] {
        let k = Self.splitVal(v).k
        if ["free", "tpl", "tpln"].contains(k) { return [] }
        return (Strength.Split.find(splits, recSchemeOf(k))?.days ?? []).filter { !$0.rest }
    }
    func recPlan(_ d: RecordDraft) -> [PItem] {
        let (k, id) = Self.splitVal(d.split)
        if k == "tpl" { return (visibleTpls.first { $0.s("id") == id }?["items"].arr ?? []).map { PItem($0) } }
        if k == "free" || k == "tpln" { return [] }
        return getPlan("\(recSchemeOf(k)):\(id)")
    }
    func recSet(_ ex: String, _ w: Double, _ r: Double) -> JSON {
        var o: JSON = ["ex": .str(ex), "w": .num(w), "r": .num(r)]
        if w == 0 && isBW(ex) && bodyWeight() != 0 { o["bw"] = .num(bodyWeight()) }
        return o
    }
    /// 新加一个动作默认填几组：计划里有就照计划，没有就 3 组、照上次
    func recDefaults(_ ex: String, _ it: PItem?) -> [JSON] {
        let last = exStats(ex).last
        let w = (it?.w ?? 0) != 0 ? it!.w! : last?.d("w") ?? 0
        let r = (it?.reps ?? 0) != 0 ? Double(it!.reps) : last?.d("r").nilIfZero ?? (isTimed(ex) ? 60 : 10)
        return Array(repeating: recSet(ex, w, r), count: it?.sets ?? 3)
    }
    static func itemsFromSets(_ sets: [JSON]) -> [PItem] {
        var order: [String] = [], by: [String: [JSON]] = [:]
        for x in sets where x.obj != nil && !x.s("ex").isEmpty { let e = x.s("ex"); if by[e] == nil { order.append(e) }; by[e, default: []].append(x) }
        return order.map { ex in let l = by[ex]!.last!; return PItem(ex: ex, sets: by[ex]!.count, reps: Int(l.d("r") != 0 ? l.d("r") : 10), w: l.d("w") != 0 ? l.d("w") : nil) }
    }

    /// 保存草稿：返回给用户看的提示
    @discardableResult
    /// 2.44 改开始时间：同一天里改 = 结束不动、时长跟着变（开始晚了往前调）；改到别的日子 / 改回原来 = 时长回到原来。照网页 dlgStartMoved
    func draftStartMoved(_ d: inout RecordDraft) {
        guard d.mode != .new else { return }
        if Fmt.dayKey(d.start) != Fmt.dayKey(d.initStart) || d.start == d.initStart { if d.autoDur != nil { d.durMin = d.initDur; d.autoDur = nil }; return }
        let m = max(1, Int(Fmt.round((d.initSec + (d.initStart - d.start) / 1000) / 60))); d.autoDur = m; d.durMin = m
    }
    /// 2.44 保存时：同一天里改了开始、时长是自动算的 → 结束不动，返回 shift（时长 + shift 秒，每组往后挪 shift 秒、钟点不变）和真正的开始。
    /// 开始不能晚于第 1 组开始
    func draftShift(_ d: RecordDraft) -> (shift: Double, start: Double) {
        guard d.mode != .new, let a = d.autoDur, d.durMin == a, d.start != d.initStart, Fmt.dayKey(d.start) == Fmt.dayKey(d.initStart) else { return (0, d.start) }
        var shift = ((d.initStart - d.start) / 1000).rounded()
        if let f = d.sets.compactMap({ x -> Double? in x.num ?? x.n("t").map { $0 - x.d("d") } }).min(), -shift > f { shift = -max(0, f.rounded(.down)) }
        let most = max(0, d.initSec.rounded(.down) - 60) // 2.51 没有组的（有氧）：开始最晚到结束前 1 分钟，时长不能变成负数
        if -shift > most { shift = -most }
        return (shift, d.initStart - shift * 1000)
    }
    func saveDraft(_ d0: RecordDraft) -> String {
        var d = d0
        let (shift, st) = draftShift(d); d.start = st
        let t = now(), (k, id) = Self.splitVal(d.split)
        var base: JSON = ["type": .str(d.type), "startedAt": .num(d.start), "rpe": JSON(d.rpe), "note": .str(String(d.note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))), "updatedAt": .num(t)]
        if let ct = typeById[d.type], ct.custom { base["typeName"] = .str(ct.name); base["typeIco"] = .str(ct.ico); base["typeSets"] = .bool(ct.sets) }
        var clear: [String] = [] // JSON 赋 .null 就是删掉，base 里放不了：要从原记录里删的键另记
        if d.type == "strength" { // 2.21 计划 › 细节：周期的一天 / 我存的计划（tplName）/ 自由练（没有 split）
            if k == "tpl" || k == "tpln" {
                base["tplName"] = .str(k == "tpl" ? visibleTpls.first { $0.s("id") == id }?.s("name") ?? "" : id)
                base["split"] = d.origSplit; clear = ["dayName", "planName"] + (d.origSplit.isNull ? ["split"] : [])
            } else if k == "free" { clear = ["tplName", "split", "dayName", "planName"] }
            else {
                let sc = recSchemeOf(k)
                clear = ["tplName"]; base["split"] = ["scheme": .str(k), "day": .str(id)]
                base["dayName"] = JSON(splitDay(sc, id)?.name)
                let pn = schemeName(sc); if !pn.isEmpty { base["planName"] = .str(pn) } // 2.51 周期删了：留着原来的名字（同网页）
            }
        }
        func put(_ w: inout JSON) {
            for (k, v) in base.obj! { w[k] = v }; for k in clear { w[k] = .null }
            var o = w.obj!; o.removeValue(forKey: "rcjTo")
            if d.type != "strength", let to = d.to { o["rcjTo"] = to } // 这次单独换了一档（.null 也要留着：这次不写）
            w = .obj(o)
        }
        var msg = ""
        switch d.mode {
        case .finish:
            guard let a = active else { return "" }
            let exact = Fmt.round(activeMs() / 1000), durationSec = shift != 0 ? exact + shift : d.durMin == d.initDur ? exact : Double(d.durMin * 60)
            var sets: [JSON] = a.a("laps").map { l in
                var o = l; o["id"] = nil // 2.51 留着 at（这组结束的钟点）：有暂停、合并过也知道每组几点
                return !o.s("ex").isEmpty || o.has("d") ? o : o["t"]
            }
            Self.moveSets(&sets, shift)
            sets = Self.keepSets(d.type, sets)
            // 2.55 和编辑记录一样：整个挪到别的时候（改了日子），每组的钟点跟着挪
            let move = d.start - a.d("startedAt")
            if shift == 0 && move != 0 { sets = sets.map { x in var o = x; if let at = x.n("at"), at > 0 { o["at"] = .num(at + move) }; return o } }
            // 2.51 和编辑记录一样：改了时长，结束 = 开始 + 时长（以前一律是点结束的那一刻，「几点到几点」和时长对不上）
            let paused = a.n("pausedAt") ?? t
            let endedAt = shift != 0 ? paused : d.durMin == d.initDur ? paused + (d.start - a.d("startedAt")) : d.start + Double(d.durMin) * 60_000
            var w: JSON, into = ""
            if let b = draftMergeBase(d), let i = workouts.firstIndex(where: { $0.s("id") == b.s("id") }) { // 2.35 同一天接着练同一个训练日：并进那次
                w = workouts[i]
                mergeInto(&w, start: d.start, end: endedAt, sec: durationSec, sets: sets)
                w["rpe"] = base["rpe"]; w["note"] = base["note"]; w["updatedAt"] = base["updatedAt"]
                workouts[i] = w; into = Fmt.hm(b.d("startedAt"))
            } else {
                if !d.preNote.isEmpty && base.s("note") == d.preNote { base["note"] = "" } // 改成别的计划、不合了：那次的备注不带过来
                w = ["id": .str(Self.uid())]; put(&w)
                if !(d.type == "strength") { w["split"] = nil; w["dayName"] = nil }
                w["durationSec"] = .num(durationSec); w["endedAt"] = .num(endedAt)
                w["sets"] = .arr(sets)
                w["createdAt"] = .num(t)
                workouts.append(w)
            }
            if rcjWriting() && rcjLoggable(w) { queueRcjLog(w.s("id")) }
            queueSport(d.type, [d.start])
            active = nil; saveActive()
            msg = "\(into.isEmpty ? "已保存" : "已并进 \(into) 那次")：\(Fmt.min(durationSec))，今日累计 \(Int(Fmt.round(sumMin(Fmt.dayStart(t))))) 分钟"
        case .edit:
            guard let i = workouts.firstIndex(where: { $0.s("id") == d.id }) else { return "" }
            var w = workouts[i]; let wasStrength = w.s("type") == "strength"
            let was = (type: w.s("type"), at: w.d("startedAt"))
            let parts = partsOf(w), move = d.start - w.d("startedAt")
            // 2.44 同一天里改开始：结束不动、时长变；时长没改（改了日子）：结束跟着开始平移；改了时长就按开始 + 时长
            let endedAt = shift != 0 ? endOf(w) : d.durMin == d.initDur ? endOf(w) + move : d.start + Double(d.durMin) * 60_000
            // 分几段练的：开始时间改了一起平移（结束不动的：只有第一段变长）；时长改了就不分段了
            if let l = parts, shift != 0 {
                w["parts"] = .arr(l.enumerated().map { k, x in var o = x; if k == 0 { o["s"] = .num(d.start); o["d"] = .num(x.d("d") + shift) }; return o })
            } else if let l = parts, d.durMin == d.initDur {
                w["parts"] = .arr(l.map { x in var o = x; o["s"] = .num(x.d("s") + move); o["e"] = .num(x.d("e") + move); return o })
            } else { w["parts"] = .null }
            if shift != 0 { w["durationSec"] = .num(w.d("durationSec") + shift) } else if d.durMin != d.initDur { w["durationSec"] = .num(Double(d.durMin * 60)) }
            put(&w); w["endedAt"] = .num(endedAt)
            if d.type != "strength" { w["split"] = nil; w["dayName"] = nil }
            if d.type == "strength" || !d.sets.isEmpty {
                var ss = d.sets; Self.moveSets(&ss, shift)
                if shift == 0 && move != 0 { ss = ss.map { x in var o = x; if let a = x.n("at"), a > 0 { o["at"] = .num(a + move) }; return o } } // 改了日子：每组的钟点跟着挪
                w["sets"] = .arr(Self.keepSets(d.type, ss))
            } // 2.44 有氧记录的组也能改
            workouts[i] = w
            if rcjWriting() && (wasStrength || rcjLoggable(w)) { queueRcjLog(w.s("id")) }
            if was.type == d.type { queueSport(d.type, [was.at, d.start]) } else { queueSport(was.type, [was.at]); queueSport(d.type, [d.start]) } // 换了运动 / 日期：两边都重写
        case .new:
            let sets = d.type == "strength" ? Self.setsOf(["sets": .arr(d.sets)]) : []
            var w: JSON = ["id": .str(Self.uid())]; put(&w)
            if d.type != "strength" { w["split"] = nil; w["dayName"] = nil }
            w["durationSec"] = .num(Double(d.durMin * 60)); w["endedAt"] = .num(d.start + Double(d.durMin) * 60_000); w["sets"] = .arr(sets); w["createdAt"] = .num(t)
            workouts.append(w)
            if rcjWriting() && rcjLoggable(w) { queueRcjLog(w.s("id")) }
            queueSport(d.type, [d.start])
            msg = sets.isEmpty ? "已补录" : "已补录（\(sets.count) 组）"
        }
        persistWorkouts()
        return msg
    }
    /// 2.21 结束训练：这次多练了计划外的动作 → 问要不要加进今天的计划（我存的计划 / 周期里这一天）。要在保存（active 清掉）之前算
    func extraPlan() -> (names: [String], target: String, items: [PItem], at: (tpl: String?, key: String))? {
        guard let a = active, a.s("type") == "strength" else { return nil }
        let tpl = curTpl(), key = planKey(), plan = getPlan(), have = Set(plan.map { $0.ex })
        var order: [String] = [], n: [String: Int] = [:], last: [String: JSON] = [:]
        for l in a.a("laps") where !l.s("ex").isEmpty && !have.contains(l.s("ex")) {
            let e = l.s("ex"); if n[e] == nil { order.append(e) }; n[e, default: 0] += 1; last[e] = l
        }
        if order.isEmpty { return nil }
        let target = tpl?.s("name") ?? cycleDay(key).map { cycles[$0.ci]["days"][$0.di].s("name") } ?? splitDay(currentScheme(), currentDayId())?.name ?? "今天的计划"
        let add = order.map { e in PItem(ex: e, sets: n[e]!, reps: Int(last[e]!.d("r") != 0 ? last[e]!.d("r") : (isTimed(e) ? 60 : 10)), w: last[e]!.d("w") > 0 ? last[e]!.d("w") : nil) }
        return (order, target, plan + add, (tpl?.s("id"), key))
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
        queueSport(workouts[i].s("type"), [workouts[i].d("startedAt")])
    }

    /// 1.35.51 练完更新日常记的计划：这次每组都超过计划的动作
    func rcjUpdates() -> [RcjUpdate] {
        guard let a = active, a.s("type") == "strength", a["split"].s("scheme") == "rcj", a.s("tpl").isEmpty,
              Strength.Split.find(splits, "rcj") != nil, customPlan() == nil else { return [] }
        var out: [RcjUpdate] = []
        for p in getPlan() {
            if goalOf(p.ex) != nil { continue } // 渐进练法日常记自己会往后推，不用改计划
            let ss = a.a("laps").filter { $0.s("ex") == p.ex }; if ss.count < p.sets { continue }
            let isH = p.isStatic == true || isTimed(p.ex), top = ss.map { $0.d("w") }.max() ?? 0, planW = p.w ?? 0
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
