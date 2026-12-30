import Foundation

struct APIError: LocalizedError { let status: Int; let message: String; var retry = false; var errorDescription: String? { message } } // retry：服务器说暂时出错，下次再发

/// 和服务器交互：同步三类数据、账号、动作库（照 web/app.js sync / acctApi / loadMe / switchAccount / loadExLib）
extension FT {
    /// 2.23 去掉默认地址：以前一直用默认地址同步的（设置里是空的、同步过），更新后把那个地址填进设置，不用重填、同步不断。只做一次
    func keepOldServer(_ old: String?) {
        let k = "ft_server_kept"; guard !kv.has(k) else { return }
        if let old = old, !old.isEmpty, settings.s("serverUrl").isEmpty, !settings.b("localOnly"), kv.has(Key.sync) || !settings.s("apiKey").isEmpty {
            settings["serverUrl"] = .str(old); saveSettings()
        }
        kv.set(k, 1)
    }

    /// 服务器地址：设置里填的；没填或「只在本机记录」时不连
    func serverBase(_ url: String? = nil, real: Bool = false) -> String {
        if settings.b("localOnly") && !real { return "" }
        let u = (url ?? settings.s("serverUrl")).trimmingCharacters(in: .whitespaces)
        if !u.isEmpty { return u.hasSuffix("/") ? String(u.dropLast()) : u }
        return ""
    }

