import Foundation

/// 一个计划项（计划 / 模板 / 日常记里的一个动作）
struct PItem: Equatable {
    var ex: String, sets: Int, reps: Int
    var w: Double? = nil, rest: Int? = nil, next: Int? = nil, isStatic: Bool? = nil
    /// 2.34 练法（日常记同一份格式）：{ k: same, from, dec, min, inc } / { k: range, from, hi, inc }；没设是 nil（固定）
    var prog: JSON? = nil
    /// 这版不认得的字段（以后的新版本、网页、日常记加的）：原样存回去，不弄丢
    var extra: [String: JSON] = [:]
    static let KNOWN: Set<String> = ["ex", "sets", "reps", "w", "rest", "next", "static", "prog"]
    init(ex: String, sets: Int, reps: Int, w: Double? = nil, rest: Int? = nil, next: Int? = nil, isStatic: Bool? = nil, prog: JSON? = nil) {
        self.ex = ex; self.sets = sets; self.reps = reps; self.w = w; self.rest = rest; self.next = next; self.isStatic = isStatic; self.prog = prog
    }
    init(_ j: JSON) {
        ex = j.s("ex"); sets = Int(j.d("sets")); reps = Int(j.d("reps"))
        w = j.n("w"); rest = j.n("rest").map { Int($0) }; next = j.n("next").map { Int($0) }; isStatic = j["static"].bool
        if j["prog"].obj != nil { prog = j["prog"] } // 不写成 ? : nil：JSON 自己也认 nil，会变成「有、但是空值」
        extra = (j.obj ?? [:]).filter { !Self.KNOWN.contains($0.key) }
    }
    var json: JSON {
        var o: JSON = .obj(extra)
        o["ex"] = .str(ex); o["sets"] = JSON(sets); o["reps"] = JSON(reps)
        if let w = w { o["w"] = .num(w) }
        if let r = rest { o["rest"] = JSON(r) }
        if let n = next { o["next"] = JSON(n) }
        if let s = isStatic { o["static"] = .bool(s) }
        if let p = prog { o["prog"] = p }
        return o
    }
}

/// 运动类型（力量、跑步……和自己加的）
struct SportType: Equatable { var id: String, name: String, ico: String, sets: Bool, custom = false, gone = false }

/// App 的全部数据和规则（2.19 起代替网页 app.js；规则照网页写，对拍测试保证一样）。
/// 记录 / 进行中训练这些照网页的 JSON 原样存（KV），字段名不变，服务器、网页、安卓都认得
@MainActor
final class FT: ObservableObject {
    static let shared = FT()
    let kv: KV
    /// 现在几点（毫秒）；测试里换掉
    var now: () -> Double = { Fmt.ms(Date()) }
    /// 数据变了就加一，界面跟着刷新
    @Published var rev = 0

    /// 下面这些数据（记录、设置、计划……）改一次加一：没变就不用重新扫全部记录（exStats、lastWith、记录页和统计页）
    private(set) var ver = 0
    private var memoVer = -1
    private var exCache: [String: (last: JSON?, best: Double)] = [:]
    private var lastCache: [String: (before: Double, w: JSON?)] = [:]
    private func memoCheck() { if memoVer != ver { memoVer = ver; exCache = [:]; lastCache = [:] } }
    /// 这个动作以前练的（不算正在练的这次）：记住算过的，数据变了重算
    func exMemo(_ name: String, _ calc: () -> (last: JSON?, best: Double)) -> (last: JSON?, best: Double) {
        memoCheck(); if let m = exCache[name] { return m }
        let r = calc(); exCache[name] = r; return r
    }
    func lastMemo(_ ex: String, _ before: Double, _ calc: () -> JSON?) -> JSON? {
        memoCheck(); if let m = lastCache[ex], m.before == before { return m.w }
        let w = calc(); lastCache[ex] = (before, w); return w
    }

