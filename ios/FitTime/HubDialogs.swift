import UIKit

/// 一串组（补录 / 编辑记录时在弹窗之间共用）
final class SetsBox {
    var sets: [JSON]; var undo: (ex: String, sets: [JSON])?
    var base: Double = 0   // 2.44 组的钟点按这个开始算（记录打开时的开始）
    var early: Double = 0  // 2.44 改组时第 1 组早于记录开始了几秒（负数）：记录的开始跟着提前
    var rec: JSON?         // 2.51 改的是哪条记录（老记录没有每组的钟点：按分段推算）
    init(_ s: [JSON]) { sets = s }
}

/// 弹窗：训练记录（结束 / 编辑 / 补录）、改一组、计划里一个动作、今天练什么、搜动作、我的计划（照网页 app.js 同名的弹窗）
extension Hub {
    var visTpls: [JSON] { ft.templates.filter { !$0.b("deleted") && $0["items"].arr != nil } }
    private var visWorkouts: [JSON] { ft.workouts.filter { !$0.b("deleted") } }
    private func relDay(_ ts: Double) -> String { Fmt.relDay(ts, now: ft.now()) }
    private static let dtFmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"; return f }()

    // MARK: 训练记录

    func openRecord(_ mode: RecordDraft.Mode, _ w: JSON? = nil, view: Bool = false) {
        guard var d = ft.openDraft(mode, w) else { return }
        let box = SetsBox(d.sets); box.base = d.initStart; box.rec = ft.workouts.first { $0.s("id") == d.id }
        var viewing = view && mode == .edit, saved = false
        var ups = mode == .finish ? ft.rcjUpdates() : [], upOn = Set(ups.indices), upMsg = "", upBusy = false
        let did = "editDialog"
        // 2.20：没点保存就关先问（编辑、补录；结束训练时关掉 = 继续训练）
        var d0 = d, sets0 = box.sets
        let saveNow = { [self] in
            d.sets = box.sets
            saved = true
            // 2.21：多练了计划外的动作，保存后问一句要不要加进计划（选了自由练不问）
            let extra = mode == .finish && d.type == "strength" && FT.splitVal(d.split).k != "free" ? ft.extraPlan() : nil
            let msg = ft.saveDraft(d)
            close(did)
            if !msg.isEmpty { toast(msg) }
            refreshTimer(); refreshPages()
            if mode == .finish { ups = [] }
            if let x = extra {
                extraAsking = true
                Task { [self] in
                    defer { extraAsking = false }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard await ask("把\(x.names.map { "「\($0)」" }.joined())加进「\(x.target)」吗？", text: "这次多练了计划外的动作。加进去以后，按这个计划练时就有它们",
                                    choices: [(v: "add", t: "加进去"), (v: "once", t: "只这次")]) == "add" else { return }
                    ft.setPlan(x.items, at: x.at); refreshTimer(); toast("已加进「\(x.target)」")
                }
            }
        }
        let dirty = { !viewing && mode != .finish && (d != d0 || box.sets != sets0) }
        open(did, onClose: { [self] in if mode == .finish && !saved && ft.active != nil { ft.cancelFinish() } }) { [self] in
            d.sets = box.sets
            if box.early < 0 { d.start = min(d.start, d.initStart + box.early * 1000); box.early = 0; ft.draftStartMoved(&d) } // 2.44 第 1 组改得比记录开始早
            var ns: [MNode] = []
            let type = ft.typeOf(d.type), strength = d.type == "strength"
            if viewing, let w = ft.workouts.first(where: { $0.s("id") == d.id }) {
                let ss = FT.setsOf(w), vol = ft.volume(ss)
                ns.append(NUI.item(ft.recTitle(w),
                                   "\(Fmt.md(d.start)) \(Fmt.hm(d.start)) · \(Fmt.clock(w.d("durationSec")))", ico: type.ico))
                ns.append(NUI.p("时长 \(Fmt.clock(w.d("durationSec")))" + (ss.isEmpty ? "" : " · \(ss.count) 组") + (vol > 0 ? " · 容量 \(Fmt.volAll(vol)) kg" : "")
                                + (w.n("rpe") != nil ? " · RPE \(Int(w.d("rpe")))（\(FT.RPE_LABEL[min(10, max(0, Int(w.d("rpe"))))])）" : "")))
                ns += exSummary(ss)
                if !strength && ft.rcjWriting() { let to = ft.recTo(w); ns += [NUI.h("日常记"), NUI.p(to != nil ? "写成「\(to!.s("name"))」· 强度 \(Fmt.n(to!.d("met")))" : "没有写")] }
                if !w.s("note").isEmpty { ns += [NUI.h("备注"), NUI.p(w.s("note"))] }
                if !ss.isEmpty { ns.append(NUI.btnRow(ui.btn("f.vtpl", "📋 把这次训练存成我的计划") { [self] in saveAsTpl(d, box) })) }
                // 2.20：只是看，往下拉就关（不放「关闭」）；右上「编辑」
                return dialog(did, "训练详情", ns, right: ui.btn("f.edit", "编辑", st: "p") { d.sets = box.sets; d0 = d; sets0 = box.sets; viewing = false })
            }
            if let m = ft.mergeNote(d) { ns.append(MNode(k: "tip", t: "🔗 " + m.title, s: m.text)) } // 2.35 接着今天那次练的
            let en = ft.enabledTypes()
            if !(en.count < 2 && en.contains { $0.id == d.type }) {
                var opts = en.map { (v: $0.id, t: "\($0.ico) \($0.name)") }
                if !opts.contains(where: { $0.v == d.type }) { opts.append((v: d.type, t: "\(type.ico) \(type.name)")) }
                ns.append(NUI.row("运动类型", "", ui.sel("f.type", d.type, opts) { if d.type != $0 { d.to = nil }; d.type = $0 }))
            }
            if !strength && ft.rcjWriting() { // 2.36 这一次写成日常记的哪个动作：练得快些慢些就换一档，只改这一条
                let to = ft.recTo(d.type, d.to), first = d.type != "other" && ft.sportUnset(d.type) && ft.sportTo(d.type) == nil
                let l = FT.recTimes(d.type, box.sets), min = l.isEmpty ? Double(d.durMin) : l.reduce(0) { $0 + $1.d("d") } / 60
                let v = to?.s("name") ?? (d.to == nil && ft.sportUnset(d.type) ? "去选" : "不写")
                ns.append(NUI.row("日常记写成", to != nil ? "强度 \(Fmt.n(to!.d("met"))) · 这次约 \(ft.sportKcal(to!.d("met"), min)) 千卡" : "", ui.btn("f.to", "\(v) ›", st: "l") { [self] in
                    openSportPick(d.type, to, title: "这次\(type.name)写成什么", why: first ? "选好以后都用它。" : "只改这一次。") { [self] pick in
                        if first, let p = pick { ft.setSportTo(d.type, p); toast("\(type.name)以后写成「\(p.s("name"))」") } // 从没选过：顺便当默认
                        if let p = pick { if p.s("name") == ft.sportTo(d.type)?.s("name") { d.to = nil } else { d.to = p } } else { d.to = .some(.null) }
                    }
                }))
            }
            if strength {
                // 2.21「计划 › 细节」：计划点开选（我的周期 / 我存的计划 / 自由练），细节是周期里的一排天
                ns.append(NUI.row("计划", "", ui.btn("f.plan", "\(ft.recPlanName(d.split)) ›", st: "l") { [self] in
                    openRecPlan(d.split) { v in d.split = v } }))
                let days = ft.recDays(d.split)
                if !days.isEmpty {
                    let cur = FT.splitVal(d.split)
                    ns.append(NUI.row("细节", "", ui.seg("f.day", days.map { (id: $0.id, t: $0.name) }, cur.id, chips: true) { [self] v in
                        d.split = "\(ft.recSchemeOf(cur.k)):\(v)" }))
                }
            }
            ns.append(NUI.row("开始时间", "", ui.dt("f.start", Self.dtFmt.string(from: Fmt.date(d.start))) { v in
                if let t = Self.dtFmt.date(from: v) { let ms = Fmt.ms(t); d.start = Self.dtFmt.string(from: Fmt.date(d.initStart)) != v ? ms : d.initStart; ft.draftStartMoved(&d) } })) // 2.44 同一天里改开始：结束不动、时长跟着变
            ns.append(NUI.row("时长", "", ui.num("f.dur", Double(d.durMin), unit: "分钟", min: 1, max: 10080) { v in d.durMin = max(1, Int(v ?? Double(d.initDur))) }))
            if strength {
                if mode == .finish { ns += exSummary(FT.setsOf(["sets": .arr(box.sets)])) }
                else { ns += recEditor(d, box) }
            } else if mode == .edit { // 2.44 编辑有氧记录：列出每一组（几点到几点、用时），点一组改开始和用时
                let cs = box.sets.enumerated().filter { $0.element.obj != nil && $0.element.s("ex").isEmpty && $0.element.has("d") }
                if !cs.isEmpty {
                    ns.append(NUI.h("每一组"))
                    for (k, p) in cs.enumerated() {
                        let x = p.element, e = ft.recEndMs(box.rec, x, start: d.initStart)
                        ns.append(NUI.item("第 \(k + 1) 组", "\(Fmt.hm(e - x.d("d") * 1000))–\(Fmt.hm(e)) · 用时 \(Fmt.dur(Int(x.d("d"))))",
                                           tap: ui.btn("f.cs.\(p.offset)", "改") { [self] in openSetDialog(p.offset, draft: box) }))
                    }
                    ns.append(NUI.p("点某一组可以改开始和用时", "m"))
                }
            }
            ns.append(NUI.row("主观强度（RPE）", "\(d.rpe) · \(FT.RPE_LABEL[d.rpe])", ui.seg("f.rpe", (1...10).map { (id: "\($0)", t: "\($0)") }, "\(d.rpe)", chips: true) { d.rpe = Int($0) ?? 6 }))
            ns.append(NUI.row("备注", "", ui.txt("f.note", d.note, ph: "感觉、状态…", maxLen: 500, multi: true, input: { d.note = $0 }) { d.note = $0 }))
            if !ups.isEmpty {
                ns.append(NUI.h("更新日常记的计划"))
                ns.append(NUI.p("这次每组都超过了计划，下次按新的数练：", "m"))
                for (i, u) in ups.enumerated() {
                    ns.append(NUI.row(u.ex, u.text, ui.tog("f.up.\(i)", upOn.contains(i), dis: upBusy) { on in if on { upOn.insert(i) } else { upOn.remove(i) } }))
                }
                if !upMsg.isEmpty { ns.append(NUI.p(upMsg, upMsg.contains("没更新完") ? "e" : "m")) }
                ns.append(NUI.btnRow(ui.btn("f.upgo", upBusy ? "正在更新…" : upMsg.hasPrefix("已更新") ? "已更新 ✓" : upMsg.isEmpty ? "更新日常记的计划" : "再试一次",
                                            dis: upBusy || upMsg.hasPrefix("已更新")) { [self] in
                    let pick = ups.enumerated().filter { upOn.contains($0.offset) }.map { $0.element }
                    if pick.isEmpty { toast("没有勾选要更新的动作"); return }
                    upBusy = true; refresh()
                    Task {
                        let day = ft.active?["split"].s("day") ?? ""
                        let r = await ft.applyRcjUpdates(pick, day: day)
                        upBusy = false
                        upMsg = r.err.isEmpty ? "已更新 \(r.ok) 个动作，下次按新的数练 ✓" : "\(r.ok > 0 ? "更新了 \(r.ok) 个，" : "")没更新完：\(r.err)"
                        refresh()
                    }
                }))
            }
            if strength && !FT.itemsFromSets(box.sets).isEmpty {
                ns.append(NUI.btnRow(ui.btn("f.tpl", "📋 把这次训练存成我的计划") { [self] in saveAsTpl(d, box) }))
            }
            // 2.20：顶上左「取消」/「继续训练」，右「保存」；删除、不保存丢掉放最底下（红字，点了还会再问）
            switch mode {
            case .finish:
                ns.append(NUI.btnRow(ui.btn("f.del", "不保存，丢掉这次", st: "d") { [self] in
                    Task {
                        guard await ask("丢掉这次训练？", text: ft.draftMergeBase(d) != nil ? "只丢掉这一段，今天早些时候练的不受影响。" : "计时和记的组都不会保存。", ok: "丢掉", danger: true) != nil else { return }
                        saved = true; ft.discardActive(); close(did); refreshTimer()
                    }
                }))
            case .edit:
                ns.append(NUI.btnRow(ui.btn("f.del", "删除这条记录", st: "d") { [self] in
                    Task {
                        guard await ask("删除这条记录？", ok: "删除", danger: true) != nil, let id = d.id else { return }
                        ft.deleteWorkout(id); close(did)
                    }
                }))
            case .new: break
            }
            let title = mode == .finish ? "完成训练 🎉 \(Fmt.clock(Double(d.durMin == d.initDur ? Int(ft.activeMs() / 1000) : d.durMin * 60)))" : mode == .edit ? "编辑记录" : "补录训练"
            let left = mode == .finish ? ui.btn("f.cancel", "继续训练") { [self] in close(did) } : ui.btn("f.cancel", "取消") { [self] in tryClose(did) }
            return dialog(did, title, ns, left: left, right: ui.btn("f.save", "保存", st: "p") { saveNow() },
                          dirty: mode == .finish ? nil : dirty, save: mode == .finish ? nil : saveNow)
        }
    }

