import XCTest
import UIKit
import SwiftUI
@testable import FitTime

/// 原生计时页：每个状态显示什么（TimerFace），再把整页（含底部标签栏）截图存到 SNAP_DIR（云上测试时设，传回来做对照页）。
/// 状态都从 parity.json 里网页走过的训练来（原生照样走一遍），所以截的就是真实训练里会出现的样子
@MainActor
final class TimerViewTests: XCTestCase {
    private struct Shot { var name: String; var s: OfflineSession?; var now: Date; var info: TimerInfo; var light = false; var plan: [PlanItem]? = nil }

    /// 原生照 parity.json 走一遍，返回每一步（秒 → 那一步之后的状态）
    private func walk(_ i: Int) throws -> (OfflineSession, [Int: OfflineSession]) {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "parity", withExtension: "json"))
        let j = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let sc = try XCTUnwrap((j["scenarios"] as? [[String: Any]])?[i])
        let first = try XCTUnwrap(OfflineSession.from(sc["init"]))
        var s = first, out: [Int: OfflineSession] = [:]
        for st in sc["steps"] as? [[String: Any]] ?? [] {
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
            out[(st["sec"] as? NSNumber)?.intValue ?? 0] = s
        }
        return (first, out)
    }

    private func plan(_ s: OfflineSession?) -> [PlanItem] {
        guard let s = s, s.strength else { return [] }
        let n = { (ex: String) in (s.done ?? []).filter { $0.ex == ex }.count }
        return [("杠铃卧推", 3), ("单臂哑铃划船", 2), ("引体向上", 2)].map { PlanItem(ex: $0.0, sets: $0.1, done: n($0.0)) }
    }

    private func shots() throws -> [Shot] {
        let (s0, st) = try walk(0), (_, run) = try walk(1), (_, stairs) = try walk(2)
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let at = { (sec: Double) in t0.addingTimeInterval(sec) }
        var push = TimerInfo(title: "推（胸、肩）", ico: "🏋️", est: 1920, hint: "上次 60kg×8 都做满了 → 建议加到 62.5 kg · 最佳 60 kg", ws: 2.5)
        push.nx = "上斜哑铃卧推"; push.sy = "busy"; push.syt = "同步中" // App 2.7：下一个动作、顶上同步状态
        push.pg = .init(text: "上次（3天前 60kg 3 组 8/8/8）都做满了 → 建议加到 62.5 kg", short: "上次 8/8/8 做满 → 加到 62.5 kg", up: true, w: 62.5, r: 8); push.best = "最佳 60 kg" // App 2.6：单独一行 +「用这个」
        let row = TimerInfo(title: "推（胸、肩）", ico: "🏋️", est: 1500, hint: "", ws: 1)
        return [
            Shot(name: "01-开始前", s: s0, now: at(0), info: Self.startInfo27),
            Shot(name: "02-开始了还没做组", s: st[0], now: at(190), info: push),
            Shot(name: "03-做一组", s: st[10], now: at(51), info: push),
            Shot(name: "04-分左右-左边", s: st[310], now: at(326), info: row),
            Shot(name: "05-组间休息", s: st[60], now: at(100), info: TimerInfo(title: "推（胸、肩）", ico: "🏋️", est: 1800, ws: 2.5)),
            Shot(name: "06-休息超时", s: st[480], now: at(555), info: row),
            Shot(name: "07-暂停", s: st[230], now: at(260), info: push),
            Shot(name: "08-计划做完", s: st[720], now: at(760), info: TimerInfo(title: "推（胸、肩）", ico: "🏋️")),
            Shot(name: "09-连续-跑步", s: run[240], now: at(410), info: TimerInfo(title: "跑步", ico: "🏃")),
            Shot(name: "10-分组-爬楼休息", s: stairs[90], now: at(130), info: TimerInfo(title: "爬楼梯", ico: "🪜")),
            Shot(name: "11-浅色-组间休息", s: st[60], now: at(100), info: TimerInfo(title: "推（胸、肩）", ico: "🏋️", est: 1800, ws: 2.5), light: true),
            // 放最后：testFaces 按下标取前面的（2.49 放中间时下标全错了）
            // 2.49 真机上的样子：今天的计划列出来（8 个动作全列出来，同用户截图）、运动、换 / 跳过：最下面的「开始训练」不能被底栏挡住
            Shot(name: "01b-开始前-今天的计划", s: s0, now: at(0), info: Self.todayInfo, plan: Self.todayPlan),
            Shot(name: "01c-开始前-今天的计划-浅色", s: s0, now: at(0), info: Self.todayInfo, light: true, plan: Self.todayPlan),
        ]
    }

    static let todayInfo: TimerInfo = {
        var i = startInfo; i.all = true; i.pm = "推拉腿 · 第 1 / 3 天"; i.sk = true; i.dh = ["胸 · 肩 · 三头"]; i.sy = "ok"; i.syt = "已同步"; return i
    }()
    static let todayPlan = [("引体向上", 5), ("正握俯身哑铃划船", 5), ("反握俯身哑铃划船", 5), ("锤式弯举", 5), ("哑铃单臂划船", 5), ("哑铃推举", 4), ("侧平举", 4), ("杠铃卧推", 4)].map { PlanItem(ex: $0.0, sets: $0.1, done: 0) }

    // App 2.7：开始前训练日下面那行（今天已练一部分）+ 顶上「已同步」
    static let startInfo27: TimerInfo = {
        var i = startInfo; i.dh = ["胸 · 肩 · 三头", "日常记今天：推（胸、肩）", "今天已练 4 组，接着练剩下的"]; i.sy = "ok"; i.syt = "已同步"; return i
    }()
    static let startInfo = TimerInfo(title: "推（胸、肩）", ico: "🏋️", est: 2700, type: "strength",
        types: [.init(id: "strength", name: "力量", ico: "🏋️"), .init(id: "run", name: "跑步", ico: "🏃"), .init(id: "stairs", name: "爬楼", ico: "🪜")],
        day: "push", sug: "push", days: [.init(id: "push", name: "推（胸、肩）"), .init(id: "pull", name: "拉（背、二头）"), .init(id: "legs", name: "腿")])

    /// next：减弱动态效果；主按钮只用一种主色
    func testA11y() {
        XCTAssertEqual(A11y.anim(.easeOut) == nil, UIAccessibility.isReduceMotionEnabled, "减弱动态效果时不做动画")
        for t in [TimerFace.Tint.green, .orange, .blue, .purple] { XCTAssertEqual(MainButton.fill(t), .accentColor, "\(t) 主按钮一律蓝") }
        XCTAssertEqual(MainButton.fill(.red), Color(.systemRed), "危险的红")
        XCTAssertEqual(MainButton.fill(.gray), Color(.systemGray3))
        // 2.53 震动只给要紧的事：记好一组「成功」，开始 / 开始一组 / 继续 中等，别的轻
        XCTAssertEqual(Haptic.kind(.lap), .success)
        XCTAssertEqual([Haptic.kind(.start), Haptic.kind(.setstart), Haptic.kind(.resume)], [.firm, .firm, .firm])
        XCTAssertEqual([Haptic.kind(.pause), Haptic.kind(.unset), Haptic.kind(.rest(30))], [.quiet, .quiet, .quiet]) // 2.54：不要紧的不震
    }

    /// next：emoji 画成系统图标：表里的图标名都真有；开头的 emoji 拆出来，认不出的照写
    func testIco() {
        for (e, n) in Ico.map { XCTAssertNotNil(UIImage(systemName: n), "\(e) → \(n) 没有这个系统图标") }
        XCTAssertEqual(Ico.split("🏋️ 力量")?.sym, "figure.strengthtraining.traditional")
        XCTAssertEqual(Ico.split("🏋️ 力量")?.rest, "力量")
        XCTAssertEqual(Ico.split("📈 加到 62.5 kg")?.rest, "加到 62.5 kg")
        XCTAssertNil(Ico.split("🍩 甜甜圈"), "认不出的 emoji 照写")
        XCTAssertNil(Ico.split("杠铃卧推"), "没有 emoji")
        XCTAssertNil(Ico.sym("🍩"))
    }

    /// 2.51 计时卡片上打错 / 清空次数不变成 0；清空重量 = 自重
    func testTyped() {
        XCTAssertNil(TimerFace.typed("60.5.", weight: true), "打错：当没改")
        XCTAssertEqual(TimerFace.typed("", weight: true), 0, "清空重量 = 自重")
        XCTAssertNil(TimerFace.typed("", weight: false), "清空次数：当没改")
        XCTAssertNil(TimerFace.typed("0", weight: false), "0 次不算")
        XCTAssertEqual(TimerFace.typed("62,5", weight: true), 62.5)
        XCTAssertEqual(TimerFace.typed("12", weight: false), 12)
        XCTAssertEqual(TimerFace.typed("99999", weight: true), 1000)
        XCTAssertEqual(NUI.clampNum("99999999999999999999", 1, 1440), 1440, "太大截到上限，不闪退")
        XCTAssertNil(NUI.clampNum("1..2", 1, 1440))
        XCTAssertEqual(NUI.clampNum("0", 1, 1440), 1)
    }

    func testFaces() throws {
        let all = try shots()
        let f = { (i: Int) in TimerFace.make(all[i].s, info: all[i].info, plan: self.plan(all[i].s), now: all[i].now) }
        XCTAssertEqual([f(0).top, f(0).main?.title], ["还没开始", "开始训练"])
        XCTAssertEqual([f(1).top, f(1).big, f(1).main?.title], ["第 1 组", "03:10", "开始第 1 组"]); XCTAssertTrue(f(1).bigNo)
        XCTAssertEqual([f(2).top, f(2).big, f(2).main?.title, f(2).weight, f(2).reps], ["正在做第 1 组", "00:41", "做完，记一组", "60 kg", "8 次"])
        XCTAssertEqual([f(2).ring, f(2).noTint, f(2).main?.tint], [.orange, .orange, .orange], "2.28 做组中是橙色，和休息时的蓝色分得出来"); XCTAssertTrue(f(2).doing)
        XCTAssertEqual(f(4).main?.tint, .blue); XCTAssertFalse(f(4).doing || f(6).doing || f(8).doing)
        XCTAssertEqual([f(3).top, f(3).exName, f(3).side, f(3).main?.title], ["正在做第 1 组", "单臂哑铃划船", "左边", "换右边"]); XCTAssertEqual(f(3).ring, .purple)
        XCTAssertEqual(f(2).side, "", "不分左右：没有左右那行")
        // 45 秒记的第 1 组，休息 90 + 多加 30 秒，第 100 秒：还剩 65 秒
        XCTAssertEqual([f(4).top, f(4).big, f(4).bottom, f(4).cardTitle, f(4).main?.title], ["第 2 组", "01:05", "休息还剩 · 共 02:00", "下一组：杠铃卧推", "开始第 2 组"])
        // 2.23：第几组是大字；卡片里计划几组就几格
        XCTAssertTrue(f(4).bigNo && f(2).bigNo); XCTAssertFalse(f(6).bigNo || f(7).bigNo || f(8).bigNo || f(0).bigNo, "暂停、做完、跑步、没开始：还是小字写状态")
        XCTAssertEqual(f(4).segDone, 1); XCTAssertGreaterThan(f(4).segOf, 1); XCTAssertEqual(f(8).segOf, 0)
        XCTAssertTrue(f(4).adds); XCTAssertEqual(f(4).link?.title, "忘了点开始？直接记一组"); XCTAssertEqual(f(4).link?.cmd, .direct, "2.39 先问一句")
        XCTAssertEqual([f(5).top, f(5).big, f(5).bottom], ["第 3 组", "+00:15", "休息够了"]); XCTAssertEqual(f(5).ring, .green); XCTAssertEqual(f(5).bigTint, .green)
        XCTAssertEqual([f(6).top, f(6).main?.title], ["已暂停", "继续"]); XCTAssertFalse(f(6).subtitle.contains("暂停"), f(6).subtitle); XCTAssertEqual(f(6).row.map { $0.title }, ["结束"])
        XCTAssertEqual([f(7).top, f(7).main?.title, f(7).cardTitle], ["计划做完了", "结束训练", "今天的计划做完了"])
        XCTAssertEqual(f(7).row.map { $0.title }, ["再练一组", "暂停"])
        XCTAssertEqual([f(8).top, f(8).main?.title, f(8).cardTitle], ["第 2 圈", "记一圈", "🏃 跑步"])
        XCTAssertEqual(f(8).footRight, "全部圈 ›"); XCTAssertNil(f(8).weight)
        XCTAssertEqual([f(9).top, f(9).main?.title], ["第 2 组", "开始第 2 组"])
        XCTAssertEqual(f(4).footLeft, "计划 0 / 3 · 还要约 30 分钟 ›")
        XCTAssertEqual(TimerFace.clock(3723), "1:02:03"); XCTAssertEqual(TimerFace.est(3900), "1 小时 5 分")
        // 内圈（和网页专注模式一样）：有计划 = 1 − 已练 ÷（已练 + 预计还要）；全做完没了；没计划 = 这一小时还剩多少；设置里关了不画
        XCTAssertEqual(f(4).inner ?? -1, 1 - 100.0 / 1900, accuracy: 0.001); XCTAssertEqual(f(4).innerText, "预计还要 30 分钟")
        XCTAssertEqual(f(4).hue ?? -1, 65.0 / 120, accuracy: 0.001, "休息倒数：外圈颜色跟着剩下的比例变")
        XCTAssertEqual(f(7).inner, 0); XCTAssertEqual(f(7).innerText, "计划全部完成 🏁")
        XCTAssertEqual(f(8).inner ?? -1, 1 - 410.0 / 3600, accuracy: 0.001); XCTAssertEqual(f(8).innerText, "")
        XCTAssertNil(f(0).inner, "还没开始：没有内圈")
        // 2.23 手机的矩形：左上、右上、左下；「预计还要」单独（矩形右下角 / 专注模式顶上）
        XCTAssertEqual([f(0).no, f(0).right], ["今天：推（胸、肩）", "还没开始"]); XCTAssertNil(f(0).noTint)
        XCTAssertEqual([f(1).no, f(1).right, f(1).left], ["第 1 组", "准备开始", "总时长"])
        XCTAssertEqual([f(2).no, f(2).right, f(2).left, f(2).bottom], ["正在做第 1 组", "杠铃卧推", "", ""], "第一组没有上组可比：空着，不写「这一组」")
        XCTAssertEqual([f(3).right, f(3).side], ["单臂哑铃划船", "左边"])
        XCTAssertEqual([f(4).no, f(4).right, f(4).left], ["第 2 组", "休息还剩", "共 02:00"]); XCTAssertEqual(f(4).noTint, .blue)
        XCTAssertEqual([f(5).right, f(5).left], ["休息够了", "共 01:00"])
        XCTAssertEqual(f(6).no, "已暂停"); XCTAssertEqual(f(6).noTint, .orange); XCTAssertTrue(f(6).right.hasPrefix("第 "))
        XCTAssertEqual(f(7).noTint, .green); XCTAssertEqual(f(7).left, "总时长")
        XCTAssertEqual(FocusView.estParts("预计还要 1 小时 25 分").1, "1 小时 25 分")
        XCTAssertEqual(FocusView.estParts("计划全部完成 🏁").0, "计划"); XCTAssertEqual(FocusView.estParts("计划全部完成 🏁").1, "全部完成 🏁")
        XCTAssertTrue(TimerView.roomy(CGSize(width: 820, height: 1080))); XCTAssertFalse(TimerView.roomy(CGSize(width: 852, height: 330)))
        let box = RingArc.V.rectPath(CGRect(x: 0, y: 0, width: 360, height: 178), inset: 4, corner: 24)
        let bb = box?.boundingBox ?? .zero
        for (a, b) in [(bb.minX, 4), (bb.minY, 4), (bb.width, 352), (bb.height, 170)] as [(CGFloat, CGFloat)] { XCTAssertEqual(a, b, accuracy: 0.01, "边框画在矩形里面，不出边") }
        // 组间休息时矩形约 155 高：大时间照样居中（小一号），真放不下才和第几组排一行
        XCTAssertFalse(TimerRect.isCompact(155)); XCTAssertTrue(TimerRect.isCompact(120)); XCTAssertEqual(TimerRect.timeSize(178), 62); XCTAssertEqual(TimerRect.timeSize(155), 53.3, accuracy: 0.1)
        XCTAssertEqual(TimerRect.timeSize(298), 92); XCTAssertEqual(TimerRect.timeSize(600), 96) // 2.48 矩形占满剩下的高度：再高大时间慢慢变大
        var off = all[4].info; off.hf = false
        XCTAssertNil(TimerFace.make(all[4].s, info: off, plan: plan(all[4].s), now: all[4].now).inner)
        // 休息最后 10 秒：外圈变红、不再渐变
        let last = TimerFace.make(all[4].s, info: all[4].info, plan: plan(all[4].s), now: all[4].now.addingTimeInterval(58))
        XCTAssertEqual([last.top, last.big], ["第 2 组", "00:07"]); XCTAssertEqual(last.ring, .red); XCTAssertNil(last.hue)
    }

    /// 整页截图：SNAP_DIR 没设就跳过（只在云上测试时截）
    func testSnapshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAP_DIR"], !dir.isEmpty else { throw XCTSkip("没设 SNAP_DIR") }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // 宽屏：iPhone 横屏、iPad 横屏 / 竖屏（计时页两栏 / 一栏居中）
        let all = try shots(), b = UIScreen.main.bounds
        let land = CGRect(x: 0, y: 0, width: b.height, height: b.width), padL = CGRect(x: 0, y: 0, width: 1180, height: 820), padP = CGRect(x: 0, y: 0, width: 820, height: 1180)
        let wide: [(String, String, CGRect)] = [
            ("40-横屏-开始前", "01-开始前", land), ("41-横屏-做一组", "03-做一组", land), ("42-横屏-组间休息", "05-组间休息", land),
            ("43-iPad横屏-做一组", "03-做一组", padL), ("44-iPad横屏-开始前", "01-开始前", padL), ("45-iPad竖屏-组间休息", "05-组间休息", padP),
        ]
        var list = all.map { ($0, b) }
        for (n, from, r) in wide { if var x = all.first(where: { $0.name == from }) { x.name = n; list.append((x, r)) } }
        for (shot, frame) in list {
            let root = RootController()
            let w = UIWindow(frame: frame)
            w.overrideUserInterfaceStyle = shot.light ? .light : .dark
            w.rootViewController = root
            w.makeKeyAndVisible()
            root.model.fixedNow = shot.now
            root.update(session: shot.s, info: shot.info, plan: shot.plan ?? plan(shot.s))
            if shot.name.contains("-做一组") { root.model.undoUntil = .distantFuture } // 2.28「已开始 · 撤销」那条
            root.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(shot.name).png"))
            w.isHidden = true
        }
        // 面板、专注模式：单独画
        let (_, st) = try walk(0)
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let info = TimerInfo(title: "推（胸、肩）", ico: "🏋️", est: 5100, ws: 2.5) // 「1 小时 25 分」：最长的写法也要放得下
        let views: [(String, OfflineSession?, Double, Bool, (TimerModel) -> AnyView)] = [
            ("12-计划面板", st[60], 100, false, { AnyView(PlanSheet(m: $0)) }),
            ("13-全部组", st[720], 760, false, { AnyView(SetsSheet(m: $0)) }),
            ("14-专注-休息", st[60], 100, false, { AnyView(FocusView(m: $0)) }),
            ("15-专注-做组", st[10], 51, false, { AnyView(FocusView(m: $0)) }),
            ("16-专注-横屏-休息", st[60], 100, true, { AnyView(FocusView(m: $0)) }),
            ("17-专注-横屏-做组", st[10], 51, true, { AnyView(FocusView(m: $0)) }),
            ("18-专注-改这一组", st[60], 100, false, { AnyView(FocusEdit(m: $0)) }),
            ("19-专注-改这一组-有建议", st[60], 100, false, { m in m.info.pg = TimerInfo.Prog(text: "📈 加到 62.5 kg", short: "加到 62.5", up: true, w: 62.5, r: 8); return AnyView(FocusEdit(m: m)) }),
        ]
        for (name, s, sec, land, make) in views {
            let m = TimerModel()
            m.session = s; m.info = info; m.plan = plan(s); m.fixedNow = t0.addingTimeInterval(sec)
            let b = UIScreen.main.bounds
            let w = UIWindow(frame: land ? CGRect(x: 0, y: 0, width: b.height, height: b.width) : b)
            w.overrideUserInterfaceStyle = .dark
            w.rootViewController = UIHostingController(rootView: make(m))
            w.makeKeyAndVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            w.isHidden = true
        }
    }

    func testSetsRows() throws {
        let (_, st) = try walk(0)
        let m = TimerModel(); m.session = st[720]
        let rows = SetsSheet(m: m).rows
        XCTAssertEqual(rows.count, 7)
        XCTAssertEqual(rows.first?.title, "引体向上 第 2 组", "最新的在上面")
        XCTAssertEqual(rows.first?.value, "+10×6", "自重动作加负重")
        XCTAssertEqual(rows.first?.sub, "直接记的 · 第 10:40")
        XCTAssertEqual(rows.last?.title, "杠铃卧推 第 1 组")
        XCTAssertEqual(rows.last?.sub, "用时 00:35")
        XCTAssertEqual(rows.first(where: { $0.title == "引体向上 第 1 组" })?.value, "自重70×8")
        XCTAssertEqual(rows.first(where: { $0.title == "单臂哑铃划船 第 1 组" })?.sub, "用时 01:00（左 00:30 右 00:30） · 前面休息 00:50")
    }

    func testThemeStyle() {
        XCTAssertEqual(RootController.style(light: true, follow: true), .unspecified, "跟随系统：不锁，跟着手机变")
        XCTAssertEqual(RootController.style(light: false, follow: true), .unspecified)
        XCTAssertEqual(RootController.style(light: true, follow: false), .light)
        XCTAssertEqual(RootController.style(light: false, follow: false), .dark)
    }

    // 2.12：暂停时大数字是暂停总时长（以前暂停过的 + 这次）；2.15：重量 0 按动作分（器械「0 kg」、自重「自重」）；自重动作加负重写「+10 kg」
    func testPauseAndBodyweight() throws {
        let t0 = 1_700_000_000_000.0
        let q: [[String: Any]] = [["ex": "辅助引体", "w": 0, "r": 8, "lr": false, "setNo": 1, "setOf": 3, "rest": 90, "sec": 40, "tgt": ""]]
        var s = try XCTUnwrap(OfflineSession.from(["id": t0, "type": "strength", "name": "力量", "strength": true, "startedAt": t0, "pausedMs": 60_000,
                                                   "laps": 0, "lastRest": 0, "restSec": 90, "queue": q]))
        s.pausedAt = t0 + 600_000 // 第 10 分钟暂停（之前暂停过 1 分钟）
        let f = TimerFace.make(s, info: TimerInfo(title: "拉"), plan: [], now: Date(timeIntervalSince1970: (t0 + 645_000) / 1000))
        XCTAssertEqual([f.top, f.big, f.bottom], ["已暂停", "01:45", "已练 09:00"], "暂停总时长 = 60 + 45 秒；已练扣掉暂停")
        XCTAssertEqual(f.subtitle, "拉 · 已练 09:00")
        XCTAssertEqual(f.weight, "0 kg", "2.15：器械动作重量 0 写「0 kg」")
        let at = Date(timeIntervalSince1970: (t0 + 645_000) / 1000)
        var z = s; z.queue[0].k = "b"
        XCTAssertEqual(TimerFace.make(z, info: TimerInfo(title: "拉"), plan: [], now: at).weight, "自重", "自重动作重量 0 写「自重」")
        var b = s; b.pausedAt = nil; b.queue[0].w = 10; b.queue[0].k = "b"
        XCTAssertEqual(TimerFace.make(b, info: TimerInfo(title: "拉"), plan: [], now: at).weight, "+10 kg")
        // 全部组：器械 0 kg 写「0×8」，自重写「自重×8」，静力写「30秒」；老网页没给类型照旧写自重
        var g = s; g.pausedAt = nil
        g.done = [DoneSet(t: 60, at: t0, ex: "哑铃卧推", w: 0, r: 8, k: ""), DoneSet(t: 120, at: t0, ex: "辅助引体", w: 0, r: 8, k: "b"),
                  DoneSet(t: 180, at: t0, ex: "平板支撑", w: 0, r: 30, k: "s"), DoneSet(t: 240, at: t0, ex: "老动作", w: 0, r: 8)]
        let m = TimerModel(); m.session = g
        XCTAssertEqual(SetsSheet(m: m).rows.map(\.value), ["自重×8", "30秒", "自重×8", "0×8"])
    }

    func testTick() throws {
        XCTAssertEqual(TimerView.tick(nil), 30, "没有训练：30 秒刷新一次")
        let idle = try XCTUnwrap(OfflineSession.from(["id": 0, "type": "strength", "name": "力量", "strength": true, "startedAt": 0, "pausedMs": 0, "laps": 0, "lastRest": 0, "restSec": 60, "queue": []]))
        XCTAssertEqual(TimerView.tick(idle), 30, "还没开始：30 秒")
        var s = idle; s.id = 1_700_000_000_000; s.startedAt = 1_700_000_000_000
        XCTAssertEqual(TimerView.tick(s), 1, "训练中：每秒一次，对准数字变的那一刻")
        // 秒数四舍五入：开始后 k.5 秒变，刷新就在那之后一点点（起点挪到最近一次，不早于 1 秒前）
        let phase = { (d: Date) in (d.timeIntervalSince1970 * 1000).truncatingRemainder(dividingBy: 1000) }
        XCTAssertEqual(phase(TimerView.anchor(s)), 530, accuracy: 1)
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(TimerView.anchor(s)), 1.01)
        s.pausedMs = 1_200
        XCTAssertEqual(phase(TimerView.anchor(s)), 730, accuracy: 1, "暂停过：往后挪暂停总长")
        s.pausedAt = 1_700_000_100_000
        XCTAssertEqual(TimerView.tick(s), 1, "暂停：每秒（走暂停总时长）")
        XCTAssertEqual(phase(TimerView.anchor(s)), 330, accuracy: 1, "暂停中：按暂停总时长变的时刻")
    }

    func testFocusAuto() {
        var a = FocusAuto()
        XCTAssertNil(a.update(phone: true, land: true, started: false, focus: false), "还没开始：横屏不进")
        XCTAssertEqual(a.update(phone: true, land: true, started: true, focus: false), true, "训练中横过来：进专注")
        XCTAssertEqual(a.update(phone: true, land: false, started: true, focus: true), false, "转回竖屏：自动进的退出")
        XCTAssertNil(a.update(phone: true, land: false, started: true, focus: true), "竖屏里自己点进的：不退")
        _ = a.update(phone: true, land: true, started: true, focus: false)
        a.closed()
        XCTAssertNil(a.update(phone: true, land: true, started: true, focus: false), "横屏里自己退出：这次横屏不再进")
        XCTAssertNil(a.update(phone: true, land: false, started: true, focus: false))
        XCTAssertEqual(a.update(phone: true, land: true, started: true, focus: false), true, "转回竖屏再横过来：又进")
        var p = FocusAuto()
        XCTAssertNil(p.update(phone: false, land: true, started: true, focus: false), "iPad 不自动")
        var m = FocusAuto()
        XCTAssertNil(m.update(phone: true, land: true, started: true, focus: true), "已经在专注（自己点的）：横过来不动")
        XCTAssertNil(m.update(phone: true, land: false, started: true, focus: true), "转回竖屏也不退（不是自动进的）")
    }
}