    var workouts: [JSON] = [] { didSet { ver += 1 } }
    var active: JSON? = nil
    var settings: JSON = [:] { didSet { ver += 1 } }
    var syncState: JSON = [:]
    var templates: [JSON] = [] { didSet { ver += 1 } }
    var plansList: [JSON] = [] { didSet { ver += 1 } }
    /// 1.36.0 我的周期（同步）、同步的偏好（当前周期、动作的记法、自己加的动作）
    var cycles: [JSON] = [] { didSet { ver += 1 } }
    var prefs: [JSON] = [] { didSet { ver += 1 } }
    var rcjPlan: JSON? = nil { didSet { ver += 1 } }
    var rcjQueue: [String] = []
    /// 2.35 日常记里有同名、组数重量又不一样的：等着选的 { id: { at, list } }、选好还没发的 { id: ft / both / keep }
    var rcjAsk: JSON = [:]
    var rcjSame: JSON = [:]
    var onRcjClash: (() -> Void)?
    /// 日常记连接状态（服务器说的）
    var rcjState: JSON? = nil
    var rcjFlushing = false
    var rcjAgain = Set<String>() // 2.51 发的途中又排进日常记队列的
    var exLib: JSON? = nil { didSet { ver += 1 } }
    var selectedType = "strength"
    var devId = ""

    // 计时页上没开始时选的（网页 pickedDay / pickedTpl / curEx）
    var pickedDay: String? = nil
    var pickedTpl: String? = nil
    var curEx = ""
    var curExPicked = false
    /// 一起练房间里的人数（没在房间 = 0）
    var roomSize = 0
    /// 一起练的房间（/api/room 的 room）
    var room: JSON? = nil
    var roomPrevTurn: String? = nil
    var roomStreamTask: Task<Void, Never>? = nil
    var roomPoll: Task<Void, Never>? = nil
    /// 轮到我了（响、震动、提示由界面做）
    var onMyTurn: ((_ prevName: String) -> Void)?
    /// 一起练：几个人轮流（房间里有人、按轮次）
    var roomTogether = false
    /// 只在看别的设备上的训练（这台不是主控）
    var viewingName: String? = nil
    /// 训练里刚冒出来的提示（新纪录、换下一个动作……），界面拿去显示
    var onToast: ((String) -> Void)?
    /// 2.51 清掉这个人的数据时（退出登录、换账号）：App 里别的地方跟着忘掉（写进健康的记录）
    var onWipe: (() -> Void)?
    /// 今天的计划最后一组记完了：问要不要结束
    var onPlanDone: (() -> Void)?
    /// 同步状态（顶上那个点）：kind = "" / busy / ok / err，text = 本地 / 同步中 / 已同步 / 离线 / 未登录
    @Published var syncKind = ""
    @Published var syncText = "本地"
    /// 服务器上的「我」（/api/me）：nil = 没问到
    var me: JSON? = nil
    var authNeeded = false
    /// 网络那一块的运行状态（同步排队、跨设备、一起练）
    let net = NetState()
    /// 别的设备接管 / 结束了这次训练、这台接管了：让计时页、提醒跟着变
    var onLiveChanged: ((_ msg: String?) -> Void)?

    // 动作库（自带 + 日常记同步来的）
    var exercises: [(muscle: String, names: [String])] = Strength.builtin { didSet { ver += 1 } }
    var staticEx: Set<String> = Strength.staticBuiltin { didSet { ver += 1 } }
    var exLibAdded = 0
    // 分化方案（自带 + 日常记的 rcj）
    var splits: [Strength.Split] = Strength.splits { didSet { ver += 1 } }
    var rcjSplits: [Strength.Split] = []
    var cycleSplits: [Strength.Split] = []
    var rcjItems: [String: [PItem]] = [:] { didSet { ver += 1 } }
    var rcjGoals: [String: [String: RcjGoal]] = [:] { didSet { ver += 1 } } // 训练日 id → 动作 → 今天的目标
    var progMemo = ProgMemo() // 2.34 练法：力量记录按天整理好的、算过的目标（记录变了才重算）
    var types: [SportType] = FT.builtinTypes { didSet { ver += 1 } }
    var typeById: [String: SportType] = [:] { didSet { ver += 1 } }