    /// 2.35 日常记那天手动加过同名的动作、组数重量又不一样：问一次怎么办（几个动作、几次训练一起定）
    func askSame() async {
        if askingSame { return }
        askingSame = true; defer { askingSame = false }
        while extraAsking || stack.contains(where: { $0.id == "editDialog" || $0.id.hasPrefix("ask") }) { try? await Task.sleep(nanoseconds: 300_000_000) } // 正在填记录、正在问别的：等它
        guard let q = ft.rcjClash(),
              let how = await ask(q.title, text: q.text, cancel: "以后再说", buttons: [(v: "ft", t: "用 FitTime 的", st: "p"), (v: "both", t: "两份都留", st: ""), (v: "keep", t: "日常记的不动", st: "")])
        else { return }
        ft.answerRcjClash(how)
    }

    private func exSummary(_ ss: [JSON]) -> [MNode] {
        guard !ss.isEmpty else { return [] }
        var order: [String] = [], by: [String: [JSON]] = [:]
        for x in ss { if by[x.s("ex")] == nil { order.append(x.s("ex")) }; by[x.s("ex"), default: []].append(x) }
        return [NUI.h("动作")] + order.map { ex in NUI.p("\(ex)　" + by[ex]!.map { ft.recSetText($0) }.joined(separator: "、")) }
            + [NUI.p("共 \(ss.count) 组 · 总容量 \(Fmt.volAll(ft.volume(ss))) kg", "m")]
    }

    /// 补录 / 编辑力量训练：每个动作一行，各组点了能改
    private func recEditor(_ d: RecordDraft, _ box: SetsBox) -> [MNode] {
        var ns: [MNode] = [NUI.h("动作和组")]
        var order: [String] = [], idx: [String: [Int]] = [:]
        for (i, x) in box.sets.enumerated() where x.obj != nil && !x.s("ex").isEmpty {
            if idx[x.s("ex")] == nil { order.append(x.s("ex")) }; idx[x.s("ex"), default: []].append(i)
        }
        // 2.20：删了一个动作，上面一行能撤销（不点保存不算数）
        if let u = box.undo {
            ns.append(NUI.line([MCtl(c: "lbl", r: "", t: "已删掉「\(u.ex)」"), ui.btn("rx.undo", "撤销") { [self] in
                // 2.55 只放回这个动作的组（以前整份换回删的那一刻，之后改的组、加的组都没了）
                if !box.sets.contains(where: { $0.s("ex") == u.ex }) {
                    let first = u.sets.firstIndex { $0.s("ex") == u.ex } ?? box.sets.count
                    box.sets.insert(contentsOf: u.sets.filter { $0.s("ex") == u.ex }, at: min(first, box.sets.count))
                }
                box.undo = nil; refresh() }]))
        }
        for ex in order {
            let ii = idx[ex]!
            // 「删除」（以前是 ✕，看着像关掉）
            ns.append(NUI.item(ex, "\(ii.count) 组", parts: [ui.btn("rx.del.\(ex)", "删除", st: "d") { [self] in
                box.undo = (ex, box.sets); box.sets.removeAll { $0.s("ex") == ex }; refresh() }]))
            // 每组一个一样宽的方块：上面「第 1 组」，下面「自重 × 20」「+10kg × 12」；上重量的没填重量是橙色「? × 10」
            var chips = ii.enumerated().map { n, i -> MCtl in
                let t = ft.recSetText(box.sets[i])
                return ui.btn("rx.s.\(i)", "第 \(n + 1) 组\n\(t)", st: t.hasPrefix("? ") ? "setm" : "set") { [self] in openSetDialog(i, draft: box) }
            }
            chips.append(ui.btn("rx.add.\(ex)", "加一组", st: "setadd") { [self] in
                guard let at = box.sets.lastIndex(where: { $0.s("ex") == ex }) else { return }
                let l = box.sets[at]; box.sets.insert(ft.recSet(ex, l.d("w"), l.d("r")), at: at + 1); refresh()
            })
            for k in stride(from: 0, to: chips.count, by: 3) { ns.append(NUI.line(Array(chips[k..<min(k + 3, chips.count)]))) }
        }
        let ss = FT.setsOf(["sets": .arr(box.sets)])
        ns.append(NUI.p(ss.isEmpty ? "还没有动作：从下面选一个添加" : "共 \(ss.count) 组 · 总容量 \(Fmt.volAll(ft.volume(ss))) kg · 点某一组可以修改或删除", "m"))
        let plan = ft.recPlan(d)
        if ss.isEmpty && !plan.isEmpty {
            let v = FT.splitVal(d.split), name = ft.splitDay(ft.recSchemeOf(v.k), v.id)?.name ?? ft.recPlanName(d.split)
            ns.append(NUI.btnRow(ui.btn("rx.fill", "按「\(name)」的计划填入（\(plan.count) 个动作）") { [self] in
                for it in ft.recPlan(d) { box.sets += ft.recDefaults(it.ex, it) }; refresh() }))
        }
        ns.append(NUI.btnRow(ui.btn("rx.addex", "＋ 添加动作") { [self] in
            openExSearch(title: "添加动作", plan: ft.recPlan(d).map { $0.ex }) { [self] ex in
                if box.sets.contains(where: { $0.s("ex") == ex }) { toast("已经有这个动作了，点「加一组」再加一组"); return }
                box.sets += ft.recDefaults(ex, ft.recPlan(d).first { $0.ex == ex }); refresh()
            }
        }))
        return ns
    }

