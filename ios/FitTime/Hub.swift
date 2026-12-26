import UIKit
import AudioToolbox
import Combine
import UserNotifications

/// App 2.19 起的中枢（代替以前后台跑的网页 WebViewController）：数据和规则在 FT（Core/），
/// 这里把它接到界面上 —— 计时页、记录 / 统计 / 设置、弹窗、小组件、锁屏实时活动、休息提醒、Apple 健康。
/// 只和服务器交互（FT+Net / FT+Live / FT+Room / FT+Rcj），不加载任何网页
@MainActor
final class Hub: NSObject {
    static let shared = Hub()
    let ft = FT.shared
    let ui = NUI()
    weak var root: RootController?
    var app: AppState { .shared }
    private var bag = Set<AnyCancellable>()
    private var queued = false
    private var started = false
    private var ticker: Timer?
    private var awake = false
    private var pendingAction: String?
    private var actionTries = 0
    private var lastTimer = Data(), lastLive = Data(), lastPages = Data()
    private var lastPagesKey: FT.PagesKey? = nil
    /// 记录页、统计页的数据算了几次（测试看）
    private(set) var pagesRuns = 0
    /// 计划刚练完（最后一组）：不再响休息提醒
    private var planDone = false

    // MARK: 弹窗：一层层叠着，每次状态变了整串重新生成（MirrorViews 照旧画）
    final class Dlg {
        let id: String
        var build: () -> MDialog
        var onClose: (() -> Void)?
        init(_ id: String, _ build: @escaping () -> MDialog, onClose: (() -> Void)? = nil) { self.id = id; self.build = build; self.onClose = onClose }
    }
    private(set) var stack: [Dlg] = []
    /// 计划面板在编辑
    /// Apple 健康的状态（HealthSync 回报）
    var hk: (st: String, last: String, todo: Int) = ("", "", 0)
    /// 设置页里正在填的（还没点保存的）
    var form: [String: String] = [:]
    /// 2.20 有草稿的弹窗：有没有改过、保存（和点「保存」一样）。没点保存就关（取消、往下拉）先问
    var leaveGuards: [String: (dirty: () -> Bool, save: () -> Void)] = [:]

    // MARK: 启动

