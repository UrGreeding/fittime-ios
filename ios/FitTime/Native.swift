import Foundation

/// 一条休息提醒：多少毫秒后弹、标题、内容（网页 pushAlerts() 给的）
struct RestAlert: Equatable {
    let inMs: Int
    let title: String
    let body: String
}

/// 不碰界面的小逻辑，单元测试（FitTimeTests）直接测
enum Native {
    static let maxAlerts = 8

    /// 2.23 起 App 没有默认的服务器地址，用的是 设置 → 云端同步 里填的。这里只给从以前版本更新上来的用一次：
    /// 以前在用的地址（老版本弹窗里改过的，或装机时写进安装包 Info.plist 的 FTServer），没有就是 nil
    static var oldServer: URL? {
        normalizeServer(UserDefaults.standard.string(forKey: "server") ?? "") ?? normalizeServer(Bundle.main.object(forInfoDictionaryKey: "FTServer") as? String ?? "")
    }

    /// 用户输的服务器地址整理成网址：没写 http:// 就补上，去掉末尾的 /；不像地址返回 nil
    static func normalizeServer(_ s: String) -> URL? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        let low = t.lowercased()
        if !low.hasPrefix("http://") && !low.hasPrefix("https://") { t = "http://" + t }
        guard let u = URL(string: t), let h = u.host, !h.isEmpty else { return nil } // 有空格、没写主机的都不算
        while t.hasSuffix("/") { t.removeLast() }
        return URL(string: t)
    }

    /// 网页发来的提醒（JS 数组 → [[String: Any]]）：时间不对的丢掉，最多 8 条
    static func parseAlerts(_ v: Any?) -> [RestAlert] {
        guard let arr = v as? [Any] else { return [] }
        let list: [RestAlert] = arr.compactMap { item in
            guard let d = item as? [String: Any], let n = d["in"] as? NSNumber else { return nil }
            let ms = n.doubleValue
            guard ms.isFinite, ms > 0, ms < 6 * 3600_000 else { return nil }
            let title = (d["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "FitTime"
            return RestAlert(inMs: Int(ms), title: title, body: d["body"] as? String ?? "")
        }
        return Array(list.prefix(maxAlerts))
    }

    /// 震动：网页给的是总毫秒数。很短的轻点一下，中等的重一点，长的（休息到点）用系统长震
    enum Buzz: Equatable { case none, light, heavy, long }
    static func buzz(ms: Int) -> Buzz { ms <= 0 ? .none : ms < 30 ? .light : ms < 100 ? .heavy : .long }

    /// 小组件 / 锁屏 / 通知上按钮的网址：fittime://action/<动作>。返回网页 ftAppAction 认的动作，open = 只打开
    static let actions: Set<String> = ["start", "setstart", "lap", "side", "open"]
    static func action(_ url: URL?) -> String? {
        guard let u = url, u.scheme?.lowercased() == "fittime", u.host?.lowercased() == "action" else { return nil }
        let a = u.lastPathComponent.lowercased()
        return actions.contains(a) ? a : nil
    }

    /// 同一个服务器（协议、主机、端口都一样）：只听自己服务器页面发来的消息，别的网址用 Safari 打开
    static func sameSite(_ a: URL?, _ b: URL?) -> Bool {
        guard let a = a, let b = b else { return false }
        return a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && port(a) == port(b)
    }
    private static func port(_ u: URL) -> Int { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : 80) }
}
