import Foundation

/// 网络运行状态（不存盘）
final class NetState {
    var syncing = false, syncAgain = false, syncDown = false, syncTry = 0
    var syncTimer: Task<Void, Never>? = nil, retryTimer: Task<Void, Never>? = nil, tick: Task<Void, Never>? = nil
    // 跨设备
    var clockOff = 0.0, clockRtt = Double.infinity
    var applying = false, dirty = false, streamOk = false
    var pushTimer: Task<Void, Never>? = nil, stream: Task<Void, Never>? = nil
    var detached: String? = nil, mine: String? = nil
    var force: String? = nil // 2.51 接管（在这台继续）时没传上去：重试时照样算接管（同网页 liveForce）
    var seen = Set<String>(), ended = Set<String>(), endQueue = Set<String>()
    /// 2.58 结束了、还没告诉服务器的训练（Key.ended，存盘）：没网时结束、App 被关掉，下次打开时服务器上那份旧的不能又变成「正在进行」（同网页 1.41.8）
    var untold = Set<String>()
    var foreground = true
    var restAlerted = false, preAlerted = false
    // 记录按月收起 / 统计的动作进步
    var histFlip = Set<String>(), needMonths = Set<String>()
    var progEx = "", progMetric = "top"
}

/// 同步排队和跨设备进行中的训练（照 web/app.js sync / scheduleSync / live*）
extension FT {
    static let SYNC_RETRY: [Double] = [2, 5, 10, 20, 30]
    static let DEV_NAME = "iPhone App"