    func start() {
        guard !started else { return }
        started = true
        ft.onToast = { [weak self] s in self?.toast(s) }
        ft.onWipe = { HealthSync.shared.forget() }
        ft.onRcjClash = { [weak self] in Task { @MainActor in await self?.askSame() } }
        ft.onPlanDone = { [weak self] in self?.planDone = true }
        ft.onMyTurn = { [weak self] prev in self?.myTurn(prev) }
        ft.onLiveChanged = { [weak self] m in if let m = m { self?.toast(m) }; self?.refresh() }
        ft.$rev.sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        ft.$syncText.sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        HealthSync.shared.onReport = { [weak self] s in
            self?.hk = (s["st"] as? String ?? "", s["last"] as? String ?? "", (s["todo"] as? Int) ?? 0); self?.refresh()
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        if WebDataMigration.needed {
            // 第一次打开不带网页的版本：把以前网页存在手机里的记录、设置、进行中的训练搬过来
            let m = WebDataMigration()
            m.run(origins: Native.oldServer.map { [$0] } ?? []) { [weak self] n in
                withExtendedLifetime(m) {}
                self?.ft.reload()
                if n > 0 { self?.toast("已把以前的记录和设置搬到新版里") }
                self?.boot()
            }
        } else { boot() }
    }

    private func boot() {
        ft.keepOldServer(Native.oldServer?.absoluteString)
        HealthSync.shared.message(["on": ft.settings.b("health"), "hello": true])
        ft.netStart(first: true)
        Task {
            await ft.loadExLib()
            ft.me = try? await ft.loadMe()
            await ft.loadRcj()
            if ft.rcjState?.b("connected") == true { _ = await ft.loadRcjPlan() }
            refresh()
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        refreshNow()
        if pendingAction != nil { actionTries = 0; runPending() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { AppState.prepareSounds() }
    }

    /// 状态变了：下一轮一起刷新（一下改好几样只刷一次）
    func refresh() {
        guard started, !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in self?.queued = false; self?.refreshNow() }
    }

    func refreshNow() {
        guard let root = root else { return }
        pushTimer()
        pushPages()
        ui.begin()
        let set = settingsPages()
        if set != root.pages.settings { root.pages.settings = set }
        if settingTitles != root.pages.titles { root.pages.titles = settingTitles }
        if let bad = root.pages.setPath.firstIndex(where: { set[$0] == nil }) { root.pages.setPath = Array(root.pages.setPath.prefix(bad)) }
        let d = stack.map { $0.build() }
        if d != root.pages.dialogs { root.pages.dialogs = d }
        let p = panelNodes(), r = roomNodes()
        if p != root.model.panel { root.model.panel = p }
        if r != root.model.room { root.model.room = r }
        ui.commit()
        root.setLight(curLight, follow: ft.settings.s("theme") != "light" && ft.settings.s("theme") != "dark")
        root.syncDialogs()
        keepAwake()
    }

    private var curLight: Bool {
        let t = ft.settings.s("theme")
        return t == "light" || (t != "dark" && UITraitCollection.current.userInterfaceStyle == .light)
    }

    // MARK: 给计时页、小组件、锁屏

    /// 「这台服务器需要登录」的说明（计时页顶上）
    var authText: String {
        guard ft.authNeeded, !ft.settings.b("localOnly") else { return "" }
        return ft.settings.s("apiKey").isEmpty ? "登录后记录会存到服务器，换设备也能看到；不登录也能用，记录只存在这台设备上，以后登录时会一起传上去"
            : "这台设备的登录已经失效（密码改了或被退出了），重新登录一下；不登录也能用，记录只存在这台设备上"
    }

    private var roomJSON: JSON {
        guard let r = ft.room else { return .null }
        let ms = r.a("members"), meId = ft.myUid
        let pos = ms.firstIndex { $0.s("uid") == meId }, tpos = ms.firstIndex { $0.s("uid") == r.s("turn") }
        let ahead = (pos == nil || tpos == nil) ? 0 : (pos! - tpos! + ms.count) % ms.count
        return ["code": .str(r.s("code")), "turn": .str(ft.roomName(r.s("turn"))), "mine": .bool(ft.myTurn), "tog": .bool(ms.count > 1), "ahead": JSON(ahead)]
    }

    func pushTimer() {
        var info = ft.nativeTimerInfo(sync: (ft.syncKind, ft.syncText), auth: authText, room: roomJSON)
        info["rc"] = .bool(ft.roomView() != nil)
        let w = ft.widgetState(timer: info)
        let data = w.data
        if data != lastTimer { lastTimer = data; app.pageWidget(w.any) }
        let live = ft.liveActivityState() ?? .null, ld = live.data
        if ld != lastLive { lastLive = ld; app.pageLive(live.isNull ? nil : live.any) }
    }

    private func pushPages() {
        guard let root = root else { return }
        if !lastPages.isEmpty && ft.pagesKey() == lastPagesKey { return } // 数据没变：记录页、统计页不用重算
        let hkOn = ft.settings.b("health")
        let p = ft.pagesData(health: hkOn), data = p.data
        pagesRuns += 1; lastPagesKey = ft.pagesKey() // 算的时候可能顺便选了统计的动作，算完再记
        guard data != lastPages else { return }
        lastPages = data
        root.pages.setPages(p.any)
        if hkOn { HealthSync.shared.pages(p["hk"].any) }
        root.refresh()
    }

    /// 计时页上「立即刷新」（换页、回到前台）
    func refreshTimer() { lastTimer = Data(); lastLive = Data(); pushTimer() }
    func refreshPages() { lastPages = Data(); pushPages() }

    // MARK: 原生计时页上点的（AppState.tap 已经改好本机状态、锁屏）：照样记进 FT

    func flushPending() {
        guard let list = app.beginFlush() else { return }
        planDone = false
        _ = ft.replay(list)
        app.flushed(list.count)
        ft.resetAlerts(passed: true)
        if planDone { ft.net.restAlerted = true; ft.net.preAlerted = true }
        refreshTimer()
        refresh()
    }

    func timer(_ cmd: TimerCommand) {
        if case .setValue = cmd {} else if let t = root?.model.typed { // 框里打了还没收键盘：先记下这个数，再做点的事
            root?.model.typed = nil; timer(.setValue(weight: t.0, v: t.1))
        }
        switch cmd { // 2.22：计时页上点的按钮都轻震一下（开始 / 记一组 / ＋ − 这些自己震）
        case .act, .bump, .setValue, .pickType, .pickDay, .pickEx, .deleteSet: break
        default: Haptic.tap()
        }
        switch cmd {
        case .act(let a):
            if app.tap(a) {
                if case .lap = a { UIImpactFeedbackGenerator(style: .medium).impactOccurred() } else { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                root?.model.undoUntil = a == .setstart ? Date().addingTimeInterval(TimerModel.undoSec) : nil // 5 秒内能撤销
            }
        case .direct:
            askDirect()
        case .bump(let weight, let up):
            if let a = app.session?.bump(weight: weight, up: up, ws: app.session?.head?.ex.nilIfEmpty.map { ft.increment($0) } ?? root?.model.info.ws ?? 2.5), app.tap(a) { UISelectionFeedbackGenerator().selectionChanged() }
        case .type:
            askWeight()
        case .setValue(let weight, let v):
            guard let h = app.session?.head else { break }
            let x = max(0, min(1000, v))
            if app.tap(.edit(w: weight ? x : h.w, r: weight ? h.r : x.rounded())) { UISelectionFeedbackGenerator().selectionChanged() }
        case .pickType(let id):
            flushPending(); if ft.pickType(id) { UISelectionFeedbackGenerator().selectionChanged() }
        case .pickDay(let id):
            flushPending(); if ft.pickDay(id) { UISelectionFeedbackGenerator().selectionChanged() }
        case .openPick:
            flushPending(); openPick()
        case .skipDay:
            flushPending(); skipToday()
        case .pickEx(let ex):
            guard canSwitchEx() else { break }   // 2.20：正在做一组不能换
            // 2.22：首页点一个动作也走这里（还没开始）：改完马上刷新计时页（以前要等下次刷新，首页「先练」还标在原来那个）
            if app.tap(.pick(ex)) { Haptic.tap() } else { flushPending(); ft.pickEx(ex); Haptic.tap(); refreshTimer(); refresh() }
        case .editSet(let i):
            flushPending(); openSetDialog(i, draft: nil)
        case .setStart:
            flushPending(); openSetStart()
        case .deleteSet(let i):
            flushPending(); if ft.deleteLap(i) { UISelectionFeedbackGenerator().selectionChanged() }
        case .takeover:
            Task { await ft.liveTakeover() }
        case .login:
            go("settings", sec: "sync"); openLogin(invite: false)
        case .localOnly:
            ft.settings["localOnly"] = true; ft.saveSettings(); ft.authNeeded = false; ft.setSync("", "本机")
            toast("只在这台设备上记录。以后想登录，到 设置 → 云端同步 点「登录」")
        case .room(let act):
            roomAct(act)
        case .panel:
            break
        case .openPanel:
            break
        case .finish:
            flushPending()
            if ft.active != nil { ft.runAct("finish"); openRecord(.finish) }
        case .openSync:
            go("settings", sec: "sync")
        case .syncNow:
            // 2.20：和网页点顶上同步一样：没服务器（只在本机记录 / 没填地址）就提示并打开 设置 → 云端同步
            if ft.serverBase().isEmpty {
                toast(ft.settings.b("localOnly") ? "现在只在本机记录，要同步先登录" : "请先在设置中填写服务器地址"); go("settings", sec: "sync")
            } else { Task { if let m = await ft.sync(manual: true) { toast(m) } } }
        case .webStart:
            flushPending(); ft.runAct("start")
        }
        refresh()
    }

    /// 点了重量次数的数字：直接输入（老写法，兜底）
    /// 2.39「直接记一组」先问一句（容易误点）。问的时候训练变了（锁屏上记了一组、结束了）就不记
    private func askDirect() {
        guard let s = app.session, s.can(.lap) else { return }
        let key = { (s: OfflineSession?) in s.map { "\($0.id)|\($0.laps)|\($0.setAt ?? -1)|\($0.paused)" } }, was = key(s)
        Task { @MainActor in
            guard await ask("直接记一组？", text: TimerFace.directText(s), ok: "记一组") != nil, key(app.session) == was else { return }
            timer(.act(.lap))
        }
    }

    private func askWeight() {
        guard let h = app.session?.head else { return }
        let st = h.k == "s"
        let a = UIAlertController(title: h.ex, message: st ? "这组的重量和秒数" : "这组的重量和次数", preferredStyle: .alert)
        let num = { (v: Double) in v == 0 ? "" : TimerFace.num(v) }
        a.addTextField { f in f.placeholder = h.k == "b" || st ? "负重 kg（不填 = 自重）" : "重量 kg"; f.text = num(h.w); f.keyboardType = .decimalPad }
        a.addTextField { f in f.placeholder = st ? "秒" : "次数"; f.text = num(h.r); f.keyboardType = .numberPad }
        a.addAction(UIAlertAction(title: "取消", style: .cancel))
        a.addAction(UIAlertAction(title: "好", style: .default) { [weak self, weak a] _ in
            let v = (a?.textFields ?? []).map { Double(($0.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0 }
            guard v.count == 2 else { return }
            self?.app.tap(.edit(w: max(0, min(1000, v[0])), r: max(0, min(1000, v[1].rounded()))))
        })
        root?.present(top: a)
    }

    // MARK: 原生记录 / 统计页的操作

    func page(_ op: String, _ v: Any?) {
        let s = (v as? String) ?? ((v as? NSNumber)?.stringValue ?? "")
        switch op {
        case "prog": ft.net.progEx = s
        case "metric": ft.net.progMetric = s == "e1rm" ? "e1rm" : "top"
        case "open", "edit":
            if let w = ft.workouts.first(where: { $0.s("id") == s && !$0.b("deleted") }) { openRecord(.edit, w, view: op == "open") }
        case "del":
            if let i = ft.workouts.firstIndex(where: { $0.s("id") == s && !$0.b("deleted") }) { ft.deleteWorkout(ft.workouts[i].s("id")) }
        case "new": openRecord(.new)
        case "month": ft.toggleMonth(s)
        case "need":
            if let w = ft.workouts.first(where: { $0.s("id") == s && !$0.b("deleted") }) { ft.net.needMonths.insert(Fmt.monthKey(w.d("startedAt"))) }
        case "needday": if s.count == 10 { ft.net.needMonths.insert(String(s.prefix(7))) }
        case "show": go(s, sec: "")
        default: return
        }
        refreshPages()
        refresh()
    }

    /// 设置、弹窗、面板上点了 / 改了
    func mirror(_ r: String, _ op: String, _ v: Any?) {
        if op == "click" { Haptic.tap() } // 2.22：以前是「选择」那种很轻的，几乎感觉不到
        if !ui.run(r, op, v), op == "close" { close(r) }
        refresh()
    }

    // MARK: 弹窗

    func open(_ id: String, onClose: (() -> Void)? = nil, _ build: @escaping () -> MDialog) {
        if let i = stack.firstIndex(where: { $0.id == id }) { stack[i].build = build; stack[i].onClose = onClose }
        else { stack.append(Dlg(id, build, onClose: onClose)) }
        root?.unanswer(id)
        refresh()
    }
    func close(_ id: String) {
        guard let i = stack.firstIndex(where: { $0.id == id }) else { return }
        let d = stack.remove(at: i)
        leaveGuards[id] = nil
        d.onClose?()
        refresh()
    }
    /// 想关掉（取消、往下拉）：有没保存的改动先问「保存 / 不保存 / 继续编辑」
    func tryClose(_ id: String) {
        ui.flush() // 2.26：打了数字、键盘没收就往下拉：先记下，才知道有没有改过
        guard let g = leaveGuards[id], g.dirty() else { close(id); return }
        Task {
            let v = await ask("有改动还没保存", text: "要保存吗？", cancel: "继续编辑", buttons: [("save", "保存", "p"), ("drop", "不保存", "d")])
            if v == "save" { g.save() } else if v == "drop" { close(id) }
            if isOpen(id) { root?.unanswer(id) } // 还开着（继续编辑、保存没成功）：面板已经拉下去了就弹回来，以前就卡在这：看不见也点不开
        }
    }
    func isOpen(_ id: String) -> Bool { stack.contains { $0.id == id } }

    /// 一个弹窗：编号自动登记「关掉」。left / right：顶上左右的按钮；dirty / save：有草稿的弹窗（没保存就关先问）
    func dialog(_ id: String, _ t: String, ask: Bool = false, _ nodes: [MNode], left: MCtl? = nil, right: MCtl? = nil,
                dirty: (() -> Bool)? = nil, save: (() -> Void)? = nil, search: MCtl? = nil) -> MDialog {
        if let dt = dirty, let sv = save { leaveGuards[id] = (dt, sv) } else { leaveGuards[id] = nil }
        _ = ui.on(id) { [weak self] op, _ in if op == "close" { self?.tryClose(id) } }
        return MDialog(id: id, t: t, ask: ask, nodes: NUI.ids(nodes), lt: left, rt: right, dirty: dirty.map { $0() || ui.typing(nodes) } ?? false, sr: search)
    }

    private var askSeq = 0
    var extraAsking = false, askingSame = false // 「加进计划吗」还没答完；同名动作正在问
    /// 系统提示框：确认（返回 "ok"）、输入一句话（返回文字）、几个选一个（返回选中的值）；取消 / 关掉 = nil
    func ask(_ title: String, text: String = "", ok: String = "确定", cancel: String = "取消", danger: Bool = false,
             input: (value: String, ph: String)? = nil, choices: [(v: String, t: String)]? = nil,
             buttons: [(v: String, t: String, st: String)]? = nil) async -> String? {
        askSeq += 1
        let id = "ask\(askSeq)"
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            var done = false, typed = input?.value ?? ""
            let finish = { [weak self] (v: String?) in
                guard !done else { return }; done = true
                self?.stack.removeAll { $0.id == id }; self?.refresh()
                c.resume(returning: v)
            }
            open(id, onClose: { finish(nil) }) { [self] in
                var ns: [MNode] = []
                if !text.isEmpty { ns.append(NUI.p(text)) }
                if let i = input { ns.append(NUI.row("", "", ui.txt("\(id).in", typed, ph: i.ph, input: { typed = $0 }) { typed = $0 })) }
                if let bs = buttons {
                    // 2.20：几个按钮竖着排（系统提示框三个以上自动竖排）：主按钮粗体、危险的红字，「取消」那一项在最下面
                    ns.append(NUI.line(bs.map { b in ui.btn("\(id).b.\(b.v)", b.t, st: b.st) { finish(b.v) } } + [ui.btn("\(id).no", cancel) { finish(nil) }]))
                } else if let cs = choices {
                    ns.append(NUI.row("", "", ui.seg("\(id).ch", cs.map { ($0.v, $0.t) }, "", chips: true) { finish($0) }))
                    var cb = ui.btn("\(id).no", cancel) { finish(nil) }; cb.st = "g"
                    ns.append(NUI.line([cb]))
                } else {
                    ns.append(NUI.line([ui.btn("\(id).no", cancel) { finish(nil) }, ui.btn("\(id).ok", ok, st: danger ? "d" : "p") { finish(input != nil ? typed : "ok") }]))
                }
                return dialog(id, title, ask: true, ns)
            }
        }
    }

    // MARK: 小提示、换页、分享

    func toast(_ s: String) { root?.toast(s) }
    func toast(_ s: String, action t: String, _ run: @escaping () -> Void) { root?.toast(s, action: (t, run)) }
    func go(_ v: String, sec: String) { root?.go(v, sec: sec) }

    // MARK: 一起练

    func roomAct(_ act: String) {
        Task {
            switch act {
            case "create", "join":
                guard ft.me != nil else { toast("先在 设置 → 云端同步 连上服务器并登录"); return }
                if ft.viewing() { toast("这次训练在别的设备上进行，这台只能看"); return }
                if act == "create" {
                    if let m = await ft.roomCreate() { toast(m) }
                } else {
                    guard let code = await ask("加入一起练", text: "输入朋友告诉你的 4 位房间号", ok: "加入", input: ("", "房间号")) else { return }
                    if let m = await ft.roomJoin(code.trimmingCharacters(in: .whitespaces)) { toast(m) }
                }
            case "leave":
                if await ask("离开房间？", text: "离开后不再轮流；你的训练照常继续", ok: "离开") != nil { await ft.roomLeave("已离开房间") }
            case "take": _ = await ft.roomPost("take")
            case "skip": _ = await ft.roomPost("skip")
            default: break
            }
            refresh()
        }
    }

    private func myTurn(_ prev: String) {
        play("done")
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        toast(prev.isEmpty ? "轮到你了！" : "轮到你了！（\(prev) 做完了）")
    }

    // MARK: 休息提醒：App 开着时自己响；切后台排成本机通知

    private func tick() {
        guard UIApplication.shared.applicationState == .active else { return }
        if let k = ft.alertTick() {
            if k == "pre" { play("pre"); AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) } // 2.28 长震（以前轻轻一下，放旁边感觉不到）
            else { play("done"); AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
        }
        keepAwake()
    }

    /// 放提示音（设置里关了就只震动）。kind = done / pre；test = 设置里试听（不管开关）
    func play(_ kind: String, test: Bool = false, sound: String? = nil) {
        let s = ft.settings
        guard test || s.b("soundOn") else { return }
        let data = ft.soundData(sound, pre: kind == "pre")
        Beep.play(data.base64EncodedString(), loud: s.b("loudSilent"))
    }

    private func keepAwake() {
        let a = ft.active
        let on = a != nil && !(a!.has("pausedAt")) && !ft.viewing()
        if on != awake {
            awake = on
            UIApplication.shared.isIdleTimerDisabled = on
            if on { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } } // 第一次开始训练时问一次
        }
    }

    @objc private func willResignActive() {
        ft.net.foreground = false
        ft.kv.later = false // 要离开了：没写完的写完，之后当场写
        app.syncAlerts()
        LockSound.shared.sync(active: false)
        refreshTimer()
    }

    @objc private func didEnterBackground() { app.left() }

    @objc private func didBecomeActive() {
        LockSound.shared.sync(active: true)
        ft.kv.later = true
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        Signing.schedule() // 2.32 签名快到期：首页提示，到期前一天通知
        root?.model.sign = Signing.note(Signing.current, now: Date(), site: Signing.site)
        LiveActivity.retry(app.widget.live) // 在后台没开起来的（Siri 开始训练时），打开 App 再试一次
        flushPending()
        ft.netStart()
        UIApplication.shared.isIdleTimerDisabled = awake
        refreshPages()
        refresh()
        if pendingAction != nil { actionTries = 0; runPending() }
    }

    // MARK: 通知、小组件、锁屏按钮打开 App：用 App 自己的状态机（和锁屏按钮同一套）

    func perform(_ act: String?) {
        start() // 在后台被叫起来的可能还没启动
        guard let act = act, act != "open", act != "setstart" else { return } // 2.28「开始第 N 组」只打开 App，进来自己点
        pendingAction = act; actionTries = 0
        runPending()
    }

    private func runPending() {
        guard let act = pendingAction else { return }
        actionTries += 1
        Task { @MainActor in
            guard self.pendingAction == act else { return }
            if self.app.session != nil || self.actionTries >= 20 {
                self.pendingAction = nil
                // 2.51 和锁屏按钮（press）一样：「做完，记一组」只在做组时算，旧画面上休息时点的不多记一组
                if act == "lap", !AppState.lapOK(self.app.session) { return }
                if await self.app.run(act) { self.flushPending() }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.runPending() }
        }
    }
}
