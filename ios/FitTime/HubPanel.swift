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
        let hint = tpl != nil ? ft.carryText().trimmingCharacters(in: .whitespaces) : ft.dayHint().trimmingCharacters(in: .whitespaces)
        if !hint.isEmpty { ns.append(NUI.p(hint, "m")) }

        let title = panelEditing ? "编辑：\(tpl?.s("name") ?? day?.name ?? "")" : "动作"
        ns.append(NUI.row(title, ft.planEstText(plan), ui.btn("pn.edit", panelEditing ? "编辑好了" : "编辑", st: panelEditing ? "p" : "g") { [self] in panelEditing.toggle() }))
        if plan.isEmpty { ns.append(NUI.p(panelEditing ? "还没有动作，点「＋ 加动作」" : "还没有动作，点「编辑」添加", "m")) }
        let showGaps = ft.settings["showGaps"].bool != false
        for (i, p) in plan.enumerated() {
            let done = ft.doneSets(p.ex), finished = done >= p.sets, cur = p.ex == ft.curEx
            let target = ft.itemTarget(p)
            if panelEditing {
                ns.append(NUI.item(p.ex, target, tap: ui.btn("pn.t.\(i)", target) { [self] in editPlanItem(i) },
                                   parts: [ui.btn("pn.tt.\(i)", target) { [self] in editPlanItem(i) },
                                           ui.btn("pn.up.\(i)", "↑", dis: i == 0) { [self] in var l = ft.getPlan(); if i > 0 && i < l.count { l.swapAt(i - 1, i); ft.setPlan(l) } },
                                           ui.btn("pn.del.\(i)", "✕", st: "d") { [self] in var l = ft.getPlan(); if i < l.count { l.remove(at: i); ft.setPlan(l) } }]))
            } else {
                let tag = cur ? (active ? " · 正在练" : " · 先练") : ""
                let s = active ? "\(min(done, p.sets))/\(p.sets) 组 · \(target)" : target
                ns.append(NUI.item(p.ex + tag, s, ico: finished ? "done" : cur ? "cur" : "", tap: ui.btn("pn.x.\(i)", p.ex) { [self] in if canSwitchEx() { pickPanelEx(p.ex) } }))
                if !active && showGaps && i < plan.count - 1 {
                    ns.append(NUI.item("⏱ 休息 \(Fmt.rest(ft.gapSec(p)))，换下一个", "", tap: ui.btn("pn.g.\(i)", "休息") { [self] in editPlanItem(i, only: "next") }))
                }
            }
        }
        if !panelEditing {
            let inPlan = Set(plan.map { $0.ex })
            var xs: [String] = []
            for l in ft.active?.a("laps") ?? [] where !l.s("ex").isEmpty && !inPlan.contains(l.s("ex")) && !xs.contains(l.s("ex")) { xs.append(l.s("ex")) }
            if !ft.curEx.isEmpty && !inPlan.contains(ft.curEx) && !xs.contains(ft.curEx) { xs.append(ft.curEx) }
            for ex in xs {
                let n = (ft.active?.a("laps") ?? []).filter { $0.s("ex") == ex }.count, cur = ex == ft.curEx
                ns.append(NUI.item(ex + (cur ? (active ? " · 正在练" : " · 先练") : ""), "计划外" + (n > 0 ? " · \(n) 组" : ""), ico: cur ? "cur" : "",
                                   tap: ui.btn("pn.o.\(ex)", ex) { [self] in if canSwitchEx() { pickPanelEx(ex) } }))
            }
            // 2.20：没开始时往计划里加；训练中是「先练别的…」（和点动作名一样）
            if active { ns.append(NUI.btnRow(ui.btn("pn.cur", "先练别的…") { [self] in openSwitchEx() })) }
            else { ns.append(NUI.btnRow(ui.btn("pn.add", "＋ 加动作") { [self] in addPlanEx() })) }
        } else {
            // 我的周期里的一天没有「恢复默认」（就是你自己的）；样板 / 日常记 / 我存的计划才有
            let resetT: String? = tpl != nil ? "不用这个计划" : fromRcj ? "恢复为日常记的" : cy != nil ? nil : "恢复默认"
            var row = [ui.btn("pn.add", "＋ 加动作") { [self] in addPlanEx() }]
            if let t = resetT { row.append(ui.btn("pn.reset", t) { [self] in resetPlan() }) }
            ns.append(NUI.line(row))
        }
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

    private func pickPanelEx(_ ex: String) {
        if app.tap(.pick(ex)) { UISelectionFeedbackGenerator().selectionChanged(); return }
        flushPending(); ft.pickEx(ex); refreshTimer()
    }

    private func editPlanItem(_ i: Int, only: String? = nil) {
        let plan = ft.getPlan(); guard i < plan.count else { return }
        openItemDialog(plan[i], only: only, onSave: { [self] it, nw in
            var l = ft.getPlan(); guard i < l.count else { return }
            l[i] = it; savePlanItems(l, ex: it.ex, newW: nw)
        }, onDelete: { [self] in var l = ft.getPlan(); if i < l.count { l.remove(at: i); ft.setPlan(l); refreshTimer() } })
    }

    private func savePlanItems(_ l: [PItem], ex: String, newW: Double?) {
        ft.setPlan(l)
        if newW != nil { ft.forgetTyped(ex) }
        if let w = newW, w > 0 { toast("「\(ex)」默认重量 \(Fmt.n(w)) kg：\(ex == ft.curEx ? "下一组按这个填" : "选到这个动作时按它填")") }
        refreshTimer()
    }

    private func addPlanEx() {
        openExSearch(title: "往计划里加动作", plan: ft.getPlan().map { $0.ex }) { [self] ex in
            if ft.getPlan().contains(where: { $0.ex == ex }) { toast("计划里已经有这个动作"); return }
            let reps = ex == ft.curEx ? Int(app.session?.head?.r ?? 10) : ft.isTimed(ex) ? 60 : 10
            openItemDialog(PItem(ex: ex, sets: 3, reps: max(1, reps)), isNew: true, onSave: { [self] it, _ in
                savePlanItems(ft.getPlan() + [it], ex: it.ex, newW: nil); toast("已加入：\(it.ex)")
            })
        }
    }

    private func resetPlan() {
        if ft.curTpl() != nil { useTpl(nil); return }
        Task {
            let rcj = ft.currentScheme() == "rcj"
            guard await ask(rcj ? "把这一天的计划恢复为日常记里的动作？" : "把这一天的计划恢复为默认列表？", text: "你在这一天做的修改（组数、重量、休息）会丢掉。", ok: "恢复") != nil else { return }
            let key = ft.planKey()
            if let i = ft.plansList.firstIndex(where: { $0.s("id") == key && !$0.b("deleted") }) {
                ft.plansList[i]["deleted"] = true; ft.plansList[i]["updatedAt"] = .num(ft.now()); ft.persistPlans()
            }
            ft.curExPicked = false; panelEditing = false; refreshTimer()
        }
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