    static let builtinTypes: [SportType] = [
        SportType(id: "strength", name: "力量", ico: "🏋️", sets: true), SportType(id: "stairs", name: "爬楼梯", ico: "🪜", sets: true),
        SportType(id: "run", name: "跑步", ico: "🏃", sets: false), SportType(id: "cycle", name: "骑行", ico: "🚴", sets: false),
        SportType(id: "swim", name: "游泳", ico: "🏊", sets: false), SportType(id: "hiit", name: "HIIT", ico: "🔥", sets: true),
        SportType(id: "yoga", name: "瑜伽", ico: "🧘", sets: false), SportType(id: "walk", name: "健走", ico: "🚶", sets: false),
        SportType(id: "ball", name: "球类", ico: "⚽", sets: false), SportType(id: "other", name: "其他", ico: "✨", sets: true),
    ]
    static let settingsDefaults: JSON = ["goalMin": 150, "restSec": 90, "serverUrl": "", "apiKey": "", "splitScheme": "ppl", "customEx": [], "bodyWeight": 0,
        "soundOn": true, "sound": "beep", "volume": 80, "soundRepeat": 2, "preWarn": true, "lateWarn": true, "loudSilent": false, "lockSound": true, "theme": "system", "fillMode": "progress",
        "place": "gym", "room": "big", "partners": 1, "showGaps": true, "hourFrame": true, "types": ["strength"], "restStart": true]
    static let RPE_LABEL = ["", "很轻松", "很轻松", "轻松", "轻松", "中等", "中等", "吃力", "吃力", "非常吃力", "极限"]

    init(kv: KV = .shared) { self.kv = kv; reload() }

    /// 从本机存储读一遍（启动、搬完旧数据、换账号后）
    func reload() {
        workouts = kv.load(Key.workouts, []).arr ?? []
        active = kv.get(Key.active).flatMap { $0.obj == nil ? nil : $0 }
        var s = Self.settingsDefaults.obj!
        for (k, v) in kv.load(Key.settings, [:]).obj ?? [:] { s[k] = v }
        settings = .obj(s)
        // 1.35.51：「按计划」分成「保持」和「加次数」；以前选「按计划」的人要的是只加次数
        if settings.s("fillMode") == "plan" && !settings.b("fillV2") { settings["fillMode"] = "reps" }
        if !settings.b("fillV2") { settings["fillV2"] = 1; kv.set(Key.settings, settings) }
        var sy: JSON = ["lastPushLocal": 0, "lastPullServer": 0, "tplPush": 0, "tplPull": 0, "planPush": 0, "planPull": 0, "cycPush": 0, "cycPull": 0, "prefPush": 0, "prefPull": 0, "lastOk": 0]
        for (k, v) in kv.load(Key.sync, [:]).obj ?? [:] { sy[k] = v }
        syncState = sy
        templates = kv.load(Key.templates, []).arr ?? []
        plansList = kv.load(Key.plans, []).arr ?? []
        cycles = kv.load(Key.cycles, []).arr ?? []
        prefs = kv.load(Key.prefs, []).arr ?? []
        if let old = settings["plans"].obj { // 老版本放在 settings.plans
            for (id, items) in old where items.arr != nil && !plansList.contains(where: { $0.s("id") == id }) {
                plansList.append(["id": .str(id), "items": items, "updatedAt": .num(now())])
            }
            settings["plans"] = nil; kv.set(Key.settings, settings); kv.set(Key.plans, .arr(plansList))
        }
        rcjPlan = kv.get(Key.rcjPlan).flatMap { $0.obj == nil ? nil : $0 }
        rcjQueue = (kv.load(Key.rcjQueue, []).arr ?? []).compactMap { $0.str }
        rcjAsk = kv.load(Key.rcjAsk, [:]); rcjSame = kv.load(Key.rcjSame, [:])
        exLib = kv.get(Key.exLib).flatMap { $0.obj == nil ? nil : $0 }
        devId = kv.get(Key.devId)?.str ?? { let id = UUID().uuidString.lowercased(); kv.set(Key.devId, .str(id)); return id }()
        net.untold = Set((kv.load(Key.ended, []).arr ?? []).compactMap { $0.str }); net.endQueue = net.untold; net.ended.formUnion(net.untold)
        net.mine = active.flatMap { viewing() || $0.s("id").isEmpty ? nil : $0.s("id") } // 打开时就在练的：结束时也要告诉服务器（同网页）
        exercises = Strength.builtin; staticEx = Strength.staticBuiltin; exLibAdded = 0
        if let lib = exLib { exLibAdded = mergeExLib(lib.a("exercises")) }
        applyCustomTypes()
        selectedType = kv.get(Key.lastType)?.str ?? "strength"
        if !enabledTypes().contains(where: { $0.id == selectedType }) { selectedType = "strength" }
        curEx = active?.s("curEx") ?? ""
        registerTplStatics()
        applyCycles(); applyPrefs(); migrateCycles(); fixScheme() // 1.36.0（照网页：applyPrefs → applyCycles → migrateCycles → applyRcjPlan）
        applyRcjPlan()
        restorePick()
        rev += 1
    }

