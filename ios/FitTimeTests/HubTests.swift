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
        hub.panelEditing = false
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
        XCTAssertNotNil(root.pages.settings["sync"])
    }

    func testPickAndTemplate() throws {
        try seed()
        let panel = try XCTUnwrap(root.model.panel)
        XCTAssertTrue(panel.first?.t.hasPrefix("今天练：") == true, "第一行是今天练什么")
        tap(panel, "换")
        let pick = try XCTUnwrap(dialog("pickDialog"))
        XCTAssertTrue(pick.nodes.contains { $0.t == "📋 周末胸背" })
        tap(pick.nodes, "📋 周末胸背")
        XCTAssertEqual(ft.curTpl()?.s("id"), "t1")
        XCTAssertNil(dialog("pickDialog"), "选了就关")
        XCTAssertEqual(ft.getPlan().map(\.ex), ["杠铃卧推", "引体向上"])
        XCTAssertTrue(root.model.panel?.first?.t == "今天练：周末胸背")
    }

    func testExerciseSearch() throws {
        try seed()
        let panel = try XCTUnwrap(root.model.panel)
        tap(panel, "＋ 加动作")
        var d = try XCTUnwrap(dialog("exPickDialog"))
        let q = try XCTUnwrap(d.nodes.first?.c)
        hub.mirror(q.r, "input", "卧推")
        d = try XCTUnwrap(dialog("exPickDialog"))
        let hits = d.nodes.filter { $0.k == "item" }.map(\.t)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { $0.contains("卧推") }, "\(hits)")
        tap(d.nodes, "哑铃卧推")
        let item = try XCTUnwrap(dialog("itemDialog"), "选了动作接着问组数次数")
        tap(item.nodes, "加入计划")
        XCTAssertTrue(ft.getPlan().contains { $0.ex == "哑铃卧推" })
    }

    func testRecordNewAndFinish() throws {
        try seed()
        let n = ft.workouts.filter { !$0.b("deleted") }.count
        hub.openRecord(.new)
        let d = try XCTUnwrap(dialog("editDialog"))
        tap(d.nodes, "保存")
        XCTAssertEqual(ft.workouts.filter { !$0.b("deleted") }.count, n + 1)

        try seed(active: true)
        hub.timer(.finish)
        let f = try XCTUnwrap(dialog("editDialog"))
        XCTAssertTrue(f.t.hasPrefix("完成训练"))
        tap(f.nodes, "保存")
        XCTAssertNil(ft.active, "保存后训练结束")
        XCTAssertEqual(ft.workouts.filter { !$0.b("deleted") }.count, n + 1)
    }

    func testEditSet() throws {
        try seed(active: true)
        hub.openSetDialog(0, draft: nil)
        let d = try XCTUnwrap(dialog("setDialog"))
        let r = try XCTUnwrap(d.nodes.first { $0.t == "次数" }?.c)
        hub.mirror(r.r, "set", "10")
        tap(d.nodes, "保存")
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
        for (i, sec) in ["types", "sync", "rcj", "data"].enumerated() {
            try shot("6\(2 + i)-设置-\(hub.settingTitles[sec] ?? sec)", AnyView(NavigationStack { MirrorForm(nodes: root.pages.settings[sec] ?? [], act: { _, _, _ in }).navigationTitle(hub.settingTitles[sec] ?? sec) }))
        }
        hub.openPick(); try sheet("66-今天练什么", "pickDialog")
        hub.openExSearch(title: "换动作", plan: ft.getPlan().map(\.ex), showPlan: true) { _ in }; try sheet("67-搜动作", "exPickDialog")
        hub.openTplList(); try sheet("68-我的计划", "tplDialog")
        hub.openItemDialog(ft.getPlan()[0], onSave: { _, _ in }); try sheet("69-动作设置", "itemDialog")
        hub.openRecord(.new); try sheet("70-补录", "editDialog")
        try seed(active: true)
        hub.timer(.finish); try sheet("71-结束训练", "editDialog")
        try seed(active: true)
        hub.openSetDialog(1, draft: nil); try sheet("72-改一组", "setDialog")
        root.go("timer", sec: "")
        try shot("73-计时页-训练中", AnyView(TimerView(m: root.model)))
        try seed()
        try shot("74-计时页-没开始", AnyView(TimerView(m: root.model)))
        try shot("75-计时页-浅色", AnyView(TimerView(m: root.model)), light: true)
    }
}
