import UIKit

/// 一串组（补录 / 编辑记录时在弹窗之间共用）
final class SetsBox { var sets: [JSON]; init(_ s: [JSON]) { sets = s } }

/// 弹窗：训练记录（结束 / 编辑 / 补录）、改一组、计划里一个动作、今天练什么、搜动作、我的计划（照网页 app.js 同名的弹窗）
extension Hub {
    var visTpls: [JSON] { ft.templates.filter { !$0.b("deleted") && $0["items"].arr != nil } }
    private var visWorkouts: [JSON] { ft.workouts.filter { !$0.b("deleted") } }
    private func relDay(_ ts: Double) -> String { Fmt.relDay(ts, now: ft.now()) }
    private static let dtFmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"; return f }()
    private func splitOpts() -> [(v: String, t: String, g: String)] {
        ft.splits.flatMap { sp in sp.days.map { (v: "\(sp.id):\($0.id)", t: $0.name, g: sp.name) } }
    }

    // MARK: 训练记录

    func openRecord(_ mode: RecordDraft.Mode, _ w: JSON? = nil, view: Bool = false) {
        guard var d = ft.openDraft(mode, w) else { return }
        let box = SetsBox(d.sets)
        var viewing = view && mode == .edit, saved = false
        var ups = mode == .finish ? ft.rcjUpdates() : [], upOn = Set(ups.indices), upMsg = "", upBusy = false
        let did = "editDialog"
        open(did, onClose: { [self] in if mode == .finish && !saved && ft.active != nil { ft.cancelFinish() } }) { [self] in
            d.sets = box.sets
            var ns: [MNode] = []
            let type = ft.typeOf(d.type), strength = d.type == "strength"
            if viewing, let w = ft.workouts.first(where: { $0.s("id") == d.id }) {
                let ss = FT.setsOf(w), vol = ft.volume(ss)
                let parts = d.split.split(separator: ":").map(String.init)
                let dayName = strength ? ft.splitDay(parts.first ?? "", parts.count > 1 ? parts[1] : "")?.name ?? w.s("dayName") : ""
                ns.append(NUI.item([type.name, dayName.isEmpty ? "" : "\(dayName)日", w.s("tplName")].filter { !$0.isEmpty }.joined(separator: " · "),
                                   "\(Fmt.md(d.start)) \(Fmt.hm(d.start)) · \(Fmt.clock(w.d("durationSec")))", ico: type.ico))
                ns.append(NUI.p("时长 \(Fmt.clock(w.d("durationSec")))" + (ss.isEmpty ? "" : " · \(ss.count) 组") + (vol > 0 ? " · 容量 \(Fmt.vol(vol)) kg" : "")
                                + (w.n("rpe") != nil ? " · RPE \(Int(w.d("rpe")))（\(FT.RPE_LABEL[min(10, max(0, Int(w.d("rpe"))))])）" : "")))
                ns += exSummary(ss)
                if !w.s("note").isEmpty { ns += [NUI.h("备注"), NUI.p(w.s("note"))] }
                if !ss.isEmpty { ns.append(NUI.btnRow(ui.btn("f.vtpl", "📋 把这次训练存成我的计划") { [self] in saveAsTpl(d, box) })) }
                ns.append(NUI.line([ui.btn("f.close", "关闭") { [self] in close(did) }, ui.btn("f.edit", "编辑", st: "p") { viewing = false }]))
                return dialog(did, "训练详情", ns)
            }
            let en = ft.enabledTypes()
            if !(en.count < 2 && en.contains { $0.id == d.type }) {
                var opts = en.map { (v: $0.id, t: "\($0.ico) \($0.name)") }
                if !opts.contains(where: { $0.v == d.type }) { opts.append((v: d.type, t: "\(type.ico) \(type.name)")) }
                ns.append(NUI.row("运动类型", "", ui.sel("f.type", d.type, opts) { d.type = $0 }))
            }
            if strength {
                var o = splitOpts()
                if !d.dayNameFallback.isEmpty { o.insert((v: d.split, t: d.dayNameFallback, g: ""), at: 0) }
                ns.append(NUI.row("训练日", "", ui.selG("f.split", d.split, o) { d.split = $0; d.dayNameFallback = "" }))
            }
            ns.append(NUI.row("开始时间", "", ui.dt("f.start", Self.dtFmt.string(from: Fmt.date(d.start))) { v in
                if let t = Self.dtFmt.date(from: v) { let ms = Fmt.ms(t); if Self.dtFmt.string(from: Fmt.date(d.initStart)) != v { d.start = ms } } }))
            ns.append(NUI.row("时长", "", ui.num("f.dur", Double(d.durMin), unit: "分钟", min: 1, max: 1440) { v in d.durMin = max(1, Int(v ?? Double(d.initDur))) }))
            if strength {
                if mode == .finish { ns += exSummary(FT.setsOf(["sets": .arr(box.sets)])) }
                else { ns += recEditor(d, box) }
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
            var row: [MCtl] = []
            switch mode {
            case .finish:
                row = [ui.btn("f.del", "放弃", st: "d") { [self] in
                    Task {
                        guard await ask("放弃本次训练？", text: "计时和记的组都不会保存。", ok: "放弃", danger: true) != nil else { return }
                        saved = true; ft.discardActive(); close(did); refreshTimer()
                    }
                }, ui.btn("f.cancel", "继续训练") { [self] in close(did) }]
            case .edit:
                row = [ui.btn("f.del", "删除", st: "d") { [self] in
                    Task {
                        guard await ask("删除这条记录？", ok: "删除", danger: true) != nil, let id = d.id else { return }
                        ft.deleteWorkout(id); close(did)
                    }
                }, ui.btn("f.cancel", "取消") { [self] in close(did) }]
            case .new:
                row = [ui.btn("f.cancel", "取消") { [self] in close(did) }]
            }
            row.append(ui.btn("f.save", "保存", st: "p") { [self] in
                d.sets = box.sets
                saved = true
                let msg = ft.saveDraft(d)
                close(did)
                if !msg.isEmpty { toast(msg) }
                refreshTimer(); refreshPages()
                if mode == .finish { ups = [] }
            })
            ns.append(NUI.line(row))
            let title = mode == .finish ? "完成训练 🎉 \(Fmt.clock(Double(d.durMin == d.initDur ? Int(ft.activeMs() / 1000) : d.durMin * 60)))" : mode == .edit ? "编辑记录" : "补录训练"
            return dialog(did, title, ns)
        }
    }

    private func exSummary(_ ss: [JSON]) -> [MNode] {
        guard !ss.isEmpty else { return [] }
        var order: [String] = [], by: [String: [JSON]] = [:]
        for x in ss { if by[x.s("ex")] == nil { order.append(x.s("ex")) }; by[x.s("ex"), default: []].append(x) }
        return [NUI.h("动作")] + order.map { ex in NUI.p("\(ex)　" + by[ex]!.map { ft.fmtSet($0) }.joined(separator: "、")) }
            + [NUI.p("共 \(ss.count) 组 · 总容量 \(Fmt.vol(ft.volume(ss))) kg", "m")]
    }

    /// 补录 / 编辑力量训练：每个动作一行，各组点了能改
    private func recEditor(_ d: RecordDraft, _ box: SetsBox) -> [MNode] {
        var ns: [MNode] = [NUI.h("动作和组")]
        var order: [String] = [], idx: [String: [Int]] = [:]
        for (i, x) in box.sets.enumerated() where x.obj != nil && !x.s("ex").isEmpty {
            if idx[x.s("ex")] == nil { order.append(x.s("ex")) }; idx[x.s("ex"), default: []].append(i)
        }
        for ex in order {
            let ii = idx[ex]!
            ns.append(NUI.item(ex, "\(ii.count) 组", parts: [ui.btn("rx.del.\(ex)", "✕", st: "d") { [self] in
                box.sets.removeAll { $0.s("ex") == ex }; refresh() }]))
            var chips = ii.enumerated().map { n, i in ui.btn("rx.s.\(i)", "\(n + 1)  \(ft.recSetText(box.sets[i]))") { [self] in openSetDialog(i, draft: box) } }
            chips.append(ui.btn("rx.add.\(ex)", "＋ 一组") { [self] in
                guard let at = box.sets.lastIndex(where: { $0.s("ex") == ex }) else { return }
                let l = box.sets[at]; box.sets.insert(ft.recSet(ex, l.d("w"), l.d("r")), at: at + 1); refresh()
            })
            for k in stride(from: 0, to: chips.count, by: 3) { ns.append(NUI.line(Array(chips[k..<min(k + 3, chips.count)]))) }
        }
        let ss = FT.setsOf(["sets": .arr(box.sets)])
        ns.append(NUI.p(ss.isEmpty ? "还没有动作：从下面选一个添加" : "共 \(ss.count) 组 · 总容量 \(Fmt.vol(ft.volume(ss))) kg · 点某一组可以修改或删除", "m"))
        let plan = ft.recPlan(d)
        if ss.isEmpty && !plan.isEmpty {
            let parts = d.split.split(separator: ":").map(String.init)
            let name = ft.splitDay(parts.first ?? "", parts.count > 1 ? parts[1] : "")?.name ?? "这天"
            ns.append(NUI.btnRow(ui.btn("rx.fill", "按「\(name)」的计划填入（\(plan.count) 个动作）") { [self] in
                for it in ft.recPlan(d) { box.sets += ft.recDefaults(it.ex, it) }; refresh() }))
        }
        ns.append(NUI.btnRow(ui.btn("rx.addex", "＋ 添加动作") { [self] in
            openExSearch(title: "添加动作", plan: ft.recPlan(d).map { $0.ex }) { [self] ex in
                if box.sets.contains(where: { $0.s("ex") == ex }) { toast("已经有这个动作了，点「＋ 一组」再加一组"); return }
                box.sets += ft.recDefaults(ex, ft.recPlan(d).first { $0.ex == ex }); refresh()
            }
        }))
        return ns
    }

    private func saveAsTpl(_ d: RecordDraft, _ box: SetsBox) {
        let parts = d.split.split(separator: ":").map(String.init)
        let name = ft.splitDay(parts.first ?? "", parts.count > 1 ? parts[1] : "")?.name ?? ""
        openTplEditor(nil, name: "\(name)日 \(Fmt.md(d.start))", items: FT.itemsFromSets(box.sets),
                      split: parts.count > 1 ? (parts[0], parts[1]) : nil)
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
        let timed = !ex.isEmpty && l.n("d") != nil
        var dd = l.d("d"), rb = l.n("rb"), lr = l["lr"].arr?.map { $0.num ?? 0 }
        let did = "setDialog"
        open(did) { [self] in
            var ns: [MNode] = []
            if !ex.isEmpty {
                let bw = ft.bodyWeight()
                ns.append(NUI.row(ft.isBW(ex) ? "负重 kg" : "重量 kg", "", ui.num("s.w", w > 0 ? w : nil, ph: ft.isBW(ex) ? (bw > 0 ? "自重 \(Fmt.n(bw))" : "自重") : "0", min: 0, max: 1000, dec: true) { w = max(0, $0 ?? 0) }))
                ns.append(NUI.row(ft.staticEx.contains(ex) ? "秒" : "次数", "", ui.num("s.r", r > 0 ? r : nil, min: 1, max: 999) { r = ($0 ?? 0).rounded() }))
            }
            if timed {
                if let a = lr, a.count == 2 {
                    ns.append(NUI.row("左边（秒）", "", ui.num("s.l", a[0], min: 0, max: 3600) { lr![0] = max(0, ($0 ?? 0).rounded()) }))
                    ns.append(NUI.row("右边（秒）", "", ui.num("s.rt", a[1], min: 0, max: 3600) { lr![1] = max(0, ($0 ?? 0).rounded()) }))
                } else {
                    ns.append(NUI.row("这组用时（秒）", "", ui.num("s.d", dd, min: 0, max: 3600) { dd = max(0, ($0 ?? 0).rounded()) }))
                }
                if rb != nil { ns.append(NUI.row("组前休息（秒）", "", ui.num("s.rb", rb, min: 0, max: 7200) { rb = max(0, ($0 ?? 0).rounded()) })) }
                ns.append(NUI.p("忘了点「记一组」/「开始」时改这里：后面那组开始的时刻不动，它的组前休息跟着变", "m"))
            }
            ns.append(NUI.btnRow(ui.btn("s.del", "删除这组", st: "d") { [self] in
                if let b = draft { b.sets.remove(at: i); close(did); refresh(); return }
                if ft.deleteLap(i) { toast("已删除这一组") }
                close(did); refreshTimer()
            }))
            ns.append(NUI.line([ui.btn("s.cancel", "取消") { [self] in close(did) }, ui.btn("s.save", "保存", st: "p") { [self] in
                guard !ex.isEmpty else { close(did); return }
                if r <= 0 { toast("请填写次数"); return }
                if let b = draft {
                    let same = { (x: JSON) in x.s("ex") == ex && x.d("w") == l.d("w") && x.d("r") == l.d("r") }
                    let upd = { (x: JSON) -> JSON in var o = x; for (k, v) in self.ft.recSet(ex, w, r).obj! { o[k] = v }; if w > 0 || self.ft.staticEx.contains(ex) { o["bw"] = nil }; return o }
                    for k in stride(from: b.sets.count - 1, to: i, by: -1) where same(b.sets[k]) { b.sets[k] = upd(b.sets[k]) }
                    b.sets[i] = upd(l)
                    if timed { var s = b.sets; if retime(&s, i, dd, rb, lr, nowT: .infinity, l) != nil { b.sets = s } }
                    close(did); refresh(); return
                }
                ft.editLap(i, w: w, r: r)
                var msg: String? = nil
                if timed, var a = ft.active {
                    var s = a.a("laps")
                    let nowT = a.n("setAt") ?? (ft.activeMs() / 1000).rounded()
                    msg = retime(&s, i, dd, rb, lr, nowT: nowT, s[i])
                    if msg != nil && !(msg ?? "").isEmpty { a["laps"] = .arr(s); ft.active = a; ft.resetAlerts(passed: false); ft.saveActive() }
                }
                close(did)
                toast(msg.map { $0.isEmpty ? "已修改" : "已修改：\($0)" } ?? "已修改")
                refreshTimer()
            }]))
            return dialog(did, ex.isEmpty ? "第 \(n) 组（\(Fmt.clock(l.d("t"))))" : "\(ex) · 第 \(n) 组", ns)
        }
    }

    /// 改一组的时间，返回给用户看的说明（nil = 没改；"" 以外是改了什么）
    private func retime(_ laps: inout [JSON], _ i: Int, _ d: Double, _ rb: Double?, _ lr: [Double]?, nowT: Double, _ l: JSON) -> String? {
        let wasLr = l["lr"].arr?.map { $0.num ?? 0 }
        if d == l.d("d") && rb == l.n("rb") && (lr == nil || lr == wasLr) { return nil }
        let was = (d: l.d("d"), rb: l.n("rb"), t: l.d("t")), nextRb = i + 1 < laps.count ? laps[i + 1].n("rb") : nil
        guard FT.retimeLap(&laps, i, d: d, rb: rb, lr: lr, nowT: nowT) else { return nil }
        let nl = laps[i]
        var parts: [String] = []
        if nl.d("d") != was.d { parts.append("这组用时 \(Fmt.dur(Int(was.d))) → \(Fmt.dur(Int(nl.d("d"))))") }
        if let wr = was.rb, nl.n("rb") != wr { parts.append("组前休息 \(Fmt.dur(Int(wr))) → \(Fmt.dur(Int(nl.d("rb"))))") }
        if i + 1 < laps.count, let nr = laps[i + 1].n("rb"), nr != nextRb { parts.append("下一组的组前休息 \(Fmt.dur(Int(nextRb ?? 0))) → \(Fmt.dur(Int(nr)))") }
        else if i + 1 >= laps.count && nowT.isFinite && nl.d("t") != was.t { parts.append("之后的休息从这组结束算：\(Fmt.dur(Int(max(0, nowT - nl.d("t")))))") }
        return parts.isEmpty ? "时间没变：结束不能晚于下一组开始" : parts.joined(separator: "，")
    }

    // MARK: 计划里的一个动作（组数、次数、默认重量、组间休息、换动作休息）

    func openItemDialog(_ item: PItem, only: String? = nil, isNew: Bool = false, onSave: @escaping (PItem, Double?) -> Void, onDelete: (() -> Void)? = nil) {
        var it = item
        if (it.w ?? 0) <= 0 { it.w = nil }
        if (it.rest ?? 0) <= 0 { it.rest = nil }
        if (it.next ?? 0) <= 0 { it.next = nil }
        let origW = it.w ?? 0
        let did = "itemDialog"
        open(did) { [self] in
            let st = ft.staticEx.contains(it.ex), inc = ft.increment(it.ex), sug = ft.suggestRest(it.ex, it.reps), bw = ft.isBW(it.ex)
            let ref = [ft.exStats(it.ex).last.map { ft.loadW($0) } ?? 0, ft.progression(it.ex)?.w ?? 0].filter { $0 > 0 }
            let base = it.w ?? ref.first ?? 0
            let autoW = ft.settings.s("fillMode") == "plan" ? ref.first ?? 0 : (ft.progression(it.ex)?.w ?? ref.first ?? 0)
            let r2 = { (x: Double) in (x * 100).rounded() / 100 }
            let ws: [Double] = base > 0 ? Array(Set((ref + [base - 2 * inc, base - inc, base, base + inc, base + 2 * inc]).filter { $0 > 0 }.map(r2))).sorted()
                : (bw ? [5, 10, 15, 20] : [5, 10, 15, 20, 30, 40, 50, 60])
            var ns: [MNode] = []
            @MainActor func group(_ k: String, _ label: String, _ unit: String, _ v: Double?, ph: String, lo: Double, hi: Double, dec: Bool = false, chips: [(Double, String)], hint: String, set: @escaping (Double?) -> Void) {
                ns.append(NUI.row(label, hint, ui.num("i.\(k)", v, unit: unit, ph: ph, min: lo, max: hi, dec: dec) { set($0.map { min(hi, max(lo, $0)) }) }))
                let cur = v ?? 0
                ns.append(NUI.row("", "", ui.seg("i.\(k).c", chips.map { (id: JSON.fmt($0.0), t: $0.1) }, JSON.fmt(cur), chips: true) { s in set(Double(s).flatMap { $0 > 0 ? $0 : nil }) }))
            }
            if only == nil {
                group("sets", "组数", "组", Double(it.sets), ph: "", lo: 1, hi: 20, chips: [1, 2, 3, 4, 5, 6, 8, 10].map { (Double($0), "\($0)") }, hint: "") { v in if let v = v, v >= 1 { it.sets = Int(v.rounded()) } }
                group("reps", st ? "每组秒数" : "每组次数", st ? "秒" : "次", Double(it.reps), ph: "", lo: 1, hi: 999,
                      chips: (st ? [10, 15, 20, 30, 45, 60, 90, 120, 180] : [1, 3, 5, 6, 8, 10, 12, 15, 20, 25, 30]).map { (Double($0), "\($0)") }, hint: "") { v in if let v = v, v >= 1 { it.reps = Int(v.rounded()) } }
                group("w", bw ? "默认负重" : "默认重量", "kg", it.w, ph: autoW > 0 ? Fmt.n(r2(autoW)) : bw ? "自重" : "不设", lo: 0, hi: 999, dec: true,
                      chips: [(0, bw ? "自重" : "不设")] + ws.map { ($0, Fmt.n($0)) },
                      hint: bw ? "自重动作不填就是自重，加负重（负重背心、腰挂片）才填" : "设了就一定按这个重量填（加重建议只提示，点「用这个」才用）；不设就按加重建议 / 上次的重量" + (autoW > 0 ? "（灰色的 \(Fmt.n(r2(autoW))) kg）" : "")) { v in it.w = (v ?? 0) > 0 ? r2(v!) : nil }
                group("rest", "组间休息", "秒", it.rest.map(Double.init), ph: "\(sug)", lo: 0, hi: 600,
                      chips: [(0, "建议 \(Fmt.rest(sug))")] + [30, 45, 60, 90, 120, 150, 180, 240, 300].map { (Double($0), Fmt.rest($0)) }, hint: "不设就用建议的 \(Fmt.rest(sug))（灰色的数字）") { v in it.rest = (v ?? 0) > 0 ? max(10, Int(v!.rounded())) : nil }
            }
            group("next", only != nil ? "休息" : "换动作休息", "秒", it.next.map(Double.init), ph: "\(ft.itemRest(it))", lo: 0, hi: 900,
                  chips: [(0, "同组间")] + [60, 90, 120, 150, 180, 240, 300].map { (Double($0), Fmt.rest($0)) },
                  hint: only != nil ? "拆装哑铃、搬器械要久一点就设长些；不设就和组间休息一样（灰色的数字）" : "最后一组做完、换下一个动作前休息多久（拆装哑铃、搬器械）；不设就和组间休息一样（灰色的数字）") { v in it.next = (v ?? 0) > 0 ? max(10, Int(v!.rounded())) : nil }
            let pn = ft.partnerN()
            ns.append(NUI.p(only != nil ? "做完最后一组，休息 \(Fmt.rest(ft.gapSec(it))) 再换下一个动作" + (pn > 1 ? "（\(pn) 人轮流至少 \(Fmt.rest(ft.partnerWait(it)))）" : "")
                            : "这个动作预计 \(Fmt.est(Double(ft.estSec([it]))))（每组约 \(ft.setWorkSec(it)) 秒 + 组间休息" + (pn > 1 ? "，\(pn) 人轮流至少等 \(Fmt.rest(ft.partnerWait(it)))" : "")
                              + ((it.next ?? 0) > 0 ? "；做完再休息 \(Fmt.rest(ft.gapSec(it))) 换下一个" : "") + "）", "m"))
            if let del = onDelete, only == nil {
                ns.append(NUI.btnRow(ui.btn("i.del", "从计划里删掉", st: "d") { [self] in close(did); del() }))
            }
            ns.append(NUI.line([ui.btn("i.cancel", "取消") { [self] in close(did) }, ui.btn("i.save", isNew ? "加入计划" : "保存", st: "p") { [self] in
                let nw = (it.w ?? 0) != origW ? (it.w ?? 0) : nil
                close(did); onSave(it, nw)
            }]))
            return dialog(did, only != nil ? "「\(it.ex)」做完，换下一个前休息" : it.ex, ns)
        }
    }

    // MARK: 今天练什么

    func openPick() {
        let did = "pickDialog"
        open(did) { [self] in
            var ns: [MNode] = []
            let scheme = ft.currentScheme(), tpl = ft.curTpl(), sug = ft.suggestedDayId(scheme), active = ft.active != nil
            let rest = ft.restMode()
            let dayId = rest ? "" : ft.currentDayId()
            ns.append(NUI.h("训练日"))
            ns.append(NUI.row("分化方案", active ? "训练中不能换方案" : "", ui.sel("pk.scheme", scheme, ft.splits.map { (v: $0.id, t: $0.name) }, dis: active) { [self] v in
                ft.settings["splitScheme"] = .str(v); ft.saveSettings(); ft.pickedDay = nil; ft.pickedTpl = nil; ft.savePick(); ft.curExPicked = false; refreshTimer() }))
            let lastOf = { [self] (id: String) -> String in
                let w = visWorkouts.filter { $0.s("type") == "strength" && $0["split"].s("scheme") == scheme && $0["split"].s("day") == id }.max { $0.d("startedAt") < $1.d("startedAt") }
                return w.map { "上次 \(relDay($0.d("startedAt")))" } ?? ""
            }
            for d in Strength.Split.find(ft.splits, scheme)?.days ?? [] {
                let on = tpl == nil && !rest && d.id == dayId
                let sub = [d.muscles.map { Strength.muscleName[$0] ?? $0 }.joined(separator: " · "), lastOf(d.id)].filter { !$0.isEmpty }.joined(separator: " · ")
                ns.append(NUI.item(d.name + (d.id == sug && !active && !rest ? " · 建议" : ""), sub, ico: on ? "✓" : "",
                                   tap: ui.btn("pk.d.\(d.id)", d.name) { [self] in flushPending(); _ = ft.pickDay(d.id); close(did); refreshTimer() }))
            }
            ns.append(NUI.h("我的计划"))
            for t in visTpls.sorted(by: { $0.s("name").localizedCompare($1.s("name")) == .orderedAscending }) {
                let items = t.a("items").map(PItem.init), on = t.s("id") == tpl?.s("id")
                ns.append(NUI.item("📋 \(t.s("name"))", "\(items.count) 个动作 · 约 \(Fmt.est(Double(ft.estSec(items))))", ico: on ? "✓" : "",
                                   tap: ui.btn("pk.t.\(t.s("id"))", t.s("name")) { [self] in useTpl(on ? nil : t.s("id")); close(did) }))
            }
            ns.append(NUI.btnRow(ui.btn("pk.tpl", visTpls.isEmpty ? "＋ 新建我的计划" : "＋ 新建 / 管理我的计划") { [self] in openTplList() }))
            ns.append(NUI.btnRow(ui.btn("pk.close", "关闭") { [self] in close(did) }))
            return dialog(did, "今天练什么", ns)
        }
    }

    func useTpl(_ id: String?) {
        flushPending()
        let t = id.flatMap { i in visTpls.first { $0.s("id") == i } }
        if var a = ft.active {
            a["tpl"] = t.map { .str($0.s("id")) } ?? .null; a["curEx"] = nil
            if let sp = t?["split"], sp.obj != nil, sp.s("scheme") == a["split"].s("scheme") { a["split"]["day"] = sp["day"] }
            ft.active = a
        } else {
            ft.pickedTpl = t?.s("id")
            if let sp = t?["split"], Strength.Split.find(ft.splits, sp.s("scheme")) != nil {
                ft.settings["splitScheme"] = sp["scheme"]; ft.saveSettings(); ft.pickedDay = sp.s("day")
            }
            ft.savePick()
        }
        ft.curExPicked = false; panelEditing = false
        ft.syncCurEx()
        if ft.active != nil { ft.active?["curEx"] = .str(ft.curEx); ft.saveActive() }
        ft.changed(sync: false)
        toast(t != nil ? "今天练：\(t!.s("name"))" : "已改回训练日的计划")
        refreshTimer()
    }

    // MARK: 搜动作

    /// plan：计划里的动作（标「计划里」）；onPick：选了哪个
    func openExSearch(title: String, plan: [String], cur: String = "", showPlan: Bool = false, onPick: @escaping (String) -> Void) {
        var q = ""
        let did = "exPickDialog"
        open(did) { [self] in
            var ns: [MNode] = [NUI.row("", "", ui.txt("x.q", q, ph: "搜动作或部位，比如：卧推、背", input: { q = $0; self.refresh() }) { q = $0 })]
            let map = ft.exMuscleMap()
            let row = { [self] (ex: String) -> MNode in
                NUI.item(ex, plan.contains(ex) ? "计划里" : "", ico: ex == cur ? "✓" : "", tap: ui.btn("x.e.\(ex)", ex) { [self] in close(did); onPick(ex) })
            }
            let key = q.lowercased().replacingOccurrences(of: " ", with: "")
            if !key.isEmpty {
                var all: [String] = []
                for e in plan + Strength.muscles.flatMap({ ft.exercisesFor($0.id) }) where !all.contains(e) { all.append(e) }
                let hit = all.filter { $0.lowercased().replacingOccurrences(of: " ", with: "").contains(key) || (Strength.muscleName[map[$0] ?? ""] ?? "").contains(key) }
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
                if showPlan && !plan.isEmpty { ns.append(NUI.h("计划里")); ns += plan.map(row) }
                let rc = recent.filter { showPlan || !plan.contains($0) }
                if !rc.isEmpty { ns.append(NUI.h("最近练过")); ns += rc.map(row) }
                let dm = day?.muscles ?? []
                for m in dm { ns.append(NUI.h("今天的部位 · \(Strength.muscleName[m] ?? m)")); ns += ft.exercisesFor(m).map(row) }
                for m in Strength.muscles where !dm.contains(m.id) { ns.append(NUI.h(m.name)); ns += ft.exercisesFor(m.id).map(row) }
            }
            ns.append(NUI.line([ui.btn("x.close", "关闭") { [self] in close(did) }, ui.btn("x.custom", "＋ 自定义动作") { [self] in
                Task {
                    guard let raw = await ask("自定义动作", ok: "下一步", input: (q, "动作名称，例如：史密斯深蹲")) else { return }
                    let name = String(raw.trimmingCharacters(in: .whitespaces).prefix(30)); if name.isEmpty { return }
                    if ft.exMuscleMap()[name] == nil {
                        guard let mu = await ask("「\(name)」属于哪个肌群？", choices: Strength.muscles.map { (v: $0.id, t: $0.name) }) else { return }
                        ft.settings["customEx"] = .arr(ft.settings.a("customEx") + [["name": .str(name), "muscle": .str(mu)]]); ft.saveSettings()
                    }
                    close(did); onPick(name)
                }
            }]))
            return dialog(did, title, ns)
        }
    }

    // MARK: 我的计划

    func openTplList() {
        let did = "tplDialog"
        open(did) { [self] in
            var ns: [MNode] = []
            let cur = ft.curTpl()
            let list = visTpls.sorted { $0.s("name").localizedCompare($1.s("name")) == .orderedAscending }
            if list.isEmpty { ns.append(NUI.p("还没有自己的计划。可以新建，或者把当前计划、这次练的存成我的计划。", "m")) }
            for t in list {
                let items = t.a("items").map(PItem.init), id = t.s("id"), on = id == cur?.s("id")
                var meta = ["\(items.count) 个动作 · 约 \(Fmt.est(Double(ft.estSec(items))))"]
                if let sp = t["split"].obj, let dn = ft.splitDay(sp["scheme"]?.str ?? "", sp["day"]?.str ?? "")?.name { meta.append("\(dn)日") }
                if t.s("source") == "rcj" { meta.append("来自日常记" + (t.b("edited") ? " · 已修改" : "")) }
                ns.append(NUI.item((on ? "✓ " : "") + t.s("name"), meta.joined(separator: " · ") + "\n" + items.map { "\($0.ex) \($0.sets)×\($0.reps)" }.joined(separator: "、")))
                ns.append(NUI.line([
                    ui.btn("tl.use.\(id)", on ? "不用" : "套用", st: on ? "g" : "p") { [self] in useTpl(on ? nil : id); if on { close(did) } },
                    ui.btn("tl.edit.\(id)", "编辑") { [self] in openTplEditor(t) },
                    ui.btn("tl.del.\(id)", "删除", st: "d") { [self] in
                        Task {
                            guard await ask("删除计划「\(t.s("name"))」？", ok: "删除", danger: true) != nil else { return }
                            if let i = ft.templates.firstIndex(where: { $0.s("id") == id }) { ft.templates[i]["deleted"] = true; ft.templates[i]["updatedAt"] = .num(ft.now()); ft.persistTemplates() }
                            if ft.active?.s("tpl") == id { ft.active?["tpl"] = nil; ft.saveActive() } else if ft.pickedTpl == id { ft.pickedTpl = nil; ft.savePick() }
                            refreshTimer()
                        }
                    },
                ]))
            }
            ns.append(NUI.btnRow(ui.btn("tl.new", "＋ 新建计划", st: "p") { [self] in
                openTplEditor(nil, name: "", items: [], split: (ft.currentScheme(), ft.currentDayId())) }))
            ns.append(NUI.btnRow(ui.btn("tl.fromplan", "当前计划存成我的计划") { [self] in
                let plan = ft.getPlan()
                if plan.isEmpty { toast("当前计划是空的"); return }
                let dn = ft.splitDay(ft.currentScheme(), ft.currentDayId())?.name ?? ""
                openTplEditor(nil, name: "\(dn)日 \(Fmt.md(ft.now()))", items: plan, split: (ft.currentScheme(), ft.currentDayId()))
            }))
            if (ft.active?.a("laps") ?? []).contains(where: { !$0.s("ex").isEmpty }) {
                ns.append(NUI.btnRow(ui.btn("tl.fromsess", "这次练的存成我的计划") { [self] in
                    let sp = ft.active!["split"], dn = ft.splitDay(sp.s("scheme"), sp.s("day"))?.name ?? ""
                    openTplEditor(nil, name: "\(dn)日 \(Fmt.md(ft.now()))", items: FT.itemsFromSets(ft.active!.a("laps")), split: (sp.s("scheme"), sp.s("day")))
                }))
            }
            ns.append(NUI.btnRow(ui.btn("tl.close", "关闭") { [self] in close(did) }))
            return dialog(did, "我的计划", ns)
        }
    }

    func openTplEditor(_ t: JSON?, name: String = "", items: [PItem] = [], split: (String, String)? = nil) {
        var nm = t?.s("name") ?? name
        var list = t.map { $0.a("items").map(PItem.init) } ?? items
        var sp = t.map { x in x["split"].obj != nil ? "\(x["split"].s("scheme")):\(x["split"].s("day"))" : "" } ?? (split.map { "\($0.0):\($0.1)" } ?? "")
        let did = "tplEditDialog"
        open(did) { [self] in
            var ns: [MNode] = [NUI.row("名字", "", ui.txt("te.name", nm, ph: "比如：周一胸背", maxLen: 40, input: { nm = $0 }) { nm = $0 })]
            ns.append(NUI.row("对应训练日", "套用时顺便切到这个训练日", ui.selG("te.split", sp, [(v: "", t: "不指定", g: "")] + splitOpts()) { sp = $0 }))
            ns.append(NUI.h("动作"))
            if list.isEmpty { ns.append(NUI.p("还没有动作，点下面「＋ 添加动作」", "m")) }
            for (i, it) in list.enumerated() {
                ns.append(NUI.item(it.ex, "\(ft.itemTarget(it)) · 休息 \(Fmt.rest(ft.itemRest(it)))\(it.rest == nil ? "（建议）" : "")",
                                   tap: ui.btn("te.e.\(i)", it.ex) { [self] in
                                       openItemDialog(list[i], onSave: { [self] n, _ in list[i] = n; refresh() }, onDelete: { [self] in list.remove(at: i); refresh() }) },
                                   parts: [ui.btn("te.up.\(i)", "↑", dis: i == 0) { [self] in list.swapAt(i - 1, i); refresh() },
                                           ui.btn("te.del.\(i)", "✕", st: "d") { [self] in list.remove(at: i); refresh() }]))
            }
            if !list.isEmpty { ns.append(NUI.p("点动作修改组数、次数、重量和组间休息 · \(ft.planEstText(list))", "m")) }
            ns.append(NUI.btnRow(ui.btn("te.add", "＋ 添加动作") { [self] in
                openExSearch(title: "往计划里加动作", plan: list.map { $0.ex }) { [self] ex in
                    if list.contains(where: { $0.ex == ex }) { toast("计划里已经有这个动作"); return }
                    let last = ft.exStats(ex).last
                    list.append(PItem(ex: ex, sets: 3, reps: Int(last?.n("r") ?? (ft.staticEx.contains(ex) ? 60 : 10)), w: (last?.d("w") ?? 0) > 0 ? last!.d("w") : nil))
                    refresh()
                }
            }))
            ns.append(NUI.line([ui.btn("te.cancel", "取消") { [self] in close(did) }, ui.btn("te.save", "保存", st: "p") { [self] in
                let n = String(nm.trimmingCharacters(in: .whitespaces).prefix(40))
                if n.isEmpty { toast("先给计划起个名字"); return }
                if list.isEmpty { toast("计划里至少要有一个动作"); return }
                let parts = sp.split(separator: ":").map(String.init)
                let spj: JSON = parts.count == 2 ? ["scheme": .str(parts[0]), "day": .str(parts[1])] : .null
                let items = JSON.arr(list.map { $0.json })
                if let id = t?.s("id"), ft.templates.contains(where: { $0.s("id") == id }) {
                    ft.updateTpl(id, ["name": .str(n), "items": items, "split": spj])
                } else {
                    var o: JSON = ["id": .str(FT.uid()), "name": .str(n), "items": items, "createdAt": .num(ft.now()), "updatedAt": .num(ft.now())]
                    o["split"] = spj
                    ft.templates.append(o); ft.persistTemplates()
                }
                ft.registerTplStatics()
                close(did); toast("计划「\(n)」已保存"); refreshTimer()
            }]))
            return dialog(did, t != nil ? "编辑计划" : "新建计划", ns)
        }
    }
}
