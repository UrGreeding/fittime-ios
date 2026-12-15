import XCTest
import JavaScriptCore
@testable import FitTime

final class NativeTests: XCTestCase {
    func testNormalizeServer() {
        XCTAssertEqual(Native.normalizeServer("192.0.2.1:3023")?.absoluteString, "http://192.0.2.1:3023")
        XCTAssertEqual(Native.normalizeServer("  https://192.0.2.1:3024/ ")?.absoluteString, "https://192.0.2.1:3024")
        XCTAssertEqual(Native.normalizeServer("HTTP://fit.lan//")?.absoluteString, "HTTP://fit.lan")
        XCTAssertNil(Native.normalizeServer(""))
        XCTAssertNil(Native.normalizeServer("   "))
        XCTAssertNil(Native.normalizeServer("http://"))
        XCTAssertNotNil(URL(string: Native.defaultServer))
    }

    func testParseAlerts() {
        let v: [Any] = [
            ["in": NSNumber(value: 80000), "title": "休息还剩 10 秒", "body": "准备：杠铃卧推 第 2 组"],
            ["in": NSNumber(value: 90000.4), "title": "休息够了", "body": "开始杠铃卧推 第 2 组"],
            ["in": NSNumber(value: -5), "title": "过去的"],
            ["title": "没有时间"],
            "不是对象",
            ["in": NSNumber(value: 1000), "title": ""],
        ]
        XCTAssertEqual(Native.parseAlerts(v), [
            RestAlert(inMs: 80000, title: "休息还剩 10 秒", body: "准备：杠铃卧推 第 2 组"),
            RestAlert(inMs: 90000, title: "休息够了", body: "开始杠铃卧推 第 2 组"),
            RestAlert(inMs: 1000, title: "FitTime", body: ""),
        ])
        XCTAssertEqual(Native.parseAlerts(nil), [])
        XCTAssertEqual(Native.parseAlerts(NSNull()), [])
        XCTAssertEqual(Native.parseAlerts((1...20).map { ["in": NSNumber(value: $0 * 1000)] }).count, Native.maxAlerts)
        XCTAssertEqual(Native.parseAlerts([["in": NSNumber(value: 7 * 3600_000)]]), [], "更久的不排")
    }

    func testBuzz() {
        XCTAssertEqual(Native.buzz(ms: 0), .none)
        XCTAssertEqual(Native.buzz(ms: 15), .light)
        XCTAssertEqual(Native.buzz(ms: 25), .light)
        XCTAssertEqual(Native.buzz(ms: 40), .heavy)
        XCTAssertEqual(Native.buzz(ms: 60), .heavy)
        XCTAssertEqual(Native.buzz(ms: 500), .long)
    }

    func testSameSite() {
        let s = URL(string: "http://192.0.2.1:3023")
        XCTAssertTrue(Native.sameSite(URL(string: "http://192.0.2.1:3023/api/health"), s))
        XCTAssertFalse(Native.sameSite(URL(string: "http://192.0.2.1:3021/"), s))
        XCTAssertFalse(Native.sameSite(URL(string: "https://192.0.2.1:3023/"), s))
        XCTAssertTrue(Native.sameSite(URL(string: "http://fit.lan/"), URL(string: "http://fit.lan:80")))
        XCTAssertFalse(Native.sameSite(nil, s))
    }

