import UIKit

/// 计时页下面：力量训练的「今天练」卡片 + 计划（照网页 1.35.66 的 renderPick / renderPlan），一起练卡片
extension Hub {
    func panelNodes() -> [MNode]? {
        let type = ft.active?.s("type") ?? ft.selectedType
        guard type == "strength", !ft.viewing() || ft.active != nil else { return nil }
        let active = ft.active != nil
        var ns: [MNode] = []
        let scheme = ft.currentScheme(), tpl = ft.curTpl(), sug = ft.suggestedDayId(scheme), cy = ft.cycleById(scheme)
        let canSkip = !active && tpl == nil && (cy != nil || (scheme == "rcj" && ft.rcjSkipPlan() != nil))
        // 2.20 休息日：「今天休息」+「跳过休息，练：腿」
        if ft.restMode() {
            let why = scheme == "rcj" ? "日常记的安排（\(ft.rcjRestWhy())）" : ft.cyclePosText(scheme, cy.map { c in c.a("days")[safe: ft.cycleToday(c)]?.s("id") ?? "" } ?? "")
            ns.append(NUI.item("今天的计划：休息", why, ico: "😴", tap: ui.btn("pn.pick", "换") { [self] in openPick() },
                               parts: [ui.btn("pn.pick2", "换") { [self] in openPick() }]))
            if let to = ft.restNext(scheme), !active {
                ns.append(NUI.btnRow(ui.btn("pn.restskip", "跳过休息，练：\(to.name)") { [self] in skipToday() }))
            }
            return NUI.ids(ns)
        }
        ft.syncCurEx()
        let day = ft.splitDay(scheme, ft.currentDayId()) ?? Strength.Split.find(ft.splits, scheme)?.days.first
        let plan = ft.getPlan(), fromRcj = scheme == "rcj", customized = ft.customPlan() != nil
        let cnt = plan.isEmpty ? "" : "\(plan.count) 个动作 · 约 \(Fmt.est(Double(ft.estSec(plan))))"
        let src = fromRcj ? "日常记的计划" : cy != nil ? ft.cyclePosText(scheme, day?.id ?? "") : (Strength.Split.find(ft.splits, scheme)?.name ?? "") + (customized ? " · 改过" : "")
        let (ico, name, sub): (String, String, String) = tpl != nil ? ("📋", tpl!.s("name"), ["我存的计划", cnt].filter { !$0.isEmpty }.joined(separator: " · "))
            : (fromRcj ? "📅" : "🏋️", (day?.name ?? "") + (day?.id == sug && !active && cy == nil ? "（建议）" : ""), [src, cnt].filter { !$0.isEmpty }.joined(separator: " · "))
        // 标题写真正要练的那个（选了我存的计划就是它的名字）
        // 「跳过这天」只在轮到的那天（没自己换、没开始）
        let skip: [MCtl] = canSkip && day?.id == sug ? [ui.btn("pn.skip", "跳过", st: "g") { [self] in skipToday() }] : []
        ns.append(NUI.item("今天的计划：\(name)", sub, ico: ico, tap: ui.btn("pn.pick", "换") { [self] in openPick() },
                           parts: skip + [ui.btn("pn.pick2", "换") { [self] in openPick() }]))
        let hint = ft.dayHint().trimmingCharacters(in: .whitespaces)
        if !hint.isEmpty { ns.append(NUI.p(hint, "m")) }

        // 2.21：卡片只用来看和点一个动作先练；改计划点「编辑…」打开编辑窗（和设置里同一个，点「保存」才算）。训练中计划只能看，没有「编辑…」
        ns.append(NUI.row("动作", ft.planEstText(plan), active ? MCtl(c: "lbl", t: "") : ui.btn("pn.edit", "编辑…", st: "g") { [self] in openPlanEditor() }))
        if plan.isEmpty { ns.append(NUI.p(active ? "还没有动作" : "还没有动作，点「编辑…」添加", "m")) }
        let showGaps = ft.settings["showGaps"].bool != false
        for (i, p) in plan.enumerated() {
            let done = ft.doneSets(p.ex), finished = done >= p.sets, cur = p.ex == ft.curEx
            let target = ft.itemTarget(p, ft.goalOf(p.ex))
            let tag = cur ? (active ? " · 正在练" : " · 先练") : ""
            let s = active ? "\(min(done, p.sets))/\(p.sets) 组 · \(target)" : target
            ns.append(NUI.item(p.ex + tag, s, ico: finished ? "done" : cur ? "cur" : "", tap: ui.btn("pn.x.\(i)", p.ex) { [self] in if canSwitchEx() { pickPanelEx(p.ex) } }))
            if !active && showGaps && i < plan.count - 1 {
                ns.append(NUI.item("⏱ 休息 \(Fmt.rest(ft.gapSec(p)))，换下一个", "", tap: ui.btn("pn.g.\(i)", "休息") { [self] in editGap(i) }))
            }
        }
        let inPlan = Set(plan.map { $0.ex })
        var xs: [String] = []
        for l in ft.active?.a("laps") ?? [] where !l.s("ex").isEmpty && !inPlan.contains(l.s("ex")) && !xs.contains(l.s("ex")) { xs.append(l.s("ex")) }
        if !ft.curEx.isEmpty && !inPlan.contains(ft.curEx) && !xs.contains(ft.curEx) { xs.append(ft.curEx) }
        for ex in xs {
            let n = (ft.active?.a("laps") ?? []).filter { $0.s("ex") == ex }.count, cur = ex == ft.curEx
            ns.append(NUI.item(ex + (cur ? (active ? " · 正在练" : " · 先练") : ""), n > 0 ? "\(n) 组" : "计划外", ico: cur ? "cur" : "",
                               tap: ui.btn("pn.o.\(ex)", ex) { [self] in if canSwitchEx() { pickPanelEx(ex) } },
                               parts: n > 0 || !plan.isEmpty ? [ui.btn("pn.rm.\(ex)", "去掉", st: "d") { [self] in removeExtra(ex) }] : []))
        }
        // 2.21：训练中只有「＋ 这次多练一个动作」（只列计划外的，只算这次；练完问要不要加进计划）
        if active { ns.append(NUI.btnRow(ui.btn("pn.cur", "＋ 这次多练一个动作") { [self] in openExtraEx() })) }
        return NUI.ids(ns)
    }

