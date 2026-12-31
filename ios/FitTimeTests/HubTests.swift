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

    private func seed(active: Bool = false, rcj: Int? = nil, prog: Bool = false, sport: Bool = false) throws {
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
        for (k, v) in (sport ? f["sport"]["ls"] : prog ? f["pgo"]["ls"] : rcj.map { f.a("rcj")[$0]["ls"] } ?? f["ls"]).obj ?? [:] { ft.kv.set(k, mv(v)) }
        if active { ft.kv.set(Key.active, mv(f["active"])) }
        ft.reload()
        win?.isHidden = true // 上一个窗口先收掉：开着的窗口越多，云上截图越慢，偶尔会卡死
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

    /// 弹窗里点分段 / 小块里的一项（「多组同重」「5×5」）
    private func tapOpt(_ id: String, _ t: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let o = (dialog(id)?.nodes ?? []).flatMap({ n in ([n.c] + n.parts.map { Optional($0) }).compactMap { $0?.opts }.flatMap { $0 } }).first(where: { $0.t == t }) else {
            XCTFail("没找到「\(t)」", file: file, line: line); return
        }
        hub.mirror(o.r, "click", nil); hub.refreshNow()
    }

    /// 弹窗里点：先看顶上左右两个（取消 / 保存），再找内容里的
    private func tapIn(_ id: String, _ t: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let d = dialog(id) else { XCTFail("弹窗 \(id) 没开", file: file, line: line); return }
        if let c = [d.lt, d.rt].compactMap({ $0 }).first(where: { $0.t == t }) { hub.mirror(c.r, "click", nil); hub.refreshNow(); return }
        tap(d.nodes, t, file: file, line: line)
    }

    /// 2.43 Siri 别名只留「小铁」：「飞特」和苹果「健身」（Fitness）读音太像，会和健康、健身弄混
    func testSiriAltNames() throws {
        let alts = (Bundle.main.object(forInfoDictionaryKey: "INAlternativeAppNames") as? [[String: Any]] ?? []).compactMap { $0["INAlternativeAppName"] as? String }
        XCTAssertEqual(alts, ["小铁"])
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
        let fill = try XCTUnwrap(root.pages.settings["main"]?.first { $0.t == "没设练法的动作怎么加量" }?.c)
        hub.mirror(try XCTUnwrap(fill.opts.first { $0.t == "加次数" }).r, "click", nil)
        XCTAssertEqual(ft.settings.s("fillMode"), "reps")
        // 2.30 在哪练：选家里才有「家里空间」
        XCTAssertFalse(main.contains { $0.t == "家里空间" })
        let place = try XCTUnwrap(main.first { $0.t == "在哪练" }?.c)
        hub.mirror(try XCTUnwrap(place.opts.first { $0.t == "家里" }).r, "click", nil); hub.refreshNow()
        XCTAssertEqual(ft.settings.s("place"), "home")
        let room = try XCTUnwrap(root.pages.settings["main"]?.first { $0.t == "家里空间" }?.c)
        hub.mirror(try XCTUnwrap(room.opts.first { $0.t == "比较小" }).r, "click", nil)
        XCTAssertEqual(ft.settings.s("room"), "small")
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

    /// 2.32 计时页「以前练的」：练过的动作才有；签名提示只在没开始时由 model.sign 给
    func testExLog() throws {
        try seed(active: true)
        XCTAssertEqual(root.model.info.cur, "引体向上"); XCTAssertTrue(root.model.info.lg)
        XCTAssertEqual(ft.exLogData("引体向上").a("list").count, 1, "这次正在练的不算")
        ft.curEx = "没练过的动作"; XCTAssertFalse(ft.hasExLog(ft.curEx))
        XCTAssertEqual(ft.exFound("卧推").arr?.map { $0.s("ex") }, ["杠铃卧推"])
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

    /// 2.27 多练的动作能去掉：没练过的直接去掉；练过的先问，连组一起删；能撤销
    func testRemoveExtra() async throws {
        try seed(active: true)
        ft.active?["setAt"] = nil; ft.saveActive(); hub.refreshTimer()
        let ex = "阿诺德推举", n0 = ft.active?.a("laps").count ?? 0
        XCTAssertFalse(ft.getPlan().contains { $0.ex == ex })
        ft.pickEx(ex); hub.refreshTimer(); hub.refreshNow()
        func rm() -> MCtl? { (root.model.panel ?? []).first { $0.t.hasPrefix(ex) }?.parts.first }
        XCTAssertEqual(rm()?.t, "去掉")
        XCTAssertTrue((root.model.panel ?? []).filter { n in ft.getPlan().contains { n.t.hasPrefix($0.ex) } }.allSatisfy { $0.parts.isEmpty }, "计划里的没有「去掉」")
        hub.mirror(try XCTUnwrap(rm()).r, "click", nil); hub.refreshNow()
        XCTAssertNil(rm()); XCTAssertTrue(ft.getPlan().contains { $0.ex == ft.curEx }, "回到计划里的动作")

        ft.pickEx(ex); ft.runAct("lap", ex: ex, w: 10, r: 12); hub.refreshTimer(); hub.refreshNow()
        XCTAssertEqual(ft.active?.a("laps").count, n0 + 1)
        if let dir = ProcessInfo.processInfo.environment["SNAP_DIR"], !dir.isEmpty {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for light in [false, true] {
                let w = UIWindow(frame: UIScreen.main.bounds); w.overrideUserInterfaceStyle = light ? .light : .dark
                w.rootViewController = UIHostingController(rootView: PanelSheet(m: root.model)); w.makeKeyAndVisible()
                w.layoutIfNeeded(); try await Task.sleep(nanoseconds: 600_000_000)
                let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("95-多练的动作-去掉-\(light ? "浅" : "深").png")); w.isHidden = true
            }
            win.makeKeyAndVisible(); hub.refreshNow()
        }
        hub.mirror(try XCTUnwrap(rm()).r, "click", nil); hub.refreshNow()
        XCTAssertEqual(ft.active?.a("laps").count, n0 + 1, "先问，还没删")
        for _ in 0..<200 where !hub.stack.contains(where: { $0.id.hasPrefix("ask") }) { try await Task.sleep(nanoseconds: 50_000_000) }
        hub.close(try XCTUnwrap(hub.stack.last { $0.id.hasPrefix("ask") }, "练过的先问一声").id)

        let u = ft.dropExtra(ex)
        XCTAssertEqual(ft.active?.a("laps").count, n0); XCTAssertNotEqual(ft.curEx, ex)
        XCTAssertTrue(ft.undoDropExtra(u))
        XCTAssertEqual(ft.active?.a("laps").count, n0 + 1); XCTAssertEqual(ft.curEx, ex)
        let gone = Set((ft.active?.a("gone") ?? []).compactMap { $0.str })
        XCTAssertFalse((ft.active?.a("laps") ?? []).contains { gone.contains($0.s("id")) }, "撤销回来的组换了新编号")
    }

    /// 2.27 刚保存完、还没告诉服务器时就记成结束：服务器推来的旧状态不会把训练又拉回来
    func testEndedAtOnce() throws {
        try seed()
        ft.net.mine = "zz1"; ft.active = nil; ft.saveActive()
        XCTAssertNil(ft.net.mine); XCTAssertTrue(ft.net.ended.contains("zz1"))
    }

    /// 2.49 手机竖屏：矩形和卡片分高度。卡片放得下 → 矩形拿剩下的；放不下 → 矩形最小、卡片在里面滑，加起来不超过给的高度（按钮不被底栏挡）
    func testTimerSplit() {
        let a = TimerView.split(500, mid: 200)
        XCTAssertEqual(a.rect, 280); XCTAssertEqual(a.mid, 200); XCTAssertFalse(a.scroll)
        let b = TimerView.split(500, mid: 700) // 用户截图那样：计划 8 个动作
        XCTAssertEqual(b.rect, TimerRect.small); XCTAssertEqual(b.mid, 500 - 20 - TimerRect.small); XCTAssertTrue(b.scroll)
        for (t, m) in [(300.0, 50.0), (300, 1000), (124, 400), (900, 0)] as [(CGFloat, CGFloat)] {
            let s = TimerView.split(t, mid: m)
            XCTAssertLessThanOrEqual(s.rect + 20 + s.mid, max(t, TimerRect.small + 20) + 0.01, "不超出")
        }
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

    /// 2.44 有氧的组能改开始和用时（改开始 = 结束不动）；第 1 组早于训练开始 → 训练开始跟着提前；不和前后的组重叠；做组时改开始；
    /// 改训练开始时每组往后挪、开练就开始的第 1 组跟着提前（照网页 1.37.11 cardiotime）
    func testCardioSetTimes() throws {
        try seed(active: true)
        let st = ft.now() - 1_000_000, R = (st / 1000).rounded() * 1000
        ft.active = ["type": .str("stairs"), "startedAt": .num(st), "pausedMs": .num(0),
                     "laps": [["t": .num(500), "d": .num(200)], ["t": .num(760), "d": .num(100), "rb": .num(60)]]]
        ft.saveActive()
        // 2.45「开始」是时、分、秒三个数字框：按钟点填进去
        func setStart(_ ms: Double) throws {
            let ps = try XCTUnwrap(dialog("setDialog")?.nodes.first { $0.k == "line" && $0.parts.first?.t == "开始" }?.parts)
            let v = Fmt.hms(ms).split(separator: ":").map(String.init)
            for (k, c) in ps.filter({ $0.c == "num" }).enumerated() { hub.mirror(c.r, "set", v[k]) }
        }
        func start() throws -> String {
            let ps = try XCTUnwrap(dialog("setDialog")?.nodes.first { $0.k == "line" && $0.parts.first?.t == "开始" }?.parts)
            return ps.filter { $0.c == "num" }.map { $0.v.count < 2 ? "0" + $0.v : $0.v }.joined(separator: ":")
        }
        // 1. 开始往前调 2 分钟：结束不动，用时 200 → 320
        hub.openSetDialog(0, draft: nil)
        XCTAssertEqual(try start(), Fmt.hms(R + 300_000), "有氧的组也有「开始」（时、分、秒三个框）")
        if (try? snapDir()) != nil { try sheet("97-改有氧一组", "setDialog"); try sheet("98-改有氧一组-浅色", "setDialog", light: true) }
        try setStart(R + 180_000); tapIn("setDialog", "保存")
        XCTAssertEqual([ft.active?["laps"][0].d("t"), ft.active?["laps"][0].d("d")], [500, 320])
        // 2.45「早 2 分」：开始往前调 2 分钟（结束不动）；不保存就关掉
        hub.openSetDialog(0, draft: nil)
        tapIn("setDialog", "早 2 分")
        XCTAssertEqual(try start(), Fmt.hms(R + 60_000), "「早 2 分」开始往前调了 2 分钟")
        hub.close("setDialog")
        // 2. 第 1 组改到训练开始前 60 秒：训练开始提前 60 秒，所有组往后挪 60 秒（钟点不变）
        hub.openSetDialog(0, draft: nil)
        try setStart(R - 60_000); tapIn("setDialog", "保存")
        XCTAssertEqual(ft.active?.d("startedAt"), st - 60_000)
        XCTAssertEqual([ft.active?["laps"][0].d("t"), ft.active?["laps"][0].d("d"), ft.active?["laps"][1].d("t")], [560, 560, 820])
        // 3. 第 2 组开始改得比第 1 组结束还早：停在第 1 组结束，组前休息 0
        hub.openSetDialog(1, draft: nil)
        try setStart(R); tapIn("setDialog", "保存")
        XCTAssertEqual(ft.active?["laps"][1].d("rb"), 0)
        XCTAssertEqual(ft.active?["laps"][1].d("t"), 820, "开始停在上一组结束，结束不跟着往后推")
        XCTAssertEqual((ft.active?["laps"][1].d("t") ?? 0) - (ft.active?["laps"][1].d("d") ?? 0), 560, "开始最早到上一组结束")
        // 4. 做组时改开始：最早到上一组结束；第 1 组前没有组时可以早于训练开始
        var a = try XCTUnwrap(ft.active); a["setAt"] = .num(900); ft.active = a
        // 2.45 改时间能撤销：放回改之前的
        let undo = hub.activeUndo(); _ = ft.moveSetStart(870); undo()
        XCTAssertEqual(ft.active?.d("setAt"), 900, "撤销放回改之前的开始")
        XCTAssertEqual(ft.moveSetStart(850)?.lo, false); XCTAssertEqual(ft.active?.d("setAt"), 850)
        hub.openSetStart()
        XCTAssertNotNil(dialog("setStartDialog")?.nodes.first { $0.k == "line" && $0.parts.first?.t == "开始" }, "做组时改开始：时、分、秒三个框")
        if (try? snapDir()) != nil { try sheet("99-这组几点开始", "setStartDialog"); try sheet("99b-这组几点开始-浅色", "setStartDialog", light: true) }
        // 2.45 窗口开着时这组已经记了：点保存只关窗口，不改
        a = try XCTUnwrap(ft.active); a["setAt"] = nil; ft.active = a
        tapIn("setStartDialog", "保存")
        XCTAssertNil(dialog("setStartDialog")); XCTAssertNil(ft.active?.n("setAt"))
        a = try XCTUnwrap(ft.active); a["setAt"] = .num(850); ft.active = a
        XCTAssertEqual(ft.moveSetStart(0)?.lo, true); XCTAssertEqual(ft.active?.d("setAt"), 820)
        a = try XCTUnwrap(ft.active); a["laps"] = .arr([]); a["setAt"] = .num(10); ft.active = a
        let st2 = try XCTUnwrap(ft.active?.d("startedAt"))
        XCTAssertEqual(ft.moveSetStart(-30)?.shift, 30); XCTAssertEqual([ft.active?.d("setAt"), ft.active?.d("startedAt")], [0, st2 - 30_000])
        // 5. 改训练开始（结束不动）：组往后挪；开练 10 秒内开始的第 1 组跟着提前
        var ss: [JSON] = [["t": .num(245), "d": .num(240)], ["t": .num(400), "d": .num(100), "rb": .num(55)]]
        FT.moveSets(&ss, 300)
        XCTAssertEqual(ss.map { [$0.d("t"), $0.d("d")] }, [[545, 545], [700, 100]])
        ss = [["t": .num(300), "d": .num(100)]]; FT.moveSets(&ss, 300)
        XCTAssertEqual([ss[0].d("t"), ss[0].d("d")], [600, 100], "第 1 组不是一开练就开始的：只挪，不变长")
        // 6. 编辑记录：只改这组、不挪（keep），开始可以是负的，保存记录时再一起挪
        var ls: [JSON] = [["t": .num(300), "d": .num(300)]]
        XCTAssertEqual(FT.spanLap(&ls, 0, start: -120, d: 420, keep: true)?.shift, 0)
        XCTAssertEqual([ls[0].d("t"), ls[0].d("d")], [300, 420])
    }

    /// 2.26 打了数字、键盘没收：往下拉先问；「继续编辑」面板弹回来，数还在；关掉后没交出去的数不会留到下次
    func testEditSetPullDown() async throws {
        try seed(active: true)
        let old = try XCTUnwrap(ft.active?["laps"][0].d("r"))
        func field() throws -> MCtl { try XCTUnwrap(dialog("setDialog")?.nodes.first { $0.t == "次数" }?.c) }
        hub.openSetDialog(0, draft: nil)
        XCTAssertEqual(dialog("setDialog")?.dirty, false)
        hub.mirror(try field().r, "input", "17")
        let d = try XCTUnwrap(dialog("setDialog")); XCTAssertTrue(d.dirty, "打了字就算改过：往下拉不直接关")
        // 真的把面板拉下去（系统关掉面板后告诉 App）。云上慢：等到出现为止，最多 20 秒
        let r = root!
        func until(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<200 { if ok() { return }; try await Task.sleep(nanoseconds: 100_000_000) }
            XCTFail("等不到：\(what)")
        }
        func settled() -> UIViewController? { r.presentedViewController.flatMap { $0.isBeingPresented || $0.isBeingDismissed || $0.transitionCoordinator != nil ? nil : $0 } }
        try await until("面板弹出来") { settled() != nil }
        let vc = try XCTUnwrap(r.presentedViewController), pc = try XCTUnwrap(vc.presentationController)
        vc.dismiss(animated: false) { r.presentationControllerDidDismiss(pc) }
        try await until("先问保存不保存") { settled() is UIAlertController }
        XCTAssertEqual(hub.stack.count, 2); XCTAssertTrue(hub.isOpen("setDialog"))
        tapIn(try XCTUnwrap(hub.stack.last?.id), "继续编辑")
        try await until("面板弹回来（不能看不见又点不开）") { settled().map { !($0 is UIAlertController) } ?? false }
        XCTAssertTrue(hub.isOpen("setDialog")); XCTAssertEqual(try field().v, "17")
        // 键盘收起的那一下晚到（弹窗已经关了）：不能留到下一次
        hub.mirror(try field().r, "input", "99"); hub.close("setDialog"); hub.refreshNow()
        hub.openSetDialog(0, draft: nil); _ = dialog("setDialog"); tapIn("setDialog", "保存")
        XCTAssertEqual(ft.active?["laps"][0].d("r"), old, "没保存的数不会记到下次")
    }

    /// 2.26 点数字框的空白处算点在框上（不收键盘）；别的地方不算；被面板盖住的不算
    func testFieldArea() {
        let w = UIWindow(frame: UIScreen.main.bounds), vc = UIHostingController(rootView: Color.red.frame(width: 200, height: 50).background(FieldArea()))
        w.rootViewController = vc; w.makeKeyAndVisible(); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let c = CGPoint(x: w.bounds.midX, y: vc.view.safeAreaLayoutGuide.layoutFrame.midY)
        func hit(_ p: CGPoint) -> Bool { FieldArea.hit({ $0.convert(p, from: w) }, w) }
        XCTAssertTrue(hit(c)); XCTAssertTrue(hit(CGPoint(x: c.x - 90, y: c.y))); XCTAssertFalse(hit(CGPoint(x: c.x, y: c.y + 60)))
        vc.present(UIViewController(), animated: false); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(hit(c), "盖在面板下面的不算")
        w.isHidden = true
    }

    /// 2.28 防误触：锁屏 / 小组件上「开始第 N 组」点两下才算；App 里 1 秒内连点不算；开始后能撤销；内容没变不重存
    func testMisstart() async throws {
        AppState.disarmWait = 120; defer { AppState.disarmWait = AppState.armSec + 0.2 }
        try seed(active: true); let app = hub.app
        if app.session?.setAt != nil { XCTAssertTrue(app.tap(.lap, now: Date().addingTimeInterval(-30))); hub.refreshNow() }
        XCTAssertEqual(app.session?.can(.setstart), true); let laps = app.session?.laps, t = Date()
        // 锁屏：第一下只是变成「再点一下」，5 秒过了要重新点
        var ok = await app.press("setstart", now: t); XCTAssertTrue(ok)
        XCTAssertNil(app.session?.setAt, "第一下不开始"); XCTAssertEqual(app.widget.live?.armed(t), true, "锁屏没变成「再点一下」：started=\(String(describing: app.session?.started)) live.phase=\(String(describing: app.widget.live?.phase)) live.arm=\(String(describing: app.widget.live?.arm)) widget.arm=\(String(describing: app.widget.arm)) t=\(t)"); XCTAssertEqual(app.widget.live?.armed(t.addingTimeInterval(5.1)), false)
        ok = await app.press("setstart", now: t.addingTimeInterval(6)); XCTAssertTrue(ok); XCTAssertNil(app.session?.setAt, "过了 5 秒：又算第一下")
        ok = await app.press("next", now: t.addingTimeInterval(8)); XCTAssertTrue(ok); XCTAssertNotNil(app.session?.setAt, "5 秒内第二下：开始"); XCTAssertNil(app.widget.live?.arm)
        ok = await app.press("lap", now: t.addingTimeInterval(8.5)); XCTAssertFalse(ok, "刚开始 1 秒内再碰到不会记一组"); XCTAssertEqual(app.session?.laps, laps)
        hub.refreshNow()
        // 没点第二下：自己变回去
        XCTAssertTrue(app.tap(.unset)); hub.flushPending(); hub.refreshNow(); XCTAssertNil(ft.active?.n("setAt"), "撤销也记进数据")
        ok = await app.press("setstart", now: t.addingTimeInterval(20)); let arm = try XCTUnwrap(app.widget.live?.arm)
        await app.disarm(arm.addingTimeInterval(1)); XCTAssertNotNil(app.widget.live?.arm, "不是这一次的不管"); await app.disarm(arm); XCTAssertNil(app.widget.live?.arm)
        // App 里：连点、撤销
        hub.timer(.act(.setstart)); let t2 = Date().addingTimeInterval(30)
        if app.session?.setAt == nil { XCTAssertTrue(app.tap(.setstart, now: t2)) }
        XCTAssertFalse(app.tap(.lap, now: Date()) && app.tap(.setstart, now: Date()), "连点不会又开始下一组")
        XCTAssertEqual(AppState.showing("fittime-rest-done", sound: true), [], "2.39 App 开着：休息到点不弹横幅"); XCTAssertEqual(AppState.showing("fittime-rest-pre", sound: true), []); XCTAssertEqual(AppState.showing("fittime-rest-long", sound: true), [.banner, .sound])
        XCTAssertEqual(AppState.showing("fittime-rest-late", sound: false), [.banner]); XCTAssertEqual(AppState.showing("x", sound: true), []); XCTAssertEqual(AppState.showing("fittime-rest-late", sound: true, quiet: true), [])
        XCTAssertEqual(AppState.showing("fittime-rest-done", sound: true, active: false), [.banner, .sound], "2.39 正在锁屏：App 自己不响，让系统响")
        XCTAssertEqual(AppState.showing("fittime-rest-done", sound: true, quiet: true, active: false), [])
        let one = AlertPlan.Item(key: .done, at: t, title: "", body: "")
        XCTAssertEqual(AppState.stale(AppState.alertIds, [one]), ["fittime-rest-pre", "fittime-rest-late", "fittime-rest-long"], "马上要重排的不先删：不然新排的可能一起被删")
        // 内容没变：不重存、不刷小组件
        hub.refreshTimer(); let n = app.saves; hub.refreshTimer(); hub.refreshTimer(); XCTAssertEqual(app.saves, n)
        // 链接 / 通知进来的「开始」只打开 App
        if app.session?.setAt != nil { _ = app.tap(.unset); hub.flushPending() }
        hub.perform("setstart"); await Task.yield(); XCTAssertNil(app.session?.setAt)
        XCTAssertTrue(LiveActivity.tells(.active)); XCTAssertFalse(LiveActivity.tells(.background) || LiveActivity.tells(.inactive), "在后台没开起来：先不说")
    }

    /// 2.53 锁屏点了第一下（「再点一下」），锁屏更新慢、网页的新状态晚到（按真实时间已经过了 5 秒）：不能把「再点一下」清掉
    /// （以前按当下时间判断，云上模拟器慢时 testMisstart 偶尔失败；到点由 disarm 清）
    func testArmKeptWhenLiveLate() async throws {
        AppState.disarmWait = 120; defer { AppState.disarmWait = AppState.armSec + 0.2 }
        try seed(active: true); let app = hub.app
        if app.session?.setAt != nil { XCTAssertTrue(app.tap(.lap, now: Date().addingTimeInterval(-30))) }
        hub.flushPending(); hub.refreshNow()
        XCTAssertTrue(app.pending.isEmpty, "先交完：网页状态才会被听")
        let t = Date().addingTimeInterval(60) // 按下的时间放在后面，等锁屏更新多久都不会先过期
        let ok = await app.press("setstart", now: t); XCTAssertTrue(ok)
        let arm = try XCTUnwrap(app.widget.live?.arm, "第一下：变成「再点一下」")
        let lv = try XCTUnwrap(ft.liveActivityState(), "网页这时的锁屏状态"); app.pageLive(lv.any, now: arm.addingTimeInterval(5)) // 过期 5 秒才到
        XCTAssertEqual(app.widget.live?.arm, arm, "网页状态晚到也不清掉；到点由 disarm 清")
        app.pageLive(lv.any, now: arm.addingTimeInterval(11)); XCTAssertNil(app.widget.live?.arm, "过期 10 秒以上的不抄")
    }

    /// 2.39 灵动岛上「开始第 N 组」点一下就开始；刚记完一组手快多点的不算
    func testIslandStart() async throws {
        try seed(active: true); let app = hub.app, t = Date().addingTimeInterval(60)
        if app.session?.setAt != nil { XCTAssertTrue(app.tap(.lap, now: Date().addingTimeInterval(-30))); hub.refreshNow() }
        var ok = await app.press("setstart1", now: t); XCTAssertTrue(ok); XCTAssertNotNil(app.session?.setAt); XCTAssertNil(app.widget.live?.arm)
        ok = await app.press("lap", now: t.addingTimeInterval(5)); XCTAssertTrue(ok); XCTAssertNil(app.session?.setAt)
        ok = await app.press("setstart1", now: t.addingTimeInterval(5.4)); XCTAssertFalse(ok); XCTAssertNil(app.session?.setAt, "1 秒内多点的一下不会开始下一组")
    }

    /// 2.39「直接记一组」：先问；取消不记，点「记一组」才记；问的时候在锁屏上开始了一组，也不记
    func testDirectAsk() async throws {
        try seed(active: true); let app = hub.app
        if app.session?.setAt != nil { XCTAssertTrue(app.tap(.lap, now: Date().addingTimeInterval(-30))); hub.refreshNow() }
        XCTAssertEqual(app.session?.can(.lap), true); let laps = try XCTUnwrap(app.session?.laps), text = TimerFace.directText(try XCTUnwrap(app.session))
        func top() -> String? { hub.stack.last.flatMap { $0.id.hasPrefix("ask") ? $0.id : nil } }
        func until(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<200 { if ok() { return }; try await Task.sleep(nanoseconds: 50_000_000) }
            XCTFail("等不到：\(what)")
        }
        func answer(_ t: String) async throws {
            hub.timer(.direct); try await until("弹出确认框") { top() != nil }
            XCTAssertEqual(app.session?.laps, laps, "没确认之前不记")
            let id = try XCTUnwrap(top()); XCTAssertTrue(dialog(id)?.nodes.contains { $0.t == text } ?? false, text)
            if t == "锁屏开始" { XCTAssertTrue(app.tap(.setstart, now: Date().addingTimeInterval(-10))) }
            tapIn(id, t == "取消" ? "取消" : "记一组"); try await until("确认框关掉") { top() == nil }
            for _ in 0..<20 { await Task.yield() }
        }
        try await answer("取消"); XCTAssertEqual(app.session?.laps, laps)
        try await answer("锁屏开始"); XCTAssertEqual(app.session?.laps, laps, "问的时候训练变了：不记"); XCTAssertTrue(app.tap(.unset))
        try await answer("记一组"); try await until("记上了") { app.session?.laps == laps + 1 }
    }

    /// 2.31 刚结束 / 刚开始训练：离开 App 时再叫小组件刷新一次，只补一次；训练状态没换就不补（省电）
    func testWidgetReloadOnLeave() throws {
        try seed(active: true); let app = hub.app
        XCTAssertNotNil(app.widget.live); XCTAssertTrue(app.pending.isEmpty)
        app.left(); XCTAssertFalse(app.left(), "没换状态不补")
        app.pageLive(nil); XCTAssertNil(app.widget.live)
        XCTAssertTrue(app.left(), "刚结束：补刷一次"); XCTAssertFalse(app.left(), "只补一次")
        hub.refreshNow(); XCTAssertNotNil(app.widget.live)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(app.left(), "离开 App 时已经补过")
    }

    /// 2.26 锁屏实时活动：熄屏和亮屏一样大，都不超过系统给的 160；顺便截图
    /// 2.46 休息还剩 20 分钟：以前只留 60 秒，云上模拟器慢时量完亮屏休息就到点了，熄屏量的成了「休息够了」
    func testLockSize() throws {
        let now = Date()
        func st(_ phase: String, _ lr: Int? = nil) -> FitTimeAttributes.ContentState {
            .init(ex: "单臂哑铃划船", phase: phase, setNo: 2, setOf: 4, startAt: now.addingTimeInterval(-1500), setAt: now.addingTimeInterval(-25), restAt: now.addingTimeInterval(-30),
                  restEnd: now.addingTimeInterval(1200), endAt: now.addingTimeInterval(3600), pausedSec: 1500, tgt: "62.5kg×8", lr: lr, ok: ["setstart", "side", "lap"]).cleaned()
        }
        let dir = ProcessInfo.processInfo.environment["SNAP_DIR"] ?? ""
        for (n, s, stale) in [("休息", st("rest"), false), ("休息够了", st("rest"), true), ("做组", st("set"), false), ("做组左右", st("set", 1), false), ("再点一下", { var x = st("rest"); x.arm = now.addingTimeInterval(600); return x }(), false), ("暂停", st("paused"), false), ("刚开始", st("ready"), false), ("做完", st("fin"), false)] {
            for light in [false, true] {
                func view(_ dim: Bool) -> AnyView { AnyView(LockView(s: s, stale: stale).environment(\.isLuminanceReduced, dim).environment(\.colorScheme, light ? .light : .dark).frame(width: 361)) }
                func size(_ dim: Bool) -> CGSize { UIHostingController(rootView: view(dim)).sizeThatFits(in: CGSize(width: 361, height: 1000)) }
                let a = size(false), b = size(true)
                XCTAssertEqual(a.height, b.height, accuracy: 0.5, "\(n)：熄屏 \(b.height)、亮屏 \(a.height)"); XCTAssertEqual(a.width, b.width, accuracy: 0.5, n)
                XCTAssertLessThanOrEqual(a.height, 154, "\(n)：\(a.height)")
                print("LOCKSIZE \(n) 亮屏 \(a.height) 熄屏 \(b.height)")
                guard !dir.isEmpty, ["休息", "再点一下", "做组左右", "暂停"].contains(n) else { continue }
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                for dim in [false, true] {
                    let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 200)); w.overrideUserInterfaceStyle = light ? .light : .dark
                    w.rootViewController = UIHostingController(rootView: view(dim).background(light ? Color.white : Color(white: 0.12), in: RoundedRectangle(cornerRadius: 22)).frame(maxWidth: .infinity, maxHeight: .infinity).background(light ? Color.gray.opacity(0.4) : Color.black).ignoresSafeArea())
                    w.makeKeyAndVisible(); RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                    try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("lock-\(n)-\(dim ? "熄屏" : "亮屏")-\(light ? "浅" : "深").png")); w.isHidden = true
                }
            }
        }
    }

    // MARK: 截图（一个测试最多 5 分钟，云上一张约 3 秒：再加新的就另开一个 testSnapshots…，别都塞在一起）

    private func snapDir() throws -> String {
        guard let dir = ProcessInfo.processInfo.environment["SNAP_DIR"], !dir.isEmpty else { throw XCTSkip("没设 SNAP_DIR") }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }
    private func shot(_ name: String, _ v: AnyView, light: Bool = false) throws {
        let dir = try snapDir(), w = UIWindow(frame: UIScreen.main.bounds)
        w.overrideUserInterfaceStyle = light ? .light : .dark
        w.rootViewController = UIHostingController(rootView: v)
        w.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
        try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        w.isHidden = true
    }
    private func sheet(_ name: String, _ id: String, light: Bool = false) throws {
        _ = dialog(id)
        try shot(name, AnyView(MirrorSheet(pages: root.pages, id: id, timer: root.model)), light: light)
    }

    func testSnapshots() throws {
        _ = try snapDir()
        try seed()
        try shot("60-设置", AnyView(SettingsView(pages: root.pages)))
        try shot("61-设置-浅色", AnyView(SettingsView(pages: root.pages)), light: true)
        for (i, sec) in ["types", "sync", "rcj", "data", "cycles", "exkind"].enumerated() {
            try shot("\(62 + i)-设置-\(hub.settingTitles[sec] ?? sec)", AnyView(NavigationStack { MirrorForm(nodes: root.pages.settings[sec] ?? [], act: { _, _, _ in }).navigationTitle(hub.settingTitles[sec] ?? sec) }))
        }
        for l in [false, true] { try shot("91-设置-Siri\(l ? "-浅色" : "")", AnyView(NavigationStack { MirrorForm(nodes: root.pages.settings["siri"] ?? [], act: { _, _, _ in }).navigationTitle("Siri 语句").navigationBarTitleDisplayMode(.inline) }), light: l) }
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

    func testSnapshotsPlans() throws {
        _ = try snapDir()
        try seed()
        // 2.32 按动作查记录、签名提示
        root.model.sign = Signing.note(Date().addingTimeInterval(86400), now: Date(), site: "http://host.example:1")
        for l in [false, true] {
            let s = l ? "-浅色" : ""
            try shot("92-签名提示\(s)", AnyView(TimerView(m: root.model)), light: l)
            try shot("93-动作记录\(s)", AnyView(NavigationStack { ExLogView(ex: "杠铃卧推") }), light: l)
            try shot("94-搜动作记录\(s)", AnyView(HistoryView(pages: root.pages, q: "推")), light: l)
        }
        // 2.33 日常记的渐进练法：没开始、计划、换计划、训练中
        for l in [false, true] {
            let s = l ? "-浅色" : ""
            try seed(rcj: 0)
            try shot("95-渐进-计划\(s)", AnyView(NavigationStack { MirrorForm(nodes: hub.panelNodes() ?? [], act: { _, _, _ in }) }), light: l)
            hub.openPick(); try sheet("96-渐进-换\(s)", "pickDialog", light: l); hub.close("pickDialog")
            try seed(rcj: 1)
            try shot("97-渐进-训练中\(s)", AnyView(TimerView(m: root.model)), light: l)
        }
        // 2.34 自己排的计划设练法：计划面板、动作设置（多组同重 8×8）、编辑计划
        for l in [false, true] {
            let s = l ? "-浅色" : ""
            try seed(prog: true)
            try shot("98-练法-计划\(s)", AnyView(NavigationStack { MirrorForm(nodes: hub.panelNodes() ?? [], act: { _, _, _ in }) }), light: l)
            hub.openItemDialog(ft.getPlan()[1], onSave: { _, _ in }); tapIn("itemDialog", "做满以后：减 5 秒，到 30 秒再加 1 kg ›")
            try sheet("99-练法-动作\(s)", "itemDialog", light: l); hub.close("itemDialog")
            hub.openTplEditor(nil, name: "新计划", items: ft.getPlan()); try sheet("100-练法-编辑计划\(s)", "tplEditDialog", light: l); hub.close("tplEditDialog")
        }
    }

    func testSnapshotsRecords() throws {
        _ = try snapDir()
        // 2.35 接着练并成一个记录、爬楼梯一天几次一行、设置里等着选的同名动作
        let real = ft.now; defer { ft.now = real }
        for l in [false, true] {
            let s = l ? "-浅色" : ""
            try seedMerge()
            hub.openRecord(.finish); try sheet("101-合并-结束\(s)", "editDialog", light: l); tapIn("editDialog", "保存"); hub.refreshPages()
            root.pages.openRows = [try XCTUnwrap(root.pages.history.first?.multi.first).k]
            try shot("102-合并-记录\(s)", AnyView(HistoryView(pages: root.pages)), light: l)
            try shot("103-合并-详情\(s)", AnyView(NavigationStack { RecordView(pages: root.pages, id: "am") }), light: l)
            ft.rcjState = ["connected": true]; ft.rcjAsk = ["am": ["at": 0, "list": [["name": "杠铃卧推", "type": "s", "own": [], "ft": []]]]]; hub.refreshNow()
            try shot("104-同名-设置\(s)", AnyView(NavigationStack { MirrorForm(nodes: root.pages.settings["rcj"] ?? [], act: { _, _, _ in }) }), light: l)
            ft.rcjState = nil
        }
        // 2.36 每种运动写成什么（折叠 / 展开）、选动作、添加运动、记录里换一档
        for l in [false, true] {
            let s = l ? "-浅色" : ""
            try seedSport()
            func rcj() -> AnyView { AnyView(NavigationStack { MirrorForm(nodes: root.pages.settings["rcj"] ?? [], act: { _, _, _ in }) }) }
            try shot("105-运动-设置折叠\(s)", rcj(), light: l)
            tap(root.pages.settings["rcj"] ?? [], "每种运动写成什么"); try shot("106-运动-设置展开\(s)", rcj(), light: l)
            tap(root.pages.settings["rcj"] ?? [], "骑行"); try sheet("107-运动-选动作\(s)", "sportPick", light: l); hub.close("sportPick")
            hub.openAddSport(); try sheet("108-运动-添加\(s)", "addSport", light: l); hub.close("addSport")
            hub.openTypeDialog(nil, name0: "晨跑"); try sheet("109-运动-自己写\(s)", "typeDialog", light: l); hub.close("typeDialog")
            hub.openRecord(.edit, ft.workouts.first { $0.s("id") == "s1" }, view: true); try sheet("110-运动-详情\(s)", "editDialog", light: l)
            tapIn("editDialog", "编辑"); try sheet("111-运动-编辑\(s)", "editDialog", light: l); hub.close("editDialog")
            ft.rcjState = nil
        }
    }

    private func seedSport() throws { try seed(sport: true); ft.rcjState = ["connected": true]; hub.form["r.sports"] = nil; hub.refreshNow() }

    /// 2.36 设置里每种运动写成什么、添加运动从列表里点、记录里只改这一次
    func testSports() throws {
        try seedSport(); defer { ft.rcjState = nil; ft.rcjQueue = [] }
        var rcj: [MNode] { hub.refreshNow(); return root.pages.settings["rcj"] ?? [] }
        XCTAssertFalse(rcj.contains { $0.t == "骑行" }, "平时折叠")
        tap(rcj, "每种运动写成什么"); XCTAssertEqual(rcj.first { $0.t == "骑行" }?.s, "骑行(19–22km/h) ›")
        tap(rcj, "骑行")
        let names = { (id: String) in self.all(self.dialog(id)?.nodes ?? []).filter { $0.0.k == "item" }.map { $0.0.t } }
        XCTAssertEqual(names("sportPick"), ["骑行(19–22km/h)", "骑行(休闲 <16km/h)", "不写进日常记"], "推荐里只有像的")
        tapOpt("sportPick", "游泳"); XCTAssertEqual(names("sportPick"), ["蛙泳", "自由泳"])
        tapIn("sportPick", "自由泳"); XCTAssertNil(dialog("sportPick")); XCTAssertEqual(ft.sportTo("cycle")?.s("name"), "自由泳")
        tap(rcj, "骑行"); tapIn("sportPick", "不写进日常记"); XCTAssertNil(ft.sportTo("cycle")); XCTAssertEqual(rcj.first { $0.t == "骑行" }?.s, "不写 ›")
        tap(rcj, "每种运动写成什么"); XCTAssertFalse(rcj.contains { $0.t == "骑行" }, "再点一下收起")
        // 添加运动：点一个就配好
        hub.openAddSport(); tapIn("addSport", "羽毛球"); XCTAssertNil(dialog("addSport"))
        let id = try XCTUnwrap(ft.settings.a("types").last?.str); XCTAssertEqual(ft.typeById[id]?.name, "羽毛球"); XCTAssertEqual(ft.sportTo(id)?.s("name"), "羽毛球")
        hub.openTypeDialog(nil, name0: "晨跑"); XCTAssertTrue(dialog("typeDialog")?.nodes.contains { $0.t == "练完写进日常记的「慢跑」，自动配好了" } ?? false); hub.close("typeDialog")
        // 记录：只改这一次
        hub.openRecord(.edit, ft.workouts.first { $0.s("id") == "s1" }, view: true)
        XCTAssertTrue(dialog("editDialog")?.nodes.contains { $0.t == "写成「慢跑」· 强度 7" } ?? false)
        tapIn("editDialog", "编辑"); tapIn("editDialog", "慢跑 ›"); tapIn("sportPick", "跑步(10km/h)"); tapIn("editDialog", "保存")
        XCTAssertEqual(ft.workouts.first { $0.s("id") == "s1" }?["rcjTo"].s("name"), "跑步(10km/h)"); XCTAssertEqual(ft.sportTo("run")?.s("name"), "慢跑", "默认不变")
    }

    /// 2.35 晚上 20:00 接着早上 07:30 的推练、今天爬了 3 次楼梯，正停在结束弹窗（时间写死在今天，几点跑都一样）
    private func seedMerge() throws {
        try seed()
        let d0 = Fmt.dayStart(ft.now()), h = { (x: Int, m: Int) in d0 + Double(x * 60 + m) * 60_000 }
        ft.now = { h(20, 31) }
        func w(_ id: String, _ type: String, _ at: Double, _ sec: Double, _ x: JSON) -> JSON {
            var o: JSON = ["id": .str(id), "type": .str(type), "startedAt": .num(at), "durationSec": .num(sec), "endedAt": .num(at + sec * 1000), "rpe": 5, "note": "", "updatedAt": .num(at)]
            for (k, v) in x.obj ?? [:] { o[k] = v }
            return o
        }
        let s: (String, Double) -> JSON = { ["ex": .str($0), "w": 60, "r": 8, "t": .num($1), "rest": 90] }
        ft.workouts = ft.workouts.filter { Fmt.dayKey($0.d("startedAt")) != Fmt.dayKey(d0) } + [
            w("am", "strength", h(7, 30), 1200, ["split": ["scheme": "ppl", "day": "push"], "rpe": 7, "note": "肩有点紧", "sets": [s("杠铃卧推", 100), s("杠铃卧推", 400), s("杠铃卧推", 700)]]),
            w("c1", "stairs", h(8, 10), 480, ["sets": [["d": 470, "t": 475]]]), w("c2", "stairs", h(12, 30), 420, [:]), w("c3", "stairs", h(18, 20), 540, ["rpe": 7, "note": "有点喘"])]
        ft.active = ["type": "strength", "startedAt": .num(h(20, 0)), "pausedMs": 0, "pausedAt": .num(h(20, 30)), "finishHold": true, "split": ["scheme": "ppl", "day": "push"],
                     "laps": [s("杠铃卧推", 90), s("杠铃卧推", 300)]]
        hub.refreshTimer(); hub.refreshPages(); hub.refreshNow()
    }

    /// 2.35 接着今天那次练：结束弹窗最上面说合成一个、丢掉只丢这一段；记录页一行，点开看每次
    func testMerge() throws {
        let real = ft.now; defer { ft.now = real }
        try seedMerge()
        hub.openRecord(.finish)
        let d = try XCTUnwrap(dialog("editDialog"))
        XCTAssertEqual(d.nodes.first?.t, "🔗 和今天 07:30 那次合成一个记录"); XCTAssertEqual(d.nodes.first?.s, "分 2 段练，一共 50 分钟 · 5 组；中间歇的时间不算")
        tapOpt("editDialog", "拉"); XCTAssertNotEqual(dialog("editDialog")?.nodes.first?.t, "🔗 和今天 07:30 那次合成一个记录", "换一天就不合")
        tapOpt("editDialog", "推")
        tapIn("editDialog", "保存")
        XCTAssertNil(ft.active); XCTAssertEqual(ft.workouts.first { $0.s("id") == "am" }?.a("parts").count, 2)
        hub.refreshPages()
        let g = try XCTUnwrap(root.pages.history.first)
        XCTAssertEqual(g.rows([]).count, 2, "力量一行、爬楼梯一行")
        XCTAssertEqual(g.rows([try XCTUnwrap(g.multi.first).k]).count, 5)
        XCTAssertEqual(root.pages.item("am")?.parts.map(\.v), ["20 分钟 · 3 组", "30 分钟 · 2 组"])
    }

    /// 2.35 日常记里有同名的动作：正填着记录先等着，关了再问；设置里也能点开选
    func testAskSame() async throws {
        try seed()
        ft.rcjState = ["connected": true]
        ft.rcjAsk = ["m1": ["at": .num(ft.now()), "list": [["name": "杠铃卧推", "type": "s", "own": [["reps": 8, "kg": 40], ["reps": 8, "kg": 40]], "ft": [["reps": 8, "kg": 60], ["reps": 8, "kg": 60], ["reps": 7, "kg": 60]]],
                                                              ["name": "爬楼梯", "type": "c", "own": [], "ft": [], "min": [20, 23]]]]]
        hub.refreshNow()
        XCTAssertTrue(all(root.pages.settings["rcj"] ?? []).contains { $0.1?.t == "有 2 个同名动作等你选" })
        hub.openRecord(.new)
        let t = Task { await hub.askSame() }
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertFalse(hub.stack.contains { $0.id.hasPrefix("ask") }, "正在补录：先不问")
        hub.close("editDialog")
        for _ in 0..<100 where !hub.stack.contains(where: { $0.id.hasPrefix("ask") }) { try await Task.sleep(nanoseconds: 50_000_000) }
        let id = try XCTUnwrap(hub.stack.last?.id), d = try XCTUnwrap(dialog(id))
        XCTAssertEqual(d.t, "日常记里已经有这 2 个动作")
        XCTAssertEqual(d.nodes.first?.t, "杠铃卧推\n日常记：40 kg × 8/8\nFitTime：60 kg × 8/8/7\n\n爬楼梯\n日常记：20 分钟\nFitTime：23 分钟")
        XCTAssertEqual(all(d.nodes).compactMap { $0.1?.t }.filter { !$0.isEmpty }, ["用 FitTime 的", "两份都留", "日常记的不动", "以后再说"])
        if let dir = ProcessInfo.processInfo.environment["SNAP_DIR"], !dir.isEmpty {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            // 补录窗口收完，提示框才弹出来：等它真的在最上面
            func top() -> UIViewController? { var v: UIViewController? = root; while let n = v?.presentedViewController { v = n }; return v }
            for _ in 0..<100 where !((top() as? UIAlertController).map { !$0.isBeingPresented } ?? false) { try await Task.sleep(nanoseconds: 50_000_000) }
            XCTAssertEqual((top() as? UIAlertController)?.title, d.t)
            for light in [false, true] {
                win.overrideUserInterfaceStyle = light ? .light : .dark
                try await Task.sleep(nanoseconds: 1_200_000_000)
                let img = UIGraphicsImageRenderer(bounds: win.bounds).image { _ in _ = win.drawHierarchy(in: win.bounds, afterScreenUpdates: true) }
                try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("105-同名询问-\(light ? "浅" : "深").png"))
            }
        }
        tapIn(id, "两份都留"); await t.value
        XCTAssertEqual(ft.rcjSame.s("m1"), "both"); XCTAssertEqual(ft.rcjQueue, ["m1"], "排进队列重新发")
        ft.rcjState = nil
    }

    /// 2.33 日常记的次数区间：「今天的计划」里写 8～12，建议那行用日常记的原因；在 FitTime 改过的照旧
    func testRcjGoals() throws {
        try seed(rcj: 0)
        hub.openPick()
        let d = try XCTUnwrap(dialog("pickDialog"))
        XCTAssertTrue(all(d.nodes).contains { $0.0.t.contains("3×8～12") }, "换计划的预览")
        hub.close("pickDialog")
        XCTAssertTrue(all(hub.panelNodes() ?? []).contains { $0.0.s.contains("3×8～12") }, "计划面板")
        XCTAssertEqual(root.model.info.pg?.short, "上次休息 60 秒全做满了，减 5 秒")
        try seed(rcj: 2)
        XCTAssertFalse(all(hub.panelNodes() ?? []).contains { $0.0.s.contains("～") }, "在 FitTime 改过的")
    }

    /// 2.34 自己排的计划设练法：计划里写 8～10 和推到的重量；动作设置换练法、常用组合、没改原样留着；整个计划一次设
    func testProgDialog() throws {
        try seed(prog: true)
        XCTAssertTrue(all(hub.panelNodes() ?? []).contains { $0.0.s.contains("3×8～10 · 62.5kg") }, "计划面板")
        var saved: PItem?
        let plan = ft.getPlan()
        hub.openItemDialog(plan[1], onSave: { it, _ in saved = it })
        tapIn("itemDialog", "好")
        XCTAssertEqual(saved, plan[1], "没改：原样（from 不变）")
        hub.openItemDialog(plan[6], onSave: { it, _ in saved = it })
        tapOpt("itemDialog", "多组同重")
        XCTAssertTrue(all(dialog("itemDialog")?.nodes ?? []).contains { $0.0.t.hasPrefix("接下来会这样") }, "阶梯")
        tapOpt("itemDialog", "5×5"); tapIn("itemDialog", "好")
        XCTAssertEqual(saved?.sets, 5); XCTAssertEqual(saved?.reps, 5); XCTAssertEqual(saved?.rest, 180)
        XCTAssertEqual(saved?.prog?.s("k"), "same"); XCTAssertEqual(saved?.prog?.d("dec"), 0); XCTAssertEqual(saved?.prog?.s("from"), Fmt.dayKey(ft.now()))
        hub.openItemDialog(plan[0], onSave: { it, _ in saved = it })
        tapOpt("itemDialog", "固定"); tapIn("itemDialog", "好")
        XCTAssertNil(saved?.prog); XCTAssertEqual(saved?.w, 62.5, "改回固定：按练到的重量")
        hub.openItemDialog(plan[5], onSave: { it, _ in saved = it })
        XCTAssertFalse(all(dialog("itemDialog")?.nodes ?? []).contains { $0.0.t == "练法" }, "计时的没有练法")
        hub.close("itemDialog")
        hub.openTplEditor(nil, name: "新计划", items: plan)
        XCTAssertTrue(all(dialog("tplEditDialog")?.nodes ?? []).contains { $0.0.s.contains("次数区间：都到 10 次加 2.5 kg") }, "练法那行")
        hub.close("tplEditDialog")
        try seed()
        let fill = try XCTUnwrap(root.pages.settings["main"]?.first { $0.t == "没设练法的动作怎么加量" }, "设置改名")
        XCTAssertNotNil(fill.c)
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
        hub.timer(.act(.setstart)); hub.refreshNow(); XCTAssertTrue(hub.app.tap(.lap, now: Date().addingTimeInterval(2))); hub.refreshNow(); hub.refreshNow()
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