    private func saveAsTpl(_ d: RecordDraft, _ box: SetsBox) {
        let v = FT.splitVal(d.split), name = ft.splitDay(ft.recSchemeOf(v.k), v.id)?.name ?? ft.recPlanName(d.split)
        openTplEditor(nil, name: "\(name) \(Fmt.md(d.start))", items: FT.itemsFromSets(box.sets))
    }
    /// 2.21 记录里选「计划」：我的周期（含日常记）/ 我存的计划 / 自由练，点一个就选好
    private func openRecPlan(_ v: String, _ pick: @escaping (String) -> Void) {
        let did = "recPlan", cur = ft.recSchemeOf(FT.splitVal(v).k)
        open(did) { [self] in
            @MainActor func row(_ val: String, _ t: String, _ s: String, _ on: Bool) -> MNode {
                NUI.item(t, s, ico: on ? "radio-on" : "radio", tap: ui.btn("rp.\(val)", t) { [self] in
                    var nv = val
                    if nv.hasSuffix(":") && nv != "free:" { // 周期：细节留在原来那天（还在这个周期里的话），不然用它今天轮到的那天
                        let sc = String(nv.dropLast()), days = (Strength.Split.find(ft.splits, sc)?.days ?? []).filter { !$0.rest }, was = FT.splitVal(v).id
                        nv += (days.first { $0.id == was } ?? days.first { $0.id == ft.suggestedDayId(sc) } ?? days.first)?.id ?? ""
                    }
                    pick(nv); close(did); refresh()
                })
            }
            var ns: [MNode] = [NUI.h("我的周期")]
            if Strength.Split.find(ft.splits, "rcj") != nil {
                ns.append(row("rcj:", "日常记", "\((Strength.Split.find(ft.splits, "rcj")?.days ?? []).filter { !$0.rest }.count) 天 · 同步", cur == "rcj"))
            }
            for c in ft.visCycles {
                let id = c.s("id"), n = (Strength.Split.find(ft.splits, id)?.days ?? []).filter { !$0.rest }.count
                ns.append(row("\(id):", c.s("name"), "\(n) 天", cur == id))
            }
            if !visTpls.isEmpty {
                ns.append(NUI.h("我存的计划"))
                for t in visTpls { ns.append(row("tpl:\(t.s("id"))", t.s("name"), "\(t.a("items").count) 个动作", v == "tpl:\(t.s("id"))")) }
            }
            ns.append(NUI.h(""))
            ns.append(row("free:", "不按计划（自由练）", "", v == "free:"))
            return dialog(did, "计划", ns)
        }
    }

    // MARK: 改一组

