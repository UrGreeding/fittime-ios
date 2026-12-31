import Foundation

/// 网页给原生计时页的补充信息（widget 消息里的 t）：今天练什么、还要多久、加量建议 / 最佳、重量一档加多少
struct TimerInfo: Equatable {
    var title = ""
    var ico = ""
    var est = 0             // 按计划还要几秒
    var hint = ""
    var ws = 2.5            // 重量 ＋ − 一档
    var room = false        // 在「一起练」：计时页用网页的
    var viewing = false     // 只在看别的设备的训练：用网页的
    var restDay = false     // 日常记今天休息（只有力量训练会这样；别的运动休息日也照常能开始）
    var type = ""           // 选的运动
    var types: [Choice] = []
    var day = ""            // 选的训练日（力量）
    var sug = ""            // 建议练的那天
    var days: [Choice] = []
    var hf = true           // 设置里「外框显示这一小时的进度」：圆环里的内圈
    // App 2.0 起网页多给的
    var all = false         // 网页支持：一起练、只看别的设备也用原生页
    var sum = ""            // 「今日 32 分钟 · 本周 130 / 150 · 连续 3 天」
    var rw = ""             // 日常记今天为什么休息
    var auth = ""           // 「这台服务器需要登录」的说明（空 = 不用）
    var rm: Room?           // 在「一起练」的房间里
    var rc = false          // 可以开房间 / 加入（网页上有「一起练」卡片）
    var vn = ""             // 只在看哪台设备的训练
    var pg: Prog?           // App 2.6：加重建议单独一行（📈 加重是绿字）+「用这个」
    var best = ""           // 「最佳 80 kg」（有 pg 时 hint 换成它）
    var dh: [String] = []   // App 2.7：开始前训练日下面那行（练哪些部位、日常记今天 / 上次、今天已练 N 组）
    var nx = ""             // 训练中计划里的下一个动作
    var sy = ""             // 同步状态：ok / busy / err / ""（本机）
    var syt = ""            // 「已同步」「同步中」「离线」「本机」
    var pm = ""             // 2.20 开始前：今天的计划从哪来（「推拉腿 · 第 2 / 3 天」「我存的计划」）
    var sk = false          // 能「跳过这天」
    var rn = ""             // 休息日：跳过休息练哪天
    var lg = false          // 2.32 当前动作以前练过：放「以前练的」
    var cur = ""            // 2.22：先练 / 正在练哪个动作（首页「先练」直接按它标，不再从队列推）

    struct Prog: Equatable { var text = ""; var short = ""; var up = false; var w = 0.0, r = 0.0 }

    struct Choice: Equatable, Hashable { var id: String; var name: String; var ico = "" }
    struct Room: Equatable { var code = "", turn = ""; var mine = false, tog = false; var ahead = 0 }

    static func from(_ v: Any?) -> TimerInfo? {
        guard let d = v as? [String: Any] else { return nil }
        let n = { (k: String) in (d[k] as? NSNumber)?.doubleValue }
        let list = { (k: String) in (d[k] as? [[String: Any]] ?? []).compactMap { o -> Choice? in
            guard let id = o["id"] as? String, !id.isEmpty else { return nil }
            return Choice(id: id, name: o["name"] as? String ?? id, ico: o["ico"] as? String ?? "")
        } }
        return TimerInfo(title: d["title"] as? String ?? "", ico: d["ico"] as? String ?? "", est: Int(n("est") ?? 0), hint: d["hint"] as? String ?? "",
                         ws: max(0.5, n("ws") ?? 2.5), room: (d["room"] as? Bool) ?? false, viewing: (d["viewing"] as? Bool) ?? false,
                         restDay: (d["restDay"] as? Bool) ?? false, type: d["type"] as? String ?? "", types: list("types"),
                         day: d["day"] as? String ?? "", sug: d["sug"] as? String ?? "", days: list("days"), hf: (d["hf"] as? Bool) ?? true,
                         all: (d["all"] as? Bool) ?? false, sum: d["sum"] as? String ?? "", rw: d["rw"] as? String ?? "", auth: d["auth"] as? String ?? "",
                         rm: (d["rm"] as? [String: Any]).map { r in Room(code: r["code"] as? String ?? "", turn: r["turn"] as? String ?? "", mine: (r["mine"] as? Bool) ?? false,
                                                                          tog: (r["tog"] as? Bool) ?? false, ahead: (r["ahead"] as? NSNumber)?.intValue ?? 0) },
                         rc: (d["rc"] as? Bool) ?? false, vn: d["vn"] as? String ?? "",
                         pg: (d["pg"] as? [String: Any]).flatMap { p in (p["t"] as? String).map { Prog(text: $0, short: p["s"] as? String ?? "", up: (p["up"] as? Bool) ?? false,
                                                                    w: (p["w"] as? NSNumber)?.doubleValue ?? 0, r: (p["r"] as? NSNumber)?.doubleValue ?? 0) } },
                         best: d["best"] as? String ?? "", dh: (d["dh"] as? [Any] ?? []).compactMap { $0 as? String },
                         nx: d["nx"] as? String ?? "", sy: (d["sy"] as? [String: Any])?["s"] as? String ?? "", syt: (d["sy"] as? [String: Any])?["t"] as? String ?? "",
                         pm: d["pm"] as? String ?? "", sk: (d["sk"] as? Bool) ?? false, rn: d["rn"] as? String ?? "", lg: (d["lg"] as? Bool) ?? false, cur: d["cur"] as? String ?? "")
    }
}

