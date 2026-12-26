import UIKit

/// 2.20（网页 1.36.0）：设置 →「周期和我存的计划」「动作」，编辑周期
final class CycUI {
    static var ekOpen = Set<String>() // 2.21「动作」：点开了「还有 N 个」的名单
}

extension Hub {
    private func daysText(_ days: [(name: String, rest: Bool)]) -> String { days.map { $0.rest ? "休" : $0.name }.joined(separator: " · ") }

    // MARK: 周期和我存的计划

    func cyclesNodes() -> [MNode] {
        let cur = ft.settings.s("splitScheme")
        var ns: [MNode] = [NUI.h("我的周期")]
        let mine = ft.visCycles
        if mine.isEmpty && Strength.Split.find(ft.splits, "rcj") == nil { ns.append(NUI.p("还没有自己的周期", "m")) }
        for c in mine {
            let id = c.s("id")
            ns.append(NUI.item(c.s("name") + (id == cur ? " · 当前" : ""), daysText(c.a("days").map { ($0.s("name"), $0.b("rest")) }), ico: "none",
                               tap: ui.btn("cp.c.\(id)", c.s("name")) { [self] in openCycEditor(ft.cycleById(id)) }))
        }
        if let r = Strength.Split.find(ft.splits, "rcj") {
            ns.append(NUI.item(r.name + " · 同步" + (cur == "rcj" ? " · 当前" : ""), "由日常记排，在这里改不了 · 点了可以复制成我的周期", ico: "none",
                               tap: ui.btn("cp.c.rcj", r.name) { [self] in copySampleAsk("rcj") }))
        }
        ns.append(NUI.line([ui.btn("cp.new", "＋ 新建周期") { [self] in openCycEditor(nil) },
                            ui.btn("cp.sample", "从样板复制") { [self] in
                                Task {
                                    let opts = FT.SAMPLE_IDS.map { (v: $0, t: Strength.Split.find(ft.splits, $0)?.name ?? $0) }
                                    if let id = await ask("从哪个样板复制？", choices: opts) { copySampleAsk(id) }
                                }
                            }]))
        ns.append(NUI.h("我存的计划"))
        let tpls = visTpls.sorted { $0.s("name").localizedCompare($1.s("name")) == .orderedAscending }
        if tpls.isEmpty { ns.append(NUI.p("还没有。自己排的一套动作，不在轮换里，想练就选", "m")) }
        for t in tpls {
            let items = t.a("items").map(PItem.init), id = t.s("id")
            ns.append(NUI.item("📋 " + t.s("name"), "\(items.count) 个动作 · 约 \(Fmt.est(Double(ft.estSec(items))))", ico: "none",
                               tap: ui.btn("cp.t.\(id)", t.s("name")) { [self] in if let x = visTpls.first(where: { $0.s("id") == id }) { openTplEditor(x) } }))
        }
        var row = [ui.btn("cp.tnew", "＋ 新建计划") { [self] in openTplEditor(nil) }]
        if (ft.active?.a("laps") ?? []).contains(where: { !$0.s("ex").isEmpty }) {
            row.append(ui.btn("cp.tsess", "把这次练的存起来") { [self] in
                openTplEditor(nil, name: "\(Fmt.md(ft.now())) 练的", items: FT.itemsFromSets(ft.active?.a("laps") ?? []))
            })
        }
        ns.append(NUI.line(row))
        ns.append(NUI.h("样板（只能看、复制）"))
        for sid in FT.SAMPLE_IDS {
            guard let sp = Strength.Split.find(ft.splits, sid) else { continue }
            ns.append(NUI.item(sp.name, daysText(sp.days.map { ($0.name, $0.rest) }), ico: "none", tap: ui.btn("cp.s.\(sid)", sp.name) { [self] in copySampleAsk(sid) },
                               parts: [ui.btn("cp.sc.\(sid)", "复制") { [self] in copySampleAsk(sid) }]))
        }
        return ns
    }

    private func copySampleAsk(_ id: String) {
        guard let name = Strength.Split.find(ft.splits, id)?.name else { return }
        Task {
            guard await ask("复制「\(name)」成我的周期？", text: "复制后可以随便改：改名、加减天数、放休息日、改每天的动作", ok: "复制") != nil else { return }
            let nm = id == "rcj" ? name.replacingOccurrences(of: "日常记 · ", with: "") + "（复制）" : FT.SAMPLE_SHORT[id] ?? name
            let c = ft.copyCycle(sample: id, name: nm)
            refresh(); openCycEditor(c)
        }
    }