    /// draft = nil：改这次训练里的组；有：补录 / 编辑记录里的组
    func openSetDialog(_ i: Int, draft: SetsBox?) {
        if draft == nil && ft.viewing() { toast("这次训练在别的设备上进行，这台只能看"); return }
        let laps = draft?.sets ?? ft.active?.a("laps") ?? []
        guard i >= 0, i < laps.count else { return }
        let l = laps[i], ex = l.s("ex")
        let n = ex.isEmpty ? i + 1 : laps[...i].filter { $0.s("ex") == ex }.count
        var w = l.d("w"), r = l.d("r")
        // 2.44 有氧的组也能改时间（以前只有力量的计时动作）：开始（钟点）+ 用时（分、秒）；改开始 = 结束不动、用时跟着变
        let timed = l.obj != nil && l.n("d") != nil
        let base = draft?.base ?? ft.active?.d("startedAt") ?? 0
        let s0 = l.d("t") - l.d("d"), e0 = l.d("t")
        let endMs = draft != nil ? ft.recEndMs(draft!.rec, l, start: base) : l.n("at") ?? (base + e0 * 1000)
        let s0Ms = ((endMs - l.d("d") * 1000) / 1000).rounded() * 1000 // 取整到秒：框里只到秒
        let sv0 = Fmt.hms(s0Ms)
        // 2.45「开始」分成时、分、秒三个数字框（2.44 是一个文字框，看着像文本、点了不弹键盘）
        var hms = sv0.split(separator: ":").map { Double($0) ?? 0 }, dd = l.d("d"), lr = l["lr"].arr?.map { $0.num ?? 0 }
        let sv = { String(format: "%02d:%02d:%02d", Int(hms[0]), Int(hms[1]), Int(hms[2])) }
        let startT = { () -> Double in sv() == sv0 ? s0 : Fmt.nearClock(sv(), s0Ms).map { s0 + (($0 - s0Ms) / 1000).rounded() } ?? s0 }
        let at = { (t: Double) -> String in Fmt.hms(s0Ms + (t - s0) * 1000) }
        let nowT = { [self] () -> Double in draft != nil ? .infinity : (ft.active?.n("setAt") ?? (ft.activeMs() / 1000).rounded()) }
        let did = "setDialog"
        let w0 = w, r0 = r, dd0 = dd, lr0 = lr
        var saveSet: () -> Void = {}
        open(did) { [self] in
            var ns: [MNode] = []
            if !ex.isEmpty {
                let bw = ft.bodyWeight()
                ns.append(NUI.row(ft.isBW(ex) ? "负重 kg" : "重量 kg", "", ui.num("s.w", w > 0 ? w : nil, ph: ft.isBW(ex) ? (bw > 0 ? "自重 \(Fmt.n(bw))" : "自重") : "0", min: 0, max: 1000, dec: true) { w = max(0, $0 ?? 0) }))
                ns.append(NUI.row(ft.isTimed(ex) ? "秒" : "次数", "", ui.num("s.r", r > 0 ? r : nil, min: 1, max: 999) { r = ($0 ?? 0).rounded() }))
            }
            if timed {
                let keepEnd = { let d = max(0, e0 - startT()); if lr != nil { lr![0] = max(0, d - lr![1]) } else { dd = d } }
                ns.append(NUI.line(Self.clockCtls(ui, "s", hms) { k, v in hms[k] = v; keepEnd() }))
                ns.append(NUI.line(Self.earlyBtns(ui, "s") { sec in // 2.45 开始点晚了一两分钟：一下往前调
                    let ms = sv() == sv0 ? s0Ms : Fmt.nearClock(sv(), s0Ms) ?? s0Ms
                    hms = Fmt.hms(ms - sec * 1000).split(separator: ":").map { Double($0) ?? 0 }; keepEnd()
                }))
                if let a = lr, a.count == 2 {
                    ns.append(NUI.row("左边（秒）", "", ui.num("s.l", a[0], min: 0, max: 3600) { lr![0] = max(0, ($0 ?? 0).rounded()) }))
                    ns.append(NUI.row("右边（秒）", "", ui.num("s.rt", a[1], min: 0, max: 3600) { lr![1] = max(0, ($0 ?? 0).rounded()) }))
                } else {
                    let m = (dd / 60).rounded(.down), sec = dd - m * 60
                    ns.append(NUI.line([ui.lbl("用时"),
                                        ui.num("s.dm", m, unit: "分", min: 0, max: 600) { dd = max(0, ($0 ?? 0).rounded()) * 60 + (dd - (dd / 60).rounded(.down) * 60) },
                                        ui.num("s.ds", sec, unit: "秒", min: 0, max: 59) { dd = (dd / 60).rounded(.down) * 60 + min(59, max(0, ($0 ?? 0).rounded())) }]))
                }
                var c = laps
                if let res = FT.spanLap(&c, i, start: startT(), d: dd, lr: lr, nowT: nowT(), keep: true) { // 改完是几点到几点
                    let x = c[i], s = x.d("t") - x.d("d")
                    var t = "\(at(s)) – \(at(x.d("t"))) · 用时 \(Fmt.dur(Int(x.d("d"))))"
                    if res.lo { t += "（开始最早到上一组结束）" } else if res.hi { t += "（结束最晚到\(i + 1 < c.count ? "下一组开始" : "现在")）" }
                    else if s < 0 { t += " · 训练开始提前 \(Fmt.dur(Int(-s)))" }
                    ns.append(NUI.p(t))
                }
                ns.append(NUI.p("开始晚了就把开始往前调：结束不动，用时变长。忘了点「记一组」就改用时", "m"))
            }
            ns.append(NUI.btnRow(ui.btn("s.del", "删除这组", st: "d") { [self] in
                if let b = draft { b.sets.remove(at: i); close(did); refresh(); return }
                if ft.deleteLap(i) { toast("已删除这一组") }
                close(did); refreshTimer()
            }))
            let changedTime = { startT() != s0 || dd != dd0 || lr != lr0 }
            saveSet = { [self] in
                if !ex.isEmpty && r <= 0 { toast("请填写次数"); return }
                if let b = draft {
                    if !ex.isEmpty {
                        let same = { (x: JSON) in x.s("ex") == ex && x.d("w") == l.d("w") && x.d("r") == l.d("r") }
                        let upd = { (x: JSON) -> JSON in var o = x; for (k, v) in self.ft.recSet(ex, w, r).obj! { o[k] = v }; if w > 0 || self.ft.isTimed(ex) { o["bw"] = nil }; return o }
                        for k in stride(from: b.sets.count - 1, to: i, by: -1) where same(b.sets[k]) { b.sets[k] = upd(b.sets[k]) }
                        b.sets[i] = upd(b.sets[i])
                    }
                    if timed && changedTime() {
                        var s = b.sets
                        let old = (sets: b.sets, early: b.early)
                        if let res = spanMsg(&s, i, start: startT(), d: dd, lr: lr, nowT: .infinity, keep: true, at: at) {
                            b.sets = s
                            if res.s < 0 { b.early = min(b.early, res.s) } // 第 1 组早于记录开始：记录的开始跟着提前（结束不动）
                            toast(res.msg, action: "撤销") { [self] in b.sets = old.sets; b.early = old.early; refresh(); toast("已撤销") } // 2.45 记录还没保存：放回去
                        }
                    }
                    close(did); refresh(); return
                }
                let undo = activeUndo()
                if !ex.isEmpty { ft.editLap(i, w: w, r: r) }
                var msg: String? = nil
                if timed && changedTime(), var a = ft.active {
                    var s = a.a("laps")
                    if let res = spanMsg(&s, i, start: startT(), d: dd, lr: lr, nowT: nowT(), keep: false, at: at) {
                        msg = res.msg
                        a["laps"] = .arr(s); ft.active = a; ft.shiftActive(res.shift); ft.resetAlerts(passed: false); ft.saveActive()
                    }
                }
                close(did)
                if let m = msg { toast("已修改：\(m)", action: "撤销", undo) } else { toast("已修改") } // 2.45 改了时间能撤销
                refreshTimer()
            }
            return dialog(did, ex.isEmpty ? "第 \(n) 组" : "\(ex) · 第 \(n) 组", ns,
                          left: ui.btn("s.cancel", "取消") { [self] in tryClose(did) }, right: ui.btn("s.save", "保存", st: "p") { saveSet() },
                          dirty: { w != w0 || r != r0 || dd != dd0 || lr != lr0 || sv() != sv0 }, save: { saveSet() })
        }
    }
    /// 2.44 正在做的这组开始晚了（点「开始第 N 组」晚了）：改这组几点开始的，计时马上按新的开始走。照网页 openSetStart
    func openSetStart() {
        if ft.viewing() { toast("这次训练在别的设备上进行，这台只能看"); return }
        guard let a = ft.active, let sa = a.n("setAt"), a.n("pausedAt") == nil else { return }
        let s0Ms = ((ft.now() - (ft.activeMs() - sa * 1000)) / 1000).rounded() * 1000, sv0 = Fmt.hms(s0Ms)
        var hms = sv0.split(separator: ":").map { Double($0) ?? 0 }
        let sv = { String(format: "%02d:%02d:%02d", Int(hms[0]), Int(hms[1]), Int(hms[2])) }
        let startT = { () -> Double in sv() == sv0 ? sa : Fmt.nearClock(sv(), s0Ms).map { sa + (($0 - s0Ms) / 1000).rounded() } ?? sa }
        let at = { (t: Double) -> String in Fmt.hms(s0Ms + (t - sa) * 1000) }
        let did = "setStartDialog"
        var saveIt: () -> Void = {}
        open(did) { [self] in
            var ns: [MNode] = []
            ns.append(NUI.line(Self.clockCtls(ui, "ss", hms) { k, v in hms[k] = v }))
            ns.append(NUI.line(Self.earlyBtns(ui, "ss") { sec in
                let ms = sv() == sv0 ? s0Ms : Fmt.nearClock(sv(), s0Ms) ?? s0Ms
                hms = Fmt.hms(ms - sec * 1000).split(separator: ":").map { Double($0) ?? 0 }
            }))
            let laps = ft.active?.a("laps") ?? [], prevT = laps.last.map { $0.num ?? $0.d("t") } ?? -.infinity
            let nowS = (ft.activeMs() / 1000).rounded(.down), st = startT(), s = min(max(st, prevT), ft.active?.n("sideAt") ?? nowS)
            var t = "这组已经做了 \(Fmt.dur(Int(max(0, nowS - s))))"
            if prevT > -.infinity { t += " · 组前休息 \(Fmt.dur(Int(max(0, s - prevT))))" } else if s < 0 { t += " · 训练开始提前 \(Fmt.dur(Int(-s)))" }
            if st < prevT { t += "（最早到上一组结束 \(at(prevT))）" }
            ns.append(NUI.p(t))
            ns.append(NUI.p("开始晚了就往前调，最早到上一组结束；第 1 组可以早于训练开始，训练开始跟着提前", "m"))
            saveIt = { [self] in
                let st = startT()
                // 2.45 窗口开着时这组已经记了（别的设备点了「记一组」）：说一声，不悄悄关掉
                if ft.active?.n("setAt") == nil { close(did); toast("这组已经记了，要改去「全部组」里点这一组"); refreshTimer(); return }
                let undo = activeUndo()
                if st != sa, let r = ft.moveSetStart(st) {
                    let s = (ft.active?.d("setAt") ?? sa) - r.shift
                    var parts = [s != sa ? "这组改成 \(at(s)) 开始" : "时间没变"]
                    if r.lo { parts.append("最早只能到上一组结束") }
                    if r.shift > 0 { parts.append("训练开始也提前 \(Fmt.dur(Int(r.shift)))") }
                    toast(parts.joined(separator: "，"), action: "撤销", undo)
                }
                close(did); refreshTimer()
            }
            return dialog(did, "这组几点开始的", ns,
                          left: ui.btn("ss.cancel", "取消") { [self] in tryClose(did) }, right: ui.btn("ss.save", "保存", st: "p") { saveIt() },
                          dirty: { sv() != sv0 }, save: { saveIt() })
        }
    }
    /// 2.45「早 1 分 / 早 2 分 / 早 5 分」：开始往前调这么多秒
    static func earlyBtns(_ ui: NUI, _ p: String, _ f: @escaping (Double) -> Void) -> [MCtl] {
        [(60, "早 1 分"), (120, "早 2 分"), (300, "早 5 分")].map { sec, t in ui.btn("\(p).early\(sec)", t) { f(Double(sec)) } }
    }
    /// 2.45 改时间能撤销：记下改之前的组和开始；撤销时还是这次训练、组数没变才放回去
    func activeUndo() -> () -> Void {
        let snap = ft.active
        return { [self] in
            guard let s = snap, let a = ft.active, abs(a.d("startedAt") - s.d("startedAt")) < 6 * 3_600_000, a.a("laps").count == s.a("laps").count, a.s("id") == s.s("id"), a.has("setAt") == s.has("setAt") else { toast("这次训练已经变了，没法撤销"); return }
            var x = a
            for k in ["laps", "startedAt", "setAt", "sideAt"] { x[k] = s[k] } // 没有的（.null）就删掉
            ft.active = x; ft.resetAlerts(passed: false); ft.saveActive(); refreshTimer(); toast("已撤销")
        }
    }
    /// 2.45「开始」一排：名字 + 时、分、秒三个数字框（和「用时」的分、秒一样的样子）
    static func clockCtls(_ ui: NUI, _ p: String, _ v: [Double], _ f: @escaping (Int, Double) -> Void) -> [MCtl] {
        [ui.lbl("开始"),
         ui.num("\(p).hh", v[0], unit: "时", min: 0, max: 23) { f(0, min(23, max(0, ($0 ?? 0).rounded()))) },
         ui.num("\(p).mi", v[1], unit: "分", min: 0, max: 59) { f(1, min(59, max(0, ($0 ?? 0).rounded()))) },
         ui.num("\(p).se", v[2], unit: "秒", min: 0, max: 59) { f(2, min(59, max(0, ($0 ?? 0).rounded()))) }]
    }
    /// 按窗口里填的改一组的时间；返回提示（改了什么）、训练开始要提前几秒、新的开始（按改之前的第几秒算）
    private func spanMsg(_ laps: inout [JSON], _ i: Int, start: Double, d: Double, lr: [Double]?, nowT: Double, keep: Bool, at: (Double) -> String) -> (msg: String, shift: Double, s: Double)? {
        let l = laps[i], was = (s: l.d("t") - l.d("d"), d: l.d("d"), t: l.d("t"))
        let hasNext = i + 1 < laps.count, nextRb = hasNext ? laps[i + 1].n("rb") : nil
        guard let r = FT.spanLap(&laps, i, start: start, d: d, lr: lr, nowT: nowT, keep: keep) else { return nil }
        let x = laps[i], s = x.d("t") - x.d("d") - r.shift
        var parts: [String] = []
        if s != was.s { parts.append("开始 \(at(was.s)) → \(at(s))") }
        if x.d("d") != was.d { parts.append("用时 \(Fmt.dur(Int(was.d))) → \(Fmt.dur(Int(x.d("d"))))") }
        if r.lo { parts.append("开始最早只能到上一组结束") }
        if r.hi { parts.append("结束不能晚于\(hasNext ? "下一组开始" : "现在")") }
        if r.shift > 0 { parts.append("训练开始也提前 \(Fmt.dur(Int(r.shift)))") }
        if hasNext, let nr = laps[i + 1].n("rb"), let w = nextRb, nr != w { parts.append("下一组的组前休息 \(Fmt.dur(Int(w))) → \(Fmt.dur(Int(nr)))") }
        else if !hasNext && !keep && nowT.isFinite && x.d("t") - r.shift != was.t { parts.append("之后的休息从这组结束算：\(Fmt.dur(Int(max(0, (nowT - x.d("t") + r.shift).rounded()))))") }
        return (parts.isEmpty ? "时间没变：和前后的组挨着了" : parts.joined(separator: "，"), r.shift, s)
    }

