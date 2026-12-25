import XCTest
import SwiftUI
@testable import FitTime

/// App 1.8 的原生记录 / 统计 / 设置页和翻译过来的弹窗。数据是 tests/e2e/nativepages.mjs 在网页上生成的（pages.json，固定时间），
/// 先检查读得对，再截图（SNAP_DIR 设了才截，在云上跑）
@MainActor
final class PagesTests: XCTestCase {
    private func fixture() throws -> J {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "pages", withExtension: "json"), "pages.json 没打包进测试")
        return J(try JSONSerialization.jsonObject(with: Data(contentsOf: url)))
    }

    private func model() throws -> PagesModel {
        let j = try fixture(), m = PagesModel()
        m.setPages(j.d["pages"])
        m.setMirror(["set": j.d["set"] as Any, "titles": j.d["titles"] as Any, "dlgs": [] as [Any]])
        return m
    }

    /// App 2.13 起记录按月收起：tests/e2e/nativepages.mjs 生成的 months.json（12 月展开、11 月收起）
    private func monthsModel() throws -> PagesModel {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "months", withExtension: "json"), "months.json 没打包进测试")
        let j = J(try JSONSerialization.jsonObject(with: Data(contentsOf: url))), m = PagesModel()
        m.setPages(j.d["pages"])
        return m
    }

    func testMonths() throws {
        let m = try monthsModel()
        XCTAssertEqual(m.months.map(\.key), ["2025-12", "2025-11"])
        XCTAssertEqual(m.months.map(\.open), [true, false])
        XCTAssertEqual(m.months[1].sum, "4 次 · 3 小时 35 分")
        XCTAssertEqual(m.history.map(\.m), ["2025-12"], "收起的月份不发每天的记录")
        // 老格式（没有 months）照旧按天平铺
        XCTAssertTrue(try model().months.isEmpty)
    }

    func testRead() throws {
        let m = try model()
        XCTAssertTrue(m.ready)
        XCTAssertEqual(m.history.flatMap { $0.items.map(\.id) }, ["a", "b", "c", "d", "e"])
        let a = try XCTUnwrap(m.item("a"))
        XCTAssertEqual(a.ico, "🏋️"); XCTAssertEqual(a.d, "50:00")
        XCTAssertEqual(a.stats.map(\.k), ["时长", "组数", "容量", "RPE"])
        XCTAssertEqual(a.ex.map(\.n), ["杠铃卧推", "哑铃推举"]); XCTAssertEqual(a.ex[0].sets.count, 3)
        XCTAssertEqual(m.stats.kinds, ["s", "c"])
        let s = try XCTUnwrap(m.stats.s), c = try XCTUnwrap(m.stats.c)
        XCTAssertEqual(s.tiles.map(\.u), ["次", "组", "分钟"]); XCTAssertEqual(s.mode, "progress"); XCTAssertFalse(s.tips.isEmpty)
        XCTAssertEqual(s.bars.last?.l, "本周"); XCTAssertNil(s.goal); XCTAssertNotNil(c.goal, "有氧有建议的 150 分钟")
        XCTAssertEqual(m.stats.curve.ex, "杠铃卧推"); XCTAssertEqual(m.stats.curve.metric, "top"); XCTAssertEqual(m.stats.curve.pts.count, 3)
        for k in ["plan", "reps", "progress", "c"] { XCTAssertEqual(Array(StatsView.order[k]?.prefix(2) ?? []), ["sum", "tips"], k) }
        // 设置：一级分段、要点进去的几项
        let secs = MirrorForm.sections(m.settings["main"] ?? [])
        XCTAssertEqual(secs.map(\.title).filter { !$0.isEmpty }, ["训练", "休息提醒", "外观", "Apple 健康"])
        XCTAssertEqual((m.settings["main"] ?? []).filter { $0.k == "nav" }.map(\.to), ["cycles", "exkind", "types", "sync", "acct", "rcj", "data", "hkold"])
        let goal = try XCTUnwrap(m.settings["main"]?.first { $0.t == "每周总时长目标" }?.c)
        XCTAssertEqual([goal.c, goal.u], ["num", "分钟"])
        XCTAssertEqual(m.titles["sync"], "云端同步")
        // 弹窗
        let d = MDialog(try fixture().o("dlg"))
        XCTAssertEqual(d.t, "补录训练"); XCTAssertFalse(d.ask)
        XCTAssertEqual(d.nodes.filter { $0.k == "row" }.map(\.t).prefix(3), ["细节", "开始时间", "时长"])
        // 点进去的那一级没了：退回去
        m.setPath = ["acct", "acct.me"]
        m.setMirror(["set": ["main": [] as [Any], "acct": [] as [Any]], "titles": [:] as [String: Any], "dlgs": [] as [Any]])
        XCTAssertEqual(m.setPath, ["acct"])
    }

    func testActions() throws {
        let m = try model()
        var got: [String] = []
        m.act = { r, op, v in got.append("\(r) \(op) \(v.map { "\($0)" } ?? "-")") }
        let main = m.settings["main"] ?? []
        let gaps = try XCTUnwrap(main.first { $0.t == "计划里显示动作之间的休息" }?.c)
        m.act(gaps.r, "set", false)
        XCTAssertEqual(got, ["\(gaps.r) set false"])
    }

    /// 整页截图（SNAP_DIR 没设就跳过）
    func testSnapshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAP_DIR"], !dir.isEmpty else { throw XCTSkip("没设 SNAP_DIR") }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let m = try model()
        let dlg = MDialog(try fixture().o("dlg"))
        let mm = try monthsModel()
        m.dialogs = [dlg]
        // 2.30 统计页的几种显示（数据是 core.json 里对拍那份）
        let core = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "core", withExtension: "json"))
        let cj = J(try JSONSerialization.jsonObject(with: Data(contentsOf: core)))
        let cal = cj.o("idle").o("pages").o("stats").o("n").d["cal"] as Any
        let stat = { (i: Int) -> PagesModel in
            var n = cj.a("stat")[i].o("m").d; n["cal"] = cal
            let x = PagesModel(); x.setPages(["history": [] as [Any], "stats": ["n": n]] as [String: Any]); return x
        }
        let tall = CGRect(x: 0, y: 0, width: 393, height: 2500)
        let b = UIScreen.main.bounds, padL = CGRect(x: 0, y: 0, width: 1180, height: 820)
        let shots: [(String, Bool, AnyView, CGRect)] = [
            ("46-iPad横屏-统计", false, AnyView(StatsView(pages: stat(2))), padL),
            ("22a-统计-保持", false, AnyView(StatsView(pages: stat(0), moreOpen: true)), tall),
            ("22b-统计-加次数", true, AnyView(StatsView(pages: stat(1), openEx: "俯卧撑")), tall),
            ("22c-统计-加重量", false, AnyView(StatsView(pages: stat(2))), tall),
            ("22d-统计-有氧", true, AnyView(StatsView(pages: stat(1), kind: "c")), tall),
            ("47-iPad横屏-设置", false, AnyView(SettingsView(pages: m)), padL),
            ("48-iPad横屏-记录", false, AnyView(HistoryView(pages: m)), padL),
        ] + ([
            ("20-记录", false, AnyView(HistoryView(pages: m))),
            ("29-记录-按月", false, AnyView(HistoryView(pages: mm))),
            ("21-记录详情", false, AnyView(NavigationStack { RecordView(pages: m, id: "a") })),
            ("22-统计", false, AnyView(StatsView(pages: m))),
            ("23-设置", false, AnyView(SettingsView(pages: m))),
            ("24-设置-云端同步", false, AnyView(NavigationStack { MirrorForm(nodes: m.settings["sync"] ?? [], act: { _, _, _ in }).navigationTitle("云端同步") })),
            ("25-补录面板", false, AnyView(MirrorSheet(pages: m, id: dlg.id))),
            ("26-浅色-统计", true, AnyView(StatsView(pages: m))),
            ("27-浅色-设置", true, AnyView(SettingsView(pages: m))),
        ] as [(String, Bool, AnyView)]).map { ($0.0, $0.1, $0.2, b) }
        for (name, light, v, frame) in shots {
            let w = UIWindow(frame: frame)
            w.overrideUserInterfaceStyle = light ? .light : .dark
            w.rootViewController = UIHostingController(rootView: v)
            w.makeKeyAndVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            w.isHidden = true
        }
        // 整个 App：原生标签栏 + 原生统计页
        let root = RootController()
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.overrideUserInterfaceStyle = .dark
        w.rootViewController = root
        w.makeKeyAndVisible()
        root.pages.setPages(try fixture().d["pages"])
        root.go("history", sec: "")
        root.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
        try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("28-App-记录.png"))
        w.isHidden = true
    }
}