/// 计时页上点了什么
enum TimerCommand: Equatable {
    case act(SessionAct)
    case direct             // 2.39「直接记一组」：先问一句再记
    case finish             // 结束：交给网页的结束面板
    case webStart           // 原生状态机开始不了（少见）：叫网页开始（App 2.6 起不再打开网页的计时页）
    case bump(weight: Bool, up: Bool) // 重量 / 次数 ＋ −（按住连续）：按点的那一刻的值算
    case type               // 点重量次数的数字：直接输入（老写法：弹框，留着兜底）
    case setValue(weight: Bool, v: Double) // 在重量 / 次数框里直接改（App 2.1：点了就是键盘）
    case pickType(String)   // 开始前选运动
    case pickDay(String)    // 选训练日
    case pickEx(String)     // 计划面板里换动作（做完的也行）
    case openPick           // 2.20 开始前「换」：今天的计划选哪个
    case skipDay            // 2.20「跳过这天」/「跳过休息」
    case editSet(Int)       // 全部组里改一组（网页的「修改这一组」：重量次数、开始和用时）
    case setStart           // 2.44 正在做的这组改几点开始的
    case deleteSet(Int)     // 删掉一组
    case takeover           // 只在看别的设备：在这台继续
    case login              // 登录提示条：登录 / 只在本机记录
    case localOnly
    case room(String)       // 一起练：轮到我（take）
    case panel(Bool)        // 计划面板开 / 关（网页那块整个展开）
    case openPanel          // 还没有当前动作：打开计划面板选一个
    case openSync           // 同步状态菜单里的「同步设置」：去设置的「云端同步」
    case syncNow            // 同步状态菜单里的「立即同步」（2.12）
}

/// 计时页这一刻要显示的全部内容：由训练状态 + 时间算出来（纯逻辑，单元测试直接测，界面只管画）
struct TimerFace: Equatable {
    enum Tint: String { case gray, blue, purple, green, orange, red }
    struct Button: Equatable { var title: String; var cmd: TimerCommand; var tint: Tint }