    func testLiveState() throws {
        let t0 = 1_700_000_000_000.0 // 2023 年：早就过去了
        let rest: [String: Any] = ["ex": "杠铃卧推", "phase": "rest", "setNo": NSNumber(value: 2), "setOf": NSNumber(value: 4),
                                   "startAt": NSNumber(value: t0), "setAt": NSNull(), "restAt": NSNumber(value: t0 + 60_000),
                                   "restEnd": NSNumber(value: t0 + 150_000), "endAt": NSNumber(value: t0 + 1_800_000), "pausedSec": NSNull()]
        let s = try XCTUnwrap(FitTimeAttributes.ContentState.from(rest))
        XCTAssertEqual(s.phase, "rest")
        XCTAssertEqual(s.restEnd!.timeIntervalSince(s.restAt!), 90, accuracy: 0.001)
        XCTAssertEqual(s.staleDate, s.restEnd, "休息到点后系统标成过时 → 显示「休息够了」")
        XCTAssertNil(s.setAt)
        XCTAssertEqual(s.subtitle, "杠铃卧推 · 第 2/4 组")
        XCTAssertEqual(s.title(stale: false), "休息够了，开始第 2 组", "这个时间早就过了")
        var future = rest; future["restAt"] = NSNumber(value: Date().timeIntervalSince1970 * 1000); future["restEnd"] = NSNumber(value: Date().timeIntervalSince1970 * 1000 + 90_000)
        XCTAssertEqual(FitTimeAttributes.ContentState.from(future)?.title(stale: false), "组间休息")
        XCTAssertEqual(FitTimeAttributes.ContentState.from(future)?.title(stale: true), "休息够了，开始第 2 组")

        var set = rest; set["phase"] = "set"; set["setAt"] = NSNumber(value: t0 + 200_000)
        let ss = try XCTUnwrap(FitTimeAttributes.ContentState.from(set))
        XCTAssertNil(ss.restAt); XCTAssertNil(ss.restEnd); XCTAssertNil(ss.staleDate)
        XCTAssertEqual(ss.title(stale: false), "第 2 组进行中")

        var paused = rest; paused["phase"] = "paused"; paused["pausedSec"] = NSNumber(value: 754)
        XCTAssertEqual(FitTimeAttributes.ContentState.from(paused)?.pausedSec, 754)
        var noPlan = rest; noPlan["setOf"] = NSNumber(value: 0); noPlan["ex"] = ""
        XCTAssertEqual(FitTimeAttributes.ContentState.from(noPlan)?.subtitle, "第 2 组")

        XCTAssertNil(FitTimeAttributes.ContentState.from(nil), "结束训练 → nil → 关掉实时活动")
        XCTAssertNil(FitTimeAttributes.ContentState.from(NSNull()))
        var bad = rest; bad["phase"] = "dance"
        XCTAssertNil(FitTimeAttributes.ContentState.from(bad))
        var noStart = rest; noStart["startAt"] = NSNull()
        XCTAssertNil(FitTimeAttributes.ContentState.from(noStart))
    }

    func testActionURL() {
        XCTAssertEqual(Native.action(URL(string: "fittime://action/setstart")), "setstart")
        XCTAssertEqual(Native.action(URL(string: "FitTime://Action/LAP")), "lap")
        XCTAssertEqual(Native.action(URL(string: "fittime://action/open")), "open")
        XCTAssertNil(Native.action(URL(string: "fittime://action/finish")), "结束训练不能从外面点")
        XCTAssertNil(Native.action(URL(string: "https://action/start")))
        XCTAssertNil(Native.action(URL(string: "fittime://other/start")))
        XCTAssertNil(Native.action(nil))
    }

