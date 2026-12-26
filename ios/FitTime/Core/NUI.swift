import Foundation

/// App 自己生成的界面行（设置、弹窗、计划面板、房间卡片）：和以前网页翻译过来的是同一种（MNode / MCtl），
/// 画法不变（MirrorViews）；点了 / 改了按编号找到这里登记的处理函数
@MainActor
final class NUI {
    typealias Handler = (_ op: String, _ v: Any?) -> Void
    private var handlers: [String: Handler] = [:]
    private var building: [String: Handler] = [:]

    /// 开始重新生成一份（旧的处理函数等生成完再换掉）
    func begin() { building = [:] }
    func commit() { handlers = building; pending = pending.filter { handlers[$0.key] != nil } } // 弹窗关了：它没交出去的数不留到下次
    func run(_ r: String, _ op: String, _ v: Any?) -> Bool {
        guard let h = handlers[r] else { return false }
        // 2.22：数字框边打边记下来（还没收键盘的那个数）；点任何按钮之前先把它交给数字框（op = set）。
        // 以前数字框只在收键盘时才记：打完数字直接点「保存」，保存先跑、存的是旧数（改一组改了没变）
        if op == "input" { if nums.contains(r) { pending[r] = v }; h(op, v); return true }
        if op == "set" { pending[r] = nil }
        if op == "click" { flush() }
        (handlers[r] ?? h)(op, v); return true
    }
    /// 还没交出去的数先交给数字框
    func flush() {
        let p = pending; pending = [:]
        for (k, x) in p { handlers[k]?("set", x) }
    }
    /// 这些行里有没有打了字还没交出去的
    func typing(_ ns: [MNode]) -> Bool { !pending.isEmpty && ns.contains { n in ([n.c].compactMap { $0 } + n.parts).contains { pending.keys.contains($0.r) } } }
    private var pending: [String: Any?] = [:] // 数字框打了、还没收键盘的数
    private var nums: Set<String> = [] // 数字框、文字框

