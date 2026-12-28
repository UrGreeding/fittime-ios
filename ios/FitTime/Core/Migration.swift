import Foundation
import WebKit

/// 2.19：第一次打开不带网页的 App 时，把以前网页存在手机里的数据（localStorage）搬到原生存储。
/// 只读手机本地：拿一个空白页、地址设成以前的服务器地址（同一个来源才读得到那份 localStorage），不连网络、不显示。
/// 搬过一次就记下来，以后不再碰网页存储
@MainActor
final class WebDataMigration: NSObject, WKNavigationDelegate {
    static let doneKey = "native.migrated"
    static var needed: Bool { !UserDefaults.standard.bool(forKey: doneKey) }

    private var web: WKWebView?
    private var done: ((Int) -> Void)?
    private var origins: [URL] = []

    /// 搬完回调搬了几个键（没有旧数据就是 0）
    func run(origins: [URL], kv: KV = .shared, _ done: @escaping (Int) -> Void) {
        guard Self.needed else { done(0); return }
        self.origins = origins
        self.done = { n in UserDefaults.standard.set(true, forKey: Self.doneKey); done(n) }
        next(kv: kv, total: 0)
    }

    private func next(kv: KV, total: Int) {
        guard let o = origins.first else { web = nil; done?(total); done = nil; return }
        origins.removeFirst()
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: cfg)
        web = w
        let keys = Key.all.map { "'\($0)'" }.joined(separator: ",")
        let js = "(() => { const o = {}; for (const k of [\(keys)]) { const v = localStorage.getItem(k); if (v != null) o[k] = v; } return JSON.stringify(o); })()"
        var finished = false
        let read = { [weak self] in
            guard !finished else { return }; finished = true
            w.evaluateJavaScript(js) { v, _ in
                var n = 0
                if let s = v as? String, let o = JSON.parse(s)?.obj {
                    for (k, raw) in o {
                        guard !kv.has(k), let str = raw.str else { continue } // 原生这边已经有的不覆盖
                        // localStorage 里存的是 JSON 文字；设备号这种是纯字符串
                        kv.set(k, JSON.parse(str) ?? .str(str)); n += 1
                    }
                }
                self?.next(kv: kv, total: total + n)
            }
        }
        // 空白页，地址用旧服务器的来源：不发请求
        w.loadHTMLString("<!doctype html><title>migrate</title>", baseURL: o)
        nav = { read() }
        w.navigationDelegate = self
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { read() } // 万一没收到加载完成
    }
    private var nav: (() -> Void)?
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { Task { @MainActor in self.nav?() } }
}
