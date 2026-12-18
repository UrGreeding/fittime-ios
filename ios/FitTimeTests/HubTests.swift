import XCTest
import SwiftUI
@testable import FitTime

/// 2.19 起设置页、弹窗、计划面板由 Hub 直接生成（不再从网页翻译）。用 core.json 的数据（和网页对拍用的同一份）：
/// 点按钮 / 改开关真的改了数据；SNAP_DIR 设了顺便截图（云上跑，60 起）
@MainActor
final class HubTests: XCTestCase {
    private var hub: Hub { .shared }
    private var ft: FT { .shared }
    private var root: RootController!
    private var win: UIWindow!

    private func seed(active: Bool = false) throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "core", withExtension: "json"))
        let f = try XCTUnwrap(JSON.parse(try Data(contentsOf: url)))
        for k in Key.all { ft.kv.remove(k) }
        // 测试数据定在 2025-12；计时页按真的现在算，所以把数据里的时间整体挪到现在（截图里不会出现几千小时）
        let shift = Fmt.ms(Date()) - f.d("T")
        func mv(_ j: JSON) -> JSON {
            switch j {
            case .num(let n) where n > 1.5e12 && n < 2.5e12: return .num(n + shift)
            case .arr(let a): return .arr(a.map(mv))
            case .obj(let o): return .obj(o.mapValues(mv))
            default: return j
            }
        }
        for (k, v) in f["ls"].obj ?? [:] { ft.kv.set(k, mv(v)) }
        if active { ft.kv.set(Key.active, mv(f["active"])) }
        ft.reload()
        root = RootController()
        win = UIWindow(frame: UIScreen.main.bounds)
        win.rootViewController = root
        win.makeKeyAndVisible()
        hub.root = root
        while let d = hub.stack.last { hub.close(d.id) }
        hub.refreshNow()
    }

    private func all(_ ns: [MNode]) -> [(MNode, MCtl?)] { ns.flatMap { n in [(n, n.c)] + n.parts.map { (n, $0) } } }
    private func dialog(_ id: String) -> MDialog? { hub.refreshNow(); return root.pages.dialogs.first { $0.id == id } }
    /// 点名字是 t 的按钮（或列表行）
    private func tap(_ ns: [MNode], _ t: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let c = all(ns).compactMap({ $0.1 }).first(where: { $0.t == t && !$0.r.isEmpty }) ?? all(ns).first(where: { $0.0.t == t })?.0.c else {
            XCTFail("没找到「\(t)」", file: file, line: line); return
        }
        hub.mirror(c.r, "click", nil)
        hub.refreshNow()
    }

    /// 弹窗里点：先看顶上左右两个（取消 / 保存），再找内容里的
    private func tapIn(_ id: String, _ t: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let d = dialog(id) else { XCTFail("弹窗 \(id) 没开", file: file, line: line); return }
        if let c = [d.lt, d.rt].compactMap({ $0 }).first(where: { $0.t == t }) { hub.mirror(c.r, "click", nil); hub.refreshNow(); return }
        tap(d.nodes, t, file: file, line: line)
    }

    func testSettings() throws {
        try seed()
        let main = try XCTUnwrap(root.pages.settings["main"])
        XCTAssertTrue(main.contains { $0.k == "nav" && $0.to == "types" }, "运动类型在二级")
        XCTAssertTrue(main.contains { $0.k == "nav" && $0.to == "sync" })
        let gaps = try XCTUnwrap(main.first { $0.t == "计划里显示动作之间的休息" }?.c)
        hub.mirror(gaps.r, "set", false)
        XCTAssertEqual(ft.settings["showGaps"].bool, false)
        let rest = try XCTUnwrap(main.first { $0.t == "默认组间休息" }?.c)
        hub.mirror(rest.r, "set", "120")
        XCTAssertEqual(ft.settings.d("restSec"), 120)
        hub.refreshNow()
        let fill = try XCTUnwrap(root.pages.settings["main"]?.first { $0.t == "每次怎么加量" }?.c)
        hub.mirror(try XCTUnwrap(fill.opts.first { $0.t == "加次数" }).r, "click", nil)
        XCTAssertEqual(ft.settings.s("fillMode"), "reps")
        XCTAssertNotNil(root.pages.settings["types"])
        XCTAssertTrue(main.contains { $0.k == "nav" && $0.to == "cycles" }, "周期和我存的计划")
        XCTAssertTrue(main.contains { $0.k == "nav" && $0.to == "exkind" }, "动作")
        // 2.21 动作：只有自重 / 计时 / 分左右三个名单；箭步蹲默认在自重里，移出去就按重量记
        XCTAssertEqual(ft.exKind("箭步蹲"), "bw")
        XCTAssertTrue(ft.ekMembers("time").contains("靠墙静蹲"))
        XCTAssertTrue(ft.ekMembers("time").contains("侧平板支撑"))
        var ekp = try XCTUnwrap(root.pages.settings["exkind"])
        XCTAssertEqual(ekp.filter { $0.k == "h" }.map(\.t), ["自重动作", "计时动作", "分左右的动作"])
        XCTAssertFalse(ekp.contains { $0.t == "箭步蹲" }, "自重名单超过 5 个先收起")
        tap(ekp, "展开"); ekp = try XCTUnwrap(root.pages.settings["exkind"])
        let rm = try XCTUnwrap(ekp.first { $0.t == "箭步蹲" }?.parts.first { $0.t == "移除" })
        hub.mirror(rm.r, "click", nil); hub.refreshNow()
        XCTAssertEqual(ft.exKind("箭步蹲"), "w")
        XCTAssertFalse(ft.isLR("杠铃卧推"))
        hub.ekSet("lr", "杠铃卧推", true)
        XCTAssertTrue(ft.isLR("杠铃卧推"), "分左右在设置里加")
        XCTAssertEqual(ft.recSetText(["ex": "箭步蹲", "w": 0, "r": 20]), "? × 20")
        XCTAssertNotNil(root.pages.settings["sync"])
    }

    func testPickAndTemplate() throws {
        try seed()
        let panel = try XCTUnwrap(root.model.panel)
        XCTAssertTrue(panel.first?.t.hasPrefix("今天的计划：") == true, "第一行是今天的计划")
        XCTAssertEqual(ft.currentScheme(), "cm-ppl", "升级后用的是自己的周期")
        tap(panel, "换")
        var pick = try XCTUnwrap(dialog("pickDialog"))
        XCTAssertTrue(pick.nodes.contains { $0.t == "📋 周末胸背" })
        tap(pick.nodes, "📋 周末胸背")
        pick = try XCTUnwrap(dialog("pickDialog"), "点一行只是选中，不关")
        XCTAssertEqual(pick.nodes.first { $0.t == "📋 周末胸背" }?.ico, "radio-on")
        XCTAssertNil(ft.curTpl(), "还没按「练」不算")
        tap(pick.nodes, "练「周末胸背」")
        XCTAssertEqual(ft.curTpl()?.s("id"), "t1")
        XCTAssertNil(dialog("pickDialog"))
        XCTAssertEqual(ft.getPlan().map(\.ex), ["杠铃卧推", "引体向上"])
        XCTAssertTrue(root.model.panel?.first?.t == "今天的计划：周末胸背", "标题是选的那个")
    }

    func testSkipDay() throws {
        try seed()
        let d0 = ft.currentDayId()
        let c = try XCTUnwrap(ft.cycleById(ft.currentScheme()))
        let days = c.a("days").map { $0.s("id") }
        let prev = try XCTUnwrap(ft.cycleSkip())
        XCTAssertEqual(ft.currentDayId(), days[(days.firstIndex(of: d0)! + 1) % days.count], "跳过后轮到下一天")
        ft.cycleUndoSkip(ft.currentScheme(), prev)
        XCTAssertEqual(ft.currentDayId(), d0, "撤销")
    }

    /// 2.20：顶上同步状态点一下 = 立即同步；只在本机记录（core.json 里 localOnly）时去 设置 → 云端同步
    func testSyncPillLocalOnly() throws {
        try seed()
        XCTAssertTrue(ft.serverBase().isEmpty, "测试数据是只在本机记录")
        root.pages.setPath = []
        hub.timer(.syncNow)
        XCTAssertEqual(root.pages.setPath, ["sync"], "打开云端同步")
    }

    func testCycleEditor() throws {
        try seed()
        let n = ft.visCycles.count
        hub.openCycEditor(nil)
        var d = try XCTUnwrap(dialog("cycEdDialog"))
        XCTAssertEqual(d.lt?.t, "取消"); XCTAssertEqual(d.rt?.t, "保存")
        hub.mirror(try XCTUnwrap(d.nodes.first { $0.t == "名字" }?.c).r, "input", "测试周期")
        tap(d.nodes, "＋ 休息日")
        d = try XCTUnwrap(dialog("cycEdDialog"))
        XCTAssertTrue(d.dirty, "有改动")
        tapIn("cycEdDialog", "保存")
        XCTAssertEqual(ft.visCycles.count, n + 1)
        XCTAssertEqual(ft.visCycles.last?.a("days").map { $0.b("rest") }, [false, true])
    }

    func testExerciseSearch() throws {
        try seed()
        let panel = try XCTUnwrap(root.model.panel)
        tap(panel, "编辑…")
        let ed = try XCTUnwrap(dialog("tplEditDialog"), "计时页「编辑…」打开和设置里同一个编辑窗")
        XCTAssertTrue(ed.t.hasPrefix("编辑："), ed.t)
        XCTAssertEqual(ed.lt?.t, "取消"); XCTAssertEqual(ed.rt?.t, "保存")
        tapIn("tplEditDialog", "＋ 加动作")
        var d = try XCTUnwrap(dialog("exPickDialog"))
        let q = try XCTUnwrap(d.sr, "搜索框在弹窗顶上（打字不重画整个弹窗）")
        hub.mirror(q.r, "input", "卧推")
        d = try XCTUnwrap(dialog("exPickDialog"))
        let hits = d.nodes.filter { $0.k == "item" }.map(\.t)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { $0.contains("卧推") }, "\(hits)")
        tap(d.nodes, "哑铃卧推")
        XCTAssertNil(dialog("itemDialog"), "编辑窗里加动作：直接加进草稿（同网页）")
        XCTAssertTrue(try XCTUnwrap(dialog("tplEditDialog")).nodes.contains { $0.t == "哑铃卧推" })
        XCTAssertFalse(ft.getPlan().contains { $0.ex == "哑铃卧推" }, "还没按保存")
        tapIn("tplEditDialog", "保存")
        XCTAssertTrue(ft.getPlan().contains { $0.ex == "哑铃卧推" })
    }

    /// 2.21 训练中：计划只能看；「＋ 这次多练一个动作」只列计划外的
    func testTrainingPlanReadOnly() throws {
        try seed(active: true)
        let panel = try XCTUnwrap(root.model.panel)
        XCTAssertFalse(all(panel).contains { $0.1?.t == "编辑…" }, "训练中没有编辑")
        tap(panel, "＋ 这次多练一个动作")
        let d = try XCTUnwrap(dialog("exPickDialog"))
        XCTAssertEqual(d.t, "这次多练一个动作")
        let plan = Set(ft.getPlan().map(\.ex))
        XCTAssertFalse(d.nodes.contains { $0.k == "item" && plan.contains($0.t) }, "不列计划里的")
    }

    /// 2.21 记录：「计划」点开单选；选我存的计划就没有「细节」；标题「力量 · 周末胸背」
    func testRecordPlanPick() throws {
        try seed()
        hub.openRecord(.new)
        var d = try XCTUnwrap(dialog("editDialog"))
        XCTAssertTrue(d.nodes.contains { $0.t == "计划" })
        XCTAssertTrue(d.nodes.contains { $0.t == "细节" }, "按周期：有细节")
        tap(d.nodes, "计划")
        let p = try XCTUnwrap(dialog("recPlan"))
        XCTAssertFalse(p.nodes.contains { $0.t == "推拉腿" }, "样板不列")
        tap(p.nodes, "周末胸背")
        XCTAssertNil(dialog("recPlan"))
        d = try XCTUnwrap(dialog("editDialog"))
        XCTAssertFalse(d.nodes.contains { $0.t == "细节" }, "我存的计划只有两级")
        tapIn("editDialog", "保存")
        let w = try XCTUnwrap(ft.workouts.filter { !$0.b("deleted") }.max { $0.d("startedAt") < $1.d("startedAt") })
        XCTAssertEqual(w.s("tplName"), "周末胸背")
        XCTAssertEqual(ft.recTitle(w), "力量 · 周末胸背")
    }

    func testRecordNewAndFinish() throws {
        try seed()
        let n = ft.workouts.filter { !$0.b("deleted") }.count
        hub.openRecord(.new)
        _ = try XCTUnwrap(dialog("editDialog"))
        tapIn("editDialog", "保存")
        XCTAssertEqual(ft.workouts.filter { !$0.b("deleted") }.count, n + 1)

        try seed(active: true)
        hub.timer(.finish)
        let f = try XCTUnwrap(dialog("editDialog"))
        XCTAssertTrue(f.t.hasPrefix("完成训练"))
        XCTAssertEqual(f.lt?.t, "继续训练")
        tapIn("editDialog", "保存")
        XCTAssertNil(ft.active, "保存后训练结束")
        XCTAssertEqual(ft.workouts.filter { !$0.b("deleted") }.count, n + 1)
    }

    func testEditSet() throws {
        try seed(active: true)
        hub.openSetDialog(0, draft: nil)
        let d = try XCTUnwrap(dialog("setDialog"))
        let r = try XCTUnwrap(d.nodes.first { $0.t == "次数" }?.c)
        hub.mirror(r.r, "set", "10")
        tapIn("setDialog", "保存")
        XCTAssertEqual(ft.active?["laps"][0].d("r"), 10)
    }

    func testSnapshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAP_DIR"], !dir.isEmpty else { throw XCTSkip("没设 SNAP_DIR") }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func shot(_ name: String, _ v: AnyView, light: Bool = false) throws {
            let w = UIWindow(frame: UIScreen.main.bounds)
            w.overrideUserInterfaceStyle = light ? .light : .dark
            w.rootViewController = UIHostingController(rootView: v)
            w.makeKeyAndVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            w.isHidden = true
        }
        func sheet(_ name: String, _ id: String, light: Bool = false) throws {
            _ = dialog(id)
            try shot(name, AnyView(MirrorSheet(pages: root.pages, id: id, timer: root.model)), light: light)
        }
        try seed()
        try shot("60-设置", AnyView(SettingsView(pages: root.pages)))
        try shot("61-设置-浅色", AnyView(SettingsView(pages: root.pages)), light: true)
        for (i, sec) in ["types", "sync", "rcj", "data", "cycles", "exkind"].enumerated() {
            try shot("\(62 + i)-设置-\(hub.settingTitles[sec] ?? sec)", AnyView(NavigationStack { MirrorForm(nodes: root.pages.settings[sec] ?? [], act: { _, _, _ in }).navigationTitle(hub.settingTitles[sec] ?? sec) }))
        }
        try shot("68-计时页-今天的计划", AnyView(TimerView(m: root.model)))
        hub.openPick(); try sheet("80-今天的计划-换", "pickDialog"); try sheet("81-今天的计划-换-浅色", "pickDialog", light: true)
        hub.close("pickDialog")
        hub.openCycPick(); try sheet("82-换周期", "cycDialog"); hub.close("cycDialog")
        hub.openCycEditor(ft.visCycles.first); try sheet("83-编辑周期", "cycEdDialog"); try sheet("84-编辑周期-浅色", "cycEdDialog", light: true); hub.close("cycEdDialog")
        hub.openExSearch(title: "往计划里加动作", plan: ft.getPlan().map(\.ex)) { _ in }; try sheet("67-搜动作", "exPickDialog"); hub.close("exPickDialog")
        hub.openItemDialog(ft.getPlan()[0], onSave: { _, _ in }); try sheet("69-动作设置", "itemDialog")
        hub.openRecord(.new); try sheet("70-补录", "editDialog"); try sheet("88-补录-浅色", "editDialog", light: true)
        hub.openPlanEditor(); try sheet("89-编辑计划", "tplEditDialog"); try sheet("90-编辑计划-浅色", "tplEditDialog", light: true); hub.close("tplEditDialog")
        try seed(active: true)
        hub.timer(.finish); try sheet("71-结束训练", "editDialog"); try sheet("85-结束训练-浅色", "editDialog", light: true)
        try seed(active: true)
        hub.openSetDialog(1, draft: nil); try sheet("72-改一组", "setDialog")
        hub.openExtraEx(); try sheet("86-这次多练", "exPickDialog"); hub.close("exPickDialog")
        root.go("timer", sec: "")
        try shot("73-计时页-训练中", AnyView(TimerView(m: root.model)))
        try seed()
        try shot("74-计时页-没开始", AnyView(TimerView(m: root.model)))
        try shot("75-计时页-浅色", AnyView(TimerView(m: root.model)), light: true)
    }

    /// 2.25 记录没变：点来点去不重算记录页 / 统计页；记录、日期一变马上重算，和从头算的一样
    func testMemo() throws {
        try seed(active: true); let r = hub.pagesRuns
        var exs: [String] = []; for w in ft.workouts { for x in FT.setsOf(w) where !exs.contains(x.s("ex")) { exs.append(x.s("ex")) } }
        XCTAssertGreaterThan(exs.count, 2)
        func same(_ what: String) {
            ft.kv.flush(); let f = FT(kv: KV(dir: ft.kv.dir))
            f.now = ft.now
            for e in exs {
                let a = f.exStats(e), b = ft.exStats(e)
                XCTAssertEqual(a.last, b.last, "\(what) \(e)"); XCTAssertEqual(a.best, b.best, "\(what) \(e)"); XCTAssertEqual(f.progression(e), ft.progression(e), "\(what) \(e)")
            }
            XCTAssertEqual(f.historyData(), ft.historyData(), what)
        }
        same("刚打开"); let v = ft.ver
        hub.timer(.act(.setstart)); hub.refreshNow(); hub.timer(.act(.lap)); hub.refreshNow(); hub.refreshNow()
        XCTAssertEqual(ft.ver, v, "点按钮不算数据变了"); XCTAssertEqual(hub.pagesRuns, r)
        let ex = exs[0], old = ft.active
        ft.active = ["id": "t", "type": "strength", "startedAt": .num(ft.now()), "laps": [["ex": .str(ex), "w": 500, "r": 3, "t": 10]]]
        XCTAssertEqual(ft.exStats(ex).best, 500, "正在练的这次照样算"); ft.active = old
        XCTAssertLessThan(ft.exStats(ex).best, 500)
        ft.active = nil; ft.kv.remove(Key.active)
        ft.workouts.append(["id": "heavy", "type": "strength", "startedAt": .num(ft.now() - 3600e3), "durationSec": 600, "updatedAt": .num(ft.now()), "sets": [["ex": .str(ex), "w": 400, "r": 5]]])
        ft.persistWorkouts(); hub.refreshNow()
        XCTAssertEqual(ft.exStats(ex).best, 400); XCTAssertEqual(ft.lastWith(ex, .infinity)?.s("id"), "heavy"); XCTAssertEqual(hub.pagesRuns, r + 1); same("补录后")
        XCTAssertNotEqual(ft.lastWith(ex, ft.now() - 7200e3)?.s("id"), "heavy")
        ft.deleteWorkout("heavy"); hub.refreshNow(); XCTAssertLessThan(ft.exStats(ex).best, 400); XCTAssertEqual(hub.pagesRuns, r + 2); same("删掉后")
        let n0 = ft.now; ft.now = { n0() + 864e5 }; hub.refreshNow(); XCTAssertEqual(hub.pagesRuns, r + 3, "过了零点重算"); ft.now = n0
        hub.refreshNow(); ft.toggleMonth(Fmt.monthKey(ft.now())); hub.refreshNow(); XCTAssertEqual(hub.pagesRuns, r + 5, "收起月份重算")
        ft.toggleMonth(Fmt.monthKey(ft.now()))
    }

    /// 2.25 写文件排到后台：内存里马上变，按顺序写；关掉（离开 App）时全部写完
    func testStoreLater() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ft-kv-" + UUID().uuidString), kv = KV(dir: base)
        defer { try? FileManager.default.removeItem(at: base) }
        kv.later = true
        for i in 0..<50 { kv.set("a", ["n": JSON(i)]) }
        kv.set("b", 1); kv.remove("b"); XCTAssertNil(kv.get("b")); XCTAssertFalse(kv.has("b"))
        kv.remove("c"); kv.set("c", "x"); XCTAssertEqual(kv.get("c")?.str, "x")
        kv.later = false
        let k2 = KV(dir: base)
        XCTAssertEqual(k2.get("a")?.d("n"), 49); XCTAssertNil(k2.get("b")); XCTAssertFalse(k2.has("b")); XCTAssertEqual(k2.get("c")?.str, "x")
        kv.set("a", 7); XCTAssertEqual(KV(dir: base).get("a")?.num, 7, "没开后台写：当场写完")
    }
}