    var subtitle = ""           // 标题下面：「推（胸、肩） · 已练 18:42」
    var ring: Tint = .gray
    var progress = 0.0          // 外圈走了多少（0...1）：这一组 / 这次休息
    var hue: Double?            // 休息倒数时外圈的颜色（剩下的比例：1 青 → 黄 → 0 橙，和网页专注模式一样）；最后 10 秒 ring = red
    var inner: Double?          // 内圈还剩多少（0...1）：整个训练（有计划时）或这一小时；nil = 不画
    var innerText = ""          // 「预计还要 24 分钟」「计划全部完成 🏁」：写在圆外（专注模式顶上、矩形右下角），圆里越往下越窄会压到圈
    // 2.23 手机不在专注模式时是矩形：左上 no（第几组 / 今天：推）、右上 right（动作名 / 休息还剩）、左下 left（上组 00:42 / 共 02:00）；开始前下面是今日 / 本周 / 连续
    var no = "", right = "", left = ""
    var noTint: Tint?           // nil = 普通字色（还没开始）
    var sums: [String] = []
    var bigTint: Tint?          // 大数字的颜色（休息够了：绿）
    var top = "", big = "00:00", bottom = ""
    var bigNo = false           // 2.23：top 是「第 N 组」，画成大号粗体蓝字（休息还剩 / 休息够了写到下面小字里）
    var segDone = 0, segOf = 0  // 2.23 卡片里的分段条：计划几组、做完几组；segOf = 0 不画
    var side = ""             // 分左右的动作：「左边」「右边」（2.21 起和动作名放一行）
    var exName = ""           // 2.21 做这一组时圆里第二行：动作名（第一行只写「第 N 组」；名字长缩小字号、最多两行）
    var doing = false           // 2.28 正在做一组：标题、外圈、主按钮都是橙色，一眼看出已经开始（锁屏上也是橙色）
    var dim = false             // 暂停：数字变暗
    var ringTo: Double?         // 2.22 外圈这一秒要匀速走到哪（下一秒的进度）；nil = 不动画（截图、换阶段）
    var key = ""                // 2.22 这一段（哪个阶段、第几组、哪个动作）：换了外圈直接跳过去，不倒着扫
    var cardTitle = "", cardCount = ""
    var weight: String?         // 「60 kg」「自重」；nil = 不显示重量次数
    var reps: String?
    var hint = ""
    var prog = ""               // 加重建议（网页 #exProg）：「📈 上次……都做满了 → 建议加到 62.5 kg」
    var progUp = false          // 建议加重：绿字（保持：橙字）
    var useProg: Button?        // 输入的不是建议的数：「用这个」
    var next = ""               // 「下一个动作：哑铃推举」（老网页；2.7 起并进 hint：「最佳 60 kg · 下一个：哑铃推举」）
    var carry = ""              // 开始前：「今天已练 4 组，接着练剩下的」（绿字单独一行）
    var sync: Tint?             // 顶上同步状态的点（nil = 不显示）
    var syncText = ""
    var adds = false            // +10 / +20 / +30 秒
    var main: Button?
    var row: [Button] = []
    var link: Button?           // 「忘了点开始？直接记一组」
    var footLeft = "", footRight = ""
    var sum = ""                // 标题下面第二行：今日 / 本周 / 连续
    var roomLine = ""           // 「👥 房间 4821 · 轮到：小明」；没在房间时「👥 一起练」
    var take = false            // 房间那行后面放「轮到我」
    var ro = false              // 只在看别的设备
    var skip = ""               // 2.20 开始前：「跳过」/「跳过休息，练：腿」（空 = 不放）
    var planList = false        // 2.20 开始前：卡片里列出今天的计划

    static func == (a: TimerFace, b: TimerFace) -> Bool {
        a.subtitle == b.subtitle && a.ring == b.ring && a.progress == b.progress && a.hue == b.hue && a.inner == b.inner && a.innerText == b.innerText && a.no == b.no && a.right == b.right && a.left == b.left && a.noTint == b.noTint && a.sums == b.sums && a.bigTint == b.bigTint && a.top == b.top && a.big == b.big && a.bottom == b.bottom
            && a.dim == b.dim && a.cardTitle == b.cardTitle && a.cardCount == b.cardCount && a.weight == b.weight && a.reps == b.reps
            && a.hint == b.hint && a.prog == b.prog && a.progUp == b.progUp && a.useProg == b.useProg && a.next == b.next && a.carry == b.carry && a.sync == b.sync && a.syncText == b.syncText && a.adds == b.adds && a.main == b.main && a.row == b.row && a.link == b.link
            && a.footLeft == b.footLeft && a.footRight == b.footRight && a.sum == b.sum && a.roomLine == b.roomLine && a.take == b.take && a.ro == b.ro && a.skip == b.skip && a.planList == b.planList && a.bigNo == b.bigNo && a.segDone == b.segDone && a.segOf == b.segOf
    }