    func testWidgetPlan() throws {
        let v: [String: Any] = ["day": "2026-12-13", "rest": false, "items": [
            ["ex": "杠铃卧推", "sets": NSNumber(value: 4), "done": NSNumber(value: 4)],
            ["ex": "哑铃划船", "sets": NSNumber(value: 3), "done": NSNumber(value: 5)],
            ["ex": "", "sets": NSNumber(value: 3)],
            ["ex": "侧平举", "sets": NSNumber(value: 3)],
        ]]
        let p = try XCTUnwrap(WidgetData.plan(v))
        XCTAssertEqual(p.items, [PlanItem(ex: "杠铃卧推", sets: 4, done: 4), PlanItem(ex: "哑铃划船", sets: 3, done: 3), PlanItem(ex: "侧平举", sets: 3, done: 0)])
        var w = WidgetData(day: p.day, rest: p.rest, items: p.items)
        XCTAssertEqual([w.doneSets, w.totalSets], [7, 10])
        XCTAssertEqual(w.next?.ex, "侧平举")
        XCTAssertFalse(w.allDone)
        w.items[2].done = 3
        XCTAssertTrue(w.allDone)
        XCTAssertNil(WidgetData.plan(nil))
        XCTAssertNil(WidgetData.plan(["rest": true]), "没有日期不认")

        let cal = Calendar(identifier: .gregorian)
        let d = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 23, minute: 59)))
        XCTAssertEqual(WidgetData.today(d), "2026-12-13")
        XCTAssertTrue(w.isToday(d))
        XCTAssertFalse(w.isToday(d.addingTimeInterval(120)))

        // 存下来再读出来（App 和小组件之间就是这个 JSON）
        w.live = FitTimeAttributes.ContentState.from(["phase": "rest", "startAt": NSNumber(value: 1.7e12), "restAt": NSNumber(value: 1.7e12 + 60000), "restEnd": NSNumber(value: 1.7e12 + 150000)])
        let back = try JSONDecoder().decode(WidgetData.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(back, w)
    }

    func testRemoteKey() throws {
        let k = try XCTUnwrap(SharedStore.deviceKey, "模拟器上有本机编号")
        XCTAssertNotNil(k.range(of: "^[0-9a-f]{64}$", options: .regularExpression), "服务器只认 64 位小写十六进制")
        XCTAssertEqual(SharedStore.deviceKey, k, "每次一样，App 和小组件才对得上")
        XCTAssertEqual(SharedStore.remoteURL(URL(string: "http://192.0.2.1:3023")!, key: "ab")?.absoluteString, "http://192.0.2.1:3023/api/widget/ab")
        XCTAssertNil(SharedStore.remoteURL(URL(string: "http://x")!, key: nil))
        XCTAssertEqual(Native.defaultServer, SharedStore.defaultServer)
    }

    func testSharedGroups() {
        XCTAssertEqual(SharedStore.groups([]), ["group.com.fittime.ios"])
        XCTAssertEqual(SharedStore.groups().last, "group.com.fittime.ios")
    }

    /// App 里打包的 bridge.js：网页调 FitTimeIOS 的每个方法，发到 "ft" 通道的消息都对
    func testBridgeScript() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "bridge", withExtension: "js"), "bridge.js 没打包进 App")
        let js = try String(contentsOf: url, encoding: .utf8)
        let ctx = try XCTUnwrap(JSContext())
        ctx.evaluateScript("var window = this; var sent = []; window.webkit = { messageHandlers: { ft: { postMessage: function (m) { sent.push(m); } } } };")
        ctx.evaluateScript(js)
        ctx.evaluateScript("FitTimeIOS.keepScreenOn(1); FitTimeIOS.vibrate('40'); FitTimeIOS.schedule([{ in: 5000, title: 'a' }]); FitTimeIOS.schedule('x'); FitTimeIOS.cancel(); FitTimeIOS.theme('light'); FitTimeIOS.live({ phase: 'rest' }); FitTimeIOS.live(null)")
        XCTAssertNil(ctx.exception)
        let sent = ctx.objectForKeyedSubscript("sent").toArray() as? [[String: Any]] ?? []
        XCTAssertEqual(sent.count, 8)
        XCTAssertEqual(sent[0]["t"] as? String, "awake"); XCTAssertEqual(sent[0]["on"] as? Bool, true)
        XCTAssertEqual((sent[1]["ms"] as? NSNumber)?.intValue, 40)
        XCTAssertEqual(Native.parseAlerts(sent[2]["alerts"]), [RestAlert(inMs: 5000, title: "a", body: "")])
        XCTAssertEqual((sent[3]["alerts"] as? [Any])?.count, 0)
        XCTAssertEqual((sent[4]["alerts"] as? [Any])?.count, 0)
        XCTAssertEqual(sent[5]["light"] as? Bool, true)
        XCTAssertEqual(sent[6]["t"] as? String, "live"); XCTAssertEqual((sent[6]["s"] as? [String: Any])?["phase"] as? String, "rest")
        XCTAssertTrue(sent[7]["s"] is NSNull, "live(null) → 结束")
    }

    // 网页 offlineSession() 给的：卧推还剩 2 组（第 2 组休息 90 秒，最后一组之后换动作休息 120 秒），然后单臂划船 1 组（分左右）
    private func session(started: Bool = true) -> [String: Any] {
        let t0 = 1_700_000_000_000.0
        let q: [[String: Any]] = [
            ["ex": "杠铃卧推", "w": 60, "r": 8, "lr": false, "setNo": 2, "setOf": 3, "rest": 90, "sec": 32, "tgt": "60×8"],
            ["ex": "杠铃卧推", "w": 60, "r": 8, "lr": false, "setNo": 3, "setOf": 3, "rest": 120, "sec": 32, "tgt": "60×8"],
            ["ex": "单臂哑铃划船", "w": 20, "r": 10, "lr": true, "setNo": 1, "setOf": 1, "rest": 60, "sec": 40, "tgt": "20×10"],
        ]
        return ["id": started ? t0 : 0, "type": "strength", "name": "力量", "strength": true, "startedAt": started ? t0 : 0, "pausedMs": 0,
                "setAt": NSNull(), "sideAt": NSNull(), "lastT": started ? 100 as Any : NSNull() as Any, "laps": started ? 1 : 0,
                "lastRest": started ? 90 : 0, "restSec": 60, "queue": q]
    }

    func testOfflineSession() throws {
        var s = try XCTUnwrap(OfflineSession.from(session()))
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(s.okActs, ["setstart", "lap"], "休息中：开始这组、直接记一组")
        XCTAssertEqual(s.live()?.buttons.map { $0.act }, ["setstart"], "休息中的按钮：只有开始这组（不放直接记一组）")
        XCTAssertEqual(s.live(t0.addingTimeInterval(120))?.phase, "rest")
        XCTAssertEqual(s.live(t0.addingTimeInterval(120))?.restEnd, t0.addingTimeInterval(190), "上一组 100 秒记的，休息 90 秒")
        XCTAssertEqual(s.live(t0.addingTimeInterval(120))?.tgt, "60×8")

        let p1 = try XCTUnwrap(s.apply("setstart", now: t0.addingTimeInterval(200)))
        XCTAssertEqual(p1.act, "setstart"); XCTAssertEqual(p1.id, 1_700_000_000_000); XCTAssertEqual(s.setAt, 200)
        XCTAssertNil(s.apply("side", now: t0.addingTimeInterval(210)), "卧推不分左右")
        let live = try XCTUnwrap(s.live(t0.addingTimeInterval(210)))
        XCTAssertEqual(live.phase, "set"); XCTAssertEqual(live.setNo, 2); XCTAssertEqual(live.setOf, 3); XCTAssertNil(live.lr)
        XCTAssertEqual(live.ok, ["lap"])

        let p2 = try XCTUnwrap(s.apply("lap", now: t0.addingTimeInterval(240)))
        XCTAssertEqual(p2.ex, "杠铃卧推"); XCTAssertEqual(p2.w, 60); XCTAssertEqual(p2.r, 8); XCTAssertEqual(p2.at, 1_700_000_240_000)
        XCTAssertEqual(s.queue.count, 2); XCTAssertEqual(s.lastT, 240); XCTAssertEqual(s.lastRest, 90)
        XCTAssertEqual(s.live(t0.addingTimeInterval(250))?.setNo, 3)

        _ = s.apply("lap", now: t0.addingTimeInterval(300)) // 直接记一组：卧推做完，休息换动作的 120 秒
        XCTAssertEqual(s.lastRest, 120); XCTAssertEqual(s.current?.ex, "单臂哑铃划船")
        _ = s.apply("setstart", now: t0.addingTimeInterval(420))
        XCTAssertEqual(s.live(t0.addingTimeInterval(425))?.lr, 1, "分左右：先做左边")
        XCTAssertEqual(s.live(t0.addingTimeInterval(425))?.title(stale: false), "第 1 组 · 左边")
        XCTAssertNotNil(s.apply("side", now: t0.addingTimeInterval(450)))
        XCTAssertEqual(s.live(t0.addingTimeInterval(455))?.lr, 2)
        _ = s.apply("lap", now: t0.addingTimeInterval(480))
        XCTAssertTrue(s.finished, "计划做完了")
        let fin = try XCTUnwrap(s.live(t0.addingTimeInterval(490)))
        XCTAssertEqual(fin.phase, "fin"); XCTAssertNil(fin.restEnd); XCTAssertEqual(fin.ok, [])
        XCTAssertNil(s.apply("lap", now: t0.addingTimeInterval(500)), "做完了不能再记（要打开 App）")
    }

    // 控制中心 / 操作按钮的「下一步」（App 1.6.6）
    func testNextAct() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var s = try XCTUnwrap(OfflineSession.from(session(started: false)))
        XCTAssertEqual(s.nextAct, "start")
        s = try XCTUnwrap(OfflineSession.from(session()))
        XCTAssertEqual(s.nextAct, "setstart", "休息中：开始这组")
        _ = s.apply("setstart", now: t0.addingTimeInterval(200))
        XCTAssertEqual(s.nextAct, "lap", "做组中：记一组")
    }

    func testOfflineStartAndPause() throws {
        var s = try XCTUnwrap(OfflineSession.from(session(started: false)))
        XCTAssertEqual(s.okActs, ["start"])
        XCTAssertNil(s.live())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let p = try XCTUnwrap(s.apply("start", now: now))
        XCTAssertEqual(p.id, 1_800_000_000_000); XCTAssertEqual(p.at, p.id, "补记时网页的训练就从这个时刻开始，id 对得上")
        let r = try XCTUnwrap(s.live(now.addingTimeInterval(5)))
        XCTAssertEqual(r.phase, "ready"); XCTAssertEqual(r.startAt, now); XCTAssertEqual(r.title(stale: false), "准备好了就开始第 2 组")
        XCTAssertNotNil(r.endAt, "按计划预计结束")
        // 暂停过 30 秒：训练里的秒数扣掉
        var d = session(); d["pausedMs"] = 30_000
        let ps = try XCTUnwrap(OfflineSession.from(d))
        XCTAssertEqual(ps.sec(Date(timeIntervalSince1970: 1_700_000_100)), 70)
        // 不是力量训练：没有「接下来每一组」也能记圈，休息用 restSec
        var run = try XCTUnwrap(OfflineSession.from(["id": 1_700_000_000_000.0, "type": "run", "name": "跑步", "strength": false, "laps": 0, "restSec": 45, "queue": []]))
        XCTAssertEqual(run.okActs, ["setstart", "lap"])
        _ = run.apply("lap", now: Date(timeIntervalSince1970: 1_700_000_060))
        XCTAssertEqual(run.live(Date(timeIntervalSince1970: 1_700_000_061))?.ex, "跑步")
        XCTAssertEqual(run.lastRest, 45)
        XCTAssertNil(OfflineSession.from(["type": ""]))
        XCTAssertNil(OfflineSession.from(nil))
    }

    func testPendingJSONAndWidgetCount() throws {
        let p = PendingAct(act: "lap", at: 1, id: 2, ex: "深蹲", w: 80, r: 5)
        XCTAssertEqual(p.json["ex"] as? String, "深蹲"); XCTAssertEqual(p.json["w"] as? Double, 80)
        XCTAssertNil(PendingAct(act: "setstart", at: 1, id: 2).json["ex"])
        var w = WidgetData(day: "2026-12-13", items: [PlanItem(ex: "深蹲", sets: 3, done: 1), PlanItem(ex: "硬拉", sets: 2, done: 2)])
        w.countLap("深蹲"); XCTAssertEqual(w.items[0].done, 2)
        w.countLap("硬拉"); XCTAssertEqual(w.items[1].done, 2, "不超过计划组数")
        w.countLap(nil); w.countLap("卧推"); XCTAssertEqual(w.doneSets, 4)
        // 老版本存的（没有 info、startOK）也能读
        let old = #"{"day":"2026-12-13","rest":false,"items":[],"at":0}"#
        XCTAssertNotNil(try? JSONDecoder().decode(WidgetData.self, from: Data(old.utf8)))
    }

    func testWidgetInfoAndLiveFields() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let i = try XCTUnwrap(WidgetInfo.from(["weekMin": 95, "goalMin": 150, "streak": 3,
                                               "last": ["at": (now.timeIntervalSince1970 - 86400) * 1000, "name": "推", "min": 45]]))
        XCTAssertEqual(i.lastText(now), "上次：昨天 推 · 45 分钟")
        XCTAssertNil(WidgetInfo.from(["weekMin": 0])?.lastText(now))
        let d: [String: Any] = ["ex": "单臂哑铃划船", "phase": "set", "setNo": 1, "setOf": 3, "startAt": 1_700_000_000_000.0,
                                "setAt": 1_700_000_060_000.0, "tgt": "20×10", "lr": 2]
        let s = try XCTUnwrap(FitTimeAttributes.ContentState.from(d))
        XCTAssertEqual(s.lr, 2); XCTAssertEqual(s.subtitle, "单臂哑铃划船 · 第 1/3 组 · 20×10")
        XCTAssertEqual(s.buttons.map { $0.act }, ["lap"], "右边在做：只剩记一组")
        var l = d; l["lr"] = 1
        XCTAssertEqual(FitTimeAttributes.ContentState.from(l)?.buttons.map { $0.act }, ["side", "lap"])
        var f = d; f["phase"] = "fin"
        let fs = try XCTUnwrap(FitTimeAttributes.ContentState.from(f))
        XCTAssertNil(fs.lr); XCTAssertNil(fs.setAt); XCTAssertEqual(fs.buttons.map { $0.act }, ["open"])
        XCTAssertFalse(s.offline("lap"), "网页发来的不带 ok：按钮打开 App")
    }

    func testDimLines() throws {
        let cal = Calendar.current
        let start = try XCTUnwrap(cal.date(from: DateComponents(year: 2023, month: 11, day: 14, hour: 20, minute: 50)))
        let ms = { (d: Date) in NSNumber(value: d.timeIntervalSince1970 * 1000) }
        let rest: [String: Any] = ["ex": "杠铃卧推", "phase": "rest", "setNo": 3, "setOf": 4, "startAt": ms(start), "tgt": "60×8",
                                   "restAt": ms(start.addingTimeInterval(40 * 60)), "restEnd": ms(start.addingTimeInterval(45 * 60)),
                                   "endAt": ms(start.addingTimeInterval(50 * 60))]
        let s = try XCTUnwrap(FitTimeAttributes.ContentState.from(rest))
        XCTAssertEqual(s.dimLines(stale: false, now: start.addingTimeInterval(41 * 60)),
                       ["休息到 21:35", "下一组：杠铃卧推 · 第 3/4 组 · 60×8", "20:50 开始训练 · 预计 21:40 结束"])
        XCTAssertEqual(s.dimLines(stale: true, now: start.addingTimeInterval(41 * 60)).first, "休息够了，开始第 3 组")
        var set = rest; set["phase"] = "set"; set["setAt"] = ms(start.addingTimeInterval(30 * 60)); set["lr"] = 1
        XCTAssertEqual(FitTimeAttributes.ContentState.from(set)?.dimLines(stale: false).prefix(2),
                       ["第 3 组进行中 · 左边 · 21:20 开始", "杠铃卧推 · 60×8"])
        var p = rest; p["phase"] = "paused"; p["pausedSec"] = 1265
        XCTAssertEqual(FitTimeAttributes.ContentState.from(p)?.dimLines(stale: false), ["已暂停 · 已练 21:05", "杠铃卧推 · 第 3/4 组 · 60×8", "20:50 开始训练"])
        var r = rest; r["phase"] = "ready"; r["setNo"] = 1
        XCTAssertEqual(FitTimeAttributes.ContentState.from(r)?.dimLines(stale: false).first, "准备开始第 1 组")
    }
}