    // MARK: 存
    func persistWorkouts() { kv.set(Key.workouts, .arr(workouts)); changed(sync: true) }
    func persistTemplates() { kv.set(Key.templates, .arr(templates)); changed(sync: true) }
    func persistPlans() { kv.set(Key.plans, .arr(plansList)); changed(sync: true) }
    func saveSettings() { kv.set(Key.settings, settings); changed(sync: false) }
    func saveActive() { if let a = active { kv.set(Key.active, a) } else { kv.remove(Key.active) }; onActiveChanged?(); liveLocal(); if active == nil && room != nil { Task { await roomLeave("训练结束，已离开「一起练」房间") } }; changed(sync: false) }
    /// 改了要同步的数据：1.5 秒后同步（FT+Sync 里设）
    var onDataChanged: (() -> Void)?
    /// 进行中训练变了：上传给别的设备（FT+Live 里设）
    var onActiveChanged: (() -> Void)?
    func changed(sync: Bool) { rev += 1; if sync { scheduleSync(); onDataChanged?() } }

    static func uid() -> String { UUID().uuidString.lowercased() }

    // MARK: 运动类型
    func applyCustomTypes() {
        types = Self.builtinTypes + settings.a("customTypes").map { t in
            SportType(id: t.s("id"), name: t.s("name"), ico: t.s("ico"), sets: t["sets"].bool ?? true, custom: true)
        }
        typeById = Dictionary(types.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for w in workouts {
            let t = w.s("type"); guard !t.isEmpty, typeById[t] == nil else { continue }
            let nm = Self.cleanName(w.s("typeName"), 12), ico = Self.cleanName(w.s("typeIco"), 4)
            typeById[t] = SportType(id: t, name: nm.isEmpty ? "其他" : nm, ico: ico.isEmpty ? "✨" : ico, sets: w["typeSets"].bool != false, custom: true, gone: true)
        }
    }
    static func cleanName(_ x: String, _ n: Int) -> String {
        String(x.filter { !"<>&\"'`".contains($0) }.trimmingCharacters(in: .whitespacesAndNewlines).prefix(n))
    }
    func typeMode(_ t: String) -> String {
        if t == "strength" { return "sets" }
        if let m = settings["typeModes"][t].str, !m.isEmpty { return m }
        return typeById[t]?.sets == true ? "sets" : "cont"
    }
    func isSets(_ t: String) -> Bool { typeMode(t) == "sets" }
    func enabledTypes() -> [SportType] {
        let on = Set(settings.a("types").compactMap { $0.str }), at = active?.s("type")
        return types.filter { $0.id == "strength" || on.contains($0.id) || $0.id == at }
    }

    // MARK: 动作库
    func mergeExLib(_ list: [JSON]) -> Int {
        let norm = { (n: String) in n.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression) }
        var have = Set(exercises.flatMap { $0.names }.map(norm)), added = 0
        for e in list {
            let name = e.s("name"), mu = e.s("muscle")
            guard !name.isEmpty, let i = exercises.firstIndex(where: { $0.muscle == mu }) else { continue }
            if e.b("static") { staticEx.insert(name) }
            if have.contains(norm(name)) { continue }
            exercises[i].names.append(name); have.insert(norm(name)); added += 1
        }
        return added
    }
    var customEx: [JSON] { customExList() }
    func exMuscleMap() -> [String: String] {
        var m: [String: String] = [:]
        for (mu, list) in exercises { for n in list { m[n] = mu } }
        for c in customEx { m[c.s("name")] = c.s("muscle") }
        return m
    }
    func exercisesFor(_ mu: String) -> [String] {
        (exercises.first { $0.muscle == mu }?.names ?? []) + customEx.filter { $0.s("muscle") == mu }.map { $0.s("name") }
    }