    /// 01:05、1:02:03
    static func clock(_ s: Int) -> String {
        let s = max(0, s)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// 「32 分钟」「1 小时 5 分」（照网页 fmtEst）
    static func est(_ sec: Int) -> String {
        let m = max(1, Int((Double(sec) / 60).rounded()))
        return m >= 60 ? "\(m / 60) 小时" + (m % 60 > 0 ? " \(m % 60) 分" : "") : "\(m) 分钟"
    }

    /// 2.39「直接记一组」确认框里写的：动作、第几组、重量次数（和网页 askDirect 一样）
    static func directText(_ s: OfflineSession) -> String {
        let h = s.strength ? s.head : nil, no = "第 \(h?.setNo ?? s.laps + 1) 组"
        let what = h.map { "\($0.ex) \(no) · " + ($0.w > 0 ? "\(num($0.w)) kg × " : "") + "\(num($0.r)) \($0.k == "s" ? "秒" : "次")" } ?? no
        return what + "\n没点「开始」，这组不记用时"
    }
    /// 2.51 计时卡片上打的重量 / 次数：打错的（「60.5.」）、清空的次数 = nil（当没改，以前变成 0，接着就记了一组 0 次）；清空的重量 = 0（自重）
    static func typed(_ s: String, weight: Bool) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if t.isEmpty { return weight ? 0 : nil }
        guard let v = Double(t), v.isFinite, v >= 0 else { return nil }
        return weight ? min(v, 1000) : v > 0 ? min(v, 999) : nil
    }
    static func num(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : String(v) }

