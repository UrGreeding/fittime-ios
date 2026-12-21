import Foundation
import SwiftUI

/// 网页发来的 JSON（WKWebView 转成的字典）读起来方便点
struct J {
    let d: [String: Any]
    init(_ v: Any?) { d = v as? [String: Any] ?? [:] }
    func s(_ k: String) -> String {
        if let x = d[k] as? String { return x }
        if let n = d[k] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.stringValue }
        return ""
    }
    func n(_ k: String) -> Double? {
        guard let x = d[k] as? NSNumber, CFGetTypeID(x) != CFBooleanGetTypeID() else { return nil }
        return x.doubleValue
    }
    func i(_ k: String) -> Int { Int(n(k) ?? 0) }
    func b(_ k: String) -> Bool { (d[k] as? Bool) ?? false }
    func a(_ k: String) -> [J] { (d[k] as? [Any] ?? []).map { J($0) } }
    func o(_ k: String) -> J { J(d[k]) }
    func strs(_ k: String) -> [String] { (d[k] as? [Any] ?? []).map { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue ?? "" } }
}

// MARK: 设置页、弹窗：网页翻译过来的行（web/native.js）

/// 一个控件：开关 tog、数字 num、文字 txt、下拉 sel、几个选一 seg / chips、滑块 rng、日期时间 dt、按钮 btn、几个按钮 btns、选文件 file、一段字 lbl
struct MCtl: Equatable, Identifiable {
    var c = "", r = "", t = "", v = "", u = "", ph = "", kb = "", st = ""
    var on = false, dis = false, dec = false, sec = false, multi = false, bold = false
    var min: Double?, max: Double?, step = 1.0, maxLen = 0
    var opts: [MOpt] = []
    var b: [MCtl] = []
    var id: String { "\(c)#\(r)#\(t)" }

    init(c: String = "", r: String = "", t: String = "") { self.c = c; self.r = r; self.t = t }
    init(_ j: J) {
        c = j.s("c"); r = j.s("r"); t = j.s("t"); v = j.s("v"); u = j.s("u"); ph = j.s("ph"); kb = j.s("kb"); st = j.s("st")
        on = j.b("on"); dis = j.b("dis"); dec = j.b("dec"); sec = j.b("sec"); multi = j.b("multi"); bold = j.b("b")
        min = j.n("min"); max = j.n("max"); step = j.n("step") ?? 1; maxLen = j.i("max") > 0 && c == "txt" ? j.i("max") : 0
        if c == "txt" { max = nil }
        opts = j.a("opts").map(MOpt.init)
        b = j.a("b").map(MCtl.init)
    }
}

struct MOpt: Equatable, Hashable, Identifiable {
    var r = "", v = "", t = "", g = ""
    var on = false, dis = false
    var id: String { r.isEmpty ? "v:" + v : r }
    init(_ j: J) { r = j.s("r"); v = j.s("v"); t = j.s("t"); g = j.s("g"); on = j.b("on"); dis = j.b("dis") }
    init(r: String = "", v: String = "", t: String, on: Bool = false) { self.r = r; self.v = v; self.t = t; self.on = on }
}

/// 一行：小标题 h、一段字 p（s：m 小灰字、b 粗、e 红）、进下一级 nav、按钮 btn、说明 + 控件 row、横着一排 line
struct MNode: Equatable, Identifiable {
    var id = ""
    var k = "", t = "", s = "", to = "", ico = ""
    var c: MCtl?
    var parts: [MCtl] = []

    init(k: String, t: String = "", s: String = "", c: MCtl? = nil, parts: [MCtl] = [], to: String = "", ico: String = "") {
        self.k = k; self.t = t; self.s = s; self.c = c; self.parts = parts; self.to = to; self.ico = ico
    }
    init(_ j: J, at i: Int) {
        k = j.s("k"); t = j.s("t"); s = j.s("s"); to = j.s("to"); ico = j.s("ico")
        if k == "btn" { c = MCtl(j) } else if j.d["c"] is [String: Any] { c = MCtl(j.o("c")) }
        parts = j.a("parts").map(MCtl.init)
        id = "\(i)|\(k)|\(c?.r ?? parts.first?.r ?? "")"
    }
    static func list(_ v: [J]) -> [MNode] { v.enumerated().map { MNode($1, at: $0) } }
}

