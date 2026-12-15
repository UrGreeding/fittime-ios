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
        LiveActivity.onFail = { [weak self] m in
            guard let self = self else { return }
            let a = UIAlertController(title: "锁屏实时活动没开起来", message: m, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "好", style: .cancel))
            var top: UIViewController = self
            while let p = top.presentedViewController { top = p }
            top.present(a, animated: true)
        }
        load()
    }

    private func load() { offline = false; web.load(URLRequest(url: server)) }

    // MARK: 离开家也能用（App 1.6.6）：联网时把整页网页（/app-offline.html）存到手机里；连不上服务器时用它打开，
    // 网址还当作服务器的地址（本机存的训练、设置照样读得到），照常练、照常记；能连上了（又没在训练）就换回真的网页同步

    private(set) var offline = false
    private var offlineTimer: Timer?
    private static var offlineFile: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("offline.html")
    }
    private static let offlineServerKey = "offline.server"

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

    private func openOffline() -> Bool {
        guard !offline, let file = Self.offlineFile, UserDefaults.standard.string(forKey: Self.offlineServerKey) == server.absoluteString,
              let html = try? String(contentsOf: file, encoding: .utf8) else { return false }
        offline = true
        web.loadSimulatedRequest(URLRequest(url: server), responseHTML: html)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.web.evaluateJavaScript("typeof toast === 'function' && toast('没连上家里的服务器，先用手机里存的 FitTime；能连上时自动同步')")
        }
        offlineTimer?.invalidate()
        offlineTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.tryOnline() }
        return true
    }

    private func tryOnline() {
        guard offline, app.session?.started != true else { return }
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
        guard !flushing, !app.pending.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: app.pending.map { $0.json }),
              let json = String(data: data, encoding: .utf8) else { return }
        flushing = true; flushTries += 1
        web.evaluateJavaScript("window.ftReplay ? window.ftReplay(\(json)) : null") { [weak self] v, _ in
            guard let self = self else { return }
            self.flushing = false
            if v is NSNumber { self.app.flushed(); self.flushTries = 0; return }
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
        case "theme":
            light = (d["light"] as? Bool) ?? false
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
        Task { @MainActor in
            if await app.run(act) { flushPending(); return }
            pendingAction = act; actionTries = 0
            runPending()
        }
    }

    private func runPending() {
        guard let act = pendingAction else { return }
        actionTries += 1
        web.evaluateJavaScript("window.ftAppAction ? window.ftAppAction('\(act)') : null") { [weak self] v, _ in
            guard let self = self, self.pendingAction == act else { return }
            if v is Bool || self.actionTries >= 20 { self.pendingAction = nil; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.runPending() }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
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
