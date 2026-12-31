import XCTest
@testable import FitTime

/// 2.19 起规则在 Swift 里（Core/FT*）：和网页（标准答案）对拍。core.json 由 tests/e2e/coreparity.mjs 生成：
/// 同一份数据、同一个时间（UTC），网页算出来的记录 / 统计 / 计时页数据 / 接下来每一组 / 计划 / 加重建议，这边要一模一样。
/// 不一样的地方一次全列出来（路径 + 两边的值），不在第一个就停
@MainActor
final class CoreParityTests: XCTestCase {
    private var diffs: [String] = []

    private func fixture() throws -> JSON {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "core", withExtension: "json"), "core.json 没打包进测试")
        return try XCTUnwrap(JSON.parse(try Data(contentsOf: url)))
    }

    private func make(_ f: JSON, active: Bool, ls: String = "ls", T: Double? = nil) -> FT {
        Fmt.tz = TimeZone(identifier: "UTC")!
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-parity-" + UUID().uuidString))
        for (k, v) in f[ls].obj ?? [:] { kv.set(k, v) }
        if active { kv.set(Key.active, f["active"]) }
        let ft = FT(kv: kv)
        let t = T ?? f.d("T")
        ft.now = { t }
        ft.reload()
        return ft
    }

    /// 网页的值 web 和这边的 mine 比；skip：不比的键（只有一边有意义的）
    private func cmp(_ path: String, _ web: JSON, _ mine: JSON, skip: Set<String> = []) {
        switch (web, mine) {
        case (.obj(let a), .obj(let b)):
            for k in Set(a.keys).union(b.keys).sorted() where !skip.contains(k) {
                let x = a[k] ?? .null, y = b[k] ?? .null
                // 记录的 m（月份，App 按月收纳用）网页没给原生
                if k == "m" && path.contains(".history[") && x.isNull { continue }
                // 默认重量 / 次数：网页填输入框是 d.w || ''，空和 0 一样
                if path.hasSuffix(".def") && x.isNull && y.num == 0 { continue }
                cmp("\(path).\(k)", x, y)
            }
        case (.arr(let a), .arr(let b)):
            if a.count != b.count { diffs.append("\(path)：个数 网页 \(a.count) / 这边 \(b.count)") }
            for i in 0..<min(a.count, b.count) { cmp("\(path)[\(i)]", a[i], b[i]) }
        default:
            if let x = web.num, let y = mine.num { if abs(x - y) > 1e-6 { diffs.append("\(path)：网页 \(JSON.fmt(x)) / 这边 \(JSON.fmt(y))") }; return }
            // undefined / null / false 在网页里常混着用：两边都是「空」就算一样
            if web.isNull && (mine.isNull || mine.bool == false || mine.str == "") { return }
            if mine.isNull && (web.bool == false || web.str == "") { return }
            if web != mine { diffs.append("\(path)：网页 \(web.text.prefix(160)) / 这边 \(mine.text.prefix(160))") }
        }
    }

    private func prog(_ p: FitTime.Progress?) -> JSON {
        guard let p = p else { return .null }
        return ["w": .num(p.w), "r": .num(p.r), "up": .bool(p.up), "text": .str(p.text), "short": .str(p.short), "cap": .bool(p.cap)]
    }

    private func check(_ name: String, _ ft: FT, _ w: JSON) {
        let pages = ft.pagesData(health: false)
        for (ex, v) in w["exlog"].obj ?? [:] { cmp("\(name).exlog.\(ex)", v, ft.exLogData(ex)); if ft.hasExLog(ex) != !(v["list"].arr ?? []).isEmpty { diffs.append("\(name).hasExLog.\(ex)") } }
        for (q, v) in w["found"].obj ?? [:] { cmp("\(name).found.\(q)", v, ft.exFound(q)) }
        cmp("\(name).pages.history", w["pages"]["history"], pages["history"])
        cmp("\(name).pages.stats", w["pages"]["stats"]["n"], pages["stats"]["n"])
        cmp("\(name).info", w["info"], ft.nativeTimerInfo(), skip: ["auth", "sy", "rc", "rm", "room", "restStart"])
        cmp("\(name).session", w["session"], ft.offlineSession() ?? .null)
        cmp("\(name).curEx", w["curEx"], .str(ft.curEx))
        for (k, v) in w["plans"].obj ?? [:] { cmp("\(name).plans.\(k)", v, .arr(ft.getPlan(k).map { $0.json })) }
        for (k, v) in w["est"].obj ?? [:] { cmp("\(name).est.\(k)", v, JSON(ft.estSec(ft.getPlan(k)))) }
        for (k, v) in w["estText"].obj ?? [:] { cmp("\(name).estText.\(k)", v, .str(ft.planEstText(ft.getPlan(k)))) }
        cmp("\(name).sug.ppl", w["sug"]["ppl"], .str(ft.suggestedDayId("ppl")))
        cmp("\(name).sug.ul", w["sug"]["ul"], .str(ft.suggestedDayId("ul")))
        for (ex, e) in w["ex"].obj ?? [:] {
            let d = ft.setDefaults(ex)
            let mine: JSON = ["best": .num(ft.exStats(ex).best), "rest8": JSON(ft.suggestRest(ex, 8)), "rest12": JSON(ft.suggestRest(ex, 12)),
                              "inc": .num(ft.increment(ex)), "after": JSON(ft.restAfter(ex)), "def": ["w": .num(d.w), "r": .num(d.r)],
                              "prog": ["plan": prog(ft.progression(ex, mode: "plan")), "reps": prog(ft.progression(ex, mode: "reps")), "progress": prog(ft.progression(ex, mode: "progress"))]]
            cmp("\(name).ex.\(ex)", e, mine)
        }
        checkCyc(name, ft, w["cyc"])
    }

    /// 2.20（网页 1.36.0）周期：升级成我的周期、今天轮到哪天、休息日、动作记法、编辑记录里每组的写法
    private func checkCyc(_ name: String, _ ft: FT, _ w: JSON) {
        guard w.obj != nil else { diffs.append("\(name).cyc：core.json 里没有（重新跑 coreparity.mjs）"); return }
        let sch = ft.currentScheme()
        let cycles: [JSON] = ft.visCycles.map { c in
            let a = c["anchor"]
            return ["id": c["id"], "name": c["name"], "src": c["src"], "anchor": a.obj != nil ? ["next": a["next"], "from": a["from"]] : .null,
                    "today": JSON(ft.cycleToday(c)),
                    "days": .arr(c.a("days").map { d in ["id": d["id"], "name": d["name"], "rest": .bool(d.b("rest")), "items": .arr(d.a("items"))] })]
        }
        var kinds: [String: JSON] = [:]
        for ex in (w["kinds"].obj ?? [:]).keys { kinds[ex] = .str(ft.exKind(ex)) }
        let sets: [JSON] = [["ex": "杠铃卧推", "w": 60, "r": 8], ["ex": "杠铃卧推", "w": 0, "r": 8], ["ex": "箭步蹲", "w": 0, "r": 20],
                            ["ex": "引体向上", "w": 10, "r": 6, "bw": 70], ["ex": "平板支撑", "w": 0, "r": 60], ["ex": "我的动作", "w": 0, "r": 12]]
        let mine: JSON = ["scheme": .str(sch), "day": .str(ft.currentDayId()), "rest": .bool(ft.restMode()), "sug": .str(ft.suggestedDayId()),
                          "pos": .str(ft.cyclePosText(sch, ft.currentDayId())), "restNext": ft.restNext(sch).map { .str($0.id) } ?? .null,
                          "cycles": .arr(cycles), "kinds": .obj(kinds), "sets": .arr(sets.map { .str(ft.recSetText($0)) })]
        cmp("\(name).cyc", w, mine)
    }

    /// 2.23：21 种提示音的名字、音符和网页一样，每种都能合成
    func testSounds() throws {
        let web = try fixture()["sounds"].obj ?? [:]
        XCTAssertEqual(web.count, 21)
        XCTAssertEqual(Set(Sound.names.map { $0.id }), Set(web.keys))
        for (id, name) in Sound.names {
            let w = web[id] ?? .null
            XCTAssertEqual(w.s("name"), name)
            for pre in [false, true] {
                let a = w[pre ? "pre" : "done"].arr ?? [], b = Sound.tones(id, pre: pre)
                XCTAssertEqual(a.count, b.count, "\(id) \(pre)")
                for (x, y) in zip(a, b) {
                    let v = x.arr ?? []
                    let n = { (i: Int) in i < v.count ? (v[i].num ?? 0) : 0 }
                    XCTAssertEqual(v[3].str, y.w, id)
                    for (p, q) in [(n(0), y.t), (n(1), y.f), (n(2), y.d), (n(4), y.v), (n(5), y.to)] { XCTAssertEqual(p, q, accuracy: 1e-6, "\(id) \(pre)") }
                }
                let d = Sound.render(id, pre: pre, volume: 80, repeat: 1, rate: 8000)
                XCTAssertTrue((0.3...1).contains(d.map { abs($0) }.max() ?? 0), id)
            }
            XCTAssertLessThan(Sound.render(id, pre: false, volume: 80, repeat: 3, rate: 8000).count, 8000 * 30, "通知的声音最长 30 秒")
        }
    }

    func testIdle() throws {
        let f = try fixture()
        diffs = []
        check("idle", make(f, active: false), f["idle"])
        Fmt.tz = .current
        XCTAssert(diffs.isEmpty, "和网页不一样的 \(diffs.count) 处： " + diffs.prefix(80).joined(separator: " ¦ "))
    }

    /// 自己排的周期（有休息日、手动改过「下次轮到」）+ 自定义动作和改过的记法
    func testMine() throws {
        let f = try fixture()
        diffs = []
        let ft = make(f, active: false, ls: "lsMine")
        cmp("mine.sug", f["mine"]["sug"]["ppl"], .str(ft.suggestedDayId("ppl")))
        for (k, v) in f["mine"]["plans"].obj ?? [:] { cmp("mine.plans.\(k)", v, .arr(ft.getPlan(k).map { $0.json })) }
        cmp("mine.info", f["mine"]["info"], ft.nativeTimerInfo(), skip: ["auth", "sy", "rc", "rm", "room", "restStart"])
        checkCyc("mine", ft, f["mine"]["cyc"])
        Fmt.tz = .current
        XCTAssert(diffs.isEmpty, "和网页不一样的 \(diffs.count) 处： " + diffs.prefix(80).joined(separator: " ¦ "))
    }

    /// 2.30 统计页：保持 / 加次数 / 加重量、有氧、家里和空间小、不同动作的曲线
    func testStats() throws {
        let f = try fixture()
        diffs = []
        let ft = make(f, active: false, ls: "lsStat"), was = ft.settings, cases = f.a("stat")
        XCTAssertEqual(cases.count, 6)
        for (i, c) in cases.enumerated() {
            var s = was; s["place"] = "gym"; s["room"] = "big"
            for (k, v) in c["set"].obj ?? [:] { s[k] = v }
            ft.settings = s
            cmp("stat\(i)", c["m"], ft.statsModel(c.s("pick"), c.s("metric")))
        }
        Fmt.tz = .current
        XCTAssert(diffs.isEmpty, "和网页不一样的 \(diffs.count) 处： " + diffs.prefix(80).joined(separator: " ¦ "))
    }

    /// 2.30 每周目标跟账号同步：改了就写进要同步的偏好；别的设备改的会生效；默认的 150 不往上传
    func testGoalSync() throws {
        let ft = make(try fixture(), active: false)
        Fmt.tz = .current
        ft.seedGoal(); XCTAssertNil(ft.prefOf("goal"), "没改过的不传")
        ft.setGoal(200)
        XCTAssertEqual(ft.settings.d("goalMin"), 200); XCTAssertEqual(ft.prefOf("goal")?.d("min"), 200)
        ft.setPref("goal", ["min": 90]); ft.applyPrefs()
        XCTAssertEqual(ft.settings.d("goalMin"), 90, "别的设备改的")
        ft.prefs.removeAll { $0.s("id") == "goal" }; ft.seedGoal()
        XCTAssertEqual(ft.prefOf("goal")?.d("min"), 90, "服务器上还没有：把这台改过的传上去")
    }

    /// 2.33 日常记的渐进练法：没开始、练完了、在 FitTime 改过、选了「保持」四种，计划 / 建议 / 默认次数 / 练完提示都和网页一样
    func testRcjGoals() throws {
        let f = try fixture(), cases = f.a("rcj")
        diffs = []
        XCTAssertEqual(cases.count, 4)
        for (i, c) in cases.enumerated() {
            let ft = make(c, active: false, T: f.d("T")), w = c["want"], g = w["goals"], exs = Set((w["ex"].obj ?? [:]).keys)
            check("rcj\(i)", ft, w)
            cmp("rcj\(i).rows", g["rows"], .arr(ft.getPlan("rcj:a").map { .str(ft.itemTarget($0, ft.goalOf($0.ex, "rcj:a"))) }))
            XCTAssertEqual(Set(g.a("has").compactMap(\.str)), exs.filter { ft.goalOf($0) != nil })
            cmp("rcj\(i).ups", g["ups"], .arr(ft.rcjUpdates().map { ["ex": .str($0.ex), "body": $0.body, "text": .str($0.text)] }))
        }
        Fmt.tz = .current
        XCTAssert(diffs.isEmpty, "和网页不一样的 \(diffs.count) 处： " + diffs.prefix(80).joined(separator: " ¦ "))
    }

    /// 2.34 自己排的计划里设的练法：今天的目标、写法、休息、做满以后那行、默认重量次数、加重建议；编辑窗的阶梯、起始重量（网页 1.37.0 的答案）
    func testProgGoals() throws {
        let f = try fixture(), c = f["pgo"], w = c["want"], p = w["pgo"]
        diffs = []
        let ft = make(c, active: false, T: f.d("T"))
        check("pgo", ft, w)
        cmp("pgo.items", p["items"], .arr(ft.getPlan().map { it -> JSON in
            let g = ft.localGoal(it), d = ft.setDefaults(it.ex, fresh: true)
            let gj: JSON = g.map { ["hi": JSON($0.hi), "r": .num($0.r), "why": .str($0.why), "up": .bool($0.up), "kg": JSON($0.kg), "rest": JSON($0.rest)] } ?? .null
            return ["ex": .str(it.ex), "goal": gj, "row": .str(ft.itemTarget(it, ft.goalOf(it.ex))), "rest": JSON(ft.itemRest(it)), "then": .str(ft.progThen(it)),
                    "def": ["w": .num(d.w), "r": .num(d.r)], "prog": prog(ft.progression(it.ex, mode: "plan"))]
        }))
        let drafts: [(String, String, Int, Int, Double, Int, Int, Int, Double)] = [("杠铃卧推", "range", 8, 12, 60, 0, 0, 0, 2.5), ("引体向上", "range", 6, 10, 0, 0, 0, 0, 2.5),
            ("哑铃推举", "same", 8, 8, 20, 60, 5, 30, 1), ("哑铃推举", "same", 8, 8, 20, 40, 5, 30, 1), ("杠铃深蹲", "same", 5, 5, 100, 180, 0, 30, 2.5), ("杠铃深蹲", "same", 5, 5, 0, 0, 0, 30, 2.5)]
        cmp("pgo.ladder", p["ladder"], .arr(drafts.map { d in .arr(ft.progLadder(ex: d.0, k: d.1, reps: d.2, hi: d.3, w: d.4, rest: d.5, dec: d.6, min: d.7, inc: d.8).map {
            switch $0 { case .arrow(let a): return .str(a); case .box(let a, let b, let on): return .arr([.str(a), .str(b), .bool(on)]) }
        }) }))
        cmp("pgo.start", p["start"], .arr([("杠铃卧推", 3, 8, false), ("杠铃卧推", 8, 8, true), ("杠铃卧推", 2, 8, false), ("杠铃深蹲", 5, 5, false), ("引体向上", 3, 8, false), ("新动作", 3, 8, false)]
            .map { .num(ft.startKg($0.0, $0.1, $0.2, light: $0.3)) }))
        // 保存计划时不认得的字段原样留着
        let raw: JSON = ["ex": "杠铃卧推", "sets": 3, "reps": 8, "prog": ["k": "range", "from": "2025-11-01", "hi": 10, "inc": 2.5], "future": ["x": 1]]
        XCTAssertEqual(PItem(raw).json, raw)
        XCTAssertTrue(PItem(["ex": "哑铃弯举", "sets": 3, "reps": 12]).prog == Optional<JSON>.none, "没设练法就是没有，不是空值")
        Fmt.tz = .current
        XCTAssert(diffs.isEmpty, "和网页不一样的 \(diffs.count) 处： " + diffs.prefix(80).joined(separator: " ¦ "))
    }

    func testBusy() throws {
        let f = try fixture()
        diffs = []
        check("busy", make(f, active: true), f["busy"])
        Fmt.tz = .current
        XCTAssert(diffs.isEmpty, "和网页不一样的 \(diffs.count) 处： " + diffs.prefix(80).joined(separator: " ¦ "))
    }

    /// 2.23 去掉默认服务器地址：以前用默认地址同步过的，更新后把地址填进设置；新装的、只在本机记录的不填
    @MainActor
    func testKeepOldServer() {
        func make(_ seed: (KV) -> Void) -> FT {
            let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-srv-" + UUID().uuidString)); seed(kv)
            return FT(kv: kv)
        }
        let old = "http://192.0.2.1:3023"
        let used = make { $0.set(Key.sync, ["lastOk": 5]) }; used.keepOldServer(old)
        XCTAssertEqual(used.serverBase(), old, "同步过：地址留着")
        used.settings["serverUrl"] = ""; used.keepOldServer(old)
        XCTAssertEqual(used.serverBase(), "", "只做一次，以后自己清空就是空的")
        let fresh = make { _ in }; fresh.keepOldServer(old)
        XCTAssertEqual(fresh.serverBase(real: true), "", "新装的没有默认地址")
        let local = make { $0.set(Key.settings, ["localOnly": true]); $0.set(Key.sync, ["lastOk": 5]) }; local.keepOldServer(old)
        XCTAssertEqual(local.serverBase(real: true), "")
        let own = make { $0.set(Key.settings, ["serverUrl": "http://192.0.2.9:1"]); $0.set(Key.sync, ["lastOk": 5]) }; own.keepOldServer(old)
        XCTAssertEqual(own.serverBase(), "http://192.0.2.9:1", "自己填过的不动")
    }
}