/// 一个开着的网页弹窗
struct MDialog: Equatable, Identifiable {
    var id = "", r = "", t = ""
    var ask = false
    var nodes: [MNode] = []
    /// 2.20：顶上左右的按钮（左「取消」/「继续训练」，右「保存」/「编辑」）；没有就不放（往下拉就关）。
    /// dirty：有没保存的改动（往下拉不直接关，先问「保存 / 不保存 / 继续编辑」）
    var lt: MCtl? = nil, rt: MCtl? = nil
    var dirty = false
    /// 2.21：搜索框放在弹窗顶上（系统搜索栏，不在列表里：打字时列表刷新不会把它重建、键盘不收）
    var sr: MCtl? = nil
    init(_ j: J) { id = j.s("id"); r = j.s("r"); t = j.s("t"); ask = j.b("ask"); nodes = MNode.list(j.a("nodes")) }
    init(id: String, t: String, ask: Bool = false, nodes: [MNode], lt: MCtl? = nil, rt: MCtl? = nil, dirty: Bool = false, sr: MCtl? = nil) {
        self.id = id; self.r = id; self.t = t; self.ask = ask; self.nodes = nodes; self.lt = lt; self.rt = rt; self.dirty = dirty; self.sr = sr
    }
}

// MARK: 记录页

struct HItem: Equatable, Identifiable {
    struct Ex: Equatable, Hashable { var n: String; var sets: [String] }
    struct Stat: Equatable, Hashable { var k: String; var v: String; var s: String }
    var id = "", ico = "", t = "", s = "", d = ""
    var at = 0.0
    var title = "", sub = "", note = ""
    var stats: [Stat] = []
    var ex: [Ex] = []
    /// 2.35 分几段练的：每段的时间、多久 · 几组
    var parts: [Stat] = []
    init(_ j: J) {
        id = j.s("id"); ico = j.s("ico"); t = j.s("t"); s = j.s("s"); d = j.s("d"); at = j.n("at") ?? 0
        let x = j.o("x")
        title = x.s("title"); sub = x.s("sub"); note = x.s("note")
        stats = (x.d["stats"] as? [[Any]] ?? []).map { a in
            let s = a.map { ($0 as? String) ?? "" }
            return Stat(k: s.first ?? "", v: s.count > 1 ? s[1] : "", s: s.count > 2 ? s[2] : "")
        }
        ex = x.a("ex").map { Ex(n: $0.s("n"), sets: $0.strs("sets")) }
        parts = x.a("parts").map { Stat(k: $0.s("t"), v: $0.s("s"), s: "") }
    }
}

/// 2.35 同一天做了几次的运动（爬楼梯、跑步）合成的一行，点开看每次
struct HMulti: Equatable, Identifiable {
    struct Sub: Equatable, Identifiable { var id = "", t = "", s = "", d = "" }
    var k = "", ico = "", t = "", s = "", d = ""
    var subs: [Sub] = []
    var id: String { k }
    init(_ j: J) {
        k = j.s("k"); ico = j.s("ico"); t = j.s("t"); s = j.s("s"); d = j.s("d")
        subs = j.a("subs").map { Sub(id: $0.s("id"), t: $0.s("t"), s: $0.s("s"), d: $0.s("d")) }
    }
}
/// 一天里的一行：一条记录 / 合成的一行 / 点开后的每次
enum HRow: Equatable, Identifiable {
    case item(HItem), multi(HMulti, open: Bool), sub(HMulti.Sub)
    var id: String {
        switch self {
        case .item(let i): return i.id
        case .multi(let m, _): return m.k
        case .sub(let s): return "s|" + s.id
        }
    }
}

struct HGroup: Equatable, Identifiable {
    var key = "", t = "", sum = ""
    /// 属于哪个月（2026-12）：App 2.13 起记录按月收起
    var m = ""
    var items: [HItem] = []
    var multi: [HMulti] = []
    var id: String { key }
    init(_ j: J) { key = j.s("key"); t = j.s("t"); sum = j.s("sum"); m = j.s("m"); items = j.a("items").map(HItem.init); multi = j.a("g").map(HMulti.init) }
    /// 这天要画的行：几次的合成一行（放在最近那次的位置），open 里有的把每次也列出来
    func rows(_ open: Set<String>) -> [HRow] {
        var out: [HRow] = [], seen: Set<String> = []
        for i in items {
            guard let m = multi.first(where: { m in m.subs.contains { $0.id == i.id } }) else { out.append(.item(i)); continue }
            if !seen.insert(m.k).inserted { continue }
            let on = open.contains(m.k)
            out.append(.multi(m, open: on))
            if on { out += m.subs.map { .sub($0) } }
        }
        return out
    }
}

