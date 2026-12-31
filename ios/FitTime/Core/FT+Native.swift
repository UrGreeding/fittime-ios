import Foundation

/// 给原生计时页、锁屏、小组件的数据（照 web/app.js offlineQueue / offlineSession / nativeTimerInfo / widgetState / liveActivityState，
/// 输出的字段和网页给的一样，App 里原来的解析照用：OfflineSession.from、TimerInfo.from、WidgetData.plan）
extension FT {
    private func kind(_ ex: String) -> String { isTimed(ex) ? "s" : isBW(ex) ? "b" : "" }
    private func tgt(_ ex: String, _ w: Double, _ r: Double) -> String {
        r != 0 ? fmtSet(["ex": .str(ex), "w": .num(w), "r": .num(r), "bw": .num(settings.d("bodyWeight"))]) : ""
    }
    /// 接下来每一组；extra = 计划做完了还想再练时照这个动作再来一组
    func offlineQueue() -> (list: [JSON], extra: JSON?) {
        guard (active?.s("type") ?? selectedType) == "strength" else { return ([], nil) }
        syncCurEx()
        let plan = getPlan(), restOn = settings.d("restSec") != 0
        var out: [JSON] = []
        func item(_ ex: String, _ i: Int?, _ setNo: Int, _ rec: Int) -> JSON {
            let v = setDefaults(ex), it = i.map { plan[$0] }
            return ["ex": .str(ex), "w": .num(v.w), "r": .num(v.r), "lr": .bool(isLR(ex)), "setNo": JSON(setNo), "setOf": JSON(it?.sets ?? 0),
                    "rest": JSON(restOn ? rec : 0), "sec": JSON(setWorkSec(it ?? PItem(ex: ex, sets: 1, reps: v.r != 0 ? Int(v.r) : 10))),
                    "tgt": .str(tgt(ex, v.w, v.r)), "pi": JSON(i ?? -1), "k": .str(kind(ex)), "rec": JSON(rec)]
        }
        func push(_ ex: String, _ i: Int?, _ k: Int, _ left: Int) {
            let it = i.map { plan[$0] }
            let rec = it != nil && k == left - 1 && (it!.next ?? 0) > 0 ? max(it!.next!, partnerWait(it!)) : restInfo(ex).sec
            out.append(item(ex, i, doneSets(ex) + k + 1, rec))
        }
        let cur = curEx.isEmpty ? nil : plan.firstIndex { $0.ex == curEx }
        if !curEx.isEmpty && cur == nil { push(curEx, nil, 0, 1) }
        let order = cur.map { c in [c] + plan.indices.filter { $0 != c } } ?? Array(plan.indices)
        for i in order { let it = plan[i], left = max(0, it.sets - doneSets(it.ex)); for k in 0..<left { push(it.ex, i, k, left) } }
        let extra = out.isEmpty && !curEx.isEmpty ? item(curEx, cur, doneSets(curEx) + 1, restAfter(curEx)) : nil
        return (out, extra)
    }

    func offlineSession() -> JSON? {
        if active == nil && restBlocked() { return nil } // 2.60 休息日按每个运动自己的「休息日也能开始」来；力量训练始终不给开始
        let a = active, type = a?.s("type") ?? selectedType, last = a?.a("laps").last
        let q = offlineQueue()
        var s: JSON = ["id": .num(a?.d("startedAt") ?? 0), "type": .str(type), "name": .str(typeById[type]?.name ?? ""), "strength": .bool(type == "strength"),
                       "startedAt": .num(a?.d("startedAt") ?? 0), "pausedMs": .num(a?.d("pausedMs") ?? 0),
                       "setAt": a?["setAt"] ?? .null, "sideAt": a?["sideAt"] ?? .null, "lastT": last?["t"] ?? .null, "laps": JSON(a?.a("laps").count ?? 0),
                       "lastRest": JSON(a != nil && last != nil ? restTarget() : 0), "restSec": .num(isSets(type) ? settings.d("restSec") : 0), "queue": .arr(q.list)]
        s["pausedAt"] = a?["pausedAt"] ?? .null
        s["cont"] = .bool(!isSets(type)); s["restOn"] = .bool(settings.d("restSec") != 0 && isSets(type)); s["add"] = .num(last?.d("add") ?? 0)
        s["bw"] = .num(settings.d("bodyWeight")); s["bwKg"] = .num(bodyWeight()); s["extra"] = q.extra ?? .null
        s["done"] = .arr((a?.a("laps") ?? []).map { l in
            var o: JSON = [:]
            for k in ["t", "at", "d", "rb", "lr", "ex", "w", "r", "bw", "rest", "add"] where l.has(k) { o[k] = l[k] }
            if !l.s("ex").isEmpty { o["k"] = .str(kind(l.s("ex"))) }
            return o
        })
        s["ro"] = .bool(viewing()); s["rm"] = .bool(roomTogether)
        if a == nil && type == "strength" { s["day"] = .str(currentDayId()); s["tpl"] = curTpl()?["id"] ?? .null } // 还没开始：锁屏上点开始时练的是哪天
        return s
    }