    // MARK: 控件
    func on(_ r: String, _ h: @escaping Handler) -> String { building[r] = h; return r }
    func tog(_ r: String, _ on: Bool, dis: Bool = false, _ f: @escaping (Bool) -> Void) -> MCtl {
        var c = MCtl(c: "tog", r: self.on(r) { op, v in if op == "set" { f((v as? Bool) ?? false) } }); c.on = on; c.dis = dis; return c
    }
    func num(_ r: String, _ v: Double?, unit: String = "", ph: String = "", min: Double? = nil, max: Double? = nil, dec: Bool = false, dis: Bool = false, _ f: @escaping (Double?) -> Void) -> MCtl {
        nums.insert(r)
        // 2.51 交出去的数按上下限截住：以前只在界面上写了上下限，时长打一长串数字存成几十天，太大转整数还会闪退
        let lo = min ?? -1e9, hi = max ?? 1e9
        var c = MCtl(c: "num", r: on(r) { op, x in if op == "set" { let s = (x as? String ?? "").trimmingCharacters(in: .whitespaces); f(Self.clampNum(s, lo, hi)) } })
        c.v = v.map { JSON.fmt($0) } ?? ""; c.u = unit; c.ph = ph; c.min = min; c.max = max; c.dec = dec; c.dis = dis; return c
    }
    /// 空的、打错的（「60.5.」）= nil（当没填）；其余截在 lo…hi
    static func clampNum(_ s: String, _ lo: Double, _ hi: Double) -> Double? {
        guard !s.isEmpty, let v = Double(s), v.isFinite else { return nil }
        return Swift.min(hi, Swift.max(lo, v))
    }
    /// 文字：input = 边打边给（可选），set = 打完
    func txt(_ r: String, _ v: String, ph: String = "", sec: Bool = false, kb: String = "", maxLen: Int = 0, multi: Bool = false, dis: Bool = false,
             input: ((String) -> Void)? = nil, _ f: @escaping (String) -> Void) -> MCtl {
        nums.insert(r) // 文字框也一样：打了没收键盘就点保存，先把字交出去
        var c = MCtl(c: "txt", r: on(r) { op, x in let s = x as? String ?? ""; if op == "set" { f(s) } else if op == "input" { input?(s) } })
        c.v = v; c.ph = ph; c.sec = sec; c.kb = kb; c.maxLen = maxLen; c.multi = multi; c.dis = dis; return c
    }
    func sel(_ r: String, _ v: String, _ opts: [(v: String, t: String)], dis: Bool = false, _ f: @escaping (String) -> Void) -> MCtl {
        var c = MCtl(c: "sel", r: on(r) { op, x in if op == "set" { f(x as? String ?? "") } })
        c.v = v; c.dis = dis; c.opts = opts.map { MOpt(v: $0.v, t: $0.t, on: $0.v == v) }; return c
    }
    /// 分组的下拉（g = 组名）
    func selG(_ r: String, _ v: String, _ opts: [(v: String, t: String, g: String)], dis: Bool = false, _ f: @escaping (String) -> Void) -> MCtl {
        var c = MCtl(c: "sel", r: on(r) { op, x in if op == "set" { f(x as? String ?? "") } })
        c.v = v; c.dis = dis; c.opts = opts.map { var m = MOpt(v: $0.v, t: $0.t, on: $0.v == v); m.g = $0.g; return m }; return c
    }
    /// 几个选一个（seg 最多 4 个，多的用 chips）
    func seg(_ r: String, _ opts: [(id: String, t: String)], _ cur: String, chips: Bool = false, dis: Bool = false, _ f: @escaping (String) -> Void) -> MCtl {
        var c = MCtl(c: chips || opts.count > 4 ? "chips" : "seg")
        c.opts = opts.map { o in var m = MOpt(r: on("\(r).\(o.id)") { op, _ in if op == "click" { f(o.id) } }, t: o.t, on: o.id == cur); m.dis = dis; return m }
        return c
    }
    func rng(_ r: String, _ v: Double, min: Double, max: Double, step: Double, unit: String = "", _ f: @escaping (Double) -> Void) -> MCtl {
        var c = MCtl(c: "rng", r: on(r) { op, x in if op == "set", let d = Double(x as? String ?? "") { f(d) } })
        c.v = JSON.fmt(v); c.min = min; c.max = max; c.step = step; c.u = unit; return c
    }
    func dt(_ r: String, _ v: String, _ f: @escaping (String) -> Void) -> MCtl {
        var c = MCtl(c: "dt", r: on(r) { op, x in if op == "set" { f(x as? String ?? "") } }); c.v = v; return c
    }
    /// 按钮：st = p 主要 / g 普通 / d 危险 / l 链接
    func btn(_ r: String, _ t: String, st: String = "g", dis: Bool = false, _ f: @escaping () -> Void) -> MCtl {
        var c = MCtl(c: "btn", r: on(r) { op, _ in if op == "click" { f() } }, t: t); c.st = st; c.dis = dis; return c
    }
    func file(_ r: String, _ t: String, _ f: @escaping (String) -> Void) -> MCtl {
        MCtl(c: "file", r: on(r) { op, x in if op == "file" { f(x as? String ?? "") } }, t: t)
    }
    func lbl(_ t: String, bold: Bool = false) -> MCtl { var c = MCtl(c: "lbl", t: t); c.bold = bold; return c }

    // MARK: 行
    static func h(_ t: String = "") -> MNode { MNode(k: "h", t: t) }
    /// s：m 小灰字、b 粗、e 红
    static func p(_ t: String, _ s: String = "") -> MNode { MNode(k: "p", t: t, s: s) }
    static func row(_ t: String, _ s: String = "", _ c: MCtl) -> MNode { MNode(k: "row", t: t, s: s, c: c) }
    static func btnRow(_ c: MCtl) -> MNode { var n = MNode(k: "btn", t: c.t, c: c); n.c = c; return n }
    static func line(_ parts: [MCtl]) -> MNode { MNode(k: "line", parts: parts) }
    static func nav(_ to: String, _ t: String, _ s: String = "", ico: String = "") -> MNode { MNode(k: "nav", t: t, s: s, to: to, ico: ico) }
    static func item(_ t: String, _ s: String = "", ico: String = "", tap: MCtl? = nil, parts: [MCtl] = []) -> MNode { MNode(k: "item", t: t, s: s, c: tap, parts: parts, ico: ico) }
    /// 一串行编上不重复的 id（MNode.id 照网页翻译时的规则）
    static func ids(_ ns: [MNode]) -> [MNode] {
        ns.enumerated().map { i, n in var n = n; n.id = "\(i)|\(n.k)|\(n.c?.r ?? n.parts.first?.r ?? "")"; return n }
    }
}