    /// 发一个请求，返回 JSON。key 默认用设置里的
    func api(_ method: String, _ path: String, _ body: JSON? = nil, base: String? = nil, key: String? = nil, timeout: Double = 20) async throws -> JSON {
        let b = base ?? serverBase()
        guard !b.isEmpty, let url = URL(string: b + path) else { throw APIError(status: 0, message: "请先填写服务器地址") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let k = key ?? settings.s("apiKey"); if !k.isEmpty { req.setValue(k, forHTTPHeaderField: "X-Api-Key") }
        if let body = body { req.httpBody = body.data }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) } catch { throw APIError(status: 0, message: "连不上服务器") }
        let st = (resp as? HTTPURLResponse)?.statusCode ?? 0, j = JSON.parse(data) ?? [:]
        if !(200..<300).contains(st) {
            let msg = j.s("error").nilIfEmpty ?? (st == 401 ? "没有登录或密钥不对" : st == 404 ? "服务器版本太旧，先升级服务器" : "HTTP \(st)")
            throw APIError(status: st, message: msg, retry: j.b("retry"))
        }
        return j
    }

    // MARK: 同步（三类数据按 updatedAt 后写赢；删除是软删）
    struct Coll { let name: String, key: String, push: String, pull: String }
    static let colls = [Coll(name: "workouts", key: Key.workouts, push: "lastPushLocal", pull: "lastPullServer"),
                        Coll(name: "templates", key: Key.templates, push: "tplPush", pull: "tplPull"),
                        Coll(name: "plans", key: Key.plans, push: "planPush", pull: "planPull"),
                        Coll(name: "cycles", key: Key.cycles, push: "cycPush", pull: "cycPull"), // 1.36.0 我的周期
                        Coll(name: "prefs", key: Key.prefs, push: "prefPush", pull: "prefPull")] // 1.36.0 当前周期、动作的记法、自己加的动作
    private func list(_ name: String) -> [JSON] {
        switch name { case "workouts": return workouts; case "templates": return templates; case "cycles": return cycles; case "prefs": return prefs; default: return plansList }
    }
    private func setList(_ name: String, _ v: [JSON]) {
        switch name { case "workouts": workouts = v; case "templates": templates = v; case "cycles": cycles = v; case "prefs": prefs = v; default: plansList = v }
    }

    /// 同步一次：返回（上传几条、更新几条）。失败抛错
    func syncOnce() async throws -> (up: Int, pulled: Int) {
        guard !serverBase().isEmpty else { throw APIError(status: 0, message: "没有服务器") }
        let base = serverBase()
        // 2.55 同步途中换了账号（同一台服务器）：回来的是旧账号的，不往新账号里放、不写进度
        let who = { [unowned self] in self.serverBase() + "|" + self.settings.s("apiKey") }, me = who()
        var next = syncState, up = 0, pulled = 0, anyTpl = false, anyCyc = false
        for c in Self.colls {
            let started = now()
            let changed = list(c.name).filter { $0.d("updatedAt") > syncState.d(c.push) }
            // 2.51 分批传（每批 200 条）：全部重新同步时几千条一次传超过服务器 5MB 的上限，一直同步不上（同网页）
            for part in stride(from: 0, to: changed.count, by: 200).map({ Array(changed[$0..<min($0 + 200, changed.count)]) }) {
                if who() != me { net.syncAgain = true; return (up, pulled) } // 2.55 传的中途换了账号：后面几批不带新密钥传进新账号
                do { _ = try await api("POST", "/api/\(c.name)/sync", [c.name: .arr(part)]) }
                catch let e as APIError { throw e.status == 401 ? APIError(status: 401, message: "密钥错误") : e }
                up += part.count
            }
            let r = try await api("GET", "/api/\(c.name)?since=\(Fmt.n(syncState.d(c.pull)))")
            if who() != me { net.syncAgain = true; return (up, pulled) }
            var cur = list(c.name), n = 0
            for var w in r.a(c.name) {
                w["_srv"] = nil
                if let i = cur.firstIndex(where: { $0.s("id") == w.s("id") }) {
                    if w.d("updatedAt") > cur[i].d("updatedAt") { cur[i] = w; n += 1 }
                } else { cur.append(w); n += 1 }
            }
            if n > 0 { setList(c.name, cur); kv.set(c.key, .arr(cur)) } // 没有新东西就不重写
            next[c.push] = .num(started); next[c.pull] = r["now"]
            if c.name == "workouts" { pulled += n } else if n > 0 { pulled += n; if c.name == "cycles" || c.name == "prefs" { anyCyc = true } else { anyTpl = true } }
        }
        // 2.51 同步途中换了服务器：旧服务器的进度不写回去（换服务器时已清空，写回去新服务器就从旧时间点拉、拉漏），再同步一次
        if serverBase() != base || who() != me { net.syncAgain = true; return (up, pulled) }
        next["lastOk"] = .num(now()); syncState = next; kv.set(Key.sync, syncState)
        if anyTpl { dropImportedRcjTpls(); registerTplStatics() }
        if anyCyc { applyCycles(); applyPrefs(); fixScheme() }
        seedGoal()
        if pulled > 0 { applyCustomTypes() }
        changed(sync: false)
        return (up, pulled)
    }
    func unsyncedCount() -> Int {
        let n = { (list: [JSON], key: String) -> Int in let t = self.syncState.d(key); return list.filter { $0.d("updatedAt") > t }.count }
        var c = n(workouts, "lastPushLocal")
        c += n(templates, "tplPush")
        c += n(plansList, "planPush")
        c += n(cycles, "cycPush")
        c += n(prefs, "prefPush")
        return c
    }

    // MARK: 动作库（日常记同步来的，经服务器）
    func loadExLib() async {
        guard !serverBase().isEmpty, let lib = try? await api("GET", "/api/exercises") else { return }
        guard !lib.a("exercises").isEmpty, lib["updatedAt"] != exLib?["updatedAt"] else { return }
        exLib = lib; kv.set(Key.exLib, lib); exLibAdded += mergeExLib(lib.a("exercises")); changed(sync: false)
    }

    // MARK: 模板：日常记导入的老模板清掉、计时动作登记
    func dropImportedRcjTpls() {
        var n = 0
        for i in templates.indices where templates[i].s("source") == "rcj" && !templates[i].b("deleted") && !templates[i].b("edited") {
            templates[i]["deleted"] = true; templates[i]["updatedAt"] = .num(now()); n += 1
        }
        if n > 0 { persistTemplates() }
    }
    func registerTplStatics() { for t in templates { for it in t.a("items") where it.b("static") { staticEx.insert(it.s("ex")) } } }

    // MARK: 账号
    var curUid: String { settings.s("uid").nilIfEmpty ?? "owner" }
    func acctText(me: JSON?) -> String {
        if let m = me, m.obj != nil { return m.b("owner") && m.s("name") != "管理员" ? "\(m.s("name"))（管理员）" : m.s("name") }
        if !settings.s("userName").isEmpty { return settings.s("userName") }
        return settings.s("apiKey").isEmpty ? "未登录" : "已设置访问密钥"
    }
    /// 问服务器「我是谁」：nil = 没登录 / 太旧；连不上抛错
    func loadMe() async throws -> JSON? {
        guard !serverBase().isEmpty else { return nil }
        do {
            let me = try await api("GET", "/api/me")
            if settings.s("uid").isEmpty || settings.s("userName") != me.s("name") {
                if settings.s("uid").isEmpty { settings["uid"] = me["id"] }
                if settings.s("uid") == me.s("id") { settings["userName"] = me["name"] }
                saveSettings()
            }
            return me
        } catch let e as APIError where e.status == 401 || e.status == 404 { throw e }
    }
    func wipeUserData() { for k in Key.user { kv.remove(k) }; onWipe?() }
    /// 换账号（登录、邀请建账号、换访问密钥）。返回给用户看的提示；换不了抛错
    func switchAccount(url: String, key: String, user u: JSON?, msg: String = "", confirm: (Int) async -> Bool) async throws -> String {
        var user = u
        if user == nil {
            do { user = try await api("GET", "/api/me", base: serverBase(url, real: true), key: key) }
            catch let e as APIError where e.status == 401 && !key.isEmpty { throw APIError(status: 0, message: "访问密钥不对") }
            catch { // 2.55 已经登录着、要换成别的密钥时连不上：不知道是不是换了人，先不换（以前照样存下新密钥，本机记录传进另一个账号）；清掉密钥（key 空）照常
                if !key.isEmpty && !settings.s("uid").isEmpty && key != settings.s("apiKey") { throw APIError(status: 0, message: "连不上服务器，稍后再换") }
            }
        }
        if let us = user, us.s("id").isEmpty { user = nil } // 回的不是账号（比如旧服务器）：当没拿到
        let fresh = settings.s("apiKey").isEmpty && settings.s("uid").isEmpty
        let adopt = fresh && user != nil && workouts.count + templates.count + plansList.count > 0
        let other = user != nil && user!.s("id") != curUid && !fresh
        if other {
            if active != nil { throw APIError(status: 0, message: "先结束当前训练，再换账号") }
            if workouts.count + templates.count + plansList.count > 0 {
                _ = try? await syncOnce()
                let left = unsyncedCount()
                if left > 0, !(await confirm(left)) { throw APIError(status: -1, message: "") }
            }
            wipeUserData()
        }
        if (url != settings.s("serverUrl") || fresh) && !other { kv.remove(Key.sync) }
        settings["serverUrl"] = .str(url); settings["apiKey"] = .str(key); settings["localOnly"] = false
        if let us = user { settings["uid"] = us["id"]; settings["userName"] = us["name"] }
        kv.set(Key.settings, settings)
        let count = workouts.count
        reload()
        if other { return msg.nilIfEmpty ?? "现在是「\(user!.s("name"))」，正在同步这个账号的记录" }
        var m = msg
        if adopt { m = (m.isEmpty ? "" : m + "。") + "这台设备上原来的 \(count) 条记录归到「\(user!.s("name"))」，正在上传" }
        return m // 2.56 存好不弹「已保存」（空就不提示）
    }
    /// 退出登录（没同步完的先问过了）：清掉这个人的数据
    func logout() async {
        _ = try? await api("POST", "/api/logout", [:])
        wipeUserData()
        settings["apiKey"] = ""; settings["uid"] = ""; settings["userName"] = ""; kv.set(Key.settings, settings)
        reload()
    }
}