    func nativeTimerInfo(sync: (s: String, t: String) = ("", ""), auth: String = "", room: JSON? = nil) -> JSON {
        let type = active?.s("type") ?? selectedType, strength = type == "strength"
        syncCurEx()
        let rest = restMode()
        let day = strength ? splitDay(currentScheme(), currentDayId())?.name ?? "" : ""
        let plan = strength && !rest ? getPlan() : []
        var hint: [String] = [], pg: JSON = .null, best = 0.0
        if strength && !curEx.isEmpty {
            let prog = doneSets(curEx) > 0 ? nil : progression(curEx); best = exStats(curEx).best
            if let p = prog { hint.append(p.text); pg = ["t": .str(p.text), "s": .str(p.short), "up": .bool(p.up), "w": .num(p.w), "r": .num(p.r)] }
            if best > 0 { hint.append("最佳 \(Fmt.n(best)) kg") }
        }
        let scheme = currentScheme(), now = self.now()
        // 1.36.0：选了我存的计划，标题就是它的名字（以前一直写训练日的名字）
        let tplName = strength ? curTpl()?.s("name") ?? "" : ""
        var o: JSON = ["title": .str(!tplName.isEmpty ? tplName : day.isEmpty ? typeById[type]?.name ?? "" : day), "ico": .str(typeById[type]?.ico ?? ""),
            "est": JSON(plan.isEmpty ? 0 : active != nil ? estSec(plan, done: doneSets) : estSec(plan)),
            "hint": .str(hint.joined(separator: " · ")), "pg": pg, "best": .str(best > 0 ? "最佳 \(Fmt.n(best)) kg" : ""),
            "ws": .num(strength && !curEx.isEmpty ? increment(curEx) : 2.5), "room": .bool(roomTogether), "viewing": .bool(viewing()),
            "restDay": .bool(active == nil && restBlocked()), "type": .str(type), // 2.60 休息日不给开始才写「今天休息」：力量训练始终，别的看各自的开关
            "types": .arr(enabledTypes().map { ["id": .str($0.id), "name": .str($0.name), "ico": .str($0.ico)] }),
            "day": .str(strength ? currentDayId() : ""), "sug": .str(strength && active == nil ? suggestedDayId(scheme) : ""),
            "days": .arr(strength ? (Strength.Split.find(splits, scheme)?.days ?? []).map { ["id": .str($0.id), "name": .str($0.name)] } : []),
            "hf": .bool(settings["hourFrame"].bool != false), "cur": .str(strength ? curEx : ""), "lg": .bool(strength && hasExLog(curEx))]
        // 2.0：顶上三个数、日常记为什么休息、登录提示、一起练、只在看哪台
        o["all"] = true
        o["sum"] = .str("今日 \(Int(Fmt.round(sumMin(Fmt.dayStart(now))))) 分钟 · 本周 \(Int(Fmt.round(sumMin(Fmt.weekStart(now))))) / \(Fmt.n(settings.d("goalMin"))) · 连续 \(streak()) 天")
        o["rw"] = .str(rest ? rcjRestWhy() : ""); o["auth"] = .str(auth); o["rm"] = room ?? .null; o["rc"] = .bool(false)
        o["vn"] = .str(viewing() ? (viewingName ?? "另一台设备") : "")
        // 2.7：开始前训练日下面那行、训练中的下一个动作、同步状态
        var dh: [String] = []
        if strength && active == nil && !rest { dh = dayHint().components(separatedBy: "　").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        var nx = ""
        if strength && active != nil { nx = getPlan().first { $0.ex != curEx && doneSets($0.ex) < $0.sets }?.ex ?? "" }
        o["dh"] = .arr(dh.map { .str($0) }); o["nx"] = .str(nx); o["sy"] = ["s": .str(sync.s), "t": .str(sync.t)]
        // 2.20：开始前「今天的计划」卡片：来源那行、能不能「跳过」、休息日「跳过休息，练：x」
        var pm = "", sk = false, rn = ""
        if strength && active == nil {
            let cy = cycleById(scheme), tpl = curTpl()
            let cd = rest ? cy.flatMap { c in c.a("days")[safe: cycleToday(c)]?.s("id") } ?? "" : currentDayId()
            pm = tpl != nil ? "我存的计划" : scheme == "rcj" ? "日常记的计划" : cy != nil ? cyclePosText(scheme, cd) : Strength.Split.find(splits, scheme)?.name ?? ""
            sk = tpl == nil && !rest && currentDayId() == suggestedDayId(scheme) && (cy != nil || (scheme == "rcj" && rcjPlan?["program"].obj != nil))
            rn = rest ? restNext(scheme)?.name ?? "" : ""
        }
        o["pm"] = .str(pm); o["sk"] = .bool(sk); o["rn"] = .str(rn)
        return o
    }
    /// 训练日下面那行：练哪些部位 · 日常记今天 / 上次 · 今天已练 N 组
    func dayHint() -> String {
        if curTpl() != nil { return carryText().trimmingCharacters(in: .whitespaces) } // 2.51 按我存的计划练：不显示周期那天的部位和上次（同网页）
        let scheme = currentScheme()
        guard let day = splitDay(scheme, currentDayId()) ?? Strength.Split.find(splits, scheme)?.days.first else { return "" }
        let last = lastStrength(scheme)
        let mid = scheme == "rcj" ? rcjTodayText() : last.map { "　上次：\(splitDay(scheme, $0["split"].s("day"))?.name ?? "")（\(Fmt.relDay($0.d("startedAt"), now: now()))）" } ?? ""
        return day.muscles.map { Strength.muscleName[$0] ?? $0 }.joined(separator: " · ") + mid + carryText()
    }

    /// 小组件：今天的计划、是不是休息日、本周分钟、连续天数、上一次
    func widgetState(timer: JSON) -> JSON {
        let rest = restBlocked() // 2.60 这个运动在休息日不给开始才算「休息」；力量训练始终算
        var items: [JSON] = []
        if !rest && (active?.s("type") ?? selectedType) == "strength" {
            items = getPlan().map { ["ex": .str($0.ex), "sets": JSON($0.sets), "done": JSON(min(doneSets($0.ex), $0.sets))] }
        }
        let lastW = visible.max { $0.d("startedAt") < $1.d("startedAt") }
        var lastJ: JSON = .null
        if let w = lastW {
            let nm = w.s("type") == "strength" ? (splitDay(w["split"].s("scheme"), w["split"].s("day"))?.name ?? w.s("dayName")) : ""
            lastJ = ["at": .num(w.d("startedAt")), "name": .str(nm.isEmpty ? typeById[w.s("type")]?.name ?? "" : nm), "min": JSON(Int(Fmt.round(w.d("durationSec") / 60)))]
        }
        let info: JSON = ["weekMin": JSON(Int(Fmt.round(sumMin(Fmt.weekStart(now()))))), "goalMin": .num(settings.d("goalMin")), "streak": JSON(streak()), "last": lastJ]
        return ["day": .str(Fmt.dayKey(now())), "rest": .bool(rest), "items": .arr(items), "info": info, "s": offlineSession() ?? .null, "t": timer]
    }

    /// 锁屏 / 灵动岛：现在练到哪、休息到几点（绝对时间，毫秒）
    func liveActivityState() -> JSON? {
        guard let a = active, !viewing() else { return nil }
        syncCurEx()
        let now = self.now(), ms = activeMs(), at = { (sec: Double) in Fmt.round(now - ms + sec * 1000) }
        let laps = a.a("laps"), last = laps.last, strength = a.s("type") == "strength"
        let plan = strength ? getPlan() : [], item = strength ? plan.first { $0.ex == curEx } : nil
        let fin = strength && !plan.isEmpty && !laps.isEmpty && nextPlanItem() == nil
        let cont = !isSets(a.s("type"))
        let setSec: Double? = a.n("setAt") ?? (cont ? (last?.d("t") ?? 0) : nil)
        let phase = a.has("pausedAt") ? "paused" : setSec != nil ? "set" : fin ? "fin" : !laps.isEmpty ? "rest" : "ready"
        let v = setDefaults(curEx)
        let target = phase == "rest" && !roomTogether ? restTarget() : 0
        let rem = plan.isEmpty ? 0 : estSec(plan, done: doneSets)
        return ["ex": .str(strength ? curEx : typeById[a.s("type")]?.name ?? ""), "phase": .str(phase),
                "setNo": JSON((strength && !curEx.isEmpty ? doneSets(curEx) : laps.count) + 1), "setOf": JSON(item?.sets ?? 0),
                "startAt": .num(at(0)), "setAt": phase == "set" ? .num(at(setSec!)) : .null, "restAt": phase == "rest" ? .num(at(last!.d("t"))) : .null,
                "restEnd": target > 0 ? .num(at(last!.d("t") + Double(target))) : .null,
                "endAt": rem > 0 && phase != "paused" ? .num(Fmt.round(now + Double(rem) * 1000)) : .null,
                "pausedSec": phase == "paused" ? .num(Fmt.round(ms / 1000)) : .null,
                "tgt": .str(strength && !curEx.isEmpty && v.r != 0 && phase != "fin" ? tgt(curEx, v.w, v.r) : ""),
                "lr": JSON(phase == "set" && isLR(curEx) ? (a.has("sideAt") ? 2 : 1) : 0)]
    }

    // MARK: 汇总
    func sumMin(_ from: Double, _ to: Double = .infinity) -> Double {
        visible.filter { $0.d("startedAt") >= from && $0.d("startedAt") < to }.reduce(0) { $0 + $1.d("durationSec") } / 60
    }
    func minutesByDay() -> [String: Double] {
        var m: [String: Double] = [:]; for w in visible { m[Fmt.dayKey(w.d("startedAt")), default: 0] += w.d("durationSec") / 60 }; return m
    }
    func streak() -> Int {
        let days = minutesByDay(); var d = now()
        if days[Fmt.dayKey(d)] == nil { d = Fmt.addDays(d, -1) }
        var n = 0
        while days[Fmt.dayKey(d)] != nil { n += 1; d = Fmt.addDays(d, -1) }
        return n
    }
}