    // MARK: 同步
    func setSync(_ k: String, _ t: String) { if syncKind != k { syncKind = k }; if syncText != t { syncText = t } }
    /// 改了数据：1.5 秒后同步
    func scheduleSync() {
        net.syncTimer?.cancel()
        net.syncTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000); if Task.isCancelled { return }
            await self?.sync()
        }
    }
    private func syncRetry() {
        net.retryTimer?.cancel()
        guard net.syncTry < Self.SYNC_RETRY.count, net.foreground else { return }
        let d = Self.SYNC_RETRY[net.syncTry]; net.syncTry += 1
        net.retryTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(d * 1e9)); if Task.isCancelled { return }
            await self?.sync()
        }
    }
    /// 同步一次。manual = 用户点的：返回给用户看的提示
    @discardableResult
    func sync(manual: Bool = false) async -> String? {
        if serverBase().isEmpty {
            setSync("", settings.b("localOnly") ? "本机" : "本地")
            return manual ? (settings.b("localOnly") ? "现在只在本机记录，要同步先登录" : "请先在设置中填写服务器地址") : nil
        }
        if net.syncing && !manual { net.syncAgain = true; return nil }
        while net.syncing { try? await Task.sleep(nanoseconds: 100_000_000) } // 2.27 用户点的：等后台这次完了再做，以前没有提示、也不拉日常记计划
        net.syncing = true; net.syncAgain = false; setSync("busy", "同步中")
        defer {
            net.syncing = false
            if net.syncAgain { Task { @MainActor [weak self] in await self?.sync() } }
        }
        do {
            let r = try await syncOnce()
            setSync("ok", "已同步"); authNeeded = false
            net.syncTry = 0; net.retryTimer?.cancel()
            if net.syncDown { net.syncDown = false; Task { @MainActor [weak self] in await self?.backOnline() } }
            if rcjState?.b("connected") == true { Task { @MainActor [weak self] in await self?.flushRcjQueue() } }
            // 2.21 手动同步时顺便把日常记的计划拉一次（后台，没变就不提）
            var rcjNew = false
            if manual && rcjState?.b("connected") == true { let was = rcjSig(); await loadRcjPlan(); rcjNew = rcjSig() != was }
            return manual ? "同步完成：上传 \(r.up)，更新 \(r.pulled)\(rcjNew ? " · 日常记计划已更新" : "")" : nil
        } catch {
            let e = error as? APIError
            let noAuth = authNeeded || e?.status == 401 || (e?.message.contains("密钥错误") ?? false)
            setSync("err", noAuth ? "未登录" : "离线")
            if noAuth { authNeeded = true } else { net.syncDown = true; syncRetry() }
            return manual ? "同步失败：\(e?.message ?? "无法连接服务器")" : nil
        }
    }
    /// 等手上的同步做完再同步一次（结束训练、换账号前）
    func syncFlush() async {
        net.syncTimer?.cancel()
        while net.syncing { try? await Task.sleep(nanoseconds: 100_000_000) }
        await sync()
    }
    /// 连上了：把开头没拉成的补拉
    func backOnline() async {
        await loadExLib()
        me = try? await loadMe()
        await roomGetAndStream()
        await liveGet(); liveStreamStart()
        await loadRcj(); if rcjState?.b("connected") == true { await loadRcjPlan() }
    }
    /// 启动 / 回到前台。first = App 刚打开（进程新起来）：一定同步一次（同网页打开时）；
    /// 2.48 以前也按「一分钟内同步过就不同步」，刚在后台同步过（锁屏按钮、Siri）就打开 App 时不同步，顶上一直写「本地」，要手动点
    func netStart(first: Bool = false) {
        net.foreground = true
        net.tick?.cancel()
        net.tick = Task { @MainActor [weak self] in
            var n = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000); n += 1
                guard let s = self, s.net.foreground else { continue }
                await s.liveTick()
                if n % 60 == 0 { await s.sync(); if s.rcjPlan != nil { await s.loadRcjPlan() } } // 每 5 分钟（日常记计划也拉，同网页）
            }
        }
        if !serverBase().isEmpty && (first || net.syncDown || syncKind.isEmpty || now() - syncState.d("lastOk") > 60_000) { net.syncTry = 0; Task { await sync() } }
        Task { await liveGet(); liveStreamStart(); await roomGetAndStream() }
        // 2.21 回到前台也拉一次日常记计划（30 秒内拉过的不再拉，同网页）
        if rcjPlan != nil && now() - (rcjPlan?.d("fetchedAt") ?? 0) > 30_000 { Task { await loadRcjPlan() } }
    }
    /// 进后台：断开推送连接
    func netStop() {
        net.foreground = false
        net.tick?.cancel(); net.tick = nil
        net.stream?.cancel(); net.stream = nil; net.streamOk = false
        roomStreamStop()
    }

    // MARK: 跨设备（一台主控，其他只看，可以「在这台继续」接管）
    var liveOn: Bool { !serverBase().isEmpty }
    static func liveShift(_ a: JSON, _ d: Double) -> JSON {
        var o = a
        for k in ["startedAt", "pausedAt"] where o[k].num != nil { o[k] = .num(o.d(k) + d) }
        o["laps"] = .arr(o.a("laps").map { l in var l = l; if l["at"].num != nil { l["at"] = .num(l.d("at") + d) }; return l })
        return o
    }
    private func liveIds() {
        guard var a = active else { return }
        if a.s("id").isEmpty { a["id"] = .str(Self.uid()) }
        if a["owner"].obj == nil { a["owner"] = ["dev": .str(devId), "name": .str(Self.DEV_NAME)] }
        if a["gone"].arr == nil { a["gone"] = [] }
        a["laps"] = .arr(a.a("laps").map { l in var l = l; if l.s("id").isEmpty { l["id"] = .str(Self.uid()) }; return l })
        active = a
    }
    private func liveFetch(_ method: String, _ p: String, _ body: JSON? = nil) async throws -> (status: Int, d: JSON) {
        let b = serverBase()
        guard !b.isEmpty, let url = URL(string: b + "/api/active" + p) else { throw APIError(status: 0, message: "") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = method; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let k = settings.s("apiKey"); if !k.isEmpty { req.setValue(k, forHTTPHeaderField: "X-Api-Key") }
        if let body = body { req.httpBody = body.data }
        let t0 = now()
        let (data, resp) = try await URLSession.shared.data(for: req)
        let t1 = now(), d = JSON.parse(data) ?? [:]
        if let n = d["now"].num, t1 - t0 < max(1500, net.clockRtt * 1.5) { net.clockOff = Fmt.round(n - (t0 + t1) / 2); net.clockRtt = min(net.clockRtt, t1 - t0) }
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }
    /// 本机的进行中训练改了（saveActive 之后调）
    func liveLocal() {
        if net.applying { return }
        guard let a = active else {
            if let id = net.mine { net.mine = nil; net.ended.insert(id); net.untold.insert(id); saveUntold() /* 2.27 先记成结束：同步要几秒，这期间服务器推来的旧状态不能把它又拉回来 */; Task { @MainActor [weak self] in await self?.syncFlush(); await self?.liveEnd(id) } }
            return
        }
        if viewing() || a.s("id") == net.detached && !a.s("id").isEmpty { return }
        net.dirty = true; net.pushTimer?.cancel()
        net.pushTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000); if Task.isCancelled { return }
            await self?.livePush()
        }
    }
    func livePush(force f: Bool = false) async {
        net.pushTimer?.cancel(); net.pushTimer = nil
        guard liveOn, active != nil, !viewing(), active!.s("id") != net.detached || net.detached == nil else { return }
        liveIds(); kv.set(Key.active, active!); net.mine = active!.s("id")
        var force = f
        if force { net.force = active!.s("id") } else { force = net.force == active!.s("id") }
        do {
            for id in net.endQueue { await liveEnd(id) } // 上一次的结束还没告诉服务器：先说，不然新的这次会被当成「另一台也在练」
            if net.clockRtt == .infinity { _ = try await liveFetch("GET", "") }
            guard let a = active else { return }
            var doc = Self.liveShift(a, net.clockOff); doc["updatedAt"] = .num(now() + net.clockOff)
            let (st, d) = try await liveFetch("POST", "", ["active": doc, "force": .bool(force)])
            if st == 401 || st == 404 { return }
            let moved = net.pushTimer != nil // 2.51 推送途中本机又改了（又记了一组）：回包里没有，不能拿它盖掉本机，等下一次推送
            net.dirty = moved; net.force = nil
            if st == 409 {
                net.detached = a.s("id")
                onToast?("另一台设备（\(d["active"]["owner"].s("name").nilIfEmpty ?? "?")）也有进行中的训练，这次只记在本机"); return
            }
            if !d.s("ended").isEmpty && d.s("ended") == active?.s("id") { liveGone("这次训练已在另一台设备结束"); return }
            if d["active"].obj != nil && !moved { liveApply(d["active"]) }
        } catch { net.dirty = true }
    }
    func saveUntold() { if net.untold.isEmpty { kv.remove(Key.ended) } else { kv.set(Key.ended, .arr(net.untold.sorted().map { .str($0) })) } }
    func liveEnd(_ id: String) async {
        net.ended.insert(id); net.endQueue.insert(id); net.untold.insert(id); saveUntold()
        guard liveOn else { return }
        if let (st, _) = try? await liveFetch("POST", "/end", ["id": .str(id)]), st < 500 { net.endQueue.remove(id); net.untold.remove(id); saveUntold() }
    }
    /// 本机的这次训练没了（另一台结束了 / 放弃了）
    func liveGone(_ msg: String?) {
        let was = active != nil
        active = nil; kv.remove(Key.active); net.mine = nil
        onActiveChanged?(); changed(sync: false)
        onLiveChanged?(was ? msg : nil)
        Task { await sync() }
    }
    private func liveAdopt(_ doc: JSON) {
        let wasMine = active != nil && !viewing() && active!.s("id") == doc.s("id")
        net.applying = true
        var a = Self.liveShift(doc, -net.clockOff); a["updatedAt"] = nil
        active = a; kv.set(Key.active, a)
        net.applying = false
        if !a.s("curEx").isEmpty { curEx = a.s("curEx") }
        onActiveChanged?(); changed(sync: false)
        onLiveChanged?(viewing() && wasMine ? "已在「\(a["owner"].s("name"))」上继续，这台只看" : nil)
    }
    func liveApply(_ doc: JSON) {
        guard doc.obj != nil else {
            if let a = active, net.seen.contains(a.s("id")), a.s("id") != net.detached { liveGone(viewing() ? "这次训练已结束" : "这次训练已在另一台设备结束") }
            else if let a = active, !viewing(), a.s("id") != net.detached { liveLocal() }
            return
        }
        let id = doc.s("id")
        net.seen.insert(id)
        if net.ended.contains(id) { return }
        if let a = active, a.s("id") == net.detached { return }
        if let a = active, a.s("id") == id, !viewing(), doc["owner"].s("dev") == devId {
            let have = Set(a.a("laps").map { $0.s("id") }), gone = Set(a.a("gone").compactMap { $0.str })
            if !doc.a("laps").contains(where: { !have.contains($0.s("id")) && !gone.contains($0.s("id")) }) { return }
        }
        if let a = active, a.s("id") != id, !viewing(), !net.seen.contains(a.s("id")) { liveLocal(); return }
        liveAdopt(doc)
    }
    /// 「在这台继续」
    func liveTakeover() async {
        guard var a = active, viewing() else { return }
        a["owner"] = ["dev": .str(devId), "name": .str(Self.DEV_NAME)]; a["finishHold"] = nil
        active = a; kv.set(Key.active, a); net.mine = a.s("id")
        onActiveChanged?(); changed(sync: false); onLiveChanged?("已在这台继续")
        net.dirty = true; await livePush(force: true)
    }
    func liveGet() async {
        guard liveOn else { return }
        if let (st, d) = try? await liveFetch("GET", ""), st == 200 { liveApply(d["active"]) }
    }
    /// 服务器推过来的变化（SSE）；断了 3 秒后再连
    func liveStreamStart() {
        guard net.stream == nil, liveOn, net.foreground else { return }
        net.stream = Task { @MainActor [weak self] in
            guard let s = self else { return }
            await s.sseLoop("/api/active/stream", ok: { s.net.streamOk = $0 }) { d in s.liveApply(d["active"]) }
            s.net.stream = nil
            if !Task.isCancelled && s.net.foreground {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !Task.isCancelled { s.liveStreamStart() }
            }
        }
    }
    /// 读一条 SSE 连接，每个 data: 行解析成 JSON 交给 on
    func sseLoop(_ path: String, ok: (Bool) -> Void, on: (JSON) -> Void) async {
        let b = serverBase()
        guard !b.isEmpty, let url = URL(string: b + path) else { return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3600)
        let k = settings.s("apiKey"); if !k.isEmpty { req.setValue(k, forHTTPHeaderField: "X-Api-Key") }
        do {
            let (bytes, resp) = try await URLSession.shared.bytes(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { ok(false); return }
            ok(true)
            for try await line in bytes.lines {
                if Task.isCancelled { break }
                if line.hasPrefix("data: "), let d = JSON.parse(String(line.dropFirst(6))) { on(d) }
            }
        } catch {}
        ok(false)
    }
    private func liveTick() async {
        guard liveOn else { return }
        for id in net.endQueue { await liveEnd(id) }
        if net.dirty && net.pushTimer == nil { await livePush() }
        if !net.streamOk { await liveGet() }
    }
}