    // MARK: 记录
    var visible: [JSON] { workouts.filter { !$0.b("deleted") } }
    var visibleTpls: [JSON] { templates.filter { !$0.b("deleted") } }
    /// 力量记录里的组（对象、有动作名的）
    static func setsOf(_ w: JSON) -> [JSON] { w.a("sets").filter { $0.obj != nil && !$0.s("ex").isEmpty } }
    func isBW(_ ex: String) -> Bool { exKind(ex) == "bw" }
    static let LR_RE = try! NSRegularExpression(pattern: "单臂|单腿|单侧|单手|单边|分腿|弓步")
    func isLR(_ ex: String) -> Bool {
        if ex.isEmpty || isTimed(ex) { return false }
        if let v = exPrefs["lr"][ex].bool ?? settings["lrEx"][ex].bool { return v } // 2.21：名单在同步的偏好里（老的存在这台设备设置里）
        return Self.LR_RE.firstMatch(in: ex, range: NSRange(ex.startIndex..., in: ex)) != nil
    }
    func bodyWeight() -> Double {
        if let kg = rcjPlan?["weight"].n("kg"), kg > 0 { return kg }
        return settings.d("bodyWeight")
    }
    /// 一组的负重：自重动作填的重量和体重差不多（±3 kg）就当自重（0）
    func loadW(_ s: JSON) -> Double {
        let w = s.d("w"); if w == 0 || !isBW(s.s("ex")) { return w }
        let bw = s.d("bw") != 0 ? s.d("bw") : bodyWeight()
        return bw != 0 && abs(w - bw) <= 3 ? 0 : w
    }
    func fmtSet(_ x: JSON) -> String {
        let ex = x.s("ex"), r = Fmt.n(x.d("r")), w = x.d("w")
        if isTimed(ex) { return (w != 0 ? "\(Fmt.n(w))kg " : "") + "\(r)秒" }
        if loadW(x) != 0 { return (isBW(ex) ? "+" : "") + "\(Fmt.n(w))×\(r)" }
        if isBW(ex) { let b = x.d("bw") != 0 ? x.d("bw") : w; return "自重\(b != 0 ? Fmt.n(b) : "")×\(r)" }
        return "0×\(r)"
    }
    func volume(_ sets: [JSON]) -> Double {
        // 2.51 自重动作加了负重（w 是加的那几公斤）：按体重 + 负重算（照网页 1.38.1）
        // 1.38.1 重量栏填的就是体重的算自重（loadW）；计时动作（次数是秒）不算容量
        sets.reduce(0) { a, st in
            let w = st.d("w"), ex = st.s("ex")
            if isTimed(ex) { return a }
            let L = isBW(ex) ? loadW(st) : 0
            let load = L != 0 ? (st.d("bw") != 0 ? st.d("bw") : bodyWeight()) + L : w != 0 ? w : st.d("bw")
            return a + load * st.d("r") * (isLR(ex) ? 2 : 1)
        }
    }
}
