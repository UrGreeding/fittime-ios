import Foundation

/// 日常记（经服务器）：读计划 / 体重、选人、连接、练完写回、练完更新计划（照 web/app.js 1710–1941、2860–2890）
extension FT {
    static let MUSCLE_CAT = ["chest": "胸", "back": "背", "shoulder": "肩", "biceps": "手臂", "triceps": "手臂", "legs": "腿臀", "glutes": "腿臀", "core": "核心", "full": "全身"]

    func rcjApi(_ method: String, _ p: String, _ body: JSON? = nil) async throws -> JSON {
        do { return try await api(method, "/api/rcj\(p)", body) }
        catch let e as APIError where e.status == 404 { throw APIError(status: 404, message: e.message == "服务器版本太旧，先升级服务器" ? "服务器版本太旧" : e.message) }
    }
    /// 连接状态：{ url, connected, account, connectedAt, writeBack, auth }
    func loadRcj() async -> JSON? { rcjState = try? await rcjApi("GET", ""); changed(sync: false); return rcjState }

    /// 计划有没有变：program + today
    func rcjSig() -> JSON { .arr([rcjPlan?["program"] ?? .null, rcjPlan?["today"] ?? .null]) }
    /// 拉日常记计划（今天练哪天、体重）。返回给用户的提示（manual 时）
    @discardableResult
    func loadRcjPlan() async -> String {
        do {
            let data = try await rcjApi("GET", "/plan")
            let first = rcjPlan?["program"].obj == nil
            var p = data; p["fetchedAt"] = .num(now()); rcjPlan = p; kv.set(Key.rcjPlan, p)
            applyRcjPlan()
            if first, Strength.Split.find(splits, "rcj") != nil, active == nil { settings["splitScheme"] = "rcj"; kv.set(Key.settings, settings); pickedDay = nil }
            changed(sync: false)
            return data["program"].obj != nil ? "已同步日常记计划：\(data["program"].s("name"))" : "日常记里还没有设置训练计划"
        } catch {
            let m = (error as? APIError)?.message ?? "连不上服务器"
            if m.contains("还没有连接") { rcjPlan = nil; kv.remove(Key.rcjPlan); applyRcjPlan(); changed(sync: false) }
            return "同步失败：\(m)"
        }
    }