    // MARK: 编辑周期（草稿，点「保存」才生效）

    func openCycEditor(_ c: JSON?) {
        let newDayId = { "d" + String(FT.uid().replacingOccurrences(of: "-", with: "").prefix(8)) }
        var name = c?.s("name") ?? ""
        var days: [JSON] = c?.a("days") ?? [["id": .str(newDayId()), "name": "第 1 天", "items": .arr([])]]
        let p = c.map { ft.cycleToday($0) } ?? 0
        let next0 = days[safe: p >= 0 ? p : 0]?.s("id") ?? ""
        var next = next0
        let snap0 = [JSON.str(name), .arr(days), .str(next)]
        let did = "cycEdDialog", cid = c?.s("id")
        let dirty = { [JSON.str(name), .arr(days), .str(next)] != snap0 }
        let saveNow = { [self] in
            let n = String(name.trimmingCharacters(in: .whitespaces).prefix(30))
            if n.isEmpty { toast("给周期起个名字"); return }
            if !days.contains(where: { !$0.b("rest") }) { toast("周期里至少要有一个训练日"); return }
            let now = ft.now()
            var id = cid ?? "", isNew = false
            if let cid = cid, var probe = ft.cycleById(cid) {
                // 手动改了「下次轮到」，或者调了天的顺序后按新顺序算出来的不是看到的那天：记下来（在改之前算，免得边改边读）
                probe["days"] = .arr(days)
                let pin = !next.isEmpty && days[safe: ft.cycleToday(probe)]?.s("id") != next
                ft.updateCycle(cid) { x in
                    x["name"] = .str(n); x["days"] = .arr(days)
                    if pin { x["anchor"] = ["next": .str(next), "from": .str(Fmt.dayKey(now)), "at": .num(now)] }
                }
            } else {
                id = "c" + String(FT.uid().replacingOccurrences(of: "-", with: "").prefix(12)); isNew = true
                var x: JSON = ["id": .str(id), "name": .str(n), "days": .arr(days), "createdAt": .num(now), "updatedAt": .num(now)]
                if !next.isEmpty && next != next0 { x["anchor"] = ["next": .str(next), "from": .str(Fmt.dayKey(now)), "at": .num(now)] }
                ft.cycles.append(x); ft.persistCycles()
            }
            if let pd = ft.pickedDay, id == ft.currentScheme(), !days.contains(where: { $0.s("id") == pd && !$0.b("rest") }) { ft.pickedDay = nil; ft.savePick() }
            close(did); toast("周期「\(n)」已保存"); refreshTimer(); refresh()
            if isNew && ft.active == nil && ft.currentScheme() != id {
                Task {
                    guard await ask("现在就用「\(n)」？", text: "今天的计划会换成这个周期轮到的那天", ok: "用它", cancel: "先不用") != nil else { return }
                    if ft.curTpl() != nil { useTpl(nil, quiet: true) }
                    ft.setCurScheme(id); refreshTimer(); refresh()
                }
            }
        }
        // 周期里的一天：用「编辑计划」弹窗改名字和动作（写回草稿，周期「保存」才生效）
        var editDay: (Int) -> Void = { _ in }
        editDay = { [self] i in
            guard let d = days[safe: i], !d.b("rest") else { return }
            openTplEditor(nil, name: d.s("name"), items: d.a("items").map(PItem.init), day: (title: "第 \(i + 1) 天", save: { [self] n, items in
                guard i < days.count else { return }
                days[i]["name"] = .str(n); days[i]["items"] = .arr(items.map { $0.json }); refresh()
            }))
        }
        open(did) { [self] in
            var ns: [MNode] = [NUI.row("名字", "", ui.txt("ce.name", name, ph: "比如：增肌 A", maxLen: 30, input: { name = $0 }) { name = $0 })]
            ns.append(NUI.h("每一天（按顺序轮）"))
            if !days.contains(where: { $0.s("id") == next && !$0.b("rest") }) { next = days.first { !$0.b("rest") }?.s("id") ?? "" }
            if days.isEmpty { ns.append(NUI.p("还没有，点下面加", "m")) }
            for (i, d) in days.enumerated() {
                let items = d.a("items").map(PItem.init), rest = d.b("rest")
                let sub = rest ? "" : "\(items.count) 个动作" + (items.isEmpty ? " · 点了加动作" : " · 约 \(Fmt.est(Double(ft.estSec(items))))")
                ns.append(NUI.item("\(i + 1)  " + (rest ? "休息" : d.s("name")), sub, ico: rest ? "😴" : "none",
                                   tap: rest ? nil : ui.btn("ce.d.\(i)", d.s("name")) { [self] in editDay(i) },
                                   parts: [ui.btn("ce.up.\(i)", "↑", dis: i == 0) { [self] in days.swapAt(i - 1, i); refresh() },
                                           ui.btn("ce.del.\(i)", "删除", st: "d") { [self] in days.remove(at: i); refresh() }]))
            }
            ns.append(NUI.line([
                ui.btn("ce.train", "＋ 训练日") { [self] in
                    days.append(["id": .str(newDayId()), "name": .str("第 \(days.count + 1) 天"), "items": .arr([])]); refresh(); editDay(days.count - 1)
                },
                ui.btn("ce.rest", "＋ 休息日") { [self] in days.append(["id": .str(newDayId()), "name": "休息", "rest": true]); refresh() },
                ui.btn("ce.tpl", "＋ 我存的计划") { [self] in
                    Task {
                        let tpls = visTpls
                        if tpls.isEmpty { toast("还没有我存的计划"); return }
                        guard let id = await ask("加哪个我存的计划？", text: "复制一份进来当周期里的一天，之后改它不影响原来的",
                                                 choices: tpls.map { (v: $0.s("id"), t: $0.s("name")) }),
                              let t = tpls.first(where: { $0.s("id") == id }) else { return }
                        days.append(["id": .str(newDayId()), "name": .str(t.s("name")), "items": t["items"]]); refresh()
                    }
                },
            ]))
            let opts = days.enumerated().filter { !$0.element.b("rest") }.map { (v: $0.element.s("id"), t: "第 \($0.offset + 1) 天 · \($0.element.s("name"))") }
            if !opts.isEmpty { ns.append(NUI.row("下次轮到", "从哪一天接着轮", ui.sel("ce.next", next, opts) { next = $0 })) }
            if let cid = cid, ft.cycleById(cid) != nil {
                ns.append(NUI.h())
                ns.append(NUI.btnRow(ui.btn("ce.copy", "复制这个周期", st: "l") { [self] in
                    Task {
                        var src = ft.cycleById(cid)
                        if dirty() {
                            guard let v = await ask("有改动还没保存", text: "先保存再复制？", cancel: "继续编辑",
                                                    buttons: [("save", "保存并复制", "p"), ("old", "只复制保存过的", "g")]) else { return }
                            if v == "save" { saveNow(); if stack.contains(where: { $0.id == did }) { return }; src = ft.cycleById(cid) }
                        }
                        guard let s = src else { return }
                        let copy = ft.copyCycle(cycle: s, name: "\(s.s("name"))（复制）")
                        close(did); refresh(); openCycEditor(copy)
                        toast("已复制，改好名字和重量就能用")
                    }
                }))
                ns.append(NUI.btnRow(ui.btn("ce.delete", "删除周期", st: "d") { [self] in
                    Task {
                        guard let x = ft.cycleById(cid) else { return }
                        guard await ask("删除周期「\(x.s("name"))」？", text: "以前练的记录不受影响", ok: "删除", danger: true) != nil else { return }
                        let wasCur = ft.settings.s("splitScheme") == cid && ft.active == nil
                        ft.updateCycle(cid) { $0["deleted"] = true }
                        if wasCur { ft.setCurScheme(ft.visCycles.first?.s("id") ?? (Strength.Split.find(ft.splits, "rcj") != nil ? "rcj" : "ppl")) }
                        close(did); refreshTimer(); refresh()
                        toast("已删除「\(x.s("name"))」", action: "撤销") { [self] in
                            ft.updateCycle(cid) { $0["deleted"] = .null }
                            if wasCur { ft.setCurScheme(cid) }
                            refreshTimer(); refresh(); toast("已恢复")
                        }
                    }
                }))
            }
            return dialog(did, c != nil ? "编辑周期" : "新建周期", ns,
                          left: ui.btn("ce.cancel", "取消") { [self] in tryClose(did) },
                          right: ui.btn("ce.save", "保存", st: "p") { saveNow() },
                          dirty: dirty, save: saveNow)
        }
    }

