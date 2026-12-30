import XCTest
import HealthKit
@testable import FitTime

/// 2.35 接着练并成一个记录、一天几次合成一行、爬楼梯按天写回、日常记里同名的动作问一次。
/// 前半和网页对拍（core.json 的 merge，网页真的点弹窗算出来的），后半用假的服务器走一遍写回日常记的队列
@MainActor
final class MergeTests: XCTestCase {
    private func fixture() throws -> (T: Double, m: JSON) {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "core", withExtension: "json"))
        let f = try XCTUnwrap(JSON.parse(try Data(contentsOf: url)))
        XCTAssertNotNil(f["merge"].obj, "core.json 里没有 merge（重新跑 coreparity.mjs）")
        return (f.d("T"), f["merge"])
    }
    private func make(_ ls: JSON, _ T: Double) -> FT {
        Fmt.tz = TimeZone(identifier: "UTC")!
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-merge-" + UUID().uuidString))
        for (k, v) in ls.obj ?? [:] { kv.set(k, v) }
        let ft = FT(kv: kv); ft.now = { T }; ft.reload(); return ft
    }
    override func tearDown() { Fmt.tz = .current; super.tearDown() }

    /// 不一样的地方一次全列出来
    private func same(_ path: String, _ web: JSON, _ mine: JSON, file: StaticString = #filePath, line: UInt = #line) {
        var out: [String] = []
        func go(_ p: String, _ a: JSON, _ b: JSON) {
            if let x = a.obj, let y = b.obj { for k in Set(x.keys).union(y.keys).sorted() { go("\(p).\(k)", x[k] ?? .null, y[k] ?? .null) }; return }
            if let x = a.arr, let y = b.arr {
                if x.count != y.count { out.append("\(p)：个数 网页 \(x.count) / 这边 \(y.count)") }
                for i in 0..<min(x.count, y.count) { go("\(p)[\(i)]", x[i], y[i]) }
                return
            }
            if a != b { out.append("\(p)：网页 \(a.text.prefix(200)) / 这边 \(b.text.prefix(200))") }
        }
        go(path, web, mine)
        XCTAssert(out.isEmpty, "和网页不一样的 \(out.count) 处：" + out.prefix(40).joined(separator: " ¦ "), file: file, line: line)
    }

    /// 记录页每天的行（点开全部「N 次」），写成和网页一样的 [哪天, [名字, 说明, 时长], 每次…]
    private func lines(_ ft: FT) -> JSON {
        for w in ft.visible { ft.net.needMonths.insert(Fmt.monthKey(w.d("startedAt"))) }
        let days = ft.historyData().a("history").map { HGroup(J($0.any)) }.sorted { $0.key < $1.key }
        var out: [JSON] = []
        for g in days {
            for r in g.rows(Set(g.multi.map(\.k))) {
                switch r {
                case .item(let i): out.append([.str(g.key), [.str(i.t), .str(i.s), .str(i.d)], []])
                case .multi(let m, let open): XCTAssertTrue(open); out.append([.str(g.key), [.str(m.t), .str(m.s), .str(m.d)], []])
                case .sub(let s):
                    let l = out.removeLast()
                    out.append([l[0], l[1], .arr((l[2].arr ?? []) + [[.str(s.t), .str(s.s), .str(s.d)]])])
                }
            }
            XCTAssertEqual(g.rows([]).count, g.items.count - g.multi.reduce(0) { $0 + $1.subs.count - 1 }, "收起时每种运动一行")
        }
        return .arr(out)
    }
    private func clean(_ w: JSON) -> JSON { var o = w; o["updatedAt"] = .null; return o }

    func testParity() throws {
        let (T, m) = try fixture(), w = m["want"], ft = make(m["ls"], T)
        var toasts: [String] = []; ft.onToast = { toasts.append($0) }
        same("before", w["before"], lines(ft))
        // 结束弹窗：和哪次合、强度和备注先填那次的；换一天就不合
        var d = try XCTUnwrap(ft.openDraft(.finish))
        let n = try XCTUnwrap(ft.mergeNote(d))
        same("finish", w["finish"], ["note": [.str(n.title), .str(n.text)], "rpe": JSON(d.rpe), "memo": .str(d.note)])
        let was = d.split; d.split = "\(FT.splitVal(was).k):pull"
        XCTAssertNil(ft.mergeNote(d)); XCTAssertTrue(w["other"].isNull)
        d.split = "free:"; XCTAssertNil(ft.mergeNote(d), "自由练不合")
        d.split = was
        XCTAssertTrue(ft.saveDraft(d).hasPrefix("已并进 01:30 那次：30 分钟"))
        XCTAssertNil(ft.active)
        let id = { (x: String) -> JSON in ft.workouts.first { $0.s("id") == x } ?? .null }
        same("saved", w["saved"], clean(id("m1")))
        XCTAssertEqual(ft.visible.count, Int(w.d("count")))
        for (k, x) in [("log", "m1"), ("log3", "m3")] { same(k, w[k], ft.rcjLogPayload(id(x))) }
        same("after", w["after"], lines(ft))
        for (k, v) in w["detail"].obj ?? [:] {
            let it = HItem(J(ft.historyRow(id(k)).any))
            same("detail.\(k)", v, ["sub": .str(it.sub), "parts": .arr(it.parts.map { [.str($0.k), .str($0.v)] })])
        }
        // 改开始时间：几段一起挪；改时长：不分段了
        d = try XCTUnwrap(ft.openDraft(.edit, id("m1"))); d.start -= 600_000; ft.saveDraft(d); same("moved", w["moved"], clean(id("m1")))
        d = try XCTUnwrap(ft.openDraft(.edit, id("m1"))); d.durMin = 40; ft.saveDraft(d); same("recut", w["recut"], clean(id("m1")))
        same("climb", w["climb"], .arr(["2025-12-06", "2025-12-05", "2025-12-01"].map { ft.sportPayload("climb:\($0)") ?? .null }))
        same("clash", w["clash"], .arr(m.a("clash").map { .str(ft.clashSets($0[1].arr ?? [], $0[0].str ?? "", $0[2].num)) }))
        for (i, a) in m.a("asks").enumerated() {
            ft.rcjAsk = a; let q = try XCTUnwrap(ft.rcjClash())
            same("asks\(i)", w.a("asks")[i], [JSON(ft.rcjAskN), .str(q.title), .str(q.text)])
        }
    }

    /// 2.36 力量以外的运动都写回：写成什么、按名字自动配、单条换一档、每天的内容、设置里那几行、推荐、添加运动、一键写入那句
    func testSports() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "core", withExtension: "json"))
        let f = try XCTUnwrap(JSON.parse(try Data(contentsOf: url))), sp = f["sport"]
        XCTAssertNotNil(sp.obj, "core.json 里没有 sport（重新跑 coreparity.mjs）")
        for (k, own) in [("want", true), ("bare", false)] {
            var ls = sp["ls"]; if !own { ls["ft_rcjplan"] = .null }
            let w = sp[k], ft = make(ls, f.d("T"))
            if !own { ft.rcjState = ["connected": true] }
            func nm(_ e: JSON?) -> JSON { e.map { $0["name"] } ?? .null }
            for (t, v) in w["to"].obj ?? [:] { let e = ft.sportTo(t); same("\(k).to.\(t)", v, e.map { x -> JSON in [x["name"], x["met"], x["cat"]] } ?? .null) }
            same("\(k).guess", w["guess"], .arr(sp.a("names").map { nm(ft.guessCardio($0.str ?? "")) }))
            same("\(k).rec", w["rec"], .arr(ft.workouts.filter { $0.s("type") != "strength" }.map { x -> JSON in [x["id"], nm(ft.recTo(x))] }))
            same("\(k).pay", w["pay"], .arr(sp.a("ids").map { ft.sportPayload($0.str ?? "") ?? .null }))
            let r = ft.sportRows(); same("\(k).rows", w["rows"], [.str(r.sum), .arr(r.list.map { .str($0.name) })])
            for (t, v) in w["like"].obj ?? [:] { let cur = ft.sportTo(t)?.s("name") ?? ""; same("\(k).like.\(t)", v, .arr(ft.sportLike(t, cur).map { x -> JSON in [x["name"], .str("\(ft.sportKcal(x.d("met"), 30)) 千卡")] })) }
            same("\(k).add", w["add"], .arr(ft.addSports().map { x -> JSON in [.str(x.name), .str(x.cat), nm(x.to), .str(x.ico), .bool(x.sets)] }))
            same("\(k).stats", w["stats"], ft.statsModel("", "top")["c"])
            same("\(k).push", w["push"], .str(ft.pushAllPlan().text))
        }
    }

    /// 2.55 计划都做完了：App 重开（提醒标记按时间重算）以后也不再响「休息够了」
    func testPlanDoneQuiet() throws {
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-pd-" + UUID().uuidString))
        let ft = FT(kv: kv); var t = 1_800_000_000_000.0; ft.now = { t }; ft.reload()
        ft.selectedType = "strength"
        ft.setPlan([PItem(ex: "杠铃卧推", sets: 1, reps: 8, rest: 90)])
        XCTAssertTrue(ft.runAct("start")); t += 10_000; _ = ft.runAct("setstart"); t += 30_000
        XCTAssertTrue(ft.runAct("lap", w: 60, r: 8)); XCTAssertNil(ft.nextPlanItem())
        t += 5_000; ft.resetAlerts(passed: true)
        var rang: [String] = []
        for _ in 0..<300 { t += 1_000; if let a = ft.alertTick() { rang.append(a) } }
        XCTAssertEqual(rang, [], "每秒看一次，5 分钟都不响")
    }

    /// 改成别的计划、不合了：早上那次的备注不带过来；开始时提示一句
    func testNoteAndStart() throws {
        let (T, m) = try fixture(), ft = make(m["ls"], T)
        var d = try XCTUnwrap(ft.openDraft(.finish)); XCTAssertEqual(d.note, "肩紧")
        d.split = "\(FT.splitVal(d.split).k):pull"
        XCTAssertTrue(ft.saveDraft(d).hasPrefix("已保存："))
        XCTAssertEqual(ft.workouts.last?.s("note"), ""); XCTAssertEqual(ft.workouts.first { $0.s("id") == "m1" }?.a("sets").count, 2)
        var toasts: [String] = []; ft.onToast = { toasts.append($0) }
        ft.selectedType = "strength"; ft.pickedDay = "push"
        XCTAssertTrue(ft.runAct("start"))
        XCTAssertEqual(ft.active?["split"].s("day"), "push")
        XCTAssertEqual(toasts, ["接着 01:30 那次练，算同一次训练 💪"])
    }

    /// 2.37 写进「健康」的内容：每个动作一句、自己加的运动带名字和日常记里写成的动作
    func testHealthList() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "core", withExtension: "json"))
        let f = try XCTUnwrap(JSON.parse(try Data(contentsOf: url)))
        func by(_ ft: FT) -> [String: HKItem] { Dictionary(uniqueKeysWithValues: (HKItem.list(ft.healthList().any) ?? []).map { ($0.id, $0) }) }
        let a = by(make(f["merge"]["ls"], f.d("T")))
        XCTAssertEqual(a["m3"]?.mv, ["引体向上 自重 × 8/7", "杠铃划船 50 kg × 10"]); XCTAssertEqual(a["k2"]?.mv, []); XCTAssertEqual(a["k2"]?.kind, .stairs)
        let b = by(make(f["sport"]["ls"], f.d("T")))
        XCTAssertEqual(b["t2"]?.kind, .jumpRope); XCTAssertEqual(b["t1"]?.kind, .paddleSports); XCTAssertEqual(b["t5"]?.kind, .paddleSports, "其他：看这次写成什么")
        XCTAssertEqual(b["t7"]?.kind, .badminton, "球类：日常记里写成羽毛球"); XCTAssertEqual(b["t4"]?.kind, .other); XCTAssertEqual(b["s1"]?.kind, .running)
        var ls = f["sport"]["ls"]; ls["ft_rcjplan"] = .null
        XCTAssertEqual(by(make(ls, f.d("T")))["t7"]?.kind, .play, "没连日常记：不猜是哪种球")
    }

    // MARK: 写回日常记的队列（假的服务器）

    private func server(_ f: @escaping (JSON) -> JSON?) throws -> FT {
        let (T, m) = try fixture()
        URLProtocol.registerClass(FakeServer.self); FakeServer.handler = f
        addTeardownBlock { URLProtocol.unregisterClass(FakeServer.self); FakeServer.handler = nil }
        let ft = make(m["ls"], T); ft.settings["serverUrl"] = "http://fake.test"; ft.settings["localOnly"] = false
        ft.rcjState = ["connected": true]
        XCTAssertEqual(ft.serverBase(), "http://fake.test")
        return ft
    }
    private func until(_ what: String, _ ok: () -> Bool) async throws {
        for _ in 0..<200 { if ok() { return }; try await Task.sleep(nanoseconds: 25_000_000) }
        XCTFail("等不到：\(what)")
    }

    /// 日常记说有同名的 → 记下来、叫界面问；选了 → 带着选择再发一次，发完就没有了
    func testClash() async throws {
        var got: [JSON] = []
        let one: JSON = ["name": "杠铃卧推", "type": "s", "own": [["reps": 8, "kg": 30]], "ft": [["reps": 8, "kg": 40]]]
        let clash: JSON = ["written": 0, "conflicts": [one]], ok: JSON = ["written": 1, "conflicts": []]
        let ft = try server { b in got.append(b); return b.s("same").isEmpty ? clash : ok }
        var asked = 0; ft.onRcjClash = { asked += 1 }
        ft.queueRcjLog("m1")
        try await until("问") { asked == 1 }
        XCTAssertEqual(got.count, 1); XCTAssertTrue(got[0].b("ask")); XCTAssertEqual(ft.rcjAskN, 1); XCTAssertTrue(ft.rcjQueue.isEmpty)
        XCTAssertEqual(ft.rcjClash()?.text, "杠铃卧推\n日常记：30 kg × 8\nFitTime：40 kg × 8")
        XCTAssertEqual(ft.kv.get(Key.rcjAsk)?["m1"].a("list").count, 1, "存着，关了 App 还在")
        ft.answerRcjClash("both")
        try await until("选了再发") { got.count == 2 && !ft.rcjFlushing }
        XCTAssertEqual(got[1].s("same"), "both"); XCTAssertEqual(ft.rcjAskN, 0); XCTAssertEqual(asked, 1)
        XCTAssertTrue((ft.rcjSame.obj ?? [:]).isEmpty)
    }

    /// 2.58 没网时结束、App 被关掉：再打开不会又变成「正在进行」；有网了告诉服务器，说到了就不再记着
    func testEndedKept() async throws {
        let old = try server { _ in nil }; old.settings["serverUrl"] = "http://127.0.0.1:9"; old.kv.set(Key.settings, old.settings) // 连不上
        let mine: JSON = ["id": "z9", "type": "strength", "startedAt": .num(old.now() - 60_000), "pausedMs": 0, "laps": [], "gone": [], "owner": ["dev": .str(old.devId), "name": "iPhone App"]]
        old.kv.set(Key.active, mine); old.reload()
        XCTAssertEqual(old.net.mine, "z9", "打开时就在练的")
        old.active = nil; old.saveActive()
        XCTAssertEqual(old.kv.get(Key.ended)?.arr?.compactMap { $0.str }, ["z9"], "马上就存下来")
        await old.liveEnd("z9")
        XCTAssertEqual(old.net.untold, ["z9"], "没说到：留着")
        let ft = FT(kv: old.kv)
        ft.liveApply(mine)
        XCTAssertNil(ft.active, "服务器推来旧的：不拉回来"); XCTAssertEqual(ft.net.endQueue, ["z9"], "接着告诉服务器")
        ft.settings["serverUrl"] = "http://fake.test"
        await ft.liveEnd("z9")
        XCTAssertNil(ft.kv.get(Key.ended)); XCTAssertTrue(ft.net.endQueue.isEmpty)
        ft.liveApply(mine); XCTAssertNil(ft.active, "说到了以后晚到的旧状态也不拉")
    }

    /// 正在发的时候又改了：后一次也要发到（以前会丢）；没网放回队列，下次再发
    func testQueueKeepsLateEdits() async throws {
        var n = 0; var ft: FT!
        ft = try server { _ in
            n += 1
            if n == 1 { DispatchQueue.main.sync { MainActor.assumeIsolated { ft.queueRcjLog("m1") } } }
            return ["written": 1]
        }
        ft.queueRcjLog("m1")
        try await until("后一次也发了") { n == 2 && !ft.rcjFlushing }
        XCTAssertTrue(ft.rcjQueue.isEmpty)
        FakeServer.handler = { _ in n += 1; return Optional<JSON>.none }
        ft.queueRcjLog("m3")
        try await until("没网") { n == 3 && !ft.rcjFlushing }
        XCTAssertEqual(ft.rcjQueue, ["m3"]); XCTAssertEqual(ft.kv.get(Key.rcjQueue)?.arr?.count, 1)
    }

    /// 2.51 日常记暂时出错（服务器标了 retry）：留着下次再发；数据不对的：拿掉
    func testQueueRetry() async throws {
        var n = 0
        let ft = try server { _ in n += 1; return ["_status": 502, "error": "ENOSPC", "retry": true] }
        ft.queueRcjLog("m1")
        try await until("暂时出错") { n == 1 && !ft.rcjFlushing }
        XCTAssertEqual(ft.rcjQueue, ["m1"], "留着")
        FakeServer.handler = { _ in n += 1; return ["_status": 502, "error": "bad request"] }
        _ = await ft.flushRcjQueue()
        XCTAssertEqual(n, 2); XCTAssertTrue(ft.rcjQueue.isEmpty, "数据不对：拿掉")
    }

    /// 2.36 跑步也写；这次换一档 / 这次不写只改这一条；设置里换了，今天的跟着改；添加运动一次配好
    func testSportQueue() async throws {
        var got: [JSON] = []
        let ft = try server { b in got.append(b); return ["written": 1] }
        func edit(_ to: JSON?) throws { var d = try XCTUnwrap(ft.openDraft(.edit, ft.workouts.first { $0.s("id") == "r1" })); d.to = to; ft.saveDraft(d) }
        func sent(_ n: Int) async throws { try await until("第 \(n) 次") { got.count >= n && !ft.rcjFlushing && ft.rcjQueue.isEmpty } }
        try edit(["name": "跑步(10km/h)", "met": 9.8, "cat": "有氧"]); try await sent(1)
        XCTAssertEqual(got[0].s("id"), "sport:run:2025-12-05"); XCTAssertEqual(got[0].a("items").map { [$0.s("name"), "\(Int($0.d("min")))"] }, [["跑步(10km/h)", "25"]])
        XCTAssertEqual(ft.workouts.first { $0.s("id") == "r1" }?["rcjTo"].s("name"), "跑步(10km/h)")
        try edit(.some(.null)); try await sent(2)
        XCTAssertEqual(got[1], ["id": "sport:run:2025-12-05", "date": "2025-12-05", "deleted": true])
        XCTAssertEqual(ft.workouts.first { $0.s("id") == "r1" }?.obj?["rcjTo"], .some(.null), "「这次不写」要存下来")
        XCTAssertEqual(ft.openDraft(.edit, ft.workouts.first { $0.s("id") == "r1" })?.to, .some(.null))
        try edit(nil); try await sent(3)
        XCTAssertEqual(got[2].a("items").first?.s("name"), "慢跑"); XCTAssertNil(ft.workouts.first { $0.s("id") == "r1" }?.obj?["rcjTo"])
        ft.setSportTo("stairs", nil); try await sent(4)
        XCTAssertEqual(got[3], ["id": "climb:2025-12-06", "date": "2025-12-06", "deleted": true], "设置里改成不写：今天的拿掉")
        let x = try XCTUnwrap(ft.addSports().first { $0.name == "跳绳" }); ft.addSport(x)
        let id = try XCTUnwrap(ft.settings.a("types").last?.str); XCTAssertEqual(ft.typeMode(id), "sets"); XCTAssertEqual(ft.typeById[id]?.ico, "🪢")
        XCTAssertFalse(ft.addSports().contains { $0.name == "跳绳" }, "加过的不再列")
    }

    /// 爬楼梯：练完、改到别的天、删掉，都重写那天的一条
    func testClimbs() async throws {
        var got: [JSON] = []
        let ft = try server { b in got.append(b); return ["written": 1] }
        var d = try XCTUnwrap(ft.openDraft(.edit, ft.workouts.first { $0.s("id") == "k1" }))
        d.start -= Fmt.DAY; ft.saveDraft(d)
        try await until("两天都重写") { got.count >= 2 && !ft.rcjFlushing && ft.rcjQueue.isEmpty }
        XCTAssertEqual(Set(got.map { $0.s("id") }), ["climb:2025-12-05", "climb:2025-12-06"])
        XCTAssertEqual(got.first { $0.s("date") == "2025-12-06" }?.a("items").first?.d("min"), 17, "少了一趟")
        XCTAssertEqual(got.first?.a("items").first?.s("name"), "爬楼梯")
        got = []; ft.deleteWorkout("k2")
        try await until("删光了") { !got.isEmpty && !ft.rcjFlushing }
        XCTAssertEqual(got[0], ["id": "climb:2025-12-06", "date": "2025-12-06", "deleted": true])
        ft.rcjState?["writeBack"] = false; got = []; ft.deleteWorkout("k3"); XCTAssertTrue(ft.rcjQueue.isEmpty, "关了写回就不排")
    }
}

/// 假的服务器：只认 fake.test；/api/rcj/log 交给 handler（返回 nil = 断网），别的一律 404
final class FakeServer: URLProtocol {
    static var handler: ((JSON) -> JSON?)?
    override class func canInit(with r: URLRequest) -> Bool { r.url?.host == "fake.test" }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        let log = request.url?.path == "/api/rcj/log"
        var body = request.httpBody ?? Data()
        if body.isEmpty, let s = request.httpBodyStream {
            s.open(); var buf = [UInt8](repeating: 0, count: 4096)
            while case let n = s.read(&buf, maxLength: buf.count), n > 0 { body.append(contentsOf: buf[0..<n]) }
            s.close()
        }
        var j: JSON = ["error": "没有"]
        if log {
            guard let f = Self.handler, let r = f(JSON.parse(body) ?? [:]) else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
            j = r
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: log ? (j.d("_status") > 0 ? Int(j.d("_status")) : 200) : 404, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: j.data); client?.urlProtocolDidFinishLoading(self)
    }
}