    // MARK: 计划里的一个动作（组数、次数、默认重量、组间休息、换动作休息）

    func openItemDialog(_ item: PItem, only: String? = nil, isNew: Bool = false, onSave: @escaping (PItem, Double?) -> Void, onDelete: (() -> Void)? = nil) {
        var it = item
        if (it.w ?? 0) <= 0 { it.w = nil }
        if (it.rest ?? 0) <= 0 { it.rest = nil }
        if (it.next ?? 0) <= 0 { it.next = nil }
        // 2.34 练法（照网页 1.37.0）：固定 / 次数区间 / 多组同重；窗里显示练到的重量和休息，不是当初填的
        let p0 = item.prog, g0 = ft.localGoal(item), progOk = !ft.isTimed(item.ex) && only == nil
        var k = p0 != nil && !ft.isTimed(item.ex) ? p0!.s("k") : "fix", hi = Int(p0?.n("hi") ?? Double(item.reps + 4)), dec = Int(p0?.n("dec") ?? 5)
        var mn = Int(p0?.n("min") ?? 30), inc = p0?.n("inc") ?? ft.increment(item.ex), more = false
        if !["fix", "same", "range"].contains(k) { k = "fix" }
        if let w = g0?.kg, w > 0 { it.w = w }
        if let r = g0?.rest, r > 0 { it.rest = r }
        it.prog = Optional<JSON>.none
        let origW = it.w ?? 0, it0 = it, snap0 = (k, hi, dec, mn, inc)
        let same0 = { it == it0 && k == snap0.0 && hi == snap0.1 && dec == snap0.2 && mn == snap0.3 && inc == snap0.4 }
        let did = "itemDialog"
        let saveItem = { [self] in
            if same0() && !isNew { close(did); onSave(item, nil); return } // 没改：原样留着（练到哪了不从今天重新算）
            var out = it
            if progOk && k == "range" {
                if hi <= out.reps { toast("最多次数要比最少次数大"); return }
                out.prog = ["k": "range", "from": .str(Fmt.dayKey(ft.now())), "hi": JSON(hi), "inc": .num(inc)]
            } else if progOk && k == "same" {
                out.prog = ["k": "same", "from": .str(Fmt.dayKey(ft.now())), "dec": JSON(dec), "min": JSON(mn), "inc": .num(inc)]
                if out.rest == nil { out.rest = 60 }
            } else if only != nil { out.prog = item.prog } // 只改换动作休息：练法原样
            let nw = (out.w ?? 0) != origW ? (out.w ?? 0) : nil
            close(did); onSave(out, nw)
        }
        let usePreset = { [self] (name: String) in
            guard let x = FT.PROG_SAME.first(where: { $0.name == name }) else { return }
            it.sets = x.sets; it.reps = x.reps; it.rest = x.rest; dec = x.dec; mn = x.min
            let w = ft.startKg(it.ex, x.sets, x.reps, light: name != "5×5"); if w > 0 { it.w = w }
        }
        open(did) { [self] in
            let st = ft.isTimed(it.ex), inc0 = ft.increment(it.ex), sug = ft.suggestRest(it.ex, it.reps), bw = ft.isBW(it.ex)
            let ref = [ft.exStats(it.ex).last.map { ft.loadW($0) } ?? 0, ft.progression(it.ex)?.w ?? 0].filter { $0 > 0 }
            let base = it.w ?? ref.first ?? 0
            let autoW = ft.settings.s("fillMode") == "plan" ? ref.first ?? 0 : (ft.progression(it.ex)?.w ?? ref.first ?? 0)
            let r2 = { (x: Double) in (x * 100).rounded() / 100 }
            let ws: [Double] = base > 0 ? Array(Set((ref + [base - 2 * inc0, base - inc0, base, base + inc0, base + 2 * inc0]).filter { $0 > 0 }.map(r2))).sorted()
                : (bw ? [5, 10, 15, 20] : [5, 10, 15, 20, 30, 40, 50, 60])
            var ns: [MNode] = []
            @MainActor func group(_ k: String, _ label: String, _ unit: String, _ v: Double?, ph: String, lo: Double, hi: Double, dec: Bool = false, chips: [(Double, String)], hint: String, set: @escaping (Double?) -> Void) {
                ns.append(NUI.row(label, hint, ui.num("i.\(k)", v, unit: unit, ph: ph, min: lo, max: hi, dec: dec) { set($0.map { min(hi, max(lo, $0)) }) }))
                let cur = v ?? 0
                ns.append(NUI.row("", "", ui.seg("i.\(k).c", chips.map { (id: JSON.fmt($0.0), t: $0.1) }, JSON.fmt(cur), chips: true) { s in set(Double(s).flatMap { $0 > 0 ? $0 : nil }) }))
            }
            if progOk {
                ns.append(NUI.row("练法", "", ui.seg("i.kind", FT.PROG_KINDS.map { (id: $0.0, t: $0.1) }, k) { [self] v in
                    guard v != k else { return }
                    k = v
                    if k == "same" { usePreset("8×8") }
                    else if k == "range" {
                        if it.sets > 5 { it.sets = 3 }
                        if it.reps < 5 || it.reps > 20 { it.reps = 8 }
                        hi = it.reps + 4
                        if (it.w ?? 0) <= 0 { let w = ft.startKg(it.ex, it.sets, it.reps); it.w = w > 0 ? w : nil }
                    }
                    refresh()
                }))
                if k == "same" {
                    let cur = FT.PROG_SAME.first { $0.sets == it.sets && $0.reps == it.reps }?.name ?? ""
                    ns.append(NUI.row("常用组合", "", ui.seg("i.preset", FT.PROG_SAME.map { (id: $0.name, t: $0.name) }, cur, chips: true) { [self] v in usePreset(v); refresh() }))
                }
                if k == "fix" { ns.append(NUI.p("每次都照这里的组数、次数练；加不加量看设置里的「没设练法的动作怎么加量」", "m")) }
                else {
                    let lad = ft.progLadder(ex: it.ex, k: k, reps: it.reps, hi: hi, w: it.w ?? 0, rest: it.rest ?? 0, dec: dec, min: mn, inc: inc).map { s -> String in
                        switch s { case .arrow(let a): return a; case .box(let a, let b, _): return "\(a) \(b)" }
                    }
                    ns.append(NUI.p("接下来会这样：" + lad.joined(separator: " "), "m"))
                }
            }
            if only == nil {
                group("sets", "组数", "组", Double(it.sets), ph: "", lo: 1, hi: 20, chips: [1, 2, 3, 4, 5, 6, 8, 10].map { (Double($0), "\($0)") }, hint: "") { v in if let v = v, v >= 1 { it.sets = Int(v.rounded()) } }
                group("reps", st ? "每组秒数" : k == "range" && progOk ? "每组最少次数" : "每组次数", st ? "秒" : "次", Double(it.reps), ph: "", lo: 1, hi: 999,
                      chips: (st ? [10, 15, 20, 30, 45, 60, 90, 120, 180] : [1, 3, 5, 6, 8, 10, 12, 15, 20, 25, 30]).map { (Double($0), "\($0)") }, hint: "") { v in if let v = v, v >= 1 { it.reps = Int(v.rounded()) } }
                if progOk && k == "range" {
                    group("hi", "最多次数", "次", Double(hi), ph: "", lo: 1, hi: 100, chips: [8, 10, 12, 15, 20].map { (Double($0), "\($0)") },
                          hint: "每组都做到这么多次，下次加重量、从最少次数重新练起") { v in if let v = v, v >= 1 { hi = Int(v.rounded()) } }
                }
                group("w", bw ? "默认负重" : "默认重量", "kg", it.w, ph: autoW > 0 ? Fmt.n(r2(autoW)) : bw ? "自重" : "不设", lo: 0, hi: 999, dec: true,
                      chips: [(0, bw ? "自重" : "不设")] + ws.map { ($0, Fmt.n($0)) },
                      hint: bw ? "自重动作不填就是自重，加负重（负重背心、腰挂片）才填" : "设了就一定按这个重量填（加重建议只提示，点「用这个」才用）；不设就按加重建议 / 上次的重量" + (autoW > 0 ? "（灰色的 \(Fmt.n(r2(autoW))) kg）" : "")) { v in it.w = (v ?? 0) > 0 ? r2(v!) : nil }
                group("rest", "组间休息", "秒", it.rest.map(Double.init), ph: "\(sug)", lo: 0, hi: 600,
                      chips: [(0, "建议 \(Fmt.rest(sug))")] + [30, 45, 60, 90, 120, 150, 180, 240, 300].map { (Double($0), Fmt.rest($0)) }, hint: "不设就用建议的 \(Fmt.rest(sug))（灰色的数字）") { v in it.rest = (v ?? 0) > 0 ? max(10, Int(v!.rounded())) : nil }
            }
            group("next", only != nil ? "休息" : "换动作休息", "秒", it.next.map(Double.init), ph: "\(ft.itemRest(it))", lo: 0, hi: 900,
                  chips: [(0, "同组间")] + [60, 90, 120, 150, 180, 240, 300].map { (Double($0), Fmt.rest($0)) },
                  hint: only != nil ? "拆装哑铃、搬器械要久一点就设长些；不设就和组间休息一样（灰色的数字）" : "最后一组做完、换下一个动作前休息多久（拆装哑铃、搬器械）；不设就和组间休息一样（灰色的数字）") { v in it.next = (v ?? 0) > 0 ? max(10, Int(v!.rounded())) : nil }
            if progOk && k != "fix" { // 做满以后：平时收着
                ns.append(NUI.btnRow(ui.btn("i.more", "做满以后：\(FT.progMoreText(k: k, dec: dec, min: mn, inc: inc)) \(more ? "⌃" : "›")", st: "l") { [self] in more.toggle(); refresh() }))
                if more {
                    if k == "same" {
                        group("dec", "每次减休息", "秒", Double(dec), ph: "0", lo: 0, hi: 60, chips: [0, 5, 10, 15].map { (Double($0), "\($0)") }, hint: "") { v in dec = Int((v ?? 0).rounded()) }
                        group("min", "减到", "秒", Double(mn), ph: "", lo: 10, hi: 600, chips: [30, 45, 60, 90].map { (Double($0), "\($0)") }, hint: "") { v in if let v = v { mn = Int(v.rounded()) } }
                    }
                    group("inc", "每次加重", "kg", inc, ph: "", lo: 0.25, hi: 50, dec: true, chips: [1, 2, 2.5, 5].map { ($0, Fmt.n($0)) }, hint: "") { v in if let v = v { inc = r2(v) } }
                }
            }
            let pn = ft.partnerN()
            ns.append(NUI.p(only != nil ? "做完最后一组，休息 \(Fmt.rest(ft.gapSec(it))) 再换下一个动作" + (pn > 1 ? "（\(pn) 人轮流至少 \(Fmt.rest(ft.partnerWait(it)))）" : "")
                            : "这个动作预计 \(Fmt.est(Double(ft.estSec([it]))))（每组约 \(ft.setWorkSec(it)) 秒 + 组间休息" + (pn > 1 ? "，\(pn) 人轮流至少等 \(Fmt.rest(ft.partnerWait(it)))" : "")
                              + ((it.next ?? 0) > 0 ? "；做完再休息 \(Fmt.rest(ft.gapSec(it))) 换下一个" : "") + "）", "m"))
            if let del = onDelete, only == nil {
                ns.append(NUI.btnRow(ui.btn("i.del", "从计划里删掉", st: "d") { [self] in close(did); del() }))
            }
            return dialog(did, only != nil ? "「\(it.ex)」做完，换下一个前休息" : it.ex, ns,
                          left: ui.btn("i.cancel", "取消") { [self] in tryClose(did) }, right: ui.btn("i.save", isNew ? "加入计划" : "好", st: "p") { saveItem() }, // 2.21：只改编辑窗里的草稿，所以叫「好」
                          dirty: { isNew || !same0() }, save: saveItem)
        }
    }