    static func make(_ s: OfflineSession?, info: TimerInfo, plan: [PlanItem], now: Date) -> TimerFace {
        var f = TimerFace()
        let title = info.title.isEmpty ? (s?.name ?? "") : info.title
        f.sum = info.sum
        if !info.syt.isEmpty { f.syncText = info.syt; f.sync = ["ok": .green, "busy": .orange, "err": .red][info.sy] ?? .gray }
        if let r = info.rm {
            f.roomLine = "👥 房间 \(r.code) · " + (!r.tog ? "等朋友加入" : r.mine ? "轮到你了" : "轮到：\(r.turn)" + (r.ahead > 1 ? " · 你前面还有 \(r.ahead) 人" : ""))
            f.take = r.tog && !r.mine
        } else if info.rc { f.roomLine = "👥 一起练" }
        guard let s = s, s.started else { // 还没开始
            f.subtitle = info.restDay ? "日常记今天休息" : "今天：\(title)"
            f.top = "还没开始"; f.bottom = info.est > 0 ? "按计划约 \(est(info.est))" : ""
            f.no = info.restDay ? "今天休息" : "今天：\(title)"; f.right = info.restDay ? "" : "还没开始"
            f.sums = info.sum.components(separatedBy: " · ").filter { !$0.isEmpty }
            f.cardTitle = [info.ico, s?.name ?? title].filter { !$0.isEmpty }.joined(separator: " ")
            f.cardCount = plan.isEmpty ? "" : "计划 \(plan.count) 个动作 · \(plan.reduce(0) { $0 + $1.sets }) 组"
            if s?.strength == true, let q = s?.current { f.cardTitle = "第一个：\(q.ex)"; f.cardCount = q.tgt ?? "" }
            // 2.20：力量开始前 =「今天的计划：拉」+ 来源那行 + 整个计划（第一个标「先练」）+「换」「跳过」
            let todayPlan = info.all && info.type == "strength" && !info.pm.isEmpty
            if todayPlan {
                f.cardTitle = "今天的计划：\(title)"
                f.cardCount = plan.isEmpty ? "" : "\(plan.count) 个动作" + (info.est > 0 ? " · 约 \(est(info.est))" : "")
                f.planList = !plan.isEmpty
                if info.sk { f.skip = "跳过" }
            }
            f.main = Button(title: "开始训练", cmd: .act(.start), tint: .green)
            if s?.can(.start) != true { f.main = Button(title: "开始训练", cmd: .webStart, tint: .green) }
            if info.restDay { // 日常记今天休息：和网页一样写为什么，想练就选一天（选了就能开始）；2.61 力量训练才走这里
                f.top = "今天休息"; f.bottom = ""
                f.cardTitle = "😌 今天休息"; f.cardCount = ""
                f.hint = "日常记今天休息（\(info.rw.isEmpty ? "休息日" : info.rw)），不用练。还是要练就在下面选一天"
                if todayPlan {
                    f.cardTitle = "😴 今天的计划：休息"
                    f.hint = !info.rw.isEmpty || info.pm == "日常记的计划" ? "日常记今天休息（\(info.rw.isEmpty ? "休息日" : info.rw)），不用练" : "\(info.pm) · 今天休息，不用练"
                    if !info.rn.isEmpty { f.skip = "跳过休息，练：\(info.rn)" }
                }
                f.main = nil
            }
            // 2.62 非力量运动在休息日不给开始（设置 ›「休息日也能开始的运动」里没勾它）：下面没有「选一天」可选，直接说去哪儿勾
            if info.restDay && info.type != "strength" {
                f.hint = "日常记今天休息（\(info.rw.isEmpty ? "休息日" : info.rw)），这个运动今天也不能开始。设置 ›「休息日也能开始的运动」里可以勾上它"
            }
            if todayPlan && !info.restDay { f.hint = info.pm }
            if !info.restDay && !info.dh.isEmpty { // 网页训练日下面那行：部位 · 上次练的；「日常记今天」和顶上重复不要；今天已练的绿字单独一行
                let parts = info.dh.filter { !$0.hasPrefix("日常记今天") }
                f.carry = parts.first { $0.contains("今天已练") } ?? ""
                f.hint = ((todayPlan ? [info.pm] : []) + parts.filter { !$0.contains("今天已练") }).joined(separator: " · ")
            }
            // 2.61 日常记今天休息，但这个运动照常能开始（设置 › 连接日常记 ›「休息日也可以开始训练」）：点开始就直接练
            if info.type != "strength" && !info.restDay && !info.rw.isEmpty {
                f.hint = "日常记今天休息（\(info.rw)），\(s?.name ?? title)照常能练，练完照样写进日常记"
            }
            if info.all && info.type == "strength" { f.footLeft = todayPlan ? "今天的计划 ›" : "计划和模板 ›" } // 换分化方案、模板、改计划、选别的动作
            return f
        }
        let total = s.sec(now)
        let cur = s.strength ? s.head : nil
        let phase = s.paused ? "paused" : (s.setAt != nil || s.isCont) ? "set" : s.finished ? "fin" : s.laps > 0 ? "rest" : "ready"
        let done = s.done ?? []
        let unit = s.isCont ? "圈" : "组"
        let pausedSec = Int(((s.pausedMs + (s.pausedAt.map { now.timeIntervalSince1970 * 1000 - $0 } ?? 0)) / 1000).rounded()) // 暂停总时长（2.12）
        f.subtitle = "\(title) · 已练 \(clock(total))" // 暂停多久在圆里大字写，这行不重复（有同步标签时放不下）

        // 上一组 / 上一圈用了多久：同一个动作最近一组的用时
        let prevD: Int? = {
            if s.isCont, let l = done.last { return l.t - (done.dropLast().last?.t ?? 0) }
            return done.last { $0.d != nil && (cur == nil || $0.ex == cur?.ex) }?.d
        }()
        let setNo = cur?.setNo ?? s.laps + 1
        let setName = s.strength ? "第 \(setNo) 组 · \(cur?.ex ?? "")" : "第 \(setNo) \(unit)"

        switch phase {
        case "set":
            let from = s.setAt ?? (s.lastT ?? 0), el = total - from
            let left = s.strength && cur?.lr == true && s.sideAt == nil
            f.doing = !s.isCont
            f.ring = left ? .purple : f.doing ? .orange : .blue
            f.progress = min(1, Double(el) / Double(max(1, prevD ?? cur?.sec ?? 60)))
            f.top = f.doing ? "正在做第 \(setNo) 组" : setName
            if s.strength { f.exName = cur?.ex ?? "" }
            if s.strength && cur?.lr == true { f.side = s.sideAt == nil ? "左边" : "右边" }
            f.big = clock(el)
            f.bigNo = !s.isCont
            f.bottom = prevD.map { "上\(unit) \(clock($0))" } ?? "" // 已练多久顶上有了，不重复
            f.right = s.strength ? f.exName : s.name; f.left = f.bottom
        case "rest":
            let el = total - (s.lastT ?? 0), len = s.lastRest
            f.top = "第 \(setNo) 组"; f.bigNo = true
            if len > 0 {
                let left = len - el
                f.ring = left < 0 ? .green : left <= 10 ? .red : .blue
                f.progress = left >= 0 ? Double(left) / Double(len) : 1
                if left > 10 { f.hue = f.progress }
                if left < 0 { f.bigTint = .green }
                f.big = left >= 0 ? clock(left) : "+" + clock(-left)
                f.bottom = left >= 0 ? "休息还剩 · 共 \(clock(len))" : "休息够了"
                f.right = left >= 0 ? "休息还剩" : "休息够了"; f.left = "共 \(clock(len))"
            } else {
                f.big = clock(el); f.bottom = "已休息"; f.right = "已休息"
            }
            if let r = info.rm, r.tog { // 一起练：休息到轮到我为止（和网页一样）
                f.bigNo = false; f.hue = nil; f.bigTint = r.mine ? .green : nil
                f.ring = r.mine ? .green : .blue; f.progress = r.mine ? 1 : 0
                f.top = r.mine ? "轮到你了" : "等 \(r.turn) 做完"; f.big = clock(el)
                f.bottom = r.mine ? "开始第 \(setNo) 组" : "已休息"
                f.right = ""; f.left = f.bottom
            }
        case "paused":
            // 暂停：大数字是暂停总时长（这次 + 以前暂停过的），下面一行是这组 / 已练多久（2.12）
            f.ring = .orange; f.progress = 1; f.top = "已暂停"; f.big = clock(pausedSec)
            f.bottom = s.setAt.map { "\(setName) \(clock(total - $0))" } ?? "已练 \(clock(total))"
            f.right = "第 \(setNo) \(unit)"; f.left = s.setAt.map { "这组已做 \(clock(total - $0))" } ?? f.bottom
        case "fin":
            f.ring = .green; f.progress = 1; f.top = "计划做完了"; f.big = clock(total); f.bottom = "总时长"
            f.right = "共 \(s.laps) 组"; f.left = "总时长"
        default: // ready
            f.top = "第 \(setNo) 组"; f.bigNo = true; f.big = clock(total); f.bottom = "准备开始 · 总时长"; f.right = "准备开始"; f.left = "总时长"
        }
        f.no = f.top; f.noTint = phase == "paused" || f.doing ? .orange : phase == "fin" || (info.rm?.tog == true && info.rm?.mine == true && phase == "rest") ? .green : .blue

        // 内圈：整个训练还剩多少 = 1 − 已练 ÷（已练 + 照计划预计还要），全做完就没了；没有计划可估的（有氧、没排计划）是这一小时还剩多少
        if info.hf {
            if s.strength && !plan.isEmpty {
                let all = plan.allSatisfy { $0.done >= $0.sets }, rem = all ? 0 : info.est
                f.inner = all ? 0 : 1 - min(1, Double(total) / Double(max(1, total + rem)))
            } else {
                f.inner = 1 - Double(total % 3600) / 3600
            }
        }
        if s.strength && !plan.isEmpty { f.innerText = plan.allSatisfy { $0.done >= $0.sets } ? "计划全部完成 🏁" : "预计还要 \(est(info.est))" }

        // 卡片：动作、第几组、重量次数
        if s.strength {
            if phase == "fin" && !s.paused {
                f.cardTitle = "今天的计划做完了"; f.cardCount = "共 \(s.laps) 组"
                if let c = cur { f.hint = "想再练：\(c.ex) 第 \(c.setNo) 组" + ((c.tgt ?? "").isEmpty ? "" : " · \(c.tgt!)") }
            } else if let c = cur {
                f.cardTitle = phase == "rest" ? "下一组：\(c.ex)" : c.ex
                f.cardCount = c.setOf > 0 ? "第 \(c.setNo) / \(c.setOf) 组" : "第 \(c.setNo) 组"
                if c.setOf > 0 { f.segOf = c.setOf; f.segDone = min(c.setOf, c.setNo - 1) }
                let st = c.k == "s"
                // 2.15：重量 0 按动作分（和网页 1.35.61 一样）：自重动作写「自重」，器械动作写「0 kg」；自重动作加的负重写「+10 kg」
                f.weight = c.w > 0 ? (c.k == "b" ? "+" : "") + "\(num(c.w)) kg" : c.k == "b" ? "自重" : "0 kg"
                f.reps = c.r > 0 ? "\(num(c.r)) \(st ? "秒" : "次")" : "— \(st ? "秒" : "次")"
                f.hint = info.hint
                if !info.nx.isEmpty && phase != "fin" { f.next = "下一个动作：\(info.nx)" }
                if info.pg != nil || !info.best.isEmpty || !info.dh.isEmpty || !info.syt.isEmpty { // 2.7 的网页：最佳和下一个并成一行
                    f.hint = [info.pg == nil ? info.hint : info.best, f.next.isEmpty ? "" : "下一个：\(info.nx)"].filter { !$0.isEmpty }.joined(separator: " · ")
                    f.next = ""
                }
                if let p = info.pg {
                    f.prog = (p.up ? "📈 " : "") + (p.short.isEmpty ? p.text : p.short); f.progUp = p.up
                    if (p.w != c.w || p.r != c.r) && s.can(.edit(w: p.w, r: p.r)) { f.useProg = Button(title: "用这个", cmd: .act(.edit(w: p.w, r: p.r)), tint: .blue) }
                }
            }
        } else {
            f.cardTitle = [info.ico, s.name].filter { !$0.isEmpty }.joined(separator: " ")
            f.cardCount = s.isCont ? "连续 · \(s.laps) 圈" : "分组 · \(s.laps) 组" + (s.restSec > 0 ? " · 休息 \(clock(s.restSec))" : "")
        }

        // 按钮
        let pause = Button(title: "暂停", cmd: .act(.pause), tint: .gray)
        let finish = Button(title: "结束", cmd: .finish, tint: .red)
        if s.paused {
            f.main = Button(title: "继续", cmd: .act(.resume), tint: .orange); f.row = [finish]
        } else if phase == "set" {
            if s.isCont { f.main = Button(title: "记一圈", cmd: .act(.lap), tint: .blue) }
            else if s.can(.side) { f.main = Button(title: "换右边", cmd: .act(.side), tint: .purple) }
            else if s.strength && s.head != nil && !s.can(.lap) { f.main = Button(title: "填好次数再记一组", cmd: .type, tint: .orange) } // 没填次数：直接弹出来填
            else { f.main = Button(title: "做完，记一组", cmd: .act(.lap), tint: .orange) }
            f.row = [pause, finish]
        } else if phase == "fin" {
            f.main = Button(title: "结束训练", cmd: .finish, tint: .green)
            f.row = s.can(.setstart) ? [Button(title: "再练一组", cmd: .act(.setstart), tint: .gray), pause] : [pause]
        } else {
            f.main = s.can(.setstart) ? Button(title: "开始第 \(setNo) 组", cmd: .act(.setstart), tint: .blue) : (s.head == nil && info.all ? Button(title: "先选一个动作", cmd: .openPanel, tint: .blue) : Button(title: "填好次数再开始", cmd: s.head != nil ? .type : .openPanel, tint: .gray))
            f.row = [pause, finish]
            if s.can(.lap) { f.link = Button(title: "忘了点开始？直接记一组", cmd: .direct, tint: .blue) }
        }
        f.adds = phase == "rest" && s.lastRest > 0 && !s.paused && info.rm?.tog != true

        // 最下面一行
        if s.strength, !plan.isEmpty {
            let doneEx = plan.filter { $0.done >= $0.sets }.count
            f.footLeft = "计划 \(doneEx) / \(plan.count)" + (info.est > 0 && phase != "fin" ? " · 还要约 \(est(info.est))" : "") + " ›"
        }
        else if s.strength && info.all { f.footLeft = "计划 ›" }
        if s.laps > 0 { f.footRight = "全部\(unit) ›" }

        // 只在看别的设备：照样走，什么都不能点，只有「在这台继续」
        if s.ro == true {
            f.ro = true
            f.subtitle = "在「\(info.vn.isEmpty ? "另一台设备" : info.vn)」上训练 · 这台只看"
            f.main = Button(title: "在这台继续", cmd: .takeover, tint: .blue)
            f.row = []; f.link = nil; f.adds = false; f.weight = nil; f.reps = nil; f.take = false
        }
        f.key = "\(phase)|\(setNo)|\(cur?.ex ?? "")|\(s.sideAt == nil)"
        return f
    }
}