/// 记录页的一个月：「12月 · 18 次 · 14 小时」，open = 展开（本月、上个月默认展开）
struct HMonth: Equatable, Identifiable {
    var key = "", t = "", sum = ""
    var open = false
    var id: String { key }
    init(_ j: J) { key = j.s("key"); t = j.s("t"); sum = j.s("sum"); open = j.b("open") }
}

// MARK: 统计页

/// 2.30 起按「每次怎么加量」和力量 / 有氧分开（FT+Stats.swift 算好的，这里只读）
struct Stats: Equatable {
    struct Tile: Equatable, Hashable { var v = "", u = "", s = "" }
    struct Tip: Equatable, Hashable { var c = "", i = "", t = "", s = "", b = "", u = "" }
    struct Row: Equatable, Hashable { var ex = "", v = "", c = "", st = ""; var pts: [Double] = []; var n = 0.0, cap = 0.0 }
    struct Part: Equatable, Hashable { var t = "", v = "", s = ""; var n = 0.0; var ok = false }
    struct Rec: Equatable, Hashable { var ex = "", d = "", v = "", c = "" }
    struct Ref: Equatable, Hashable { var ex = "", m = "", w = "" }
    struct Sport: Equatable, Hashable { var t = "", s = "", v = "", c = "", st = "" }
    struct Goal: Equatable { var p = 0.0; var ok = false; var t = "", s = "" }
    struct Bar: Equatable, Hashable { var l = "", r = ""; var sets = 0, m = 0, n = 0 }
    struct Cell: Equatable, Hashable { var k = "", t = ""; var m = 0, l = 0 }
    struct Month: Equatable, Hashable { var w = 0; var t = "" }
    struct PR: Equatable, Hashable { var ex = "", t = "", d = "" }
    struct Pt: Equatable, Hashable { var at = 0.0, v = 0.0; var d = "", tip = "" }
    struct Curve: Equatable { var exs: [String] = []; var ex = "", metric = "top", unit = "kg", sum = "", note = ""; var kg = true; var pts: [Pt] = []; var best = -1 }
    /// 一页：力量或者有氧（有氧没有 mode）
    struct Side: Equatable {
        var mode = "", name = "", note = ""
        var tiles: [Tile] = [], tips: [Tip] = [], rows: [Row] = [], parts: [Part] = [], rec: [Rec] = [], ref: [Ref] = [], sport: [Sport] = [], bars: [Bar] = []
        var goal: Goal?
        var top = 1.0, mark = 0.0, partNote = "", sportNote = "", G = 0
        init(_ j: J) {
            mode = j.s("mode"); name = j.s("name"); note = j.o("sum").s("note"); sportNote = j.s("sportNote"); G = j.i("G")
            tiles = j.o("sum").a("tiles").map { Tile(v: $0.s("v"), u: $0.s("u"), s: $0.s("s")) }
            tips = j.a("tips").map { Tip(c: $0.s("c"), i: $0.s("i"), t: $0.s("t"), s: $0.s("s"), b: $0.s("b"), u: $0.s("u")) }
            rows = j.a("rows").map { r in
                Row(ex: r.s("ex"), v: r.s("v"), c: r.s("c"), st: r.s("st"), pts: (r.d["pts"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }, n: r.n("n") ?? 0, cap: r.n("cap") ?? 0)
            }
            let m = j.o("muscle")
            parts = m.a("rows").map { Part(t: $0.s("t"), v: $0.s("v"), s: $0.s("s"), n: $0.n("n") ?? 0, ok: $0.b("ok")) }
            top = max(1, m.n("top") ?? 1); mark = m.n("mark") ?? 0; partNote = m.s("note")
            rec = j.a("rec").map { Rec(ex: $0.s("ex"), d: $0.s("d"), v: $0.s("v"), c: $0.s("c")) }
            ref = j.a("ref").map { Ref(ex: $0.s("ex"), m: $0.s("m"), w: $0.s("w")) }
            sport = j.a("sport").map { Sport(t: $0.s("t"), s: $0.s("s"), v: $0.s("v"), c: $0.s("c"), st: $0.s("st")) }
            bars = j.a("bars").map { Bar(l: $0.s("l"), r: $0.s("r"), sets: $0.i("sets"), m: $0.i("m"), n: $0.i("n")) }
            let g = j.o("goal")
            if !g.d.isEmpty { goal = Goal(p: g.n("p") ?? 0, ok: g.b("ok"), t: g.s("t"), s: g.s("s")) }
        }
    }