    // MARK: 今天练什么

    /// 2.20「今天的计划」：当前周期的每一天（休息日不能选）+ 我存的计划，单选；点一行先选中、展开看它的动作，底下「练『xx』」才生效。
    /// 只是选的面板：不放「取消」（往下拉就关）
    func openPick() {
        let did = "pickDialog"
        var sel: (t: String, id: String)? = ft.curTpl().map { ("tpl", $0.s("id")) } ?? (ft.restMode() ? nil : ("day", ft.currentDayId()))
        open(did) { [self] in
            var ns: [MNode] = []
            let scheme = ft.currentScheme(), cy = ft.cycleById(scheme), sug = ft.suggestedDayId(scheme), active = ft.active != nil
            let sp = Strength.Split.find(ft.splits, scheme)
            let lastOf = { [self] (id: String) -> String in
                let w = visWorkouts.filter { $0.s("type") == "strength" && ft.ofScheme($0, scheme) && $0["split"].s("day") == id && !$0.b("tplName") }.max { $0.d("startedAt") < $1.d("startedAt") }
                return w.map { "上次 \(relDay($0.d("startedAt")))" } ?? ""
            }
            let preview = { [self] (items: [PItem], key: String) -> [MNode] in
                if items.isEmpty { return [NUI.p("还没有动作", "m")] }
                return items.prefix(5).map { NUI.p("　\($0.ex)　\(ft.itemTarget($0, ft.goalOf($0.ex, key)))", "m") } + (items.count > 5 ? [NUI.p("　还有 \(items.count - 5) 个…", "m")] : [])
            }
            let radio = { [self] (t: String, id: String, title: String, sub: String, items: [PItem]?, dis: Bool) -> [MNode] in
                let on = sel?.t == t && sel?.id == id
                var out = [NUI.item(title, sub, ico: dis ? "radio-dis" : on ? "radio-on" : "radio",
                                    tap: dis ? nil : ui.btn("pk.\(t).\(id)", title) { sel = (t, id); refresh() })]
                if on, let it = items { out += preview(it, t == "day" ? "\(scheme):\(id)" : "") }
                return out
            }
            var dayRows: [MNode] = []
            for (i, d) in (sp?.days ?? []).enumerated() {
                if d.rest { dayRows += radio("day", d.id, "休息", cy != nil ? "第 \(i + 1) 天" : "", nil, true); continue }
                let items = ft.getPlan("\(scheme):\(d.id)")
                let badge = d.id == sug && !active && ft.curTpl() == nil ? " · 轮到" : ""
                dayRows += radio("day", d.id, d.name + badge, [cy != nil ? "第 \(i + 1) 天" : "", "\(items.count) 个动作", lastOf(d.id)].filter { !$0.isEmpty }.joined(separator: " · "), items, false)
            }
            let headT = scheme == "rcj" ? "日常记的计划" : cy != nil ? "当前周期 · \(cy!.s("name"))" : sp?.name ?? ""
            var hb = MCtl(c: "btns"); hb.b = [ui.btn("pk.cycle", "换周期 ›") { [self] in openCycPick() }]
            let head: [MNode] = [active ? NUI.h(headT) : NUI.row(headT, "", hb)]
            let days = head + (dayRows.isEmpty ? [NUI.p("这个周期还没有训练日", "m")] : dayRows)
            var tplBox: [MNode] = [NUI.h("我存的计划")]
            let tpls = visTpls.sorted { $0.s("name").localizedCompare($1.s("name")) == .orderedAscending }
            if tpls.isEmpty { tplBox.append(NUI.p("还没有。可以在 设置 →「周期和我存的计划」里新建，或者把这次练的存起来", "m")) }
            for t in tpls {
                let items = t.a("items").map(PItem.init)
                tplBox += radio("tpl", t.s("id"), "📋 \(t.s("name"))", "\(items.count) 个动作 · 约 \(Fmt.est(Double(ft.estSec(items))))", items, false)
            }
            // 现在选着的是我存的计划：放上面
            ns += ft.curTpl() != nil ? tplBox + [NUI.h("")] + days : days + tplBox
            ns.append(NUI.btnRow(ui.btn("pk.manage", "管理周期和我存的计划 ›") { [self] in close(did); go("settings", sec: "cycles") }))
            let selName = sel.flatMap { s in s.t == "tpl" ? ft.templates.first { $0.s("id") == s.id }?.s("name") : ft.splitDay(scheme, s.id)?.name } ?? ""
            ns.append(NUI.btnRow(ui.btn("pk.ok", selName.isEmpty ? "练" : "练「\(selName)」", st: "p", dis: selName.isEmpty) { [self] in
                guard let s = sel else { return }
                close(did)
                if s.t == "tpl" { if ft.curTpl()?.s("id") != s.id { useTpl(s.id) }; return }
                flushPending()
                if ft.curTpl() != nil { useTpl(nil, quiet: true) }
                let sug = ft.suggestedDayId()
                if ft.active != nil { if ft.active?["split"].s("day") != s.id || ft.active?.has("tpl") == true { _ = ft.pickDay(s.id) } }
                else if s.id == sug { ft.pickedDay = nil; ft.savePick(); ft.curExPicked = false; ft.changed(sync: false) }
                else { _ = ft.pickDay(s.id) }
                toast("今天练：\(ft.splitDay(ft.currentScheme(), s.id)?.name ?? "")")
                refreshTimer()
            }))
            return dialog(did, "今天的计划", ns)
        }
    }

