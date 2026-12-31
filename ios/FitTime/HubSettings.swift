import UIKit

/// 设置页（照网页 index.html 的设置 + app.js 的处理）：一级 = 训练、休息提醒、外观、Apple 健康直接改，
/// 云端同步 / 账号和成员 / 日常记 / 数据 点进二级
extension Hub {
    static var SOUNDS: [(String, String)] { Sound.names.map { ($0.id, $0.name) } }
    static let FILL_HINT = ["plan": "保持：填计划里的次数和重量（没设重量就用上次的），不给加量建议。适合维持期、恢复期",
        "reps": "加次数：重量不动（照上次的），上次每组都做满就多 1 次（计时动作多 5 秒）；次数到上限再提示多做一组、放慢或少休息。适合在家、器械不够重",
        "progress": "加重量：上次每组都做满了就自动加一档重量，自重动作多 1 次，计时动作多 5 秒。适合健身房"]
    static let HK_ST = ["on": "已允许", "denied": "没允许：到 iPhone「设置 → 健康 → 数据访问与设备 → FitTime」打开", "unavail": "这台设备没有「健康」",
                        "nosign": "这次安装的签名不支持「健康」（免费签名开不了这个权限）", "wait": "正在等你允许"]
    static let RCJ_MODE = ["carry": "循环，没练就顺延", "calendar": "循环，按日历走", "weekly": "按星期固定"]
    static let TYPE_ICONS = ["🪢", "🥊", "🚣", "⛷️", "🧗", "🤸", "🏸", "🏓", "💃", "🛹", "🏂", "⭐"]

    var settingTitles: [String: String] {
        ["sync": "云端同步", "acct": "账号和成员", "rcj": "连接日常记", "data": "数据", "train": "训练", "cycles": "周期和我存的计划", "exkind": "动作", "alert": "休息提醒", "look": "外观", "siri": "Siri 语句", "types": "运动类型",
         "health": "Apple 健康", "hkold": "把以前的训练写进去", "acct.me": "我的账号", "acct.members": "一起练的成员", "acct.invite": "邀请朋友", "acct.add": "直接建账号",
         "rest": "休息日也能开始的运动"]
    }

