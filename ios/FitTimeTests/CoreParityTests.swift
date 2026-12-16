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

    private func make(_ f: JSON, active: Bool) -> FT {
        Fmt.tz = TimeZone(identifier: "UTC")!
        let kv = KV(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ft-parity-" + UUID().uuidString))
        for (k, v) in f["ls"].obj ?? [:] { kv.set(k, v) }
        if active { kv.set(Key.active, f["active"]) }
        let ft = FT(kv: kv)
        let t = f.d("T")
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
        cmp("\(name).pages.history", w["pages"]["history"], pages["history"])
        cmp("\(name).pages.stats", w["pages"]["stats"], pages["stats"])
        cmp("\(name).info", w["info"], ft.nativeTimerInfo(), skip: ["auth", "sy", "rc", "rm", "room"])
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
    }

    func testIdle() throws {
        let f = try fixture()
        diffs = []
        check("idle", make(f, active: false), f["idle"])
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

}