    /// 换周期：我的周期（日常记同步的也在这）+ 样板（选了先复制成我的周期）
    func openCycPick() {
        let did = "cycDialog"
        var sel = ft.currentScheme()
        open(did) { [self] in
            var ns: [MNode] = [NUI.h("我的周期")]
            let cur = ft.currentScheme()
            let row = { [self] (id: String, title: String, sub: String) -> MNode in
                NUI.item(title, sub, ico: sel == id ? "radio-on" : "radio", tap: ui.btn("cy.\(id)", title) { sel = id; refresh() })
            }
            for c in ft.visCycles {
                let days = c.a("days"), nr = days.filter { $0.b("rest") }.count, p = ft.cycleToday(c)
                ns.append(row(c.s("id"), c.s("name") + (c.s("id") == cur ? " · 当前" : ""),
                              "\(days.count) 天" + (nr > 0 ? "（含 \(nr) 天休息）" : "") + (p >= 0 && c.s("id") == cur ? " · 轮到第 \(p + 1) 天" : "")))
            }
            if let r = Strength.Split.find(ft.splits, "rcj") { ns.append(row("rcj", r.name + " · 同步", "由日常记排，按它的进度轮")) }
            if ft.visCycles.isEmpty && Strength.Split.find(ft.splits, "rcj") == nil { ns.append(NUI.p("还没有", "m")) }
            ns.append(NUI.h("样板（复制后才能改）"))
            for id in FT.SAMPLE_IDS { if let sp = Strength.split(id) { ns.append(row(id, sp.name, "\(sp.days.count) 天 · 选了先复制一份")) } }
            let n = Strength.Split.find(ft.splits, sel)?.name ?? ""
            ns.append(NUI.btnRow(ui.btn("cy.ok", FT.SAMPLE_IDS.contains(sel) ? "复制「\(n)」并用它" : "用「\(sel == "rcj" ? "日常记的计划" : n)」", st: "p") { [self] in
                var id = sel
                close(did)
                guard ft.active == nil else { return }
                if FT.SAMPLE_IDS.contains(id) {
                    let c = ft.copyCycle(sample: id, name: FT.SAMPLE_SHORT[id] ?? id); id = c.s("id")
                    toast("已复制成我的周期「\(c.s("name"))」，在「周期和我存的计划」里可以改")
                }
                if id != ft.currentScheme() || ft.curTpl() != nil { if ft.curTpl() != nil { useTpl(nil, quiet: true) }; ft.setCurScheme(id) }
                refreshTimer(); refresh()
            }))
            return dialog(did, "换周期", ns)
        }
    }

    func useTpl(_ id: String?, quiet: Bool = false) {
        flushPending()
        let t = id.flatMap { i in visTpls.first { $0.s("id") == i } }
        if var a = ft.active {
            a["tpl"] = t.map { .str($0.s("id")) } ?? .null; a["curEx"] = nil
            ft.active = a; ft.refreshCarry()
        } else {
            ft.pickedTpl = t?.s("id") // 1.36.0：不再顺便换周期 / 训练日
            ft.savePick()
        }
        ft.curExPicked = false
        ft.syncCurEx()
        if ft.active != nil { ft.active?["curEx"] = .str(ft.curEx); ft.saveActive() }
        ft.changed(sync: false)
        if !quiet { toast(t != nil ? "今天练：\(t!.s("name"))" : "已改回周期里的计划") }
        refreshTimer()
    }

    // MARK: 搜动作

    /// plan：计划里的动作（标「计划里」）；exclude：不列出来的（2.21：这次多练不列计划里的、往名单里加不列已经在的）；onPick：选了哪个
    func openExSearch(title: String, plan: [String], cur: String = "", showPlan: Bool = false, training: Bool = false, exclude: Set<String> = [], onPick: @escaping (String) -> Void) {
        var q = ""
        let did = "exPickDialog"
        open(did) { [self] in
            var ns: [MNode] = []
            // 2.21：搜索框放在顶上的系统搜索栏里（以前在列表第一行，打字时列表一刷新它就被重建、键盘收起）
            let search = ui.txt("x.q", q, ph: "搜动作或部位，比如：卧推、背", input: { q = $0; self.refresh() }) { q = $0; self.refresh() }
            let map = ft.exMuscleMap()
            // 2.20 训练中（「先练别的」）：计划里的写进度「2 / 4 组」，正在练的写「正在练」
            let items = ft.getPlan()
            let tag = { [self] (ex: String) -> String in
                if training && ex == cur { return "正在练" }
                if training, let p = items.first(where: { $0.ex == ex }) { return "\(min(ft.doneSets(ex), p.sets)) / \(p.sets) 组" }
                return plan.contains(ex) ? "计划里" : ""
            }
            let row = { [self] (ex: String) -> MNode in
                NUI.item(ex, tag(ex), ico: ex == cur ? "cur" : training && items.contains(where: { $0.ex == ex && ft.doneSets(ex) >= $0.sets }) ? "done" : "none", tap: ui.btn("x.e.\(ex)", ex) { [self] in close(did); onPick(ex) })
            }
            let key = q.lowercased().replacingOccurrences(of: " ", with: "")
            if !key.isEmpty {
                var all: [String] = []
                for e in plan + Strength.muscles.flatMap({ ft.exercisesFor($0.id) }) where !all.contains(e) { all.append(e) }
                let hit = all.filter { !exclude.contains($0) && ($0.lowercased().replacingOccurrences(of: " ", with: "").contains(key) || (Strength.muscleName[map[$0] ?? ""] ?? "").contains(key)) }
                if hit.isEmpty { ns.append(NUI.p("没找到「\(q)」，可以点下面「＋ 自定义动作」加一个", "m")) }
                else { ns.append(NUI.h("找到 \(hit.count) 个")); ns += hit.map(row) }
            } else {
                let sch = ft.currentScheme()
                let day = ft.splitDay(sch, ft.currentDayId()) ?? Strength.Split.find(ft.splits, sch)?.days.first
                var recent: [String] = []
                for w in visWorkouts.sorted(by: { $0.d("startedAt") > $1.d("startedAt") }) {
                    for x in FT.setsOf(w) where !recent.contains(x.s("ex")) { recent.append(x.s("ex")) }
                    if recent.count >= 8 { break }
                }
                if training {
                    // 先列计划里还没练完的，练完的放后面，再往下才是计划外的
                    let left = items.filter { ft.doneSets($0.ex) < $0.sets }.map { $0.ex }, fin = items.filter { ft.doneSets($0.ex) >= $0.sets }.map { $0.ex }
                    if !left.isEmpty { ns.append(NUI.h("计划里还没练完的")); ns += left.map(row) }
                    if !fin.isEmpty { ns.append(NUI.h("练完了的")); ns += fin.map(row) }
                    ns.append(NUI.p("计划外的动作：上面搜，或从下面选", "m"))
                } else if showPlan && !plan.isEmpty { ns.append(NUI.h("计划里")); ns += plan.map(row) }
                let rc = recent.filter { ((showPlan && !training) || !plan.contains($0)) && !exclude.contains($0) }
                if !rc.isEmpty { ns.append(NUI.h("最近练过")); ns += rc.map(row) }
                let dm = day?.muscles ?? []
                for m in dm {
                    let l = ft.exercisesFor(m).filter { (!training || !plan.contains($0)) && !exclude.contains($0) }
                    if !l.isEmpty { ns.append(NUI.h("今天的部位 · \(Strength.muscleName[m] ?? m)")); ns += l.map(row) }
                }
                for m in Strength.muscles where !dm.contains(m.id) {
                    let l = ft.exercisesFor(m.id).filter { !exclude.contains($0) }
                    if !l.isEmpty { ns.append(NUI.h(m.name)); ns += l.map(row) }
                }
            }
            // 2.20：不放「关闭」（往下拉就关）
            ns.append(NUI.btnRow(ui.btn("x.custom", "＋ 自定义动作") { [self] in
                Task {
                    guard let name = await addCustomExAsk(q) else { return }
                    close(did); onPick(name)
                }
            }))
            return dialog(did, title, ns, search: search)
        }
    }

    /// 自定义动作：名字 → 部位（2.21 起不问记法：要算自重 / 计时，到设置 →「动作」的名单里加），存进同步的偏好。返回名字（取消 = nil）
    func addCustomExAsk(_ q: String = "") async -> String? {
        guard let raw = await ask("自定义动作", ok: "下一步", input: (q, "动作名称，例如：史密斯深蹲")) else { return nil }
        let name = String(raw.trimmingCharacters(in: .whitespaces).prefix(30)); if name.isEmpty { return nil }
        if ft.exMuscleMap()[name] != nil { return name }
        guard let mu = await ask("「\(name)」属于哪个部位？", choices: Strength.muscles.map { (v: $0.id, t: $0.name) }) else { return nil }
        ft.addCustomEx(name, muscle: mu)
        return name
    }