    /// 2.20：正在做一组（点了「开始第 N 组」还没记）不能换动作
    func canSwitchEx() -> Bool {
        if ft.active != nil && app.session?.setAt != nil { toast("正在做这一组，记完这组再换动作"); return false }
        return true
    }
    /// 训练中「先练别的」：计划里没练完的 → 练完的 → 计划外
    func openSwitchEx() {
        guard canSwitchEx() else { return }
        let training = ft.active != nil
        openExSearch(title: training ? "先练别的" : "换动作", plan: ft.getPlan().map { $0.ex }, cur: ft.curEx, showPlan: true, training: training) { [self] ex in pickPanelEx(ex) }
    }
    /// 跳过这天 / 跳过休息：我的周期改 anchor（能撤销）；日常记的写回日常记
    func skipToday() {
        Task {
            if ft.currentScheme() == "rcj" {
                guard let p = ft.rcjSkipPlan() else { return }
                if !p.rest { guard await ask("跳过「\(p.from)」？", text: "会写回日常记：今天改成练「\(p.to)」，日常记照它的规则往后排", ok: "跳过") != nil else { return } }
                if let err = await ft.rcjSkip(to: p.toId) { toast("没跳过：\(err)"); return }
                refreshTimer(); toast("今天练：\(p.to)（已写回日常记）"); return
            }
            guard let p = ft.cycleSkipPlan() else { return }
            if !p.rest { guard await ask("跳过「\(p.from)」？", text: "下次轮到「\(p.to)」。不留训练记录，跳错了可以撤销", ok: "跳过") != nil else { return } }
            let scheme = ft.currentScheme()
            guard let prev = ft.cycleSkip() else { return }
            refreshTimer()
            toast(p.rest ? "今天练：\(p.to)" : "已跳过「\(p.from)」，今天练：\(p.to)", action: "撤销") { [self] in
                ft.cycleUndoSkip(scheme, prev); refreshTimer(); toast("已撤销")
            }
        }
    }

    /// 2.27 去掉计划外的动作：练过的先问一声，连这几组一起删；能撤销
    private func removeExtra(_ ex: String) {
        flushPending()
        // 提示条在计时页上，计划面板会盖住它：先把面板收起来，「撤销」才看得到、点得到
        func say(_ s: String) { root?.model.closeSheets += 1; toast(s) }
        func blocked() -> Bool {
            if ft.viewing() { say("正在另一台设备上训练，点「在这台继续」后才能操作"); return true }
            if ft.active?.has("setAt") ?? false { say("正在做这一组，记完这组再去掉"); return true }
            return false
        }
        if blocked() { return }
        let n = (ft.active?.a("laps") ?? []).filter { $0.s("ex") == ex }.count, at = ft.active?.d("startedAt")
        func drop() {
            let u = ft.dropExtra(ex); refreshTimer(); refresh()
            root?.model.closeSheets += 1
            toast("已去掉「\(ex)」", action: "撤销") { [self] in flushPending(); if ft.undoDropExtra(u) { refreshTimer(); refresh() } }
        }
        if n == 0 { drop(); return }
        Task {
            guard await ask("去掉「\(ex)」？", text: "这次练的 \(n) 组也会一起删掉", ok: "去掉", danger: true) != nil else { return }
            flushPending()
            guard ft.active?.d("startedAt") == at, !blocked() else { return }
            drop()
        }
    }

    private func pickPanelEx(_ ex: String) {
        if app.tap(.pick(ex)) { UISelectionFeedbackGenerator().selectionChanged(); return }
        flushPending(); ft.pickEx(ex); refreshTimer()
    }

    /// 2.21 训练中「＋ 这次多练一个动作」：只列计划外的
    func openExtraEx() {
        guard canSwitchEx() else { return }
        let plan = ft.getPlan().map { $0.ex }
        openExSearch(title: "这次多练一个动作", plan: plan, exclude: Set(plan)) { [self] ex in pickPanelEx(ex) }
    }

