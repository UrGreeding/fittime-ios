import UIKit
import WebKit
import AudioToolbox
import UserNotifications
import WidgetKit

/// 弱引用转发：WKUserContentController 会一直拿着消息处理者，直接给 self 会互相拿着不释放
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
}

/// 整个 App 就是这一页：WKWebView 打开 FitTime 服务器的网页，网页通过 bridge.js 调这里
final class WebViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    static let darkBg = UIColor(red: 0x12 / 255.0, green: 0x12 / 255.0, blue: 0x12 / 255.0, alpha: 1)
    static let lightBg = UIColor(red: 0xf3 / 255.0, green: 0xf4 / 255.0, blue: 0xf6 / 255.0, alpha: 1)

    private var web: WKWebView!
    weak var root: RootController?
    private var light = false
    private var awake = false
    private var pendingAction: String?
    private var actionTries = 0
    private var flushing = false, flushTries = 0
    private var app: AppState { AppState.shared }
    private var server: URL { Native.server }

    override var preferredStatusBarStyle: UIStatusBarStyle { light ? .darkContent : .lightContent }

    override func loadView() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = [] // 提示音不用先点屏幕
        cfg.websiteDataStore = .default()                  // 登录、设置、进行中的训练都留着
        let ucc = WKUserContentController()
        if let url = Bundle.main.url(forResource: "bridge", withExtension: "js"), let js = try? String(contentsOf: url, encoding: .utf8) {
            ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        ucc.add(WeakHandler(self), name: "ft")
        cfg.userContentController = ucc
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        cfg.applicationNameForUserAgent = "Mobile/15E148 FitTimeIOS/\(ver)"

        web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        web.scrollView.contentInsetAdjustmentBehavior = .never // 网页自己用 safe-area 留出刘海和底部
        web.isOpaque = false
        web.backgroundColor = Self.darkBg
        web.scrollView.backgroundColor = Self.darkBg
        if #available(iOS 16.4, *) { web.isInspectable = true }
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        load()
    }

    private func load() { offline = false; web.load(URLRequest(url: server)) }

    // MARK: 离开家也能用（App 2.6）：联网时把整页网页（/app-offline.html）存到手机里；连不上服务器时用它打开，
    // 网址还当作服务器的地址（本机存的训练、设置照样读得到），照常练、照常记；回到前台能连上了（又没在训练）就换回真的网页同步

    private(set) var offline = false
    private var offlineTimer: Timer?
    private static var offlineFile: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("offline.html")
    }
    private static let offlineServerKey = "offline.server"

    /// 网页正常打开后：存一份最新的整页（服务器老、没有这个地址就算了）
    private func saveOffline() {
        guard !offline, let file = Self.offlineFile else { return }
        let src = server
        var req = URLRequest(url: src.appendingPathComponent("app-offline.html")); req.timeoutInterval = 20; req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let data = data, data.count > 10_000,
                  let html = String(data: data, encoding: .utf8), html.contains("ft-offline") else { return }
            try? data.write(to: file, options: .atomic)
            UserDefaults.standard.set(src.absoluteString, forKey: Self.offlineServerKey)
        }.resume()
    }

    /// 连不上：有存的那份（同一个服务器的）就用它打开，返回 true
    private func openOffline() -> Bool {
        guard !offline, let file = Self.offlineFile, UserDefaults.standard.string(forKey: Self.offlineServerKey) == server.absoluteString,
              let html = try? String(contentsOf: file, encoding: .utf8) else { return false }
        offline = true
        web.loadSimulatedRequest(URLRequest(url: server), responseHTML: html)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.root?.toast("没连上家里的服务器，先用手机里存的 FitTime；能连上时自动同步")
        }
        offlineTimer?.invalidate()
        offlineTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.tryOnline() }
        return true
    }

    /// 离线中：服务器能连上了、又没在训练，换回真的网页（本机记的会同步上去）
    private func tryOnline() {
        guard offline, root?.model.session?.started != true else { return }
        var req = URLRequest(url: server.appendingPathComponent("api/health")); req.timeoutInterval = 5; req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, _ in
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            DispatchQueue.main.async { guard let self = self, self.offline else { return }; self.offlineTimer?.invalidate(); self.load() }
        }.resume()
    }

    // MARK: 切后台 / 锁屏：问网页现在有哪些提醒，排成本机通知；回到前台取消（网页自己响）

    @objc private func willResignActive() {
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(task) }
        // 顺便要一份最新的小组件数据（含「接下来每一组」，锁屏上的按钮照它走）
        web.evaluateJavaScript("[window.ftAlerts ? window.ftAlerts() : null, window.ftWidgetNow ? window.ftWidgetNow() : null]") { [weak self] v, _ in
            let r = v as? [Any]
            if let a = r?.first, !(a is NSNull) { self?.app.schedule(Native.parseAlerts(a)) }
            if let w = r?.last, !(w is NSNull) { self?.app.pageWidget(w) }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    @objc private func didBecomeActive() {
        tryOnline()
        app.schedule([])
        UIApplication.shared.isIdleTimerDisabled = awake
        flushPending()
    }

    // MARK: 锁屏 / 小组件上点过的：交给网页按当时的时间补记（网页还没准备好就每半秒再试，最多 10 秒，下次打开再试）

    func flushPending() {
        guard !flushing, let list = app.beginFlush() else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: list.map { $0.json }), let json = String(data: data, encoding: .utf8) else {
            app.flushed(list.count); return
        }
        let quiet = list.allSatisfy { $0.q == true } // 都是原生计时页上点的：网页不提示「已补记」
        flushing = true; flushTries += 1
        web.evaluateJavaScript("window.ftReplay ? window.ftReplay(\(json), \(quiet)) : null") { [weak self] v, _ in
            guard let self = self else { return }
            self.flushing = false
            if v is NSNumber {
                self.app.flushed(list.count); self.flushTries = 0
                if self.app.pending.isEmpty { self.refreshTimer() } else { self.flushPending() } // 交的时候又点了：接着交
                return
            }
            self.app.flushed(0)
            if self.flushTries < 20 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.flushPending() } } else { self.flushTries = 0 }
        }
    }

    // MARK: 网页发来的消息（bridge.js）

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, Native.sameSite(web.url, server),
              let d = m.body as? [String: Any], let t = d["t"] as? String else { return }
        switch t {
        case "awake":
            awake = (d["on"] as? Bool) ?? false
            UIApplication.shared.isIdleTimerDisabled = awake
            if awake { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } } // 第一次开始训练时问一次
        case "sound":
            Beep.play(d["wav"] as? String ?? "", loud: d["loud"] as? Bool ?? false)
        case "vibrate":
            switch Native.buzz(ms: (d["ms"] as? NSNumber)?.intValue ?? 0) {
            case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .heavy: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            case .long: AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            case .none: break
            }
        case "alerts":
            app.schedule(Native.parseAlerts(d["alerts"]))
        case "live":
            app.pageLive(d["s"])
        case "widget":
            app.pageWidget(d["w"])
        case "view":
            root?.webShowed(d["v"] as? String ?? "")
        case "pages":
            root?.pages.setPages(d["p"]); root?.refresh()
            if let hk = (d["p"] as? [String: Any])?["hk"] { HealthSync.shared.web = self; HealthSync.shared.pages(hk) }
        case "health":
            HealthSync.shared.web = self; HealthSync.shared.message(d)
        case "mirror":
            root?.setMirror(d["m"])
        case "toast":
            root?.toast(d["s"] as? String ?? "")
        case "share":
            root?.share(name: d["name"] as? String ?? "fittime.json", text: d["text"] as? String ?? "")
        case "go":
            root?.go(d["v"] as? String ?? "", sec: d["sec"] as? String ?? "")
        case "theme":
            light = (d["light"] as? Bool) ?? false
            root?.setLight(light, follow: (d["mode"] as? String) == "system")
            let bg = light ? Self.lightBg : Self.darkBg
            web.backgroundColor = bg; web.scrollView.backgroundColor = bg; view.window?.backgroundColor = bg
            setNeedsStatusBarAppearanceUpdate()
        default: break
        }
    }

    // MARK: 通知、旧版（iOS 16）小组件上的按钮打开 App：能照「接下来每一组」做的直接做再补记给网页；
    // 做不了的（比如次数没填）打开后替用户点网页上的按钮（网页还没准备好就每半秒再试，最多 10 秒）

    func perform(_ act: String?) {
        guard let act = act, act != "open" else { return }
        // 小组件 / 实时活动 / 灵动岛 / 通知点进来：只用 App 自己的状态机（和锁屏按钮同一套），不再叫后台网页去点它的按钮（2.12）。
        // 刚打开 App、训练状态还没读到时等一下再做（最多 10 秒）；做不了就只是打开计时页
        pendingAction = act; actionTries = 0
        runPending()
    }

    // MARK: 原生计时页（App 1.7）：点了什么先照「接下来每一组」算出要交给网页的操作，网页记下后马上要一份最新状态

    /// 换到网页的哪一页（原生标签栏）
    func show(_ view: String) {
        web.evaluateJavaScript("window.ftShow ? window.ftShow('\(view)') : null", completionHandler: nil)
    }

    @MainActor func timer(_ cmd: TimerCommand) {
        switch cmd {
        case .act(let a):
            if app.tap(a) {
                if case .lap = a { UIImpactFeedbackGenerator(style: .medium).impactOccurred() } else { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            }
        case .bump(let weight, let up):
            if let a = app.session?.bump(weight: weight, up: up, ws: root?.model.info.ws ?? 2.5), app.tap(a) {
                UISelectionFeedbackGenerator().selectionChanged()
            }
        case .type:
            askWeight()
        case .setValue(let weight, let v):
            guard let h = app.session?.head else { break }
            let x = max(0, min(1000, v))
            if app.tap(.edit(w: weight ? x : h.w, r: weight ? h.r : x.rounded())) { UISelectionFeedbackGenerator().selectionChanged() }
        case .pickType(let id):
            native("type", ["id": id])
        case .pickDay(let id):
            native("day", ["id": id])
        case .pickEx(let ex):
            if app.tap(.pick(ex)) { UISelectionFeedbackGenerator().selectionChanged() } else { native("pick", ["ex": ex]) } // 做完的动作：网页来换
        case .editSet(let i): // 网页的「修改这一组」（能改实际用时、组前休息）；网页太老就只问重量次数
            native("setopen", ["i": i], buzz: false) { [weak self] in self?.askSet(i) }
        case .takeover:
            native("takeover", [:])
        case .login:
            native("login", [:], buzz: false)
        case .localOnly:
            native("local", [:])
        case .room(let act):
            native("room", ["act": act])
        case .panel(let on):
            native("panel", ["on": on], buzz: false)
        case .openPanel:
            break // RootController 自己打开计划面板
        case .deleteSet(let i):
            native("setdel", ["i": i])
        case .finish:
            web.evaluateJavaScript("window.ftAppAction ? window.ftAppAction('finish') : null") { [weak self] _, _ in self?.refreshTimer() }
        case .openSync:
            root?.go("settings", sec: "sync")
        case .syncNow:
            web.evaluateJavaScript("window.ftNative ? window.ftNative('sync') : false") { [weak self] v, _ in
                if (v as? Bool) != true { self?.root?.go("settings", sec: "sync") } // 老网页：没有立即同步就去设置
            }
        case .webStart:
            web.evaluateJavaScript("window.ftAppAction ? window.ftAppAction('start') : null") { [weak self] _, _ in self?.refreshTimer() }
        }
    }

    /// 不急的操作直接叫网页做（ftNative），做完要一份最新状态。还有没交给网页的操作就先交
    private func native(_ op: String, _ arg: [String: Any], buzz: Bool = true, failed: (() -> Void)? = nil) {
        guard let data = try? JSONSerialization.data(withJSONObject: arg), let json = String(data: data, encoding: .utf8) else { return }
        flushPending()
        web.evaluateJavaScript("window.ftNative ? window.ftNative('\(op)', \(json)) : false") { [weak self] v, _ in
            if (v as? Bool) == true { if buzz { UISelectionFeedbackGenerator().selectionChanged() } } else { failed?() }
            self?.refreshTimer()
        }
    }

    /// 全部组里点了一组：改重量次数
    @MainActor private func askSet(_ i: Int) {
        guard let d = app.session?.done?[safe: i], let ex = d.ex else { return }
        let a = UIAlertController(title: ex, message: "改这一组的重量和次数", preferredStyle: .alert)
        a.addTextField { f in f.placeholder = d.k == "b" || d.k == nil ? "负重 kg（不填 = 自重）" : "重量 kg（不填 = 0）"; f.text = (d.w ?? 0) > 0 ? TimerFace.num(d.w!) : ""; f.keyboardType = .decimalPad }
        a.addTextField { f in f.placeholder = "次数"; f.text = TimerFace.num(d.r ?? 0); f.keyboardType = .numberPad }
        a.addAction(UIAlertAction(title: "取消", style: .cancel))
        a.addAction(UIAlertAction(title: "好", style: .default) { [weak self, weak a] _ in
            let v = (a?.textFields ?? []).map { Double(($0.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0 }
            guard v.count == 2, v[1] > 0 else { return }
            self?.native("setedit", ["i": i, "w": max(0, min(1000, v[0])), "r": min(1000, v[1].rounded())])
        })
        topController.present(a, animated: true)
    }

    /// 弹框从最上面那层弹（计时页上开着面板时从面板上弹）
    private var topController: UIViewController {
        var c: UIViewController = root ?? self
        while let p = c.presentedViewController { c = p }
        return c
    }

    /// 点了重量次数的数字：直接输入
    @MainActor private func askWeight() {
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
        topController.present(a, animated: true)
    }

    // MARK: App 1.8 的原生记录 / 统计 / 设置页、翻译过来的弹窗

    /// Apple 健康的状态给网页（设置里显示）
    func callHealth(_ s: [String: Any]) { call("ftHealth", [s]) }

    private func call(_ fn: String, _ args: [Any?]) {
        guard let data = try? JSONSerialization.data(withJSONObject: args.map { $0 ?? NSNull() }), let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.\(fn) ? window.\(fn)(...\(json)) : false", completionHandler: nil)
    }

    /// 回到网页的同一个元素上去做（点、改值、选文件、关弹窗）
    func mirror(_ ref: String, _ op: String, _ v: Any?) {
        if op == "click" { UISelectionFeedbackGenerator().selectionChanged() }
        call("ftMirror", [ref, op, v])
    }

    /// 原生页自己的操作：看 / 改 / 删一条记录、补录、换动作、换指标
    func page(_ op: String, _ v: Any?) { call("ftPage", [op, v]) }

    /// 要一份最新的记录 / 统计数据（换到这几页时：过了零点「今天 / 昨天」要变）
    func refreshPages() {
        web.evaluateJavaScript("window.ftPagesNow ? window.ftPagesNow() : null") { [weak self] v, _ in
            if let p = v, !(p is NSNull) { self?.root?.pages.setPages(p); self?.root?.refresh() }
        }
    }

    /// 马上要一份网页现在的训练状态（不等 5 秒一次的）
    func refreshTimer() {
        web.evaluateJavaScript("window.ftWidgetNow ? window.ftWidgetNow() : null") { [weak self] v, _ in
            if let w = v, !(w is NSNull) { self?.app.pageWidget(w) }
        }
    }

    private func runPending() {
        guard let act = pendingAction else { return }
        actionTries += 1
        Task { @MainActor in
            guard self.pendingAction == act else { return }
            if self.app.session != nil || self.actionTries >= 20 {
                self.pendingAction = nil
                if await self.app.run(act) { self.flushPending() }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.runPending() }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 网页支持原生标签栏（App 1.7）：打开，网页藏起自己的；老网页整页照旧
        web.evaluateJavaScript("window.ftNativeTabs ? window.ftNativeTabs(true) : false") { [weak self] v, _ in
            guard let self = self, let root = self.root else { return }
            root.setNativeTabs((v as? Bool) == true)
            if root.nativeTabs { self.show(RootController.views[root.tabIndex]); self.refreshTimer(); self.refreshPages() }
        }
        flushTries = 0; flushPending()
        if pendingAction != nil { actionTries = 0; runPending() }
        saveOffline()
    }

    // MARK: 打开网址：自己服务器的在 App 里，别的（下载、外链）交给 Safari

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.allow) }
        if url.scheme == "about" || url.scheme == "data" || url.scheme == "blob" || Native.sameSite(url, server) || action.targetFrame?.isMainFrame == false {
            return decisionHandler(.allow)
        }
        UIApplication.shared.open(url)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { UIApplication.shared.open(url) }
        return nil
    }

    // MARK: 连不上：让用户改服务器地址再试

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if !offline && openOffline() { return } // 离开家：用手机里存的那份
        guard presentedViewController == nil else { return }
        let a = UIAlertController(title: "连不上 FitTime 服务器",
                                  message: "\(e.localizedDescription)\n\n确认手机连上了家里的网络（或 ZeroTier），也可以改一下服务器地址：",
                                  preferredStyle: .alert)
        a.addTextField { [server = self.server] f in
            f.text = server.absoluteString
            f.keyboardType = .URL
            f.autocapitalizationType = .none
            f.autocorrectionType = .no
            f.clearButtonMode = .whileEditing
        }
        a.addAction(UIAlertAction(title: "重试", style: .default) { [weak self, weak a] _ in
            if let s = a?.textFields?.first?.text, let u = Native.normalizeServer(s) { UserDefaults.standard.set(u.absoluteString, forKey: "server") }
            self?.load()
        })
        present(a, animated: true)
    }

    // 网页内存太大被系统关掉：重新打开（进行中的训练在网页本地存着，不会丢）
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }

    // MARK: 网页的 alert / confirm（FitTime 自己不用，以防万一别卡住）

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }
}