    // MARK: 我存的计划（2.20：列表在设置 →「周期和我存的计划」）

    func openTplList() { go("settings", sec: "cycles") }

    /// 编辑我存的计划；day 不为空 = 编辑周期草稿里的一天（保存写回草稿，底部「存成我的计划」）
    /// 2.21：计时页「编辑…」也用它（day 模式 + note 写清改的是谁；日常记那天 fixedName、reset「恢复为日常记的」）
    func openTplEditor(_ t: JSON?, name: String = "", items: [PItem] = [], split: (String, String)? = nil,
                       day: (title: String, save: (String, [PItem]) -> Void)? = nil,
                       note: String = "", fixedName: Bool = false, reset: (title: String, items: [PItem])? = nil, title: String? = nil, asTpl: Bool = true) {
        var nm = t?.s("name") ?? name
        var list = t.map { $0.a("items").map(PItem.init) } ?? items
        let nm0 = nm, list0 = list.map { $0.json }
        // 改了今天计划里的默认重量：手动改过的那个记忆作废，输入框按新的填（同网页 1.35.69）
        let w0 = Dictionary(list.map { ($0.ex, $0.w ?? 0) }, uniquingKeysWith: { a, _ in a })
        let forgetW = { [self] in
            guard !note.isEmpty || (t != nil && t?.s("id") == ft.curTpl()?.s("id")) else { return }
            for it in list where (it.w ?? 0) != (w0[it.ex] ?? 0) { ft.forgetTyped(it.ex) }
        }
        let did = "tplEditDialog"
        let dirty = { nm != nm0 || list.map { $0.json } != list0 }
        let saveNow = { [self] in
            let n = String(nm.trimmingCharacters(in: .whitespaces).prefix(40))
            if n.isEmpty { toast(day != nil ? "给这一天起个名字" : "先给计划起个名字"); return }
            if let d = day { if !note.isEmpty && list.isEmpty { toast("计划里至少要有一个动作"); return }; forgetW(); d.save(n, list); close(did); return } // note 有 = 计时页「编辑…」
            if list.isEmpty { toast("计划里至少要有一个动作"); return }
            forgetW()
            let items = JSON.arr(list.map { $0.json })
            if let id = t?.s("id"), ft.templates.contains(where: { $0.s("id") == id }) {
                ft.updateTpl(id, ["name": .str(n), "items": items])
            } else {
                ft.templates.append(["id": .str(FT.uid()), "name": .str(n), "items": items, "createdAt": .num(ft.now()), "updatedAt": .num(ft.now())])
                ft.persistTemplates()
            }
            ft.registerTplStatics()
            close(did); toast("计划「\(n)」已保存"); refreshTimer()
        }
        open(did) { [self] in
            var ns: [MNode] = []
            if !note.isEmpty { ns.append(NUI.p(note, "m")) }
            if !fixedName { ns.append(NUI.row("名字", "", ui.txt("te.name", nm, ph: day != nil ? "比如：推" : "比如：周末胸背", maxLen: 40, input: { nm = $0 }) { nm = $0 })) }
            ns.append(NUI.h("动作"))
            if list.isEmpty { ns.append(NUI.p("还没有动作，点下面「＋ 加动作」", "m")) }
            for (i, it) in list.enumerated() {
                let then = ft.progThen(it) // 2.34 练法：做满以后怎么办
                ns.append(NUI.item(it.ex, "\(ft.itemSum(it)) · 休息 \(Fmt.rest(ft.itemRest(it)))\(ft.planRest(it) > 0 ? "" : "（建议）")" + (then.isEmpty ? "" : "\n\(then)"),
                                   ico: "under",
                                   tap: ui.btn("te.e.\(i)", it.ex) { [self] in
                                       openItemDialog(list[i], onSave: { [self] n, _ in list[i] = n; refresh() }, onDelete: { [self] in list.remove(at: i); refresh() }) },
                                   parts: [ui.btn("te.up.\(i)", "↑", dis: i == 0) { [self] in list.swapAt(i - 1, i); refresh() },
                                           ui.btn("te.del.\(i)", "删除", st: "d") { [self] in list.remove(at: i); refresh() }]))
            }
            if !list.isEmpty { ns.append(NUI.p("点动作修改练法、组数、次数、重量和组间休息 · \(ft.planEstText(list))", "m")) }
            ns.append(NUI.btnRow(ui.btn("te.add", "＋ 加动作") { [self] in
                openExSearch(title: "往计划里加动作", plan: list.map { $0.ex }) { [self] ex in
                    if list.contains(where: { $0.ex == ex }) { toast("计划里已经有这个动作"); return }
                    let last = ft.exStats(ex).last
                    list.append(PItem(ex: ex, sets: 3, reps: Int(last?.n("r") ?? (ft.isTimed(ex) ? 60 : 10)), w: (last?.d("w") ?? 0) > 0 ? last!.d("w") : nil))
                    refresh()
                }
            }))
            if list.contains(where: { !ft.isTimed($0.ex) }) { // 2.34 整个计划一次设练法（照网页 progAll）
                ns.append(NUI.btnRow(ui.btn("te.prog", "练法…") { [self] in
                    Task {
                        guard let v = await ask("这个计划的动作都用哪种练法？", text: "计时的动作（平板支撑这类）不变。改完还能点开单个动作再调。",
                                                choices: [("range", "次数区间（最多次数 = 现在的 + 4）"), ("same", "做满就加重（组数、次数不变）"), ("fix", "都改回固定")]) else { return }
                        let from = JSON.str(Fmt.dayKey(ft.now()))
                        list = list.map { it in
                            if ft.isTimed(it.ex) { return it }
                            var o = it
                            o.prog = Optional<JSON>.none // 都改回固定
                            if v == "range" { o.prog = ["k": "range", "from": from, "hi": JSON(min(100, it.reps + 4)), "inc": .num(ft.increment(it.ex))] }
                            if v == "same" { o.prog = ["k": "same", "from": from, "dec": 0, "min": 30, "inc": .num(ft.increment(it.ex))] }
                            return o
                        }
                        refresh(); toast("已改好 \(list.filter { !ft.isTimed($0.ex) }.count) 个动作，点「保存」才算")
                    }
                }))
            }
            if let r = reset { // 只改草稿，点「保存」才算
                ns.append(NUI.btnRow(ui.btn("te.reset", r.title, st: "l") { [self] in list = r.items; toast("已换回默认的动作，点「保存」才算"); refresh() }))
            }
            if day != nil && asTpl {
                // 周期里的一天：按现在的样子另存一份我存的计划
                ns.append(NUI.btnRow(ui.btn("te.astpl", "存成我的计划", st: "l") { [self] in
                    if list.isEmpty { toast("还没有动作"); return }
                    let n = String(nm.trimmingCharacters(in: .whitespaces).prefix(40))
                    ft.templates.append(["id": .str(FT.uid()), "name": .str(n.isEmpty ? "我的计划" : n), "items": .arr(list.map { $0.json }),
                                         "createdAt": .num(ft.now()), "updatedAt": .num(ft.now())])
                    ft.persistTemplates(); ft.registerTplStatics(); toast("已存成我的计划「\(n.isEmpty ? "我的计划" : n)」"); refresh()
                }))
            } else if let t = t, ft.templates.contains(where: { $0.s("id") == t.s("id") }) {
                let id = t.s("id")
                ns.append(NUI.h())
                ns.append(NUI.btnRow(ui.btn("te.delete", "删除这个计划", st: "d") { [self] in
                    Task {
                        guard await ask("删除计划「\(t.s("name"))」？", text: "以前练的记录不受影响", ok: "删除", danger: true) != nil else { return }
                        setTplDeleted(id, true)
                        close(did)
                        toast("已删除「\(t.s("name"))」", action: "撤销") { [self] in setTplDeleted(id, false); toast("已恢复") }
                    }
                }))
            }
            return dialog(did, title ?? day?.title ?? (t != nil ? "编辑计划" : "新建计划"), ns,
                          left: ui.btn("te.cancel", "取消") { [self] in tryClose(did) },
                          right: ui.btn("te.save", "保存", st: "p") { saveNow() },
                          dirty: dirty, save: saveNow)
        }
    }

    func setTplDeleted(_ id: String, _ del: Bool) {
        guard let i = ft.templates.firstIndex(where: { $0.s("id") == id }) else { return }
        ft.templates[i]["deleted"] = del ? .bool(true) : .null
        ft.templates[i]["updatedAt"] = .num(ft.now()); ft.persistTemplates()
        if del {
            if ft.active?.s("tpl") == id { ft.active?["tpl"] = nil; ft.refreshCarry(); ft.saveActive() } else if ft.pickedTpl == id { ft.pickedTpl = nil; ft.savePick() }
        }
        ft.registerTplStatics(); refreshTimer(); refresh()
    }
}
