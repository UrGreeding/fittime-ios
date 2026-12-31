import XCTest
import HealthKit
@testable import FitTime

final class NativeTests: XCTestCase {
    /// 2.48 打开 App 一定同步一次：一分钟内刚同步过（后台锁屏按钮、Siri）也要同步，顶上不能停在「本地」
    @MainActor
    func testSyncOnOpen() async throws {
        let mk = { () -> FT in
            let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-open-" + UUID().uuidString))
            kv.set(Key.settings, ["serverUrl": "http://192.0.2.9:1"])
            let ft = FT(kv: kv); ft.syncState["lastOk"] = .num(ft.now() - 5_000); return ft
        }
        let a = mk(); XCTAssertEqual(a.syncText, "本地")
        a.netStart(first: true); defer { a.netStop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNotEqual(a.syncKind, "", "刚打开：同步了（同步中 / 已同步 / 离线），不停在「本地」")
        // 回到前台：已经同步过、一分钟内的不再同步
        let b = mk(); b.setSync("ok", "已同步")
        b.netStart(); defer { b.netStop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(b.syncKind, "ok")
    }

    /// 2.32 签名到期提醒：从描述文件里读到期时间；剩 2 天以内才提示；通知在前一天，不在半夜响
    @MainActor
    func testSigning() throws {
        Fmt.tz = TimeZone(identifier: "UTC")!; defer { Fmt.tz = .current }
        let at = { (s: String) in ISO8601DateFormatter().date(from: s)! }, exp = at("2026-12-26T13:30:00Z")
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Name": "x", "ExpirationDate": exp], format: .xml, options: 0)
        XCTAssertEqual(Signing.expiry(Data([0x30, 0x82, 0, 0xff]) + plist + Data([0, 0xa0, 1])), exp)
        XCTAssertNil(Signing.expiry(Data("没有".utf8)))
        let site = "http://host.example:4321"
        XCTAssertNil(Signing.note(nil, now: exp, site: site)); XCTAssertNil(Signing.note(exp, now: at("2026-12-24T13:00:00Z"), site: site), "还有 2 天多")
        let n = try XCTUnwrap(Signing.note(exp, now: at("2026-12-25T01:00:00Z"), site: site))
        XCTAssertEqual(n.title, "App 签名还有 1 天到期"); XCTAssertTrue(n.text.hasPrefix("12月26日 13:30 后"), n.text)
        // 2.42 地址用安装包里写的（签名时写进去的端口），不再拼 FitTime 服务器 + 固定端口
        XCTAssertEqual(n.url?.absoluteString, "http://host.example:4321")
        XCTAssertEqual(Signing.manage(" https://h.example:9/ ")?.absoluteString, "https://h.example:9/")
        XCTAssertEqual(Signing.note(exp, now: at("2026-12-26T08:00:00Z"), site: nil)?.title, "App 签名今天到期")
        XCTAssertNil(Signing.note(exp, now: exp, site: nil)?.url, "包里没写地址不放按钮")
        XCTAssertNil(Signing.manage(""), "空的不放按钮"); XCTAssertNil(Signing.manage("host.example:4321"), "没写 http 的不认")
        XCTAssertNil(Signing.manage("ftp://host.example"), "只认网页地址")
        let now = at("2026-12-20T00:00:00Z")
        XCTAssertEqual(Signing.alert(exp, now: now)?.at, at("2026-12-25T13:30:00Z")); XCTAssertEqual(Signing.alert(exp, now: now)?.title, "FitTime 签名明天到期")
        XCTAssertEqual(Signing.alert(at("2026-12-26T03:00:00Z"), now: now)?.at, at("2026-12-24T20:00:00Z"), "半夜的提前到前一晚")
        XCTAssertEqual(Signing.alert(at("2026-12-26T03:00:00Z"), now: now)?.title, "FitTime 签名后天到期")
        XCTAssertEqual(Signing.alert(at("2026-12-26T23:10:00Z"), now: now)?.at, at("2026-12-25T20:00:00Z"))
        XCTAssertNil(Signing.alert(exp, now: at("2026-12-25T14:00:00Z")), "过了就不排"); XCTAssertNil(Signing.alert(nil, now: now))
    }

    func testNormalizeServer() {
        XCTAssertEqual(Native.normalizeServer("192.0.2.1:3023")?.absoluteString, "http://192.0.2.1:3023")
        XCTAssertEqual(Native.normalizeServer("  https://192.0.2.1:3024/ ")?.absoluteString, "https://192.0.2.1:3024")
        XCTAssertEqual(Native.normalizeServer("HTTP://fit.lan//")?.absoluteString, "HTTP://fit.lan")
        XCTAssertNil(Native.normalizeServer(""))
        XCTAssertNil(Native.normalizeServer("   "))
        XCTAssertNil(Native.normalizeServer("http://"))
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

    func testSharedGroups() {
        XCTAssertEqual(SharedStore.groups([]), ["group.com.fittime.ios"])
        XCTAssertEqual(SharedStore.groups().last, "group.com.fittime.ios")
        // plumesign 签过的：包名、共享文件夹都加了团队编号；App 和小组件要找到同一个
        XCTAssertEqual(SharedStore.signedGroups("com.fittime.ios.TEAM123456"), ["group.com.fittime.ios.TEAM123456"])
        XCTAssertEqual(SharedStore.signedGroups("com.fittime.ios.TEAM123456.widget"), ["group.com.fittime.ios.TEAM123456"])
        XCTAssertEqual(SharedStore.signedGroups("com.apple.test"), [])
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

    func testHealthPlan() throws {
        let l = try XCTUnwrap(HKItem.list([
            ["id": "a", "ty": "strength", "at": 1_700_000_000_000, "sec": 3000, "nm": "力量 · 推日", "n": 20, "vol": 6240],
            ["id": "b", "ty": "run", "at": 1_700_100_000_000, "sec": 1800, "nm": "跑步", "n": 0, "vol": 0],
            ["id": "c", "ty": "stairs", "at": 1_700_200_000_000, "sec": 0, "nm": "爬楼梯"], // 0 秒：不写
            ["ty": "run", "at": 1, "sec": 1],                                                  // 没有 id：不要
        ]))
        XCTAssertEqual(l.map { $0.id }, ["a", "b"])
        XCTAssertEqual(HKItem.activity("strength"), .traditionalStrengthTraining)
        XCTAssertEqual(HKItem.activity("stairs"), .stairs, "楼梯，不是踏步机")
        XCTAssertEqual(HKItem.activity("自己加的"), .other)
        // 打开时已经有 a（以前的），b 是之后练的：只自动写 b
        var p = HKPlan.diff(l, done: [:], old: ["a"], backfill: false)
        XCTAssertEqual(p.write.map { $0.id }, ["b"]); XCTAssertEqual(p.delete, [])
        XCTAssertEqual(HKPlan.todo(l.filter { $0.id == "a" }, done: [:]), 1, "以前的还有 1 次没写")
        // 把以前的写进去：a 也写；写过的 b 不重复
        p = HKPlan.diff(l, done: ["b": l[1].sig], old: ["a"], backfill: true)
        XCTAssertEqual(p.write.map { $0.id }, ["a"])
        // 改了 a 的时长：删了重写；FitTime 里删了的 z：跟着删
        var l2 = l; l2[0].sec = 3600
        p = HKPlan.diff(l2, done: ["a": l[0].sig, "b": l[1].sig, "z": "1|1|run"], old: [], backfill: false)
        XCTAssertEqual(p.write.map { $0.id }, ["a"]); XCTAssertEqual(p.delete, ["a", "z"])
        // 名字变了不算改（健康里只有时间、时长、种类）
        var l3 = l; l3[1].nm = "跑步 · 晨跑"
        p = HKPlan.diff(l3, done: ["a": l[0].sig, "b": l[1].sig], old: [], backfill: false)
        XCTAssertTrue(p.write.isEmpty && p.delete.isEmpty)
    }

    /// 2.51 锁屏上已经开始练了，打开 App 补记时今天变成了休息日：照样补上，不丢整次训练；App 里自己点开始还是拦着
    @MainActor func testReplayOnRestDay() {
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-rest-" + UUID().uuidString))
        let ft = FT(kv: kv); ft.selectedType = "strength"
        // 日常记的计划要有练的天（全是休息日的计划不算一套方案，会换回内置的）；今天轮到第 0 天：休息
        ft.rcjPlan = ["program": ["days": [["id": "r", "rest": true], ["id": "a", "name": "A", "items": [["ex": "杠铃卧推", "sets": 3, "reps": 8]]]]],
                      "today": ["idx": 0, "date": .str(Fmt.dayKey(ft.now()))]]
        ft.settings["splitScheme"] = "rcj"; ft.applyRcjPlan()
        XCTAssertEqual(ft.currentScheme(), "rcj")
        XCTAssertTrue(ft.restMode())
        XCTAssertTrue(ft.restBlocked("strength"), "力量训练：休息日按计划，不给开始")
        XCTAssertFalse(ft.runAct("start"), "App 里点开始：休息日拦着")
        XCTAssertNil(ft.active)
        let t = ft.now() - 600_000
        let n = ft.replay([PendingAct(act: "start", at: t, id: t), PendingAct(act: "lap", at: t + 120_000, id: t, ex: "杠铃卧推", w: 60, r: 8)])
        XCTAssertEqual(n, 2, "开始和这一组都补上")
        XCTAssertEqual(ft.active?.a("laps").count, 1)
    }

    /// 2.60 休息日能不能开始，每个运动在 设置 › 运动类型 里自己一个开关（默认开）；力量训练始终按日常记的计划停
    @MainActor func testRestDayOtherSport() {
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-rs-" + UUID().uuidString))
        let ft = FT(kv: kv)
        ft.rcjPlan = ["program": ["days": [["id": "r", "rest": true], ["id": "a", "name": "A", "items": [["ex": "杠铃卧推", "sets": 3, "reps": 8]]]]],
                      "today": ["idx": 0, "date": .str(Fmt.dayKey(ft.now()))]]
        ft.settings["splitScheme"] = "rcj"; ft.applyRcjPlan()
        XCTAssertTrue(ft.restMode())
        // 骑行：休息日照常能开始，计时页也不该写「今天休息」
        ft.selectedType = "cycle"
        XCTAssertFalse(ft.restOff("cycle"), "默认：每个运动都能在休息日开始")
        XCTAssertTrue(ft.restAllowed("cycle"))
        XCTAssertFalse(ft.restBlocked("cycle"), "休息日挡的是力量训练，不是骑行")
        XCTAssertEqual(ft.nativeTimerInfo()["restDay"].bool, false, "计时页：骑行不是「今天休息」")
        XCTAssertTrue(ft.runAct("start"), "骑行在休息日也能直接开始")
        XCTAssertEqual(ft.active?.s("type"), "cycle")
        ft.active = nil
        // 力量训练：还是按计划走，休息日不给开始
        ft.selectedType = "strength"
        XCTAssertTrue(ft.restBlocked(), "不给类型就按现在选的运动算")
        XCTAssertEqual(ft.nativeTimerInfo()["restDay"].bool, true, "计时页：力量训练照旧「今天休息」")
        XCTAssertFalse(ft.runAct("start"))
        // 设置 › 运动类型 里给骑行关掉「休息日也能开始」：和以前一样，休息日先选一天才能练
        ft.settings["restOff"] = .arr([.str("cycle")])
        ft.selectedType = "cycle"
        XCTAssertTrue(ft.restBlocked("cycle"))
        XCTAssertFalse(ft.runAct("start"))
        XCTAssertEqual(ft.nativeTimerInfo()["restDay"].bool, true)
        XCTAssertTrue(ft.restAllowed("run"), "只关骑行，跑步不受影响")
    }

    /// 2.51 App 被关掉时从锁屏 / 小组件开始的爬楼梯：打开 App 时选择已经重置成力量，补记照样开始爬楼梯
    @MainActor func testReplayStartKeepsType() {
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-st-" + UUID().uuidString))
        let ft = FT(kv: kv)
        guard let other = ft.typeById.keys.sorted().first(where: { $0 != "strength" }) else { return XCTFail("没有别的运动") }
        var s = OfflineSession.from(["type": other, "name": "x", "strength": false, "queue": [] as [Any]])!
        let p = s.apply(.start)!
        XCTAssertEqual(p.type, other, "开始的补记带上运动")
        ft.selectedType = "strength" // 打开 App：选择重置成力量
        XCTAssertEqual(ft.replay([p]), 1)
        XCTAssertEqual(ft.active?.s("type"), other, "补记开始的还是那个运动")
    }

    /// 2.51 正在用的周期删了：换成还在的；记录里的容量写全（同网页）
    @MainActor func testFixSchemeAndVol() {
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-fs-" + UUID().uuidString))
        kv.set(Key.settings, ["splitScheme": "c_gone"])
        let ft = FT(kv: kv)
        XCTAssertEqual(ft.scheme, ft.visCycles.first?.s("id") ?? "ppl", "删掉的周期：换成第一个周期（同网页）")
        XCTAssertNotNil(Strength.Split.find(ft.splits, ft.scheme))
        XCTAssertEqual(Fmt.volAll(12345), "12,345")
        XCTAssertEqual(Fmt.volAll(980.5), "980.5")
    }

    /// 2.51 记录改成不是力量的：力量组不留；容量：计时动作不算
    @MainActor func testKeepSetsAndVolume() {
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-ks-" + UUID().uuidString))
        let ft = FT(kv: kv)
        let l: [JSON] = [["ex": "深蹲", "w": 60, "r": 8], ["t": 300, "d": 120], 600]
        XCTAssertEqual(FT.keepSets("run", l).count, 2); XCTAssertEqual(FT.keepSets("strength", l).count, 3)
        if let timed = ft.exMuscleMap().keys.sorted().first(where: { ft.isTimed($0) }) {
            XCTAssertEqual(ft.volume([["ex": .str(timed), "w": 10, "r": 60]]), 0, "计时动作不算容量")
        }
    }

    /// 2.51 退出登录：不再跟踪写过的（不删健康里的）；之后来的记录（空的不算）都算以前的，不自动写
    @MainActor func testHealthForget() {
        let h = HealthSync.shared, d = UserDefaults.standard
        let keep = (d.object(forKey: "hk.done"), d.object(forKey: "hk.old"))
        defer { d.set(keep.0, forKey: "hk.done"); d.set(keep.1, forKey: "hk.old") }
        let rec: (String) -> [String: Any] = { ["id": $0, "ty": "run", "at": 1_700_000_000_000.0, "sec": 600] }
        h.forget()
        XCTAssertTrue(h.done.isEmpty, "写过的不再跟踪")
        h.pages([] as [Any])
        XCTAssertTrue(h.old.isEmpty)
        h.pages([rec("a"), rec("b")])
        XCTAssertEqual(h.old, ["a", "b"], "下一个人的记录来了：都算以前的")
        let l = HKItem.list([rec("a"), rec("b"), rec("c")])!
        XCTAssertEqual(HKPlan.diff(l, done: h.done, old: h.old, backfill: false).write.map { $0.id }, ["c"], "只写之后练的")
        h.pages([rec("a"), rec("b"), rec("c")])
        XCTAssertEqual(h.old, ["a", "b"], "算过一次就不再改")
    }

    /// 2.37 写进「健康」：自己加的运动按名字对上苹果的种类、动作写进细则；以前写过的只重写不一样的
    func testHealthKinds() throws {
        let want: [(String, HKWorkoutActivityType?)] = [("打羽毛球", .badminton), ("篮球", .basketball), ("乒乓球", .tableTennis), ("跳 绳", .jumpRope), ("爬楼机", .stairClimbing), ("爬楼梯", .stairs), ("椭圆机", .elliptical), ("划船机", .rowing),
            ("徒步", .hiking), ("动感单车课", .cycling), ("有氧操", .mixedCardio), ("尊巴", .cardioDance), ("搏击操", .kickboxing), ("拳击", .boxing), ("攀岩", .climbing), ("轮滑", .skatingSports), ("普拉提", .pilates), ("拉伸", .flexibility),
            ("太极", .taiChi), ("泡沫轴放松", .cooldown), ("遛狗", .walking), ("晨跑", .running), ("战绳", nil), ("", nil)]
        for (n, k) in want { XCTAssertEqual(HKItem.named(n), k, n) }
        for m in FT.SPORT_MORE { XCTAssertNotNil(HKItem.named(m.n), "「添加运动」列表里的 \(m.n) 要对得上") }
        func item(_ ty: String, kd: [String] = [], mv: [String] = []) -> HKItem { HKItem(id: "x", ty: ty, at: 1_700_000_000_000, sec: 600, nm: "推", n: 3, vol: 960, kd: kd, mv: mv) }
        XCTAssertEqual(item("other", kd: ["小区健身", "羽毛球"]).kind, .badminton, "名字对不上，再按日常记里写成的动作")
        XCTAssertEqual(item("ball").kind, .play); XCTAssertEqual(item("other", kd: ["战绳"]).kind, .other)
        // 以前写过的：跑步不变，爬楼梯、有动作的、对上种类的重写一次
        let old = { (ty: String) in "1700000000000|600|\(ty)" }
        XCTAssertEqual(item("run").sig, old("run")); XCTAssertEqual(item("other", kd: ["战绳"]).sig, old("other"))
        for x in [item("stairs"), item("strength", mv: ["杠铃卧推 60 kg × 8"]), item("other", kd: ["跳绳"])] { XCTAssertNotEqual(x.sig, old(x.ty)) }
        XCTAssertNotEqual(item("strength", mv: ["杠铃卧推 60 kg × 8"]).sig, item("strength", mv: ["杠铃卧推 60 kg × 7"]).sig, "改了次数要重写")
        XCTAssertEqual(HKItem.hash("杠铃卧推 60 kg × 8"), HKItem.hash("杠铃卧推 60 kg × 8"))
        let m = item("strength", mv: ["杠铃卧推 60 kg × 8/8", "俯卧撑 自重 × 12"]).meta
        XCTAssertEqual(m["动作 1"] as? String, "杠铃卧推 60 kg × 8/8"); XCTAssertEqual(m["动作 2"] as? String, "俯卧撑 自重 × 12"); XCTAssertEqual(m["FitTime 组数"] as? String, "3")
        XCTAssertNotNil(item("strength", mv: Array(repeating: "x", count: 10)).meta["动作 01"], "十个以上补零，排起来不乱")
    }

    /// 2.26「开始」「做完了」：按现在的状态做；休息时说「做完了」先问，做组时说「开始」绝不会记
    func testSiriSteps() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(SiriText.begin(nil), .say("还没开始训练。"))
        XCTAssertEqual(SiriText.finish(try XCTUnwrap(OfflineSession.from(session(started: false)))), .say("还没开始训练。"))
        var s = try XCTUnwrap(OfflineSession.from(session()))
        XCTAssertEqual(SiriText.begin(s), .act("setstart"))
        XCTAssertEqual(SiriText.finish(s), .ask("现在在休息，要直接记一组吗？", "lap"))
        _ = s.apply("setstart", now: t0.addingTimeInterval(200))
        XCTAssertEqual(SiriText.begin(s), .say("已经在做第 2 组了，做完说「做完了」。"))
        XCTAssertEqual(SiriText.finish(s), .act("lap"))
        _ = s.apply("pause", now: t0.addingTimeInterval(210))
        XCTAssertEqual(SiriText.begin(s), .act("resume"))
        XCTAssertEqual(SiriText.finish(s), .say("已暂停，先说「开始」接着练。"))
        // 分左右：第一次「做完了」换右边，第二次才记
        var v = try XCTUnwrap(OfflineSession.from(session()))
        _ = v.apply(.pick("单臂哑铃划船"), now: t0.addingTimeInterval(120)); _ = v.apply("setstart", now: t0.addingTimeInterval(130))
        XCTAssertEqual(SiriText.finish(v), .act("side")); _ = v.apply("side", now: t0.addingTimeInterval(150))
        XCTAssertEqual(SiriText.finish(v), .act("lap"))
        // 设置里列的：不重复，去掉的口令不再出现
        let says = SiriText.guide.flatMap { $0.rows.map(\.say) }
        XCTAssertEqual(Set(says).count, says.count)
        for x in ["记一组", "下一步", "加重", "减重", "结束"] { XCTAssertFalse(says.contains(x), x) }
    }

    func testSiriText() throws {
        XCTAssertEqual(SiriText.spoken("60×8"), "60 公斤 8 次")
        XCTAssertEqual(SiriText.spoken("62.5×10"), "62.5 公斤 10 次")
        XCTAssertEqual(SiriText.spoken("自重70×8"), "自重70 8 次")
        XCTAssertEqual(SiriText.dur(45), "45 秒"); XCTAssertEqual(SiriText.dur(70), "1 分 10 秒"); XCTAssertEqual(SiriText.dur(120), "2 分钟")
        let idle = try XCTUnwrap(OfflineSession.from(session(started: false)))
        XCTAssertEqual(SiriText.status(idle, title: "推（胸、肩）"), "今天：推（胸、肩），还没开始。")
        XCTAssertEqual(SiriText.status(nil, restDay: true), "今天是休息日，还没开始训练。")
        var s = try XCTUnwrap(OfflineSession.from(session()))
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(SiriText.status(s, now: t0.addingTimeInterval(120)), "还要休息 1 分 10 秒，下一组杠铃卧推第 2 组，60 公斤 8 次。")
        XCTAssertEqual(SiriText.status(s, now: t0.addingTimeInterval(195)), "休息够了，开始杠铃卧推第 2 组，60 公斤 8 次。")
        _ = s.apply("setstart", now: t0.addingTimeInterval(200))
        XCTAssertEqual(SiriText.status(s, now: t0.addingTimeInterval(210)), "正在做杠铃卧推第 2 组，60 公斤 8 次。")
        XCTAssertEqual(SiriText.did("lap") + "x", "记好了一组。x")
        XCTAssertNil(SiriText.blocked(s))
        // 2.23：进度、改完重量、换下一个动作、多休息
        XCTAssertNil(s.nextEx, "正在做一组：不能换")
        XCTAssertTrue(SiriText.plan(s, now: t0.addingTimeInterval(210)).hasPrefix("计划还剩 2 个动作，约 "))
        XCTAssertEqual(SiriText.plan(idle), "")
        var v = try XCTUnwrap(OfflineSession.from(session()))
        XCTAssertEqual(v.nextEx, "单臂哑铃划船")
        let up = try XCTUnwrap(v.bump(weight: true, up: true, ws: 2.5)); _ = v.apply(up)
        XCTAssertEqual(SiriText.now(v), "下一组 62.5 公斤 8 次。")
        XCTAssertNotNil(v.apply(.rest(20), now: t0.addingTimeInterval(120)))
        XCTAssertEqual(SiriText.status(v, now: t0.addingTimeInterval(120)), "还要休息 1 分 30 秒，下一组杠铃卧推第 2 组，62.5 公斤 8 次。")
        _ = v.apply(.setstart, now: t0.addingTimeInterval(130)); _ = v.apply(.lap, now: t0.addingTimeInterval(160))
        _ = v.apply(.pick("单臂哑铃划船"), now: t0.addingTimeInterval(170))
        XCTAssertEqual(v.nextEx, "杠铃卧推", "后面没有了：从头找")
        s.rm = true
        XCTAssertEqual(SiriText.blocked(s), "一起练时 Siri 只报状态，请在 App 里点。")
        s.rm = nil; s.ro = true
        XCTAssertEqual(SiriText.blocked(s), "这台手机在看别的设备上的训练，Siri 不能操作。")
        XCTAssertEqual(SiriText.blocked(nil), "FitTime 还没准备好，先打开一次 App。")
    }

    func testOfflineSession() throws {
        var s = try XCTUnwrap(OfflineSession.from(session()))
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(s.okActs, ["setstart", "lap"], "休息中：开始这组、直接记一组")
        // 2.24 点下去马上换成的字：能在小组件上点的几个都有自己的说法
        XCTAssertEqual(["start", "setstart", "side", "lap"].map(SessionAct.busyText), ["马上开始…", "马上开始…", "正在换边…", "正在记…"])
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
        XCTAssertEqual(fin.phase, "fin"); XCTAssertNil(fin.restEnd); XCTAssertNil(fin.tgt)
        XCTAssertEqual([fin.ex, "\(fin.setNo)/\(fin.setOf)"], ["单臂哑铃划船", "2/1"], "做完了：照最后一个动作再来一组")
        XCTAssertEqual(fin.ok, ["setstart", "lap"]); XCTAssertEqual(fin.buttons.map { $0.act }, ["open"], "锁屏上还是打开 App")
        XCTAssertNotNil(s.apply("lap", now: t0.addingTimeInterval(500)))
        XCTAssertTrue(s.finished); XCTAssertEqual(s.extra?.setNo, 3); XCTAssertEqual(s.done?.count, 4)
    }

    // 控制中心 / 操作按钮的「下一步」（App 2.6）
    func testNextAct() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var s = try XCTUnwrap(OfflineSession.from(session(started: false)))
        XCTAssertEqual(s.nextAct, .start, "没开始：开始训练")
        s = try XCTUnwrap(OfflineSession.from(session()))
        XCTAssertEqual(s.nextAct, .setstart, "休息中：开始这组")
        _ = s.apply("setstart", now: t0.addingTimeInterval(200))
        XCTAssertEqual(s.nextAct, .lap, "做组中（不分左右）：记一组")
        _ = s.apply("lap", now: t0.addingTimeInterval(240)); _ = s.apply("lap", now: t0.addingTimeInterval(300))
        _ = s.apply("setstart", now: t0.addingTimeInterval(420))
        XCTAssertEqual(s.nextAct, .side, "分左右的左边：换右边")
        _ = s.apply("side", now: t0.addingTimeInterval(450))
        XCTAssertEqual(s.nextAct, .lap, "右边：记一组")
        _ = s.apply("pause", now: t0.addingTimeInterval(460))
        XCTAssertEqual(s.nextAct, .resume, "暂停中：继续")
        s.ro = true
        XCTAssertNil(s.nextAct, "只在看别的设备：不做")
    }

    // 加重建议单独一行（App 2.6）：网页给 pg 时 hint 只剩「最佳」，数不一样才有「用这个」（= 改重量次数）
    func testProgLine() throws {
        let s = try XCTUnwrap(OfflineSession.from(session()))
        var info = TimerInfo(title: "推", hint: "旧的一行 · 最佳 60 kg")
        info.pg = .init(text: "上次都做满了 → 建议加到 62.5 kg", up: true, w: 62.5, r: 8); info.best = "最佳 60 kg"
        var f = TimerFace.make(s, info: info, plan: [], now: Date(timeIntervalSince1970: 1_700_000_120))
        XCTAssertEqual(f.prog, "📈 上次都做满了 → 建议加到 62.5 kg"); XCTAssertTrue(f.progUp); XCTAssertEqual(f.hint, "最佳 60 kg")
        XCTAssertEqual(f.useProg?.cmd, .act(.edit(w: 62.5, r: 8)))
        info.pg = .init(text: "差一点 → 保持 60 kg", up: false, w: 60, r: 8)
        f = TimerFace.make(s, info: info, plan: [], now: Date(timeIntervalSince1970: 1_700_000_120))
        XCTAssertFalse(f.progUp); XCTAssertNil(f.useProg, "已经是建议的数：不放「用这个」")
        info.pg = nil
        XCTAssertEqual(TimerFace.make(s, info: info, plan: [], now: Date(timeIntervalSince1970: 1_700_000_120)).hint, "旧的一行 · 最佳 60 kg", "老网页：照旧")
    }

    // App 2.7：开始前那行、下一个动作、同步状态
    func testHints() throws {
        var info = TimerInfo(title: "推")
        info.dh = ["胸 · 肩", "今天已练 4 组，接着练剩下的"]; info.nx = "哑铃推举"; info.sy = "err"; info.syt = "离线"
        let pre = TimerFace.make(OfflineSession.from(session(started: false)), info: info, plan: [], now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(pre.hint, "胸 · 肩"); XCTAssertEqual(pre.carry, "今天已练 4 组，接着练剩下的", "今天已练：绿字单独一行")
        XCTAssertEqual(pre.sync, .red); XCTAssertEqual(pre.syncText, "离线")
        var rc = info; rc.dh = ["胸 · 肩", "日常记今天：推", "上次：拉（2 天前）"]
        XCTAssertEqual(TimerFace.make(OfflineSession.from(session(started: false)), info: rc, plan: [], now: Date(timeIntervalSince1970: 1_700_000_000)).hint, "胸 · 肩 · 上次：拉（2 天前）", "日常记今天和顶上重复：不要")
        let s = try XCTUnwrap(OfflineSession.from(session()))
        var t = TimerFace.make(s, info: info, plan: [], now: Date(timeIntervalSince1970: 1_700_000_120))
        XCTAssertEqual([t.hint, t.next], ["下一个：哑铃推举", ""], "2.7：下一个并进小字那行")
        info.best = "最佳 60 kg"; info.pg = .init(text: "上次（3天前 60kg 3 组 8/8/8）都做满了 → 建议加到 62.5 kg", short: "上次 8/8/8 做满 → 加到 62.5 kg", up: true, w: 62.5, r: 8)
        t = TimerFace.make(s, info: info, plan: [], now: Date(timeIntervalSince1970: 1_700_000_120))
        XCTAssertEqual([t.prog, t.hint], ["📈 上次 8/8/8 做满 → 加到 62.5 kg", "最佳 60 kg · 下一个：哑铃推举"], "短的建议一行；最佳和下一个一行")
        var inSet = s; _ = inSet.apply("setstart", now: Date(timeIntervalSince1970: 1_700_000_200))
        XCTAssertEqual(TimerFace.make(inSet, info: info, plan: [], now: Date(timeIntervalSince1970: 1_700_000_210)).bottom, "", "做组中圆里不再写总时长（顶上有已练多久）")
        info.pg = nil; info.best = ""
        info.syt = ""; info.dh = []; info.nx = ""
        XCTAssertNil(TimerFace.make(s, info: info, plan: [], now: Date(timeIntervalSince1970: 1_700_000_120)).sync, "老网页：不显示")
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

    /// 2.31 小组件：训练中隔一会自己再读；太久没变化就当已经结束；没在训练不用定时读
    /// 2.46 小组件「开始」按钮写明开始哪种运动（训练页上选的）
    func testWidgetStartTitle() throws {
        var w = WidgetData(day: "2026-12-24")
        XCTAssertEqual(w.startTitle(allDone: false), "开始训练", "老数据没有运动名：照旧")
        w.startName = "力量"
        XCTAssertEqual(w.startTitle(allDone: false), "开始力量训练")
        XCTAssertEqual(w.startTitle(allDone: true), "再练一会", "力量今天做完了")
        w.startName = "爬楼梯"
        XCTAssertEqual(w.startTitle(allDone: true), "开始爬楼梯", "别的运动不看力量计划做没做完")
        w.startName = "HIIT"
        XCTAssertEqual(w.startTitle(allDone: false), "开始 HIIT")
        let back = try JSONDecoder().decode(WidgetData.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(back.startName, "HIIT", "存了再读还在")
        let old = try JSONDecoder().decode(WidgetData.self, from: Data(#"{"day":"2026-12-24","rest":false,"items":[],"at":0}"#.utf8))
        XCTAssertNil(old.startName, "老版本存的小组件数据也能读")
    }

    func testWidgetOldLive() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var w = WidgetData(day: "2026-12-20", items: [PlanItem(ex: "深蹲", sets: 3, done: 1)], at: now)
        XCTAssertNil(w.nextRead(now)); XCTAssertNil(w.liveUntil); XCTAssertEqual(w.shown(now.addingTimeInterval(86400)), w)
        w.live = try XCTUnwrap(FitTimeAttributes.ContentState.from(["ex": "深蹲", "phase": "set", "setNo": 2, "setOf": 3,
                                                                    "startAt": 1_699_999_000_000.0, "setAt": 1_700_000_000_000.0]))
        XCTAssertEqual(w.nextRead(now), now.addingTimeInterval(WidgetData.rereadSec))
        let end = try XCTUnwrap(w.liveUntil); XCTAssertEqual(end, now.addingTimeInterval(WidgetData.oldSec))
        XCTAssertNotNil(w.shown(end.addingTimeInterval(-1)).live, "没到时间还显示训练中")
        let o = w.shown(end); XCTAssertNil(o.live, "太久没变化：当作结束了"); XCTAssertEqual(o.items, w.items, "计划还在")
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

    // MARK: 和网页对拍：tests/e2e/nativeparity.mjs 在网页上走完几次训练，每一步之后网页的状态都在 parity.json 里

    private func parity() throws -> [[String: Any]] {
        let url = try XCTUnwrap(Bundle(for: NativeTests.self).url(forResource: "parity", withExtension: "json"), "parity.json 没打包进测试")
        let j = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(j["scenarios"] as? [[String: Any]])
    }

    private func act(_ d: [String: Any]) -> SessionAct? {
        let n = { (k: String) in (d[k] as? NSNumber)?.doubleValue ?? 0 }
        switch d["act"] as? String ?? "" {
        case "rest": return .rest(Int(n("sec")))
        case "edit": return .edit(w: n("w"), r: n("r"))
        case "pick": return (d["ex"] as? String).map { .pick($0) }
        case "lrtoggle": return .lr((d["on"] as? Bool) ?? false)
        case let a: return SessionAct(a)
        }
    }

    func testParity() throws {
        let all = try parity()
        XCTAssertGreaterThanOrEqual(all.count, 3)
        var steps = 0
        for sc in all {
            let name = sc["name"] as? String ?? "?"
            var s = try XCTUnwrap(OfflineSession.from(sc["init"]), name)
            for st in sc["steps"] as? [[String: Any]] ?? [] {
                let a = try XCTUnwrap(st["act"] as? [String: Any]), at = (a["at"] as? NSNumber)?.doubleValue ?? 0
                let where_ = "\(name) · \((st["sec"] as? NSNumber)?.intValue ?? -1) 秒 \(a["act"] as? String ?? "")"
                let now = Date(timeIntervalSince1970: at / 1000)
                let op = try XCTUnwrap(act(a), where_)
                let p = try XCTUnwrap(s.apply(op, now: now), "原生做不了：\(where_)")
                XCTAssertEqual(p.json as NSDictionary, a as NSDictionary, "交给网页的操作不一样：\(where_)")
                let w = try XCTUnwrap(OfflineSession.from(st["s"]), where_)
                XCTAssertEqual(s.queue, w.queue, "接下来的组：\(where_)")
                XCTAssertEqual(s.extra, w.extra, "再来一组：\(where_)")
                XCTAssertEqual(s.done ?? [], w.done ?? [], "已记的组：\(where_)")
                XCTAssertEqual([s.setAt, s.sideAt, s.lastT], [w.setAt, w.sideAt, w.lastT], "开始 / 换边 / 上一组的时间：\(where_)")
                XCTAssertEqual([s.laps, s.lastRest, s.add ?? 0], [w.laps, w.lastRest, w.add ?? 0], "组数 / 休息：\(where_)")
                XCTAssertEqual([s.pausedMs, s.pausedAt ?? 0, s.id], [w.pausedMs, w.pausedAt ?? 0, w.id], "暂停：\(where_)")
                XCTAssertEqual(s.finished, w.finished, "计划做完了：\(where_)")
                let mine = try XCTUnwrap(s.live(now), where_), web = try XCTUnwrap(FitTimeAttributes.ContentState.from(st["live"]), where_)
                XCTAssertEqual([mine.ex, mine.phase, "\(mine.setNo)/\(mine.setOf)", mine.tgt ?? "", "\(mine.lr ?? 0)", "\(mine.pausedSec ?? -1)"],
                               [web.ex, web.phase, "\(web.setNo)/\(web.setOf)", web.tgt ?? "", "\(web.lr ?? 0)", "\(web.pausedSec ?? -1)"], "显示的：\(where_)")
                XCTAssertEqual([mine.setAt, mine.restAt, mine.restEnd], [web.setAt, web.restAt, web.restEnd], "计时的时刻：\(where_)")
                if mine.phase != "paused" { XCTAssertEqual(mine.startAt, web.startAt, "开始时刻：\(where_)") }
                steps += 1
            }
        }
        XCTAssertGreaterThan(steps, 30)
    }

    func testSessionRules() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var s = try XCTUnwrap(OfflineSession.from(session()))
        s.bw = 70; s.bwKg = 70
        XCTAssertFalse(s.can(.resume)); XCTAssertNotNil(s.apply(.pause, now: t0.addingTimeInterval(120)))
        XCTAssertEqual(s.live(t0.addingTimeInterval(200))?.phase, "paused"); XCTAssertEqual(s.live(t0.addingTimeInterval(200))?.pausedSec, 120)
        XCTAssertNil(s.apply(.setstart, now: t0.addingTimeInterval(130)), "暂停中不能开始这组")
        XCTAssertNil(s.apply(.rest(30), now: t0.addingTimeInterval(130)), "暂停中不能多休息")
        XCTAssertNotNil(s.apply(.edit(w: 65, r: 6), now: t0.addingTimeInterval(140)), "暂停中可以改重量次数")
        XCTAssertEqual(s.queue.prefix(2).map { $0.tgt }, ["65×6", "65×6"]); XCTAssertEqual(s.queue[2].tgt, "20×10", "别的动作不变")
        _ = s.apply(.resume, now: t0.addingTimeInterval(180))
        XCTAssertEqual(s.pausedMs, 60_000); XCTAssertEqual(s.sec(t0.addingTimeInterval(200)), 140)
        XCTAssertNil(s.apply(.pick("深蹲")), "不在接下来的组里的动作：要网页来")
        XCTAssertNil(s.apply(.pick("杠铃卧推")), "已经是这个")
        let p = try XCTUnwrap(s.apply(.pick("单臂哑铃划船"), now: t0.addingTimeInterval(190)))
        XCTAssertEqual(p.json["ex"] as? String, "单臂哑铃划船"); XCTAssertEqual(s.queue.map { $0.ex }, ["单臂哑铃划船", "杠铃卧推", "杠铃卧推"])
        _ = s.apply(.lr(false), now: t0.addingTimeInterval(195)); XCTAssertEqual(s.head?.lr, false)
        // 标签：照网页 fmtSet
        let q = QueuedSet(ex: "引体向上", w: 71, r: 8, lr: false, setNo: 1, setOf: 1, rest: 0, sec: 30, tgt: nil, k: "b")
        XCTAssertEqual(s.label(q), "自重70×8", "填的重量和体重差不多：按自重")
        XCTAssertEqual(s.label(QueuedSet(ex: "引体向上", w: 10, r: 6, lr: false, setNo: 1, setOf: 1, rest: 0, sec: 30, k: "b")), "+10×6")
        XCTAssertEqual(s.label(QueuedSet(ex: "平板支撑", w: 0, r: 60, lr: false, setNo: 1, setOf: 1, rest: 0, sec: 60, k: "s")), "60秒")
        XCTAssertEqual(s.label(QueuedSet(ex: "杠铃卧推", w: 62.5, r: 8, lr: false, setNo: 1, setOf: 1, rest: 0, sec: 30, k: "")), "62.5×8")
        XCTAssertEqual(s.label(QueuedSet(ex: "杠铃卧推", w: 60, r: 0, lr: false, setNo: 1, setOf: 1, rest: 0, sec: 30, k: "")), "")
        // 老的存档（没有 1.7 的字段）还能读
        let old = #"{"id":1,"type":"strength","name":"力量","strength":true,"startedAt":1,"pausedMs":0,"laps":0,"lastRest":0,"restSec":90,"queue":[{"ex":"深蹲","w":80,"r":5,"lr":false,"setNo":1,"setOf":3,"rest":120,"sec":20}],"finished":false}"#
        let o = try JSONDecoder().decode(OfflineSession.self, from: Data(old.utf8))
        XCTAssertNil(o.done); XCTAssertNil(o.queue[0].pi); XCTAssertTrue(o.can("lap"))
        XCTAssertEqual(try JSONDecoder().decode(OfflineSession.self, from: JSONEncoder().encode(s)), s, "存了再读一样")
    }

    func testBumpAndQueue() throws {
        var s = try XCTUnwrap(OfflineSession.from(session()))
        XCTAssertEqual(s.bump(weight: true, up: true, ws: 2.5), .edit(w: 62.5, r: 8))
        XCTAssertEqual(s.bump(weight: false, up: false, ws: 2.5), .edit(w: 60, r: 7))
        s.queue[0].r = 0; s.queue[0].w = 0
        XCTAssertNil(s.bump(weight: false, up: false, ws: 2.5), "0 次不能再减"); XCTAssertNil(s.bump(weight: true, up: false, ws: 2.5))
        s.queue[0].k = "s"; XCTAssertEqual(s.bump(weight: false, up: true, ws: 2.5), .edit(w: 0, r: 5), "静力一次 5 秒")
        s.queue[0].w = 0.1; XCTAssertEqual(s.bump(weight: true, up: true, ws: 1), .edit(w: 1.1, r: 0), "小数不出 1.0999")
        // 连着改重量只留最后一次；正在交给网页的不动；中间点了别的就不合并
        let e = { (w: Double) in PendingAct(act: "edit", at: 1, id: 9, ex: "卧推", w: w, r: 8) }
        var q = PendingAct.queue([], add: e(60), sending: 0)
        q = PendingAct.queue(q, add: e(62.5), sending: 0)
        XCTAssertEqual(q.map { $0.w }, [62.5])
        q = PendingAct.queue(q, add: e(65), sending: 1)
        XCTAssertEqual(q.map { $0.w }, [62.5, 65], "第一个正在交：不能改它")
        q = PendingAct.queue(q, add: PendingAct(act: "setstart", at: 2, id: 9), sending: 0)
        q = PendingAct.queue(q, add: e(67.5), sending: 0)
        XCTAssertEqual(q.map { $0.act }, ["edit", "edit", "setstart", "edit"])
        XCTAssertNil(PendingAct(act: "lap", at: 1, id: 2, q: true).json["q"], "q 不交给网页")
    }
    // MARK: 2.28 防误触、通知

    private func resting(_ extra: String = "") throws -> OfflineSession {
        let j = """
        {"id":1700000000000,"startedAt":1700000000000,"type":"strength","name":"力量","strength":true,"pausedMs":0,"laps":1,"lastT":100,"lastRest":120,"restSec":0,
         "queue":[{"ex":"杠铃卧推","setNo":2,"setOf":3,"w":60,"r":8,"rest":120,"sec":40,"tgt":"60×8"}],"done":[{"t":100,"at":1700000100000,"ex":"杠铃卧推","w":60,"r":8,"d":90}]\(extra)}
        """
        return try XCTUnwrap(OfflineSession.from(try JSONSerialization.jsonObject(with: Data(j.utf8))))
    }
    private func at(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + s) }

    func testAlertPlan() throws {
        var s = try resting()
        func keys(_ t: Double, remind: Bool = true) -> [String] { AlertPlan.make(s, remind: remind, now: at(t)).map { "\($0.key.rawValue)@\(Int($0.at.timeIntervalSince1970) - 1_700_000_000)" } }
        XCTAssertEqual(keys(101), ["done@220", "late@340"], "2.39 休息只排到点一条（没有还剩 10 秒），再就是 2 分钟还没开始")
        XCTAssertEqual(keys(101, remind: false), ["done@220"])
        XCTAssertEqual(keys(215), ["done@220", "late@340"], "过了的不再出"); XCTAssertEqual(keys(230), ["late@340"]); XCTAssertEqual(keys(341), [])
        let i = AlertPlan.make(s, remind: true, now: at(101))
        XCTAssertEqual(i.map { $0.title }, ["休息够了", "还没开始第 2 组"]); XCTAssertEqual(i[0].body, "开始杠铃卧推 第 2 组 60×8")
        XCTAssertTrue(AlertPlan.same(i, AlertPlan.make(s, remind: true, now: at(225)), now: at(225)), "响过的不算变了：不重排")
        XCTAssertFalse(AlertPlan.same(i, AlertPlan.make(s, remind: false, now: at(101)), now: at(101)))
        // 做组中：上一组 90 秒 → 4.5 分钟往上取整 5 分钟；上一组很短：最少 3 分钟
        XCTAssertNotNil(s.apply(.setstart, now: at(230))); XCTAssertEqual(keys(231), ["long@530"]); XCTAssertEqual(keys(231, remind: false), [])
        XCTAssertEqual(AlertPlan.make(s, remind: true, now: at(231)).first?.title, "第 2 组已经 5 分钟了")
        XCTAssertEqual(AlertPlan.make(s, remind: true, now: at(231)).first?.body, "上一组 1 分 30 秒，是不是忘了记，或者点错了？", "2.41 说按什么算的")
        XCTAssertEqual(keys(231), AlertPlan.make(s, remind: true, last: 900, now: at(231)).map { "\($0.key.rawValue)@\(Int($0.at.timeIntervalSince1970) - 1_700_000_000)" }, "力量不看上次别的运动")
        s.done?[0].d = 20; XCTAssertEqual(keys(231), ["long@410"])
        XCTAssertNotNil(s.apply(.pause, now: at(240))); XCTAssertEqual(keys(241), [], "暂停：都不提醒")
        // 2.41 爬楼梯这些：最少 10 分钟（以前 3 分钟，第一组做到一半就响）；上次最长一组 ×3 更长就用它
        var c = try resting(); c.strength = false; c.type = "stairs"; c.done = []
        XCTAssertNotNil(c.apply(.setstart, now: at(230)))
        let long = { (last: Int) in AlertPlan.make(c, remind: true, last: last, now: self.at(231)).first }
        XCTAssertEqual(long(0)?.at, at(230 + 600)); XCTAssertEqual(long(0)?.title, "第 2 组已经 10 分钟了"); XCTAssertEqual(long(0)?.body, "是不是忘了记，或者点错了？")
        XCTAssertEqual(long(150)?.at, at(230 + 600), "上次一组 2.5 分钟 ×3 不到 10 分钟：还是 10 分钟")
        XCTAssertEqual(long(250)?.at, at(230 + 780), "上次最长一组 250 秒 ×3 = 12.5 分钟，往上取整 13 分钟")
        XCTAssertEqual(long(250)?.body, "上次最长一组 4 分 10 秒，是不是忘了记，或者点错了？")
        c.done = [DoneSet(t: 100, at: 1_700_000_100_000, d: 300)]
        XCTAssertEqual(long(250)?.at, at(230 + 900), "这次上一组 5 分钟更长：15 分钟"); XCTAssertEqual(long(250)?.body, "上一组 5 分钟，是不是忘了记，或者点错了？")
        XCTAssertEqual(AlertPlan.make(try resting(",\"ro\":true"), remind: true, now: at(101)), [], "只在看别的设备")
        XCTAssertEqual(AlertPlan.make(try resting(",\"rm\":true"), remind: true, now: at(101)).map { $0.key }, [.done], "一起练：要等别人，不催")
        XCTAssertEqual(AlertPlan.make(nil, remind: true), [])
    }

    /// 2.51 休息时按到小组件旧画面上的「做完，记一组」不记；做组时、连续记的照常
    func testLapOnlyInSet() throws {
        var s = try resting()
        XCTAssertFalse(AppState.lapOK(s), "休息中：不记")
        XCTAssertNotNil(s.apply(.setstart, now: at(230))); XCTAssertTrue(AppState.lapOK(s), "做组中：记")
        var c = try resting(",\"cont\":true"); c.setAt = nil
        XCTAssertTrue(AppState.lapOK(c), "连续记的（跑步记一圈）：照常")
        XCTAssertFalse(AppState.lapOK(nil))
    }

    func testAlertLastSet() {
        let w = { (id: Double, type: String, sets: JSON, del: Bool) -> JSON in ["type": .str(type), "startedAt": .num(id), "sets": sets, "deleted": .bool(del)] }
        let ws: [JSON] = [
            w(100, "stairs", [["t": 300, "d": 240], ["t": 900, "d": 280]], false),
            w(200, "stairs", [120, 400], false),                      // 没点「开始」记的：没有用时，跳过
            w(300, "run", [["t": 600, "d": 600]], false),             // 别的运动
            w(400, "stairs", [["t": 300, "d": 999]], true),           // 删了的
            w(500, "stairs", [["t": 300, "d": 200]], false)]          // 这次（及以后）的不算
        XCTAssertEqual(AlertPlan.lastSet(ws, type: "stairs", before: 500), 280, "最近一次有用时的，取最长那组")
        XCTAssertEqual(AlertPlan.lastSet(ws, type: "stairs", before: 600), 200)
        XCTAssertEqual(AlertPlan.lastSet(ws, type: "hiit", before: 600), 0)
    }

    /// 2.39 锁屏时 App 自己放提示音：什么时候开着、下一条响哪个
    func testLockSound() throws {
        var s = try resting()
        func w(_ s: OfflineSession?, lock: Bool = true, sound: Bool = true, active: Bool = false) -> Bool { LockSound.wants(s, lock: lock, sound: sound, active: active) }
        XCTAssertTrue(w(s)); XCTAssertFalse(w(nil)); XCTAssertFalse(w(s, lock: false)); XCTAssertFalse(w(s, sound: false)); XCTAssertFalse(w(s, active: true), "App 开着：Beep 放")
        XCTAssertFalse(w(try resting(",\"ro\":true")), "只在看别的设备")
        let i = AlertPlan.make(s, remind: true, now: at(101))
        XCTAssertEqual(LockSound.next(i, now: at(101))?.key, .done); XCTAssertEqual(LockSound.next(i, now: at(220))?.key, .late); XCTAssertNil(LockSound.next(i, now: at(340)))
        XCTAssertNotNil(s.apply(.pause, now: at(110))); XCTAssertFalse(w(s), "暂停：不开着")
        XCTAssertEqual((Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]) ?? [], ["audio"], "没有这个，锁屏后系统会停掉 App")
    }

    func testUndoStart() throws {
        var s = try resting(); let before = s
        XCTAssertFalse(s.can(.unset), "没开始就没有撤销")
        XCTAssertNotNil(s.apply(.setstart, now: at(150))); let p = try XCTUnwrap(s.apply(.unset, now: at(153)))
        XCTAssertEqual(p.act, "unset"); XCTAssertEqual(SessionAct("unset"), .unset); XCTAssertEqual(s, before, "和没点过一样")
        XCTAssertEqual(s.live(at(160))?.restEnd, at(220), "休息时间接着原来的算")
        XCTAssertNotNil(s.apply(.setstart, now: at(150))); XCTAssertNotNil(s.apply(.pause, now: at(152))); XCTAssertFalse(s.can(.unset))
    }

    func testArmed() throws {
        var l = try XCTUnwrap(try resting().live(at(150))); let e = try XCTUnwrap(l.restEnd)
        XCTAssertEqual(l.staleDate, e); XCTAssertTrue(l.over(true)); XCTAssertFalse(l.armed(at(150)))
        l.arm = Date().addingTimeInterval(5); XCTAssertTrue(l.armed()); XCTAssertFalse(l.armed(Date().addingTimeInterval(6)))
        XCTAssertEqual(l.staleDate, l.arm, "5 秒到了系统重画，变回「开始第 N 组」")
        l.restEnd = Date().addingTimeInterval(60); XCTAssertFalse(l.over(true), "这时的过时不是休息够了")
        var o = l; XCTAssertTrue(l.near(o)); o.endAt = l.endAt?.addingTimeInterval(20); o.startAt += 1; XCTAssertTrue(l.near(o), "差一点点：不重刷")
        o.arm = nil; XCTAssertFalse(l.near(o)); o = l; o.setNo += 1; XCTAssertFalse(l.near(o)); o = l; o.restEnd? += 10; XCTAssertFalse(l.near(o), "多休息 10 秒要刷")

        // 2.55：「再点一下」已经过期（App 被杀，disarm 没跑）→ 当没有：休息到点时照常标成过时，显示「休息够了」
        var x = l; x.arm = Date().addingTimeInterval(-30); x.restEnd = Date().addingTimeInterval(60)
        XCTAssertEqual(x.staleDate, x.restEnd, "过期的不能让锁屏停在 0:00")
    }

    func testFocusDim() throws {
        var s = try resting() // 100 秒记的第 1 组，休息到 220 秒
        func dim(_ t: Double, touched: Double = 0) -> Bool { FocusDim.level(s, touched: at(touched), now: at(t)) > 0 }
        XCTAssertFalse(dim(120), "刚记完"); XCTAssertTrue(dim(131)); XCTAssertFalse(dim(131, touched: 110), "刚碰过"); XCTAssertTrue(dim(205))
        XCTAssertFalse(dim(210), "还剩 10 秒：亮起来"); XCTAssertFalse(dim(240)); XCTAssertTrue(dim(255))
        XCTAssertNotNil(s.apply(.setstart, now: at(300))); XCTAssertFalse(dim(310), "Siri / 锁屏开始的也亮一会"); XCTAssertTrue(dim(331))
        XCTAssertFalse(FocusDim.level(nil, touched: at(0), now: at(500)) > 0)
    }
}