    /// 有哪几页：s 力量、c 有氧（近 90 天练过的才有）
    var kinds: [String] = []
    var s: Side?, c: Side?
    var curve = Curve()
    var prs: [PR] = []
    var calNote = ""
    var weeks = 0
    var cells: [Cell] = []
    var months: [Month] = []

    init() {}
    init(_ all: J) {
        let j = all.o("n")
        kinds = j.strs("kinds")
        if kinds.contains("s") { s = Side(j.o("s")) }
        if kinds.contains("c") { c = Side(j.o("c")) }
        let p = j.o("curve")
        curve = Curve(exs: p.strs("exs"), ex: p.s("ex"), metric: p.s("metric"), unit: p.s("unit"), sum: p.s("sum"), note: p.s("note"), kg: p.b("kg"),
                      pts: p.a("pts").map { Pt(at: $0.n("at") ?? 0, v: $0.n("v") ?? 0, d: $0.s("d"), tip: $0.s("tip")) }, best: Int(p.n("best") ?? -1))
        prs = j.a("prs").map { PR(ex: $0.s("ex"), t: $0.s("t"), d: $0.s("d")) }
        let c = j.o("cal")
        calNote = c.s("note"); weeks = c.i("weeks")
        cells = c.a("cells").map { Cell(k: $0.s("k"), t: $0.s("t"), m: $0.i("m"), l: $0.i("l")) }
        months = c.a("months").map { Month(w: $0.i("w"), t: $0.s("t")) }
    }
}

// MARK: 三个原生页 + 弹窗共用的数据

@MainActor
final class PagesModel: ObservableObject {
    /// 网页支持原生页（发来过数据）：记录 / 统计 / 设置用原生的
    @Published var ready = false
    @Published var history: [HGroup] = []
    /// 2.35 点开了哪几个「爬楼梯 · 3 次」（记录页、统计日历共用；关掉 App 就忘了）
    @Published var openRows: Set<String> = []
    func toggleRow(_ k: String) { if openRows.contains(k) { openRows.remove(k) } else { openRows.insert(k) } }
    /// 网页给了月份（网页 1.35.58 起）：按月收起；没给就照旧按天平铺
    @Published var months: [HMonth] = []
    @Published var stats = Stats()
    @Published var settings: [String: [MNode]] = [:]
    @Published var titles: [String: String] = [:]
    @Published var dialogs: [MDialog] = []
    /// 设置页点进了哪几级
    @Published var setPath: [String] = []
    /// 点开的记录（记录页 / 统计页的日历）
    @Published var record: String?

    /// 回到网页的同一个元素上去做：click / set / input / file / close（ftMirror）
    var act: (String, String, Any?) -> Void = { _, _, _ in }
    /// 原生页自己的操作：open / edit / del / new / prog / metric（ftPage）
    var page: (String, Any?) -> Void = { _, _ in }

    func setPages(_ v: Any?) {
        let j = J(v)
        guard j.d["history"] != nil else { return }
        let h = j.a("history").map(HGroup.init), s = Stats(j.o("stats"))
        if h != history { history = h }
        let ms = j.a("months").map(HMonth.init)
        if ms != months { months = ms }
        if s != stats { stats = s }
        if !ready { ready = true }
    }

    func setMirror(_ v: Any?) {
        let j = J(v)
        var p: [String: [MNode]] = [:]
        for (k, x) in j.o("set").d { p[k] = MNode.list((x as? [Any] ?? []).map { J($0) }) }
        if p != settings { settings = p }
        var t: [String: String] = [:]
        for (k, x) in j.o("titles").d { t[k] = x as? String ?? "" }
        if t != titles { titles = t }
        let d = j.a("dlgs").map(MDialog.init)
        if d != dialogs { dialogs = d }
        // 点进去的那一级没了（比如退出登录后「账号和成员」不显示了）：退回去
        if let bad = setPath.firstIndex(where: { p[$0] == nil }) { setPath = Array(setPath.prefix(bad)) }
    }

    func item(_ id: String) -> HItem? {
        for g in history { if let i = g.items.first(where: { $0.id == id }) { return i } }
        return nil
    }

    func dialog(_ id: String) -> MDialog? { dialogs.first { $0.id == id } }
}