    // MARK: 写回日常记
    func endOf(_ w: JSON) -> Double {
        let e = w.d("startedAt") + w.d("durationSec") * 1000
        if let en = w.n("endedAt"), en >= e - 60_000 { return en }
        return e
    }
    func timeRange(_ w: JSON) -> String { "\(Fmt.hm(w.d("startedAt")))–\(Fmt.hm(endOf(w)))" }
    func rcjLogPayload(_ w: JSON) -> JSON {
        let norm = { (n: String) in n.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression) }
        var lib: [String: JSON] = [:]; for e in exLib?.a("exercises") ?? [] { lib[norm(e.s("name"))] = e }
        let map = exMuscleMap(), all = Self.setsOf(w)
        var order: [String] = [], by: [String: [JSON]] = [:]
        for x in all { let ex = x.s("ex"); if by[ex] == nil { order.append(ex) }; by[ex, default: []].append(x) }
        let items: [JSON] = order.map { ex in
            let ls = by[ex]!, e = lib[norm(ex)], isH = isTimed(ex)
            let min = max(1, Int(Fmt.round((w.d("durationSec") / 60) * Double(ls.count) / Double(all.count))))
            let cat = e?.s("cat").nilIfEmpty ?? Self.MUSCLE_CAT[map[ex] ?? ""] ?? "全身"
            return ["name": .str(e?.s("name").nilIfEmpty ?? ex), "cat": .str(cat), "type": .str(isH ? "h" : "s"), "met": .num(e?.n("met") ?? 3.5), "min": JSON(min),
                    "sets": .arr(ls.map { x in isH ? ["sec": .num(x.d("r"))] : ["reps": .num(x.d("r")), "kg": x.d("w") != 0 ? .num(x.d("w")) : .null] })]
        }
        var o: JSON = ["id": w["id"], "date": .str(Fmt.dayKey(w.d("startedAt"))), "split": w["split"], "time": .str(timeRange(w)), "items": .arr(items)]
        o["timing"] = rcjTiming(w) ?? .null
        return o
    }
    func rcjTiming(_ w: JSON) -> JSON? {
        let sets = Self.setsOf(w).filter { $0.n("t") != nil }
        guard !sets.isEmpty else { return nil }
        let plan = w["split"].obj != nil ? getPlan("\(w["split"].s("scheme")):\(w["split"].s("day"))") : []
        func restOf(_ x: JSON) -> Double {
            if x.d("rest") > 0 { return x.d("rest") }
            let p = plan.first { $0.ex == x.s("ex") }
            if let r = p?.rest, r > 0 { return Double(r) }
            return Double(suggestRest(x.s("ex"), p?.reps ?? Int(x.d("r"))))
        }
        let span = partsOf(w).map { $0.reduce(0) { $0 + $1.d("e") - $1.d("s") } } ?? endOf(w) - w.d("startedAt") // 分几段练的：两段中间歇的不算暂停
        let pause = max(0, Fmt.round(span / 1000 - w.d("durationSec")))
        return ["start": .str(Fmt.hm(w.d("startedAt"))), "end": .str(Fmt.hm(endOf(w))), "dur": .num(Fmt.round(w.d("durationSec"))), "pause": .num(pause),
                "sets": .arr(sets.map { x in
                    var o: JSON = ["ex": x["ex"], "t": .num(Fmt.round(x.d("t"))), "r": .num(x.d("r"))]
                    if isTimed(x.s("ex")) { o["h"] = 1 }
                    o["rest"] = .num(Fmt.round(restOf(x))); return o
                })]
    }
    func rcjLoggable(_ w: JSON) -> Bool { !w.b("deleted") && w.s("type") == "strength" && !Self.setsOf(w).isEmpty }
    func rcjWriting() -> Bool { (rcjState?.b("connected") == true || rcjPlan != nil) && rcjState?["writeBack"].bool != false }
    func saveRcjQueue() { kv.set(Key.rcjQueue, .arr(rcjQueue.map { .str($0) })) }
    func queueRcjLog(_ id: String) {
        if !rcjQueue.contains(id) { rcjQueue.append(id); saveRcjQueue() }
        rcjAgain.insert(id) // 2.51 发的途中又排进来的：发完别拿掉，再发一次
        Task { await flushRcjQueue() }
    }
    /// 把排队的训练写进日常记；返回要给用户看的提示（没有就空）
    @discardableResult
    func flushRcjQueue() async -> [String] {
        guard !rcjQueue.isEmpty, !rcjFlushing, !serverBase().isEmpty else { return [] }
        rcjFlushing = true
        var wrote = 0, acts = 0, marked = 0, removed = 0, failed = 0, lastErr = "", clash = false, off = false
        for id in rcjQueue {
            let w = workouts.first { $0.s("id") == id }
            // 2.51 发成功了才从队列里拿掉（以前先拿掉：发的途中 App 被关掉，这次训练就再也不写日常记）；发的途中又改了的留着下次再发
            let stampOf = { [self] () -> JSON? in workouts.first { $0.s("id") == id }.map { .num($0.d("updatedAt")) } ?? (Self.isSportId(id) ? sportPayload(id) : nil) }
            let stamp = stampOf(); rcjAgain.remove(id)
            let sport = w == nil && Self.isSportId(id) ? sportPayload(id) : nil
            if w == nil && sport == nil { rcjQueue.removeAll { $0 == id }; saveRcjQueue() }
            if w != nil || sport != nil {
                do {
                    var body: JSON
                    if let w = w {
                        if rcjLoggable(w) { body = rcjLogPayload(w); body["ask"] = true; body["same"] = rcjSame[id] }
                        else { body = ["id": w["id"], "date": .str(Fmt.dayKey(w.d("startedAt"))), "deleted": true] }
                    } else { body = sport! }
                    let r = try await rcjApi("POST", "/log", body)
                    rcjAsk[id] = .null; rcjSame[id] = .null
                    let list = r.a("conflicts")
                    if !list.isEmpty {
                        let at = w?.d("startedAt") ?? Fmt.keyNoon(String(id.suffix(10)))
                        rcjAsk[id] = ["at": .num(at), "list": .arr(list)]; clash = true
                    }
                    saveRcjAsk()
                    if r.d("written") > 0 { wrote += 1; acts += Int(r.d("written")) }
                    if r.b("planMarked") { marked += 1 }
                    removed += Int(r.d("removed"))
                    if stampOf() == stamp && !rcjAgain.contains(id) { rcjQueue.removeAll { $0 == id }; saveRcjQueue() }
                } catch {
                    let m = (error as? APIError)?.message ?? ""
                    // 没网、日常记暂时出错、日常记还没连上 / 连接失效：留着，下次同步、重新连上后再发；别的错（数据不对）拿掉
                    if (error as? APIError)?.retry == true || m.range(of: "连不上|日常记返回 HTTP 5|^HTTP 5|还没有连接|连接已失效", options: .regularExpression) != nil { if !rcjQueue.contains(id) { rcjQueue.insert(id, at: 0) }; saveRcjQueue(); off = true; break } // 没网：放回去，下次同步再发
                    rcjQueue.removeAll { $0 == id }; saveRcjQueue()
                    failed += 1; lastErr = m
                }
            }
        }
        rcjFlushing = false
        var parts: [String] = [], out: [String] = []
        if wrote > 0 { parts.append(wrote > 1 ? "\(wrote) 次训练（\(acts) 个动作）" : "\(acts) 个动作") }
        if marked > 0 { parts.append(marked > 1 ? "\(marked) 天计划标记为已练" : "计划标记为已练") }
        if removed > 0 { parts.append("删掉 \(removed) 个已不在 FitTime 里的动作") }
        if !parts.isEmpty { out.append("已同步到日常记：\(parts.joined(separator: "，"))") }
        if failed > 0 { out.append("写入日常记失败\(failed > 1 ? " \(failed) 次" : "")：\(lastErr)") }
        for m in out { onToast?(m) }
        if !off && !rcjQueue.isEmpty { let more = await flushRcjQueue(); out += more } // 刚才发的时候又排进来的
        if clash { changed(sync: false); onRcjClash?() }
        return out
    }
}