    /// 2.21 计时页「编辑…」：今天的计划在哪就改哪——我存的计划 / 我的周期里这一天 / 日常记那天（只在 FitTime 里微调）。
    /// 和设置里是同一个编辑窗：标题写清改的是谁，点「保存」才算
    func openPlanEditor() {
        if let t = ft.curTpl() { openTplEditor(t, title: "编辑：\(t.s("name"))"); return }
        let key = ft.planKey(), scheme = ft.currentScheme(), dayId = ft.currentDayId()
        let day = ft.splitDay(scheme, dayId), plan = ft.getPlan()
        if let cd = ft.cycleDay(key) {
            let c = ft.cycles[cd.ci], dn = c["days"][cd.di].s("name")
            openTplEditor(nil, name: dn, items: plan, day: (title: "编辑：\(c.s("name")) · \(dn)", save: { [self] n, list in
                if list.isEmpty { toast("计划里至少要有一个动作"); return }
                guard let cd = ft.cycleDay(key) else { return }
                var days = ft.cycles[cd.ci].a("days"); days[cd.di]["items"] = .arr(list.map { $0.json }); days[cd.di]["name"] = .str(n)
                ft.cycles[cd.ci]["days"] = .arr(days); ft.cycles[cd.ci]["updatedAt"] = .num(ft.now()); ft.persistCycles()
                ft.registerTplStatics(); ft.curExPicked = false; close("tplEditDialog"); toast("计划已保存"); refreshTimer()
            }), note: "以后轮到「\(dn)」都按这个练")
            return
        }
        let rcj = scheme == "rcj"
        let def: [PItem] = rcj ? (ft.rcjItems[dayId] ?? []) : (Strength.defaultPlans[key] ?? []).map { PItem(ex: $0.0, sets: $0.1, reps: $0.2) }
        let dn = day?.name ?? ""
        openTplEditor(nil, name: dn, items: plan, day: (title: "编辑：\(rcj ? "日常记" : Strength.Split.find(ft.splits, scheme)?.name ?? "") · \(dn)", save: { [self] _, list in
            if list.isEmpty { toast("计划里至少要有一个动作"); return }
            if list.map({ $0.json }) == def.map({ $0.json }) { // 和默认一样：不再存一份自己的
                if let i = ft.plansList.firstIndex(where: { $0.s("id") == key && !$0.b("deleted") }) {
                    ft.plansList[i]["deleted"] = true; ft.plansList[i]["updatedAt"] = .num(ft.now()); ft.persistPlans()
                }
            } else { ft.setPlan(list) }
            ft.curExPicked = false; close("tplEditDialog"); toast("计划已保存"); refreshTimer()
        }), note: rcj ? "只在 FitTime 里微调，日常记那边不变" : "以后轮到「\(dn)」都按这个练", fixedName: true,
           reset: ft.customPlan(key) != nil ? (title: rcj ? "恢复为日常记的" : "恢复默认", items: def) : nil, asTpl: false)
    }

    /// 点计划里动作之间的「休息 …」：只改这个动作做完、换下一个前休息多久（训练中不显示这一行）
    private func editGap(_ i: Int) {
        let plan = ft.getPlan(); guard i < plan.count else { return }
        let ex = plan[i].ex, key = ft.planKey()
        openItemDialog(plan[i], only: "next", onSave: { [self] it, _ in
            // 2.51 按动作名找（窗口开着时计划可能变了：日常记计划重新载入、别的设备同步过来、过了半夜换了一天），不是那份计划了就不存
            var l = ft.getPlan(); guard ft.planKey() == key, let j = l.firstIndex(where: { $0.ex == ex }) else { return }
            l[j].next = it.next; ft.setPlan(l); refreshTimer()
        })
    }

    // MARK: 一起练

    func roomNodes() -> [MNode]? {
        guard let v = ft.roomView() else { return nil }
        var ns: [MNode] = []
        if !v.inRoom {
            ns.append(NUI.item("👥 一起练", "几个人轮流用同一套器械，轮到谁谁的手机响"))
            ns.append(NUI.line([ui.btn("rm.create", "开房间") { [self] in roomAct("create") }, ui.btn("rm.join", "加入") { [self] in roomAct("join") }]))
            return NUI.ids(ns)
        }
        ns.append(NUI.row("👥 房间 \(v.code)", v.turnText, ui.btn("rm.leave", "离开", st: "d") { [self] in roomAct("leave") }))
        for m in v.members { ns.append(NUI.item((m.turn ? "▶ " : "") + m.name, m.status)) }
        var row: [MCtl] = []
        if v.canTake { row.append(ui.btn("rm.take", "轮到我", st: "p") { [self] in roomAct("take") }) }
        if !v.skipName.isEmpty { row.append(ui.btn("rm.skip", "跳过 \(v.skipName)") { [self] in roomAct("skip") }) }
        if !row.isEmpty { ns.append(NUI.line(row)) }
        return NUI.ids(ns)
    }
}
