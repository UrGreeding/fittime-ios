import Foundation

/// 一起练（房间）：几个人用各自的手机轮流用同一套器械（照 web/app.js room*）
extension FT {
    var myUid: String { me?.s("id").nilIfEmpty ?? curUid }
    var myTurn: Bool { room != nil && room!.s("turn") == myUid }
    func roomName(_ uid: String) -> String { room?.a("members").first { $0.s("uid") == uid }?.s("name") ?? "" }

    @discardableResult
    func roomPost(_ act: String, _ body: JSON = [:]) async -> JSON? {
        do { let d = try await api("POST", "/api/room/\(act)", body); roomSet(d["room"]); return d }
        catch { onToast?((error as? APIError)?.message ?? "连不上服务器"); return nil }
    }
    func roomSet(_ r: JSON?) {
        let before = roomPrevTurn
        room = (r?.obj == nil) ? nil : r
        roomPrevTurn = room?.s("turn")
        roomSize = room?.a("members").count ?? 0
        roomTogether = roomSize > 1
        if room == nil { roomStreamStop() }
        if room != nil, let b = before, b != room!.s("turn"), myTurn, roomTogether, active != nil, !viewing(), net.foreground {
            onMyTurn?(roomName(b))
        }
        changed(sync: false); onActiveChanged?()
    }
    /// 我的状态：开始训练 / 开始做一组（= 轮到我）
    func roomStatus(_ state: String) {
        guard room != nil, !viewing(), let a = active, a.s("type") == "strength" else { return }
        let body: JSON = ["ex": .str(curEx), "done": JSON(doneSets(curEx)), "sets": JSON(a.a("laps").count), "state": .str(state)]
        Task { await roomPost("status", body) }
    }
    func roomDone(_ ex: String) {
        guard room != nil, !viewing() else { return }
        let body: JSON = ["ex": .str(ex), "done": JSON(doneSets(ex)), "sets": JSON(active?.a("laps").count ?? 0)]
        Task { await roomPost("done", body) }
    }
    func roomLeave(_ msg: String = "") async {
        guard room != nil else { return }
        if await roomPost("leave") != nil, !msg.isEmpty { onToast?(msg) }
    }
    func roomGet() async {
        guard !serverBase().isEmpty, let d = try? await api("GET", "/api/room") else { return }
        if d["room"] != (room ?? .null) { roomSet(d["room"]) }
    }
    func roomGetAndStream() async { await roomGet(); if room != nil { roomStreamStart() } }
    func roomStreamStart() {
        guard roomStreamTask == nil, room != nil, net.foreground, !serverBase().isEmpty else { return }
        roomStreamTask = Task { @MainActor [weak self] in
            guard let s = self else { return }
            await s.sseLoop("/api/room/stream", ok: { _ in }) { d in s.roomSet(d["room"]) }
            s.roomStreamTask = nil
            if !Task.isCancelled && s.room != nil && s.net.foreground {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !Task.isCancelled { s.roomStreamStart() }
            }
        }
        // 保险：每 8 秒再问一次（推送偶尔漏了）
        roomPoll?.cancel()
        roomPoll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard let s = self, s.room != nil, s.net.foreground else { break }
                await s.roomGet()
            }
        }
    }
    func roomStreamStop() { roomStreamTask?.cancel(); roomStreamTask = nil; roomPoll?.cancel(); roomPoll = nil }

    // 房间卡片上的按钮
    func roomCreate() async -> String? {
        guard me != nil else { return "先在 设置 → 云端同步 连上服务器并登录" }
        if viewing() { return "正在另一台设备上训练，点「在这台继续」后才能操作" }
        guard let d = await roomPost("create"), d["room"].obj != nil else { return nil }
        roomStatus("rest"); roomStreamStart(); return "房间号 \(d["room"].s("code"))，告诉朋友"
    }
    func roomJoin(_ code: String) async -> String? {
        guard me != nil else { return "先在 设置 → 云端同步 连上服务器并登录" }
        if viewing() { return "正在另一台设备上训练，点「在这台继续」后才能操作" }
        guard let d = await roomPost("join", ["code": .str(code.trimmingCharacters(in: .whitespaces))]), d["room"].obj != nil else { return nil }
        roomStatus("rest"); roomStreamStart()
        let others = d["room"].a("members").filter { $0.s("uid") != myUid }.map { $0.s("name") }.joined(separator: "、")
        return "已加入，和 \(others) 一起练"
    }
    /// 房间卡片要显示的东西（nil = 不显示卡片）
    struct RoomView { var inRoom: Bool; var code = ""; var turnText = ""; var mine = false; var together = false
        var members: [(name: String, status: String, turn: Bool)] = []; var canTake = false; var skipName = "" }
    func roomView() -> RoomView? {
        guard !serverBase().isEmpty else { return nil }
        guard let r = room else {
            let t = active?.s("type") ?? selectedType
            return (me?.d("accounts") ?? 1) < 2 || t != "strength" ? nil : RoomView(inRoom: false)
        }
        let ms = r.a("members"), meId = myUid, together = ms.count > 1, mine = myTurn
        let pos = ms.firstIndex { $0.s("uid") == meId }, tpos = ms.firstIndex { $0.s("uid") == r.s("turn") }
        let ahead = (pos == nil || tpos == nil) ? 0 : (pos! - tpos! + ms.count) % ms.count
        let turn = !together ? "把房间号告诉朋友，让 TA 在自己的手机上点「加入」" : mine ? "轮到你了！"
            : "轮到：\(roomName(r.s("turn")))" + (ahead > 1 ? " · 你前面还有 \(ahead) 人" : " · 下一个就是你")
        let st = { (m: JSON) -> String in m.s("state") == "set" ? "在做" : m.s("state") == "rest" ? "休息" : "还没开始" }
        let list = ms.map { m -> (String, String, Bool) in
            let ex = m.s("ex")
            return (m.s("name") + (m.s("uid") == meId ? "（我）" : ""), (ex.isEmpty ? "" : "\(ex) · 第 \(Fmt.n(m.d("done"))) 组 · ") + st(m), m.s("uid") == r.s("turn") && together)
        }
        return RoomView(inRoom: true, code: r.s("code"), turnText: turn, mine: mine, together: together, members: list,
                        canTake: together && !mine, skipName: roomName(r.s("turn")))
    }
}