    private var s: JSON { ft.settings }
    private func setS(_ k: String, _ v: JSON) {
        ft.settings[k] = v; ft.saveSettings()
        if ["sound", "volume", "soundRepeat", "soundOn"].contains(k) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { AppState.prepareSounds(); self.app.resetAlerts() } } // 2.51 已经排好的提醒也换成新的声音 / 关掉声音
    }

    // MARK: 一级

    func settingsPages() -> [String: [MNode]] {
        var P: [String: [MNode]] = [:]
        var main: [MNode] = []
        main += trainNodes()
        main += alertNodes()
        main.append(NUI.h())
        main.append(NUI.nav("sync", "云端同步", secSummary("sync"), ico: "☁️"))
        if ft.me != nil { main.append(NUI.nav("acct", "账号和成员", secSummary("acct"), ico: "👥")) }
        main.append(NUI.nav("rcj", "连接日常记", secSummary("rcj"), ico: "🔗"))
        main.append(NUI.nav("rest", "休息日也能开始的运动", secSummary("rest"), ico: "🏃"))
        main.append(NUI.nav("data", "数据", secSummary("data"), ico: "💾"))
        main.append(NUI.nav("siri", "Siri 语句", secSummary("siri"), ico: "🎙️"))
        main += lookNodes()
        main += healthNodes()
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        main += [NUI.h(), NUI.p("FitTime iPhone App \(ver) · 数据优先保存在本机，联网后自动同步", "m")]
        P["main"] = NUI.ids(main)
        P["types"] = NUI.ids(typeNodes())
        P["cycles"] = NUI.ids(cyclesNodes())
        P["exkind"] = NUI.ids(exKindNodes())
        P["sync"] = NUI.ids(syncNodes())
        if let me = ft.me, me.obj != nil {
            P["acct"] = NUI.ids(acctMenu(me))
            P["acct.me"] = NUI.ids(acctMe(me))
            if me.b("owner") {
                P["acct.members"] = NUI.ids(acctMembers(me))
                P["acct.invite"] = NUI.ids(acctInvite(me))
                P["acct.add"] = NUI.ids(acctAdd())
            }
        }
        P["rcj"] = NUI.ids(rcjNodes())
        P["rest"] = NUI.ids(restNodes())
        P["data"] = NUI.ids(dataNodes())
        P["hkold"] = NUI.ids(hkOldNodes())
        P["siri"] = NUI.ids(siriNodes())
        return P
    }

    func secSummary(_ id: String) -> String {
        switch id {
        case "types":
            let t = s.a("types").compactMap { $0.str }
            let ids = t.isEmpty ? ["strength"] : t
            return "\(ids.count) 种：" + ids.map { ft.typeById[$0]?.name ?? $0 }.joined(separator: "、")
        case "sync":
            if s.b("localOnly") { return "只在本机记录（点开登录）" }
            let host = ft.serverBase(real: true).replacingOccurrences(of: "^https?://", with: "", options: .regularExpression)
            if host.isEmpty { return "没填服务器，只在本机记录" }
            let last = ft.syncState.d("lastOk")
            return "\(host) · \(ft.acctText(me: ft.me))" + (last > 0 ? " · 上次同步 \(Fmt.hm(last))" : "")
        case "acct":
            guard let me = ft.me else { return "" }
            let n = me.a("members").count, inv = me.a("invites").count
            return [ft.acctText(me: me), me.b("owner") ? (n > 0 ? "\(n) 个成员" : "还没有成员") : "", inv > 0 ? "\(inv) 个邀请没用" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        case "rcj": return rcjStatus()
        case "rest":
            let ok = ft.types.filter { $0.id != "strength" && !ft.restOff($0.id) }
            return ok.isEmpty ? "都没勾：休息日什么都不能开始" : "\(ok.count) 种：" + ok.map { $0.name }.joined(separator: "、")
        case "cycles":
            let cur = ft.currentScheme(), name = ft.cycleById(cur)?.s("name") ?? Strength.Split.find(ft.splits, cur)?.name ?? ""
            return ["当前：\(name)", "\(ft.visCycles.count) 个周期", "\(visTpls.count) 个我存的计划"].joined(separator: " · ")
        case "exkind":
            let m = ft.customExList().count // 2.21：三个名单各几个
            return ["自重 \(ft.ekMembers("bw").count)", "计时 \(ft.ekMembers("time").count)", "分左右 \(ft.ekMembers("lr").count)", m > 0 ? "我加了 \(m) 个" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        case "data": return "导出、导入 JSON 备份"
        case "siri": return "训练中不碰手机：全部能说的话"
        case "health": return s.b("health") ? (Self.HK_ST[hk.st] ?? "已打开") : "没开"
        case "hkold": return !s.b("health") ? "" : hk.todo > 0 ? "还有 \(hk.todo) 次没写" : "都写进去了"
        default: return ""
        }
    }

    /// 2.26：Siri 能听懂的全部口令
    private func siriNodes() -> [MNode] {
        var ns = [NUI.h("怎么说"), MNode(k: "tip", t: "嘿 Siri，小铁，做完了", s: "先叫 Siri，再说 App 名，再说下面的话。App 名说「小铁」最稳；说「FitTime」也行，但容易被听成 FaceTime、健身")]
        for g in SiriText.guide { ns.append(NUI.h(g.title)); ns += g.rows.map { MNode(k: "tip", t: $0.say, s: $0.what) } }
        ns += [NUI.h(), NUI.p("手机锁着也能说。一起练、只看别的设备时，Siri 只报状态，不操作。", "m")]
        return ns
    }

    // MARK: 训练

    private func trainNodes() -> [MNode] {
        let wt = ft.rcjPlan?["weight"]
        let wkg = wt?.n("kg") ?? 0
        let bw = wkg > 0 ? wkg : s.d("bodyWeight")
        let fill = ["plan", "reps"].contains(s.s("fillMode")) ? s.s("fillMode") : "progress"
        let n = ft.partnerN(), inRoom = ft.roomTogether
        let partnerHint = inRoom ? "现在在一起练的房间里：按房间里的 \(n) 人算，这里不用选"
            : "朋友不用手机、只有你在记时用：" + (n > 1 ? "\(n) 人轮流，组间休息至少等其他 \(n - 1) 人各做一组（每组用时 + 换人约 15 秒），预计时长也按人数算" : "一个人练，按计划的组间休息")
            + "。各用各的手机时，在计时页「一起练」开房间，人数自动按房间算"
        return [
            NUI.h("训练"),
            NUI.row("每周总时长目标", "所有训练加起来，力量也算", ui.num("s.goal", s.d("goalMin"), unit: "分钟", min: 10, max: 3000) { [self] v in
                ft.setGoal(Swift.max(10, v ?? 150)) }),
            NUI.row("体重", wkg > 0 ? "已从日常记同步" : "自重动作按这个体重算训练容量", ui.num("s.bw", bw > 0 ? bw : nil, unit: "kg", min: 0, max: 300, dec: true, dis: wkg > 0) { [self] v in
                setS("bodyWeight", .num(Swift.min(300, Swift.max(0, v ?? 0)))) }),
            NUI.row("默认组间休息", "动作没单独设休息时用；0 = 关闭休息提醒", ui.num("s.rest", s.d("restSec"), unit: "秒", min: 0, max: 600) { [self] v in
                setS("restSec", .num(Swift.max(0, v ?? 0))) }),
            NUI.row("没设练法的动作怎么加量", Self.FILL_HINT[fill] ?? "", ui.seg("s.fill", [("plan", "保持"), ("reps", "加次数"), ("progress", "加重量")], fill) { [self] f in
                setS("fillMode", .str(f)) }),
            NUI.row("在哪练", "统计页的建议只推荐做得了的动作。家里：哑铃和自重，不推荐杠铃、器械和卧推凳", ui.seg("s.place", [("gym", "健身房"), ("home", "家里")], ft.atHome ? "home" : "gym") { [self] v in
                setS("place", .str(v)) }),
        ] + (ft.atHome ? [
            NUI.row("家里空间", "比较小：不推荐箭步蹲这类要迈开步子的", ui.seg("s.room", [("big", "够大"), ("small", "比较小")], s.s("room") == "small" ? "small" : "big") { [self] v in
                setS("room", .str(v)) }),
        ] : []) + [
            NUI.row("不开房间时几个人轮流", partnerHint, ui.seg("s.partners", [("1", "自己"), ("2", "2 人"), ("3", "3 人")], "\(inRoom ? 0 : n)", dis: inRoom) { [self] v in
                setS("partners", .num(Double(v) ?? 1)) }),
            NUI.row("计时圆环显示内圈", "有计划时内圈是整个训练还剩多少（圈里写预计还要多久），没有计划时是这一小时还剩多少",
                    ui.tog("s.hour", s["hourFrame"].bool != false) { [self] on in setS("hourFrame", .bool(on)) }),
            NUI.row("计划里显示动作之间的休息", "还没开始训练时，两个动作之间显示换动作要休息多久",
                    ui.tog("s.gaps", s["showGaps"].bool != false) { [self] on in setS("showGaps", .bool(on)) }),
            NUI.nav("cycles", "周期和我存的计划", secSummary("cycles")),
            NUI.nav("exkind", "动作", secSummary("exkind")),
            NUI.nav("types", "运动类型", secSummary("types")),
        ]
    }

    // MARK: 休息日也能开始的运动

    /// 2.62 一个入口：日常记说今天休息时，这里勾上的运动照样能「开始训练」；列表就是已有的运动（自己加的也在里面，也能从这里添加）
    private func restNodes() -> [MNode] {
        let off = Set(s.a("restOff").compactMap { $0.str })
        var ns: [MNode] = [NUI.p("日常记说今天休息时，这里勾上的运动照样能「开始训练」，练完照样写进日常记。没勾的照日常记的计划停。", "m")]
        for t in ft.types where t.id != "strength" {
            ns.append(NUI.row("\(t.ico) \(t.name)", t.custom ? "自己加的" : "", ui.tog("rs.on.\(t.id)", !off.contains(t.id)) { [self] v in
                var list = s.a("restOff").compactMap { $0.str }.filter { $0 != t.id }
                if !v { list.append(t.id) }
                setS("restOff", .arr(list.map { .str($0) })); refresh()
            }))
        }
        ns.append(NUI.p("力量训练不在这里：它始终按日常记的计划走，休息日不给开始。", "m"))
        ns.append(NUI.btnRow(ui.btn("rs.add", "＋ 添加运动") { [self] in openAddSport() }))
        return ns
    }

    // MARK: 运动类型

    private func typeNodes() -> [MNode] {
        let on = Set(s.a("types").compactMap { $0.str })
        var ns: [MNode] = [NUI.p("勾上的可以在计时页切换。分组：做一组、歇一会，有组间休息；连续：一口气做完，可以记圈。也可以自己添加运动", "m")]
        for t in ft.types {
            if t.id == "strength" {
                ns.append(NUI.row("\(t.ico) \(t.name)", "分组（按动作）· 休息日按日常记的计划停", ui.tog("t.on.strength", true, dis: true) { _ in }))
                continue
            }
            ns.append(NUI.row("\(t.ico) \(t.name)", t.custom ? "自己加的" : "", ui.tog("t.on.\(t.id)", on.contains(t.id)) { [self] v in
                var list = s.a("types").compactMap { $0.str }.filter { $0 != "strength" && $0 != t.id }
                if v { list.append(t.id) }
                setS("types", .arr((["strength"] + list).map { .str($0) }))
                if ft.active == nil && !ft.enabledTypes().contains(where: { $0.id == ft.selectedType }) { _ = ft.pickType("strength") }
            }))
            var parts = [ui.lbl("记法")]
            let seg = ui.seg("t.mode.\(t.id)", [("sets", "分组"), ("cont", "连续")], ft.typeMode(t.id)) { [self] m in
                var list = s.a("customTypes")
                if let i = list.firstIndex(where: { $0.s("id") == t.id }) { list[i]["sets"] = .bool(m == "sets"); ft.settings["customTypes"] = .arr(list) }
                else { var tm = s["typeModes"].obj ?? [:]; tm[t.id] = .str(m); ft.settings["typeModes"] = .obj(tm) }
                ft.saveSettings(); ft.applyCustomTypes()
            }
            if t.custom { parts.append(ui.btn("t.edit.\(t.id)", "编辑") { [self] in openTypeDialog(t.id) }) }
            ns.append(NUI.row("", "", seg))
            if parts.count > 1 { ns.append(NUI.line(Array(parts.dropFirst()))) }
        }
        ns.append(NUI.btnRow(ui.btn("t.add", "＋ 添加运动") { [self] in openAddSport() }))
        return ns
    }

    func openTypeDialog(_ id: String?, name0: String = "") {
        let t = id.flatMap { i in s.a("customTypes").first { $0.s("id") == i } }
        var name = t?.s("name") ?? name0, ico = t?.s("ico").nilIfEmpty ?? Self.TYPE_ICONS[0], mode = t == nil || t!["sets"].bool != false ? "sets" : "cont"
        let first = (name, ico, mode) // 2.51 打开时的样子：改了往下拉先问
        let did = "typeDialog"
        open(did) { [self] in
            var ns: [MNode] = [NUI.row("名字", "", ui.txt("td.name", name, ph: "比如：跳绳", maxLen: 12, input: { name = $0 }) { name = $0 })]
            // 2.36 告诉你日常记会写成什么（收起键盘时更新：打字时刷新列表会把输入框重建、键盘收起）
            if ft.rcjWriting(), !name.trimmingCharacters(in: .whitespaces).isEmpty {
                let own = t.map { ft.sportMap.keys.contains($0.s("id")) } ?? false, to = own ? ft.sportTo(t!.s("id")) : ft.guessCardio(name)
                ns.append(NUI.p(to != nil ? "练完写进日常记的「\(to!.s("name"))」，自动配好了" : own ? "不写进日常记（在「连接日常记」里改）" : "日常记里没找到像的：第一次练完时选一个，以后都用它", "m"))
            }
            ns.append(NUI.h("图标"))
            ns.append(NUI.row("", "", ui.seg("td.ico", Self.TYPE_ICONS.map { ($0, $0) }, ico, chips: true) { ico = $0 }))
            ns.append(NUI.h("记法"))
            ns.append(NUI.row("记法", "", ui.seg("td.mode", [("sets", "分组"), ("cont", "连续")], mode) { mode = $0 }))
            ns.append(NUI.p(mode == "sets" ? "分组：开始第 N 组 → 做完记一组 → 组间休息倒计时，每组记下用时和休息。" : "连续：一个总计时一直走，想分段就点「记一圈」，没有组间休息。", "m"))
            if let t = t {
                ns.append(NUI.btnRow(ui.btn("td.del", "删除这个运动", st: "d") { [self] in
                    Task {
                        if ft.active?.s("type") == t.s("id") { toast("正在练这个，结束后再删"); return }
                        guard await ask("删除「\(t.s("name"))」？", text: "以前的记录还在，照常显示", ok: "删除", danger: true) != nil else { return }
                        ft.settings["customTypes"] = .arr(s.a("customTypes").filter { $0.s("id") != t.s("id") })
                        ft.settings["types"] = .arr(s.a("types").filter { $0.str != t.s("id") })
                        if ft.selectedType == t.s("id") { _ = ft.pickType("strength") }
                        ft.saveSettings(); ft.applyCustomTypes(); close(did); toast("已删除「\(t.s("name"))」")
                    }
                }))
            }
            let saveNow: () -> Void = { [self] in
                let nm = FT.cleanName(name, 12)
                if nm.isEmpty { toast("先填个名字"); return }
                if ft.types.contains(where: { $0.name == nm && $0.id != (t?.s("id") ?? "") }) { toast("已经有「\(nm)」了"); return }
                var list = s.a("customTypes")
                if let t = t, let i = list.firstIndex(where: { $0.s("id") == t.s("id") }) {
                    list[i]["name"] = .str(nm); list[i]["ico"] = .str(ico); list[i]["sets"] = .bool(mode == "sets")
                } else {
                    let nid = "c_" + String(FT.uid().prefix(8))
                    list.append(["id": .str(nid), "name": .str(nm), "ico": .str(ico), "sets": .bool(mode == "sets")])
                    ft.settings["types"] = .arr((s.a("types").isEmpty ? [.str("strength")] : s.a("types")) + [.str(nid)])
                }
                ft.settings["customTypes"] = .arr(list); ft.saveSettings(); ft.applyCustomTypes(); close(did)
                let to = ft.rcjWriting() ? ft.guessCardio(nm) : nil
                if t == nil { toast(to != nil ? "已添加「\(nm)」，练完写进日常记的「\(to!.s("name"))」" : "已添加「\(nm)」，在计时页就能选") }
            }
            return dialog(did, t != nil ? "编辑运动" : "添加运动", ns, left: ui.btn("td.cancel", "取消") { [self] in tryClose(did) }, right: ui.btn("td.save", "保存", st: "p") { saveNow() },
                          dirty: { first != (name, ico, mode) }, save: saveNow)
        }
    }

    // MARK: 休息提醒

    private func alertNodes() -> [MNode] {
        let snd = Self.SOUNDS.contains { $0.0 == s.s("sound") } ? s.s("sound") : "beep"
        return [
            NUI.h("休息提醒"),
            NUI.p("FitTime 开着、屏幕亮着时：用下面选的提示音（侧边静音开关打开时听不到，除非打开「静音模式下也响」）。锁屏或切到别的 App：休息到点弹通知，声音看下面「锁屏时也由 App 放提示音」", "m"),
            NUI.row("到点播放提示音", "", ui.tog("a.on", s.b("soundOn")) { [self] v in setS("soundOn", .bool(v)) }),
            NUI.row("提示音", "", ui.sel("a.sound", snd, Self.SOUNDS.map { ($0.0, $0.1) }) { [self] v in setS("sound", .str(v)); play("done", test: true) }),
            NUI.row("到点响几遍", "响得越久越不容易错过", ui.sel("a.rep", "\(Int(s.d("soundRepeat")))", [("1", "1 遍"), ("2", "2 遍"), ("3", "3 遍")]) { [self] v in
                setS("soundRepeat", .num(Double(v) ?? 2)); play("done", test: true) }),
            NUI.row("静音模式下也响", "侧边静音开关打开时也放提示音；响的时候会把正在放的音乐调小", ui.tog("a.loud", s.b("loudSilent")) { [self] v in setS("loudSilent", .bool(v)) }),
            NUI.row("锁屏时也由 App 放提示音", "锁屏或切到别的 App 时也听得到，手机静音也响，会把音乐调小；训练时多耗一点电。关了就只靠系统通知响", ui.tog("a.lock", s.b("lockSound")) { [self] v in setS("lockSound", .bool(v)) }),
            NUI.row("音量", "超过 100% 是加响：更响，声音会更「冲」一点", ui.rng("a.vol", s.d("volume"), min: 10, max: 200, step: 10, unit: "%") { [self] v in
                setS("volume", .num(v)); play("done", test: true) }),
            NUI.row("还剩 10 秒先提醒", "FitTime 开着时响两遍、震一下；锁屏或切到别的 App 时只提醒「休息够了」", ui.tog("a.pre", s.b("preWarn")) { [self] v in setS("preWarn", .bool(v)) }),
            NUI.row("忘了开始或忘了记时提醒", "休息够了 2 分钟没开始、一组做了很久没记，各提醒一次", ui.tog("a.late", s.b("lateWarn")) { [self] v in setS("lateWarn", .bool(v)); app.syncAlerts() }),
            NUI.line([ui.btn("a.test", "🔔 试听到点") { [self] in play("done", test: true) }, ui.btn("a.testpre", "试听预告") { [self] in play("pre", test: true) }]),
            NUI.p("锁屏提醒：已开启。锁屏或切到别的 App 时，休息到点 App 弹通知，第一次要允许通知", "m"),
        ]
    }

    // MARK: 外观、Apple 健康

    private func lookNodes() -> [MNode] {
        let t = ["light", "dark"].contains(s.s("theme")) ? s.s("theme") : "system"
        return [NUI.h("外观"), NUI.row("主题", "跟随系统时，手机切换深浅色这里也跟着变", ui.seg("l.theme", [("system", "跟随系统"), ("dark", "深色"), ("light", "浅色")], t) { [self] v in
            setS("theme", .str(v)) })]
    }

    private func healthNodes() -> [MNode] {
        let on = s.b("health"), st = on ? (Self.HK_ST[hk.st] ?? "") : ""
        let hint = on && !st.isEmpty ? [st, hk.last.isEmpty ? "" : "上次写入：\(hk.last)"].filter { !$0.isEmpty }.joined(separator: " · ")
            : "打开时系统会问一次要不要允许。只写体能训练（时间、时长、运动种类；做了哪些动作写在那条记录的细则里），不读你的健康数据，也不写卡路里"
        return [NUI.h("Apple 健康"),
                NUI.row("练完写进「健康」", hint, ui.tog("h.on", on) { [self] v in
                    setS("health", .bool(v)); if v { hk.st = "wait" }
                    HealthSync.shared.message(["on": v]); refreshPages() }),
                NUI.nav("hkold", "把以前的训练写进去", secSummary("hkold"))]
    }

    private func hkOldNodes() -> [MNode] {
        let on = s.b("health")
        let info = !on ? "先打开「练完写进健康」" : hk.st != "on" ? (Self.HK_ST[hk.st] ?? "还没允许") : hk.todo > 0 ? "还有 \(hk.todo) 次以前的训练没写。写过的不会重复" : "以前的训练都写进去了"
        return [NUI.p(info, "m"), NUI.btnRow(ui.btn("h.old", "写入以前的训练", st: "p", dis: !on || hk.st != "on" || hk.todo == 0) { [self] in
            Task {
                guard await ask("把 \(hk.todo) 次以前的训练写进「健康」？", text: "写过的不会重复；以后在 FitTime 里删了，「健康」里也跟着删", ok: "写入") != nil else { return }
                HealthSync.shared.message(["backfill": true])
            }
        })]
    }

    // MARK: 云端同步、登录

    private func syncNodes() -> [MNode] {
        let url = s.b("localOnly") ? "只在本机记录（不连服务器，点「登录」就连上）" : s.s("serverUrl").nilIfEmpty ?? "还没填，记录只在这台手机上"
        let key = s.s("apiKey")
        let token = ft.me?["token"].bool ?? key.hasPrefix("ft_")
        var row2 = [ui.btn("y.login", !key.isEmpty || ft.me != nil ? "换个账号" : "登录") { [self] in openLogin(invite: false) }]
        if token { row2.append(ui.btn("y.logout", "退出登录", st: "d") { [self] in logoutFlow() }) }
        let last = ft.syncState.d("lastOk")
        return [
            NUI.p("服务器：\(url)"),
            NUI.p("账号：\(ft.acctText(me: ft.me))"),
            NUI.line([ui.btn("y.edit", "修改") { [self] in openServerDialog() }, ui.btn("y.now", "立即同步") { [self] in
                Task { if let m = await ft.sync(manual: true) { toast(m) } } }]),
            NUI.line(row2),
            NUI.p(last > 0 ? "上次同步：\(Fmt.md(last)) \(Fmt.hm(last))" : "尚未同步", "m"),
        ]
    }

    func openServerDialog() {
        var url = s.s("serverUrl"), key = "", clear = false
        let url0 = url
        let did = "syncForm", busy = BusyFlag()
        open(did) { [self] in
            let hasKey = !s.s("apiKey").isEmpty
            var ns: [MNode] = [
                NUI.row("服务器地址", "你自己的 FitTime 服务器；不填就只在本机记录", ui.txt("y.url", url, ph: "例如 http://服务器地址:3023", kb: "url", input: { url = $0 }) { url = $0 }),
                NUI.row("访问密钥", "管理员用，服务器设置了 API_KEY 时填写；成员点「登录」用名字和密码" + (hasKey ? "。为了安全，已保存的密钥不会显示出来" : ""),
                        ui.txt("y.key", key, ph: hasKey ? "已设置，不改就留空" : "", sec: true, kb: "password", input: { key = $0 }) { key = $0 }),
            ]
            if hasKey { ns.append(NUI.row("清除已保存的访问密钥", "", ui.tog("y.clear", clear) { clear = $0 })) }
            let saveNow: () -> Void = { [self] in
                if busy.on { return } // 2.55 网慢时连点两下：不同时换两次账号
                let u = url.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
                let k = key.trimmingCharacters(in: .whitespaces)
                let newKey = !k.isEmpty ? k : clear ? "" : s.s("apiKey")
                busy.on = true
                Task {
                    defer { busy.on = false }
                    if newKey != s.s("apiKey") { await doSwitch(url: u, key: newKey, user: nil, msg: ""); close(did); return }
                    if u != s.s("serverUrl") { ft.kv.remove(Key.sync); ft.syncState = ["lastPushLocal": 0, "lastPullServer": 0, "tplPush": 0, "tplPull": 0, "planPush": 0, "planPull": 0, "lastOk": 0] }
                    ft.settings["serverUrl"] = .str(u); ft.settings["localOnly"] = false; ft.saveSettings()
                    close(did)
                    await afterLogin()
                }
            }
            return dialog(did, "服务器", ns, left: ui.btn("y.cancel", "取消") { [self] in tryClose(did) }, right: ui.btn("y.save", "保存", st: "p") { saveNow() },
                          dirty: { url != url0 || !key.isEmpty || clear }, save: saveNow)
        }
    }

    func openLogin(invite: Bool, code: String = "") {
        if ft.serverBase(real: true).isEmpty { toast("请先填写服务器地址"); openServerDialog(); return }
        var inv = invite, c = code, name = "", pw = ""
        let did = "loginForm", busy = BusyFlag()
        open(did) { [self] in
            var ns: [MNode] = []
            if inv { ns.append(NUI.row("邀请码", "", ui.txt("g.code", c, ph: "管理员发给你的 6 位邀请码", maxLen: 9, input: { c = $0 }) { c = $0 })) }
            ns.append(NUI.row(inv ? "给自己起个名字（登录用）" : "名字", "", ui.txt("g.name", name, maxLen: 20, input: { name = $0 }) { name = $0 }))
            ns.append(NUI.row(inv ? "设一个密码（至少 4 位）" : "密码", "", ui.txt("g.pw", pw, sec: true, kb: "password", maxLen: 64, input: { pw = $0 }) { pw = $0 }))
            ns.append(NUI.p(inv ? "建好就登录了，你的记录、计划只有你自己能看到。这台设备上原来那个人的记录会先同步上去，再从这台设备清掉"
                            : "用管理员给你的名字和密码登录。换账号时，这台设备上原来那个人的记录会先同步上去，再从这台设备清掉", "m"))
            let go: () -> Void = { [self] in
                let n = name.trimmingCharacters(in: .whitespaces), cc = c.trimmingCharacters(in: .whitespaces)
                if inv && cc.isEmpty { toast("请填写邀请码"); return }
                if n.isEmpty || pw.isEmpty { toast("请填写名字和密码"); return }
                if ft.active != nil { toast("先结束当前训练，再换账号"); return }
                if busy.on { return } // 2.55 网慢时连点两下：不发两次登录、不同时换两次账号
                busy.on = true
                Task {
                    defer { busy.on = false }
                    do {
                        let base = ft.serverBase(real: true)
                        let r = inv ? try await ft.api("POST", "/api/invite/accept", ["code": .str(cc), "name": .str(n), "password": .str(pw), "dev": .str(FT.DEV_NAME)], base: base, key: "")
                            : try await ft.api("POST", "/api/login", ["name": .str(n), "password": .str(pw), "dev": .str(FT.DEV_NAME)], base: base, key: "")
                        if await doSwitch(url: s.s("serverUrl"), key: r.s("token"), user: r["user"], msg: inv ? "账号建好了，欢迎「\(r["user"].s("name"))」" : "已登录：\(r["user"].s("name"))") { close(did) }
                    } catch { toast((error as? APIError)?.message ?? "连不上服务器") }
                }
            }
            ns.append(NUI.btnRow(ui.btn("g.mode", inv ? "已经有账号？用名字和密码登录" : "有邀请码？自己建账号") { inv.toggle() }))
            return dialog(did, inv ? "用邀请码建账号" : "登录", ns, left: ui.btn("g.cancel", "取消") { [self] in tryClose(did) }, right: ui.btn("g.go", inv ? "建账号" : "登录", st: "p") { go() },
                          dirty: { !name.isEmpty || !pw.isEmpty || c != code }, save: go)
        }
    }

    /// 换账号：返回换成了没有
    @discardableResult
    func doSwitch(url: String, key: String, user: JSON?, msg: String) async -> Bool {
        do {
            let m = try await ft.switchAccount(url: url, key: key, user: user, msg: msg) { [self] left in
                await ask("换账号", text: "这台设备上还有 \(left) 条记录没同步到「\(s.s("userName").nilIfEmpty ?? "原来的账号")」，换账号后会从这台设备清掉。确定换吗？", ok: "换账号", danger: true) != nil
            }
            if !m.isEmpty { toast(m) }
            await afterLogin()
            return true
        } catch {
            if let e = error as? APIError, e.status != -1 { toast(e.message) }
            return false
        }
    }

    private func afterLogin() async {
        ft.authNeeded = false
        refreshPages()
        await ft.sync()
        await ft.loadExLib()
        ft.me = try? await ft.loadMe()
        _ = await ft.loadRcj()
        if ft.rcjState?.b("connected") == true { await ft.loadRcjPlan() }
        refresh()
    }

    private func logoutFlow() {
        Task {
            if ft.active != nil { toast("先结束当前训练，再退出登录"); return }
            guard await ask("退出登录", text: "退出后这台设备上你的记录会清掉（已经同步到服务器的不会丢），下次登录再同步回来", ok: "退出登录") != nil else { return }
            await ft.syncFlush()
            let left = ft.unsyncedCount()
            if left > 0, await ask("还有没同步的记录", text: "有 \(left) 条记录还没同步到服务器（可能连不上），退出会丢掉。确定退出吗？", ok: "退出", danger: true) == nil { return }
            await ft.logout()
            ft.me = nil
            toast("已退出登录")
            refreshPages(); refresh()
        }
    }

    // MARK: 账号和成员

    private func acctMenu(_ me: JSON) -> [MNode] {
        var ns = [NUI.nav("acct.me", "我的账号", ft.acctText(me: me) + (me.b("owner") && !me.b("hasPassword") ? " · 还没设登录密码" : ""))]
        if me.b("owner") {
            let n = me.a("members").filter { !$0.b("owner") }.count
            ns.append(NUI.nav("acct.members", "一起练的成员", n > 0 ? "\(n) 个成员" : "还没有成员"))
            let inv = me.a("invites").count
            ns.append(NUI.nav("acct.invite", "邀请朋友", inv > 0 ? "\(inv) 个邀请没用" : "生成一个邀请链接发给朋友"))
            ns.append(NUI.nav("acct.add", "直接建账号", "给对方设好名字和密码"))
        }
        return ns
    }

    private func acctMe(_ me: JSON) -> [MNode] {
        let owner = me.b("owner")
        var ns = [NUI.p(owner ? "你是管理员（这台服务器原来的主人）。设了名字和密码，在别的设备上也能用名字和密码登录；下面可以添加一起练的人，每人的记录、计划、统计各是各的"
                        : "你是「\(me.s("name"))」。你的记录、计划、统计只有你自己能看到；忘了密码找管理员重置", "m")]
        if owner { ns.append(NUI.row("我的名字", "", ui.txt("m.name", form["m.name"] ?? me.s("name"), maxLen: 20, input: { [self] in form["m.name"] = $0 }) { [self] in form["m.name"] = $0 })) }
        ns.append(NUI.row(owner ? "登录密码" : "新密码", "", ui.txt("m.pw", form["m.pw"] ?? "", ph: owner ? (me.b("hasPassword") ? "已设置，不改就留空" : "设了才能在别的设备用名字登录") : "至少 4 位",
                                                           sec: true, kb: "password", maxLen: 64, input: { [self] in form["m.pw"] = $0 }) { [self] in form["m.pw"] = $0 }))
        ns.append(NUI.line([ui.btn("m.save", owner ? "保存" : "修改密码", st: "p") { [self] in
            var body: [String: JSON] = [:]
            if owner, let n = form["m.name"]?.trimmingCharacters(in: .whitespaces), n != me.s("name") { body["name"] = .str(n) }
            if let p = form["m.pw"], !p.isEmpty { body["password"] = .str(p) }
            if body.isEmpty { toast(owner ? "没有改动" : "请填写新密码"); return }
            Task {
                do {
                    let r = try await ft.api("POST", "/api/me", .obj(body))
                    ft.settings["userName"] = r["user"]["name"]; ft.saveSettings()
                    if body["password"] != nil { toast(owner ? "可以在别的设备用名字和密码登录了" : "密码已修改，其他设备要重新登录") }
                    form["m.name"] = nil; form["m.pw"] = nil
                    ft.me = try? await ft.loadMe(); refresh()
                } catch { toast((error as? APIError)?.message ?? "连不上服务器") }
            }
        }]))
        return ns
    }

    private func acctMembers(_ me: JSON) -> [MNode] {
        let ms = me.a("members").filter { !$0.b("owner") }
        if ms.isEmpty { return [NUI.p("还没有成员", "m")] }
        return ms.map { u in
            let id = u.s("id"), name = u.s("name")
            return NUI.item(name, u.d("devices") > 0 ? "\(Int(u.d("devices"))) 台设备登录着" : "还没有登录过", parts: [
                ui.btn("mb.pw.\(id)", "重置密码") { [self] in
                    Task {
                        guard let pw = await ask("重置「\(name)」的密码", text: "对方所有设备都要用新密码重新登录", ok: "重置", input: ("", "新密码（至少 4 位）")) else { return }
                        do { _ = try await ft.api("POST", "/api/users/\(id)/password", ["password": .str(pw)]); toast("已重置，把新密码告诉「\(name)」") }
                        catch { toast((error as? APIError)?.message ?? "连不上服务器") }
                    }
                },
                ui.btn("mb.del.\(id)", "删除", st: "d") { [self] in
                    Task {
                        guard await ask("删除「\(name)」？", text: "TA 的记录、计划也会从服务器删掉，不能恢复", ok: "删除", danger: true) != nil else { return }
                        do { _ = try await ft.api("POST", "/api/users/\(id)/delete", [:]); toast("已删除「\(name)」"); ft.me = try? await ft.loadMe(); refresh() }
                        catch { toast((error as? APIError)?.message ?? "连不上服务器") }
                    }
                },
            ])
        }
    }

    private func acctInvite(_ me: JSON) -> [MNode] {
        var ns = [NUI.p("邀请朋友：生成一个邀请链接发给对方，对方打开后自己设名字和密码（24 小时内有效，用一次就失效）", "m"),
                  NUI.line([ui.btn("iv.new", "邀请朋友", st: "p") { [self] in
                      Task {
                          do { let r = try await ft.api("POST", "/api/invites", [:]); form["iv.code"] = r.s("code"); ft.me = try? await ft.loadMe(); refresh() }
                          catch { toast((error as? APIError)?.message ?? "连不上服务器") }
                      }
                  }])]
        if let code = form["iv.code"] {
            let link = "\(ft.serverBase(real: true))/?invite=\(code)"
            ns += [NUI.p("把链接发给朋友（或告诉 TA 邀请码，在 App 的 设置 → 云端同步 → 登录 →「有邀请码」里填）。邀请码只显示这一次", "m"),
                   NUI.p("邀请码：\(code)", "b"), NUI.p(link),
                   NUI.line([ui.btn("iv.copy", "复制链接") { [self] in
                       UIPasteboard.general.string = "一起用 FitTime 练：打开 \(link)，自己设名字和密码（邀请码 \(code)，24 小时内有效）"
                       toast("已复制，发给朋友吧")
                   }])]
        }
        for i in me.a("invites") {
            let h = Swift.max(0, (i.d("exp") - ft.now()) / 3600e3)
            let left = h >= 1 ? "还剩 \(Int(h)) 小时" : "还剩 \(Swift.max(1, Int((h * 60).rounded()))) 分钟"
            let iid = i.s("id")
            ns.append(NUI.item("还没用的邀请", left, parts: [ui.btn("iv.del.\(iid)", "作废", st: "d") { [self] in
                Task {
                    guard await ask("作废这个邀请？", text: "对方再打开这个链接、填这个邀请码都用不了了", ok: "作废", danger: true) != nil else { return }
                    do { _ = try await ft.api("POST", "/api/invites/\(iid)/delete", [:]); form["iv.code"] = nil; toast("已作废"); ft.me = try? await ft.loadMe(); refresh() }
                    catch { toast((error as? APIError)?.message ?? "连不上服务器") }
                }
            }]))
        }
        return ns
    }

    private func acctAdd() -> [MNode] {
        [NUI.row("新成员的名字", "", ui.txt("ad.name", form["ad.name"] ?? "", maxLen: 20, input: { [self] in form["ad.name"] = $0 }) { [self] in form["ad.name"] = $0 }),
         NUI.row("密码（告诉对方，对方用它登录）", "", ui.txt("ad.pw", form["ad.pw"] ?? "", maxLen: 64, input: { [self] in form["ad.pw"] = $0 }) { [self] in form["ad.pw"] = $0 }),
         NUI.line([ui.btn("ad.go", "添加成员", st: "p") { [self] in
             let name = (form["ad.name"] ?? "").trimmingCharacters(in: .whitespaces), pw = form["ad.pw"] ?? ""
             if name.isEmpty || pw.isEmpty { toast("请填写名字和密码"); return }
             Task {
                 do {
                     _ = try await ft.api("POST", "/api/users", ["name": .str(name), "password": .str(pw)])
                     form["ad.name"] = nil; form["ad.pw"] = nil
                     toast("已添加「\(name)」，把名字和密码告诉对方，在对方的手机上登录")
                     ft.me = try? await ft.loadMe(); refresh()
                 } catch { toast((error as? APIError)?.message ?? "连不上服务器") }
             }
         }])]
    }

    // MARK: 日常记

    func rcjStatus() -> String {
        guard let st = ft.rcjState, st.obj != nil else { return "需要连上 FitTime 服务器才能使用" }
        let host = st.s("url").isEmpty ? "日常记" : st.s("url").replacingOccurrences(of: "^https?://", with: "", options: .regularExpression)
        return st.b("connected") ? "已连接：\(st.s("account"))（\(st.s("auth") == "key" ? "API 密钥，" : "")\(host)）" : "连接你的日常记账号（\(host)），同步那边的训练计划和体重"
    }

    private func rcjNodes() -> [MNode] {
        var ns = [NUI.p(rcjStatus(), "m")]
        guard let st = ft.rcjState, st.obj != nil else { return ns }
        if !st.b("connected") {
            ns.append(NUI.row("API 密钥", "在日常记 设置 → 数据 → 账号 → API 密钥 里生成，选「读写」，复制过来。断开时会撤销这个密钥",
                              ui.txt("r.key", form["r.key"] ?? "", ph: "rcj_…", sec: true, kb: "password", input: { [self] in form["r.key"] = $0 }) { [self] in form["r.key"] = $0 }))
            ns.append(NUI.line([ui.btn("r.connect", "连接", st: "p") { [self] in
                let key = (form["r.key"] ?? "").trimmingCharacters(in: .whitespaces)
                if key.isEmpty { toast("请填写日常记的 API 密钥"); return }
                if !key.hasPrefix("rcj_") { toast("API 密钥格式不对（应以 rcj_ 开头）"); return }
                Task {
                    do {
                        let r = try await ft.rcjApi("POST", "/connect", ["key": .str(key)])
                        form["r.key"] = nil
                        var s2 = ft.rcjState ?? [:]; s2["connected"] = true; s2["account"] = r["account"]; s2["writeBack"] = true; s2["auth"] = "key"; ft.rcjState = s2
                        toast("已连接日常记：\(r.s("account"))")
                        await loadRcjProfiles()
                        toast(await ft.loadRcjPlan())
                        refresh()
                        _ = await ft.flushRcjQueue() // 2.51 没连上时排着的训练这时写进去
                    } catch { toast("连接失败：\((error as? APIError)?.message ?? "连不上服务器")") }
                }
            }]))
            return ns
        }
        if let ps = form["r.profiles"].flatMap({ JSON.parse($0) })?.arr, ps.count > 1 {
            ns.append(NUI.row("同步哪个档案", "", ui.sel("r.profile", form["r.profile"] ?? "", ps.map { ($0.s("id"), $0.s("name")) }) { [self] v in
                Task {
                    do { _ = try await ft.rcjApi("POST", "/profile", ["id": .str(v)]); form["r.profile"] = v; toast(await ft.loadRcjPlan()); refresh() }
                    catch { toast("切换失败：\((error as? APIError)?.message ?? "连不上服务器")") }
                }
            }))
        } else if form["r.profiles"] == nil { Task { await loadRcjProfiles() } }
        let P = ft.rcjPlan?["program"], wt = ft.rcjPlan?["weight"]
        let today = ft.rcjTodayText().trimmingCharacters(in: .whitespaces)
        ns.append(NUI.p(P?.obj != nil ? "训练计划：\(P!.s("name"))（\(Self.RCJ_MODE[P!.s("mode")] ?? "")，\(P!.a("days").count) 天一个循环）" + (today.isEmpty ? "" : " · \(today)") : "日常记里还没有设置训练计划"))
        ns.append(NUI.p(wt?.obj != nil ? "体重：\(Fmt.n(wt!.d("kg"))) kg" + (wt!.s("date").isEmpty ? "（档案里的体重）" : "（\(wt!.s("date")) 记录）") : "日常记里还没有体重记录"))
        if let f = ft.rcjPlan?.n("fetchedAt") { ns.append(NUI.p("同步于 \(Fmt.md(f)) \(Fmt.hm(f))", "m")) }
        ns.append(NUI.row("练完自动写进日常记", "之后在 FitTime 里修改或删除，日常记也跟着改",
                          ui.tog("r.wb", st["writeBack"].bool != false) { [self] v in
            Task {
                do { let r = try await ft.rcjApi("POST", "/options", ["writeBack": .bool(v)]); ft.rcjState?["writeBack"] = r["writeBack"]; toast(r.b("writeBack") ? "以后练完会写进日常记" : "已关闭写入日常记") }
                catch { toast("设置失败：\((error as? APIError)?.message ?? "连不上服务器")") }
                refresh()
            }
        }))
        if st["writeBack"].bool != false { ns += sportNodes() }
        if ft.rcjAskN > 0 { ns.append(NUI.btnRow(ui.btn("r.same", "有 \(ft.rcjAskN) 个同名动作等你选", st: "p") { [self] in Task { await askSame() } })) } // 2.35
        ns.append(NUI.btnRow(ui.btn("r.refresh", "立即同步计划和体重") { [self] in rcjRefresh() }))
        ns.append(NUI.btnRow(ui.btn("r.pushall", "把以前的训练写入日常记") { [self] in
            Task {
                if ft.rcjState?["writeBack"].bool == false { toast("请先打开「练完自动写进日常记」"); return }
                let p = ft.pushAllPlan()
                if p.ids.isEmpty { toast(p.no.isEmpty ? "还没有可以写的训练" : "\(p.no.joined(separator: "、"))还没选写成什么"); return }
                guard await ask("把以前的训练写入日常记？", text: p.text, ok: "写入") != nil else { return }
                for id in p.ids where !ft.rcjQueue.contains(id) { ft.rcjQueue.append(id) }
                ft.saveRcjQueue(); toast("正在写入…")
                _ = await ft.flushRcjQueue()
            }
        }))
        ns.append(NUI.btnRow(ui.btn("r.disc", "断开日常记", st: "d") { [self] in
            Task {
                guard await ask("断开日常记？", text: "以后不再同步那边的训练计划和体重。", ok: "断开", danger: true) != nil else { return }
                do {
                    _ = try await ft.rcjApi("POST", "/disconnect")
                    ft.rcjState?["connected"] = false; ft.rcjState?["account"] = ""
                    ft.rcjPlan = nil; ft.kv.remove(Key.rcjPlan); ft.applyRcjPlan(); ft.changed(sync: false)
                    form["r.profiles"] = nil
                    toast("已断开日常记")
                } catch { toast("操作失败：\((error as? APIError)?.message ?? "连不上服务器")") }
            }
        }))
        return ns
    }

    // MARK: 2.36 每种运动写成日常记的哪个动作

    /// 平时只占一行，点一下在原地展开
    private func sportNodes() -> [MNode] {
        let on = form["r.sports"] == "1", r = ft.sportRows()
        var ns = [NUI.item("每种运动写成什么 \(on ? "⌃" : "⌄")", r.sum, ico: "under", tap: ui.btn("r.sports", "每种运动写成什么") { [self] in form["r.sports"] = on ? nil : "1"; refresh() })]
        if !on { return ns }
        ns.append(NUI.p(r.list.isEmpty ? "在 设置 › 运动类型 里打开别的运动，这里就能选。" : "点一行，选它在日常记里算哪个动作。力量不用选。", "m"))
        for t in r.list {
            let to = ft.sportTo(t.id), s = to?.s("name") ?? (!ft.sportUnset(t.id) ? "不写" : t.id == "other" ? "结束时选" : "去选")
            ns.append(NUI.item(t.name, "\(s) ›", ico: t.ico, tap: ui.btn("r.sp.\(t.id)", t.name) { [self] in
                openSportPick(t.id, ft.sportTo(t.id), title: "\(t.name)写成什么", why: "选和平时练的最像的。") { [self] v in
                    ft.setSportTo(t.id, v)
                    toast(v != nil ? "\(t.name)以后写成「\(v!.s("name"))」" : "\(t.name)以后不写进日常记")
                }
            }))
        }
        return ns
    }
    /// 选日常记的动作：先列「推荐」（现在选的 + 相近的），别的点分类或搜索。选了 nil = 不写
    func openSportPick(_ type: String, _ cur: JSON?, title: String, why: String, _ done: @escaping (JSON?) -> Void) {
        var q = "", cat = ""
        let did = "sportPick", name = cur?.s("name") ?? ""
        open(did) { [self] in
            let search = ui.txt("sp.q", q, ph: "搜索，例如 骑行", input: { [self] in q = $0; refresh() }) { [self] in q = $0; refresh() }
            let all = ft.cardioList(), key = FT.nameKey(q)
            let row = { [self] (e: JSON) -> MNode in
                let n = e.s("name")
                return NUI.item(n, "\(Fmt.n(e.d("met"))) · \(ft.sportKcal(e.d("met"), 30)) 千卡", ico: n == name ? "radio-on" : "radio", tap: ui.btn("sp.e.\(n)", n) { [self] in close(did); done(FT.sportPick(e)); refresh() })
            }
            let none = NUI.item("不写进日常记", "", ico: cur == nil ? "radio-on" : "radio", tap: ui.btn("sp.none", "不写进日常记") { [self] in close(did); done(nil); refresh() })
            var ns: [MNode] = []
            if !key.isEmpty {
                let hit = all.filter { FT.nameKey($0.s("name")).contains(key) }
                if hit.isEmpty { ns.append(NUI.p("日常记里没有「\(q)」。可以先去日常记 设置 → 自定义运动 加一个（记录方式选“有氧”），再回来点「立即同步」", "m")) }
                else { ns.append(NUI.h("强度 · 练 30 分钟约消耗")); ns += hit.map(row) }
                return dialog(did, title, ns, search: search)
            }
            var cats: [String] = []; for e in all where !cats.contains(e.s("cat")) { cats.append(e.s("cat")) }
            ns.append(NUI.p("\(why)消耗按\(ft.bodyWeight() > 0 ? "你的体重 \(Fmt.n(ft.bodyWeight())) kg" : " 70 kg（还没填体重）") 估算。", "m"))
            ns.append(NUI.row("", "", ui.seg("sp.cat", [(id: "", t: "推荐")] + cats.map { (id: $0, t: $0 == "自定义" ? "自己加的" : $0) }, cat, chips: true) { [self] v in cat = v; refresh() }))
            ns.append(NUI.h("强度 · 练 30 分钟约消耗"))
            if cat.isEmpty {
                let l = ft.sportLike(type, name)
                if l.isEmpty { ns.append(NUI.p("没有名字像的：上面点分类找，或者搜索。", "m")) }
                ns += l.map(row); ns.append(none)
            } else { ns += all.filter { $0.s("cat") == cat }.map(row) }
            return dialog(did, title, ns, search: search)
        }
    }
    /// 添加运动：点一个就把名字、图标、记法、写成什么都配好；列表里没有的才自己写
    func openAddSport() {
        var q = "", cat = ""
        let did = "addSport"
        open(did) { [self] in
            let search = ui.txt("as.q", q, ph: "搜索，例如 羽毛球", input: { [self] in q = $0; refresh() }) { [self] in q = $0; refresh() }
            let all = ft.addSports(), key = FT.nameKey(q)
            var cats: [String] = []; for x in all where x.cat != "常见" && !cats.contains(x.cat) { cats.append(x.cat) }
            var ns: [MNode] = []
            if key.isEmpty && !cats.isEmpty {
                ns.append(NUI.row("", "", ui.seg("as.cat", [(id: "", t: "常见")] + cats.map { (id: $0, t: $0 == "自定义" ? "自己加的" : $0) }, cat, chips: true) { [self] v in cat = v; refresh() }))
                ns.append(NUI.h())
            }
            let l = !key.isEmpty ? all.filter { FT.nameKey($0.name).contains(key) } : !cat.isEmpty ? all.filter { $0.cat == cat } : cats.isEmpty ? all : FT.SPORT_HOT.compactMap { n in all.first { $0.name == n } }
            if l.isEmpty { ns.append(NUI.p(key.isEmpty ? "都加上了，可以自己写一个" : "没有「\(q)」，可以自己写一个", "m")) }
            for x in l {
                ns.append(NUI.item(x.name, "", ico: x.ico, tap: ui.btn("as.e.\(x.name)", x.name) { [self] in
                    ft.addSport(x); close(did)
                    toast("已添加「\(x.name)」\(x.to != nil && ft.rcjWriting() ? "，练完自动写进日常记" : "，在计时页就能选")")
                    refreshTimer(); refresh()
                }))
            }
            ns.append(NUI.btnRow(ui.btn("as.own", "＋ 自己写一个") { [self] in let n = String(q.trimmingCharacters(in: .whitespaces).prefix(12)); close(did); openTypeDialog(nil, name0: n) }))
            return dialog(did, "添加运动", ns, search: search)
        }
    }

    private func loadRcjProfiles() async {
        guard let r = try? await ft.rcjApi("GET", "/profiles") else { form["r.profiles"] = "[]"; return }
        form["r.profiles"] = String(data: r["profiles"].data, encoding: .utf8) ?? "[]"
        form["r.profile"] = r.s("profile")
        refresh()
    }

    private func rcjRefresh() {
        Task {
            toast(await ft.loadRcjPlan())
            let days = Strength.Split.find(ft.splits, "rcj")?.days ?? []
            let mine = ft.plansList.filter { $0.s("id").hasPrefix("rcj:") && !$0.b("deleted") && ft.rcjItems[String($0.s("id").dropFirst(4))] != nil }
            guard !mine.isEmpty else { return }
            let names = mine.compactMap { p in days.first { "rcj:" + $0.id == p.s("id") }?.name }
            guard await ask("用日常记的计划覆盖 FitTime 里改过的 \(mine.count) 天？", text: (names.isEmpty ? "" : "改过的：\(names.joined(separator: "、"))。") + "覆盖后组数、重量、休息都按日常记的来；不覆盖就继续用你在 FitTime 里改的",
                            ok: "覆盖") != nil else { return }
            let t = ft.now()
            for i in ft.plansList.indices where mine.contains(where: { $0.s("id") == ft.plansList[i].s("id") }) { ft.plansList[i]["deleted"] = true; ft.plansList[i]["updatedAt"] = .num(t) }
            ft.persistPlans(); ft.curExPicked = false
            toast("已换成日常记的计划（\(mine.count) 天）")
        }
    }

    // MARK: 数据

    private func dataNodes() -> [MNode] {
        let lib = ft.exLib
        var info = "动作库：自带 \(Strength.builtinCount) 个"
        if let l = lib, l.n("updatedAt") != nil {
            info += " + 从日常记同步 \(ft.exLibAdded) 个新动作 · 更新于 \(Fmt.md(l.d("updatedAt"))) \(Fmt.hm(l.d("updatedAt")))"
        }
        return [NUI.line([ui.btn("d.export", "导出 JSON") { [self] in
                    let e = ft.exportJSON(); root?.share(name: e.name, text: e.text) },
                          ui.file("d.import", "导入 JSON") { [self] text in importJSON(text) }]),
                NUI.p(info, "m")]
    }

    private func importJSON(_ text: String) {
        guard let d = JSON.parse(Data(text.utf8)) else { toast("导入失败：文件格式不正确"); return }
        var n = 0, nt = 0
        let t = ft.now()
        for w in d.a("workouts") {
            guard !w.s("id").isEmpty, w.n("startedAt") != nil, w.n("durationSec") != nil, w.s("type").range(of: "^[A-Za-z0-9_-]{1,40}$", options: .regularExpression) != nil else { continue }
            var x = w; x["updatedAt"] = .num(t)
            if let i = ft.workouts.firstIndex(where: { $0.s("id") == w.s("id") }) {
                guard ft.workouts[i].b("deleted"), !w.b("deleted") else { continue } // 2.51 误删了用备份找回（以前跳过）
                x["deleted"] = nil; ft.workouts[i] = x; n += 1
            } else { ft.workouts.append(x); n += 1 }
        }
        for tp in d.a("templates") {
            guard !tp.s("id").isEmpty, !tp.s("name").isEmpty, tp["items"].arr != nil, !ft.templates.contains(where: { $0.s("id") == tp.s("id") }) else { continue }
            var x = tp; x["updatedAt"] = .num(t); ft.templates.append(x); nt += 1
        }
        if nt > 0 { ft.persistTemplates(); ft.registerTplStatics() }
        ft.persistWorkouts()
        toast("导入 \(n) 条记录" + (nt > 0 ? "、\(nt) 个计划" : ""))
    }
}

/// 2.55 按钮正在做事（联网）：再点不算
final class BusyFlag { var on = false }