    // MARK: 动作（2.21）：只列自重 / 计时 / 分左右三个名单（别的都按负重记），和自己加的动作

    static let EK_GROUPS: [(k: String, t: String, add: String, foot: String)] = [
        ("bw", "自重动作", "＋ 加自重动作", "0 就是自重，填了重量算负重（+10kg）"),
        ("time", "计时动作", "＋ 加计时动作", "次数那栏记秒数，也能填重量"),
        ("lr", "分左右的动作", "＋ 加分左右的动作", "先做左边，点「换右边」，右边做完记一组"),
    ]
    func ekSet(_ k: String, _ ex: String, _ on: Bool) {
        if k == "lr" { ft.setLR(ex, on) } else { ft.setExKind(ex, on ? k : "w") }
        refresh(); refreshTimer()
    }
    func exKindNodes() -> [MNode] {
        var ns: [MNode] = [NUI.p("把自重、计时、分左右的动作放进下面的名单；别的动作都按负重记，不用设置。练的时候自重、计时的动作也能填重量", "m")]
        let map = ft.exMuscleMap()
        for g in Self.EK_GROUPS {
            let ms = ft.ekMembers(g.k), fold = ms.count > 5 && !CycUI.ekOpen.contains(g.k), shown = fold ? Array(ms.prefix(3)) : ms
            ns.append(NUI.h(g.t))
            for ex in shown {
                ns.append(NUI.item(ex, Strength.muscleName[map[ex] ?? ""] ?? "", ico: "none", parts: [ui.btn("ek.rm.\(g.k).\(ex)", "移除", st: "d") { [self] in
                    ekSet(g.k, ex, false)
                    toast("「\(ex)」移出了\(g.t)", action: "撤销") { [self] in ekSet(g.k, ex, true); toast("已恢复") }
                }]))
            }
            if fold {
                ns.append(NUI.item("还有 \(ms.count - 3) 个（\(ms.dropFirst(3).prefix(3).joined(separator: "、"))…）", "", ico: "none",
                                   tap: ui.btn("ek.more.\(g.k)", "展开") { [self] in CycUI.ekOpen.insert(g.k); refresh() }))
            }
            ns.append(NUI.btnRow(ui.btn("ek.add.\(g.k)", g.add, st: "l") { [self] in
                openExSearch(title: "加进\(g.t)", plan: [], exclude: Set(ft.ekMembers(g.k))) { [self] ex in
                    ekSet(g.k, ex, true); toast("「\(ex)」加进了\(g.t)")
                }
            }))
            ns.append(NUI.p(g.foot, "m"))
        }
        let mine = ft.customExList()
        if !mine.isEmpty {
            ns.append(NUI.h("我加的动作"))
            for c in mine {
                let ex = c.s("name")
                ns.append(NUI.item(ex, Strength.muscleName[c.s("muscle")] ?? "", ico: "none", parts: [
                    ui.btn("ek.ren.\(ex)", "改名", st: "l") { [self] in
                        Task {
                            guard let raw = await ask("改名", ok: "改好了", input: (ex, "动作名称")) else { return }
                            let n = String(raw.trimmingCharacters(in: .whitespaces).prefix(30))
                            if n.isEmpty || n == ex { return }
                            if ft.exMuscleMap()[n] != nil { toast("已经有这个名字的动作了"); return }
                            ft.renameCustomEx(ex, to: n); toast("改成了「\(n)」（以前记录里还是原来的名字）"); refresh(); refreshTimer()
                        }
                    },
                    ui.btn("ek.del.\(ex)", "删除", st: "d") { [self] in
                        Task {
                            guard await ask("删除「\(ex)」？", text: "只是不在动作列表里了；以前记录里的这个动作不受影响", ok: "删除", danger: true) != nil else { return }
                            ft.deleteCustomEx(ex); toast("已删除「\(ex)」"); refresh(); refreshTimer()
                        }
                    },
                ]))
            }
        }
        ns.append(NUI.btnRow(ui.btn("ek.add", "＋ 自定义动作") { [self] in
            Task { if let n = await addCustomExAsk() { toast("已加：\(n)"); refresh() } }
        }))
        ns.append(NUI.p("别的动作都算负重，不用设置", "m"))
        return ns
    }
}
