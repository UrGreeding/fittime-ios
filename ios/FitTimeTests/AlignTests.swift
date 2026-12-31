import XCTest
import UIKit
import SwiftUI
@testable import FitTime

/// App 2.0：计时页和网页对齐（一起练、只看别的设备、日常记休息、登录提示、计划面板、改一组的实际时间）。
/// 数据是 tests/e2e/nativealign.mjs 在网页上生成的（align.json）；训练状态用 parity.json 里网页走过的训练。
/// 先检查读得对、每种情况显示什么，再截图（SNAP_DIR 设了才截，在云上跑）
@MainActor
final class AlignTests: XCTestCase {
    private func fixture() throws -> J {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "align", withExtension: "json"), "align.json 没打包进测试")
        return J(try JSONSerialization.jsonObject(with: Data(contentsOf: url)))
    }

    private func info(_ k: String) throws -> TimerInfo { try XCTUnwrap(TimerInfo.from(try fixture().d[k])) }
    private func nodes(_ k: String) throws -> [MNode] { MNode.list(try fixture().a(k)) }

    /// parity.json 第一个训练（力量）走到第 sec 秒的状态
    private func step(_ sec: Int) throws -> OfflineSession {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "parity", withExtension: "json"))
        let j = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let sc = try XCTUnwrap((j["scenarios"] as? [[String: Any]])?.first)
        var s = try XCTUnwrap(OfflineSession.from(sc["init"]))
        for st in sc["steps"] as? [[String: Any]] ?? [] {
            if (st["sec"] as? NSNumber)?.intValue ?? 0 > sec { break }
            let a = try XCTUnwrap(st["act"] as? [String: Any]), at = (a["at"] as? NSNumber)?.doubleValue ?? 0
            let n = { (k: String) in (a[k] as? NSNumber)?.doubleValue ?? 0 }
            let op: SessionAct? = {
                switch a["act"] as? String ?? "" {
                case "rest": return .rest(Int(n("sec")))
                case "edit": return .edit(w: n("w"), r: n("r"))
                case "pick": return (a["ex"] as? String).map { .pick($0) }
                case "lrtoggle": return .lr((a["on"] as? Bool) ?? false)
                case let x: return SessionAct(x)
                }
            }()
            _ = s.apply(try XCTUnwrap(op), now: Date(timeIntervalSince1970: at / 1000))
        }
        return s
    }

    private let t0 = Date(timeIntervalSince1970: 1_765_000_000)
    private let plan = [PlanItem(ex: "杠铃卧推", sets: 3, done: 1), PlanItem(ex: "单臂哑铃划船", sets: 2, done: 0), PlanItem(ex: "引体向上", sets: 2, done: 0)]

    func testRead() throws {
        let room = try info("tRoom")
        XCTAssertTrue(room.all); XCTAssertTrue(room.room)
        XCTAssertEqual(room.rm, TimerInfo.Room(code: "4821", turn: "小明", mine: false, tog: true, ahead: 1))
        XCTAssertEqual(room.sum, "今日 0 分钟 · 本周 0 / 150 · 连续 0 天")
        XCTAssertEqual(try info("tView").vn, "iPad")
        let rest = try info("tRest")
        XCTAssertTrue(rest.restDay); XCTAssertEqual(rest.rw, "跳过了推"); XCTAssertFalse(rest.days.isEmpty)
        XCTAssertTrue(try info("tAuth").auth.contains("登录"))
        let panel = try nodes("panel")
        XCTAssertEqual(panel.filter { $0.k == "item" && $0.ico != "gap" }.count, 6)
        XCTAssertEqual(panel.filter { $0.ico == "gap" }.count, 5, "动作之间的休息是浅色小行")
        XCTAssertEqual(panel.first { $0.k == "item" }?.ico, "cur")
        XCTAssertNotNil(panel.first { $0.k == "item" }?.c, "点一下换过去")
        // 2.21 / 网页 1.35.69：「编辑…」打开编辑窗（顶上一行说明改的是谁），每个动作下面一排 ↑ ✕
        // 网页 1.41.2 起窗口顶上先有「取消 / 添加」，下面才是说明
        XCTAssertEqual(try nodes("panelEdit").prefix(3).map(\.t), ["取消", "添加", "以后轮到「推」都按这个练"])
        XCTAssertEqual(try nodes("panelEdit").first { $0.k == "line" }?.parts.map(\.t), ["↑", "✕"])
        let d = MDialog(try fixture().o("setDlg"))
        XCTAssertEqual(d.t, "杠铃卧推 · 第 2 组")
        var all: [MCtl] = []
        for n in d.nodes {
            all += n.parts
            if let c = n.c { all.append(c) }
        }
        let nums: [String] = all.filter { $0.c == "num" }.map { $0.t }
        // 网页 1.37.14 起：开始（时、分、秒三个框）+「早 1 / 2 / 5 分」+ 用时（分、秒两个框）
        XCTAssertEqual(Array(nums.prefix(2)), ["重量 kg", "次数"]); XCTAssertEqual(nums.count, 7)
        XCTAssertEqual(all.filter { $0.c == "num" }.dropFirst(2).map(\.u), ["时", "分", "秒", "分", "秒"], "每个框的单位是紧跟在后面的那个")
        XCTAssertTrue(all.contains { $0.c == "btn" && $0.t == "早 2 分" }, "开始往前调的按钮")
    }

    func testFaces() throws {
        let resting = try step(60), now = t0.addingTimeInterval(100)
        // 一起练：等别人 / 轮到我
        var room = try info("tRoom")
        var f = TimerFace.make(resting, info: room, plan: plan, now: now)
        XCTAssertEqual([f.top, f.bottom, f.roomLine], ["等 小明 做完", "已休息", "👥 房间 4821 · 轮到：小明"])
        XCTAssertEqual(f.ring, .blue); XCTAssertEqual(f.progress, 0); XCTAssertNil(f.hue); XCTAssertFalse(f.adds); XCTAssertTrue(f.take)
        XCTAssertEqual(f.sum, "今日 0 分钟 · 本周 0 / 150 · 连续 0 天")
        room.rm?.mine = true
        f = TimerFace.make(resting, info: room, plan: plan, now: now)
        XCTAssertEqual([f.top, f.bottom, f.roomLine], ["轮到你了", "开始第 2 组", "👥 房间 4821 · 轮到你了"])
        XCTAssertEqual(f.ring, .green); XCTAssertEqual(f.bigTint, .green); XCTAssertFalse(f.take)
        // 只看别的设备：照样走，只有「在这台继续」
        var watched = try step(10); watched.ro = true
        f = TimerFace.make(watched, info: try info("tView"), plan: plan, now: t0.addingTimeInterval(51))
        XCTAssertEqual(f.subtitle, "在「iPad」上训练 · 这台只看"); XCTAssertEqual(f.big, "00:41")
        XCTAssertEqual(f.main, TimerFace.Button(title: "在这台继续", cmd: .takeover, tint: .blue))
        XCTAssertTrue(f.row.isEmpty); XCTAssertNil(f.weight); XCTAssertTrue(f.ro)
        XCTAssertFalse(watched.can(.lap)); XCTAssertTrue(watched.okActs.isEmpty)
        // 一起练时锁屏不给按钮，App 里照样能点
        var inRoom = try step(10); inRoom.rm = true
        XCTAssertTrue(inRoom.can(.lap)); XCTAssertTrue(inRoom.okActs.isEmpty)
        // 日常记今天休息：没有开始按钮，写为什么，下面选一天
        f = TimerFace.make(nil, info: try info("tRest"), plan: [], now: t0)
        XCTAssertNil(f.main); XCTAssertEqual(f.cardTitle, "😴 今天的计划：休息")
        XCTAssertEqual(f.hint, "日常记今天休息（跳过了推），不用练"); XCTAssertEqual(f.footLeft, "今天的计划 ›")
        XCTAssertEqual(f.skip, "跳过休息，练：拉", "2.20：休息日能跳过休息直接练下一天")
        // 2.59 设置里开着「休息日也能开始训练」（默认开着）：休息日也有「开始训练」，写清楚练的是下一天
        var restOk = try info("tRest"); restOk.restStart = true
        f = TimerFace.make(nil, info: restOk, plan: [], now: t0)
        XCTAssertEqual(f.main?.title, "开始训练"); XCTAssertEqual(f.main?.cmd, .webStart)
        XCTAssertEqual(f.cardTitle, "😴 今天的计划：休息")
        XCTAssertEqual(f.hint, "日常记今天休息（跳过了推），不用练。想练就直接开始，练下一个训练日「拉」")
        // 做组时没填次数：直接弹出来填
        var noReps = try step(10); noReps.queue[0].r = 0
        f = TimerFace.make(noReps, info: room, plan: plan, now: t0.addingTimeInterval(51))
        XCTAssertEqual(f.main, TimerFace.Button(title: "填好次数再记一组", cmd: .type, tint: .orange))
        // 还没有当前动作：打开计划面板选一个
        var none = try step(60); none.queue = []; none.extra = nil
        f = TimerFace.make(none, info: room, plan: [], now: now)
        XCTAssertEqual(f.main, TimerFace.Button(title: "先选一个动作", cmd: .openPanel, tint: .blue)); XCTAssertEqual(f.footLeft, "计划 ›")
    }

    /// 截图：SNAP_DIR 没设就跳过（只在云上测试时截）
    func testSnapshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAP_DIR"], !dir.isEmpty else { throw XCTSkip("没设 SNAP_DIR") }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let save = { (w: UIWindow, name: String) in
            let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        var mine = try info("tRoom"); mine.rm?.mine = true
        var watched = try step(10); watched.ro = true
        var start = try step(-1); start.id = 0
        let pages: [(String, OfflineSession?, TimerInfo, Double)] = [
            ("30-一起练-等别人", try step(60), try info("tRoom"), 100),
            ("31-一起练-轮到我", try step(60), mine, 100),
            ("32-只看别的设备", watched, try info("tView"), 51),
            ("33-日常记休息", nil, try info("tRest"), 0),
            ("34-登录提示", start, try info("tAuth"), 0),
        ]
        for (name, s, inf, sec) in pages {
            let root = RootController()
            let w = UIWindow(frame: UIScreen.main.bounds)
            w.overrideUserInterfaceStyle = .dark
            w.rootViewController = root
            w.makeKeyAndVisible()
            root.pages.ready = true
            root.model.fixedNow = t0.addingTimeInterval(sec)
            root.update(session: s, info: inf, plan: s == nil ? [] : plan)
            root.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            try save(w, name)
            w.isHidden = true
        }
        // 面板：计划（训练中）、计划编辑、房间卡片、改一组（网页的弹窗翻译过来）
        let m = TimerModel()
        m.session = try step(60); m.info = try info("tRoom"); m.plan = plan; m.fixedNow = t0.addingTimeInterval(100)
        m.panel = try nodes("panel"); m.room = try nodes("room")
        let pm = PagesModel(); let dlg = MDialog(try fixture().o("setDlg")); pm.dialogs = [dlg]
        let edit = TimerModel(); edit.session = m.session; edit.panel = try nodes("panelEdit")
        let views: [(String, AnyView)] = [
            ("35-计划面板", AnyView(PanelSheet(m: m))),
            ("36-计划编辑", AnyView(PanelSheet(m: edit))),
            ("37-房间卡片", AnyView(RoomSheet(m: m))),
            ("38-改一组", AnyView(MirrorSheet(pages: pm, id: dlg.id))),
        ]
        for (name, v) in views {
            let w = UIWindow(frame: UIScreen.main.bounds)
            w.overrideUserInterfaceStyle = .dark
            w.rootViewController = UIHostingController(rootView: v)
            w.makeKeyAndVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            try save(w, name)
            w.isHidden = true
        }
    }
}
