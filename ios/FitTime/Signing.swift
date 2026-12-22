import Foundation
import UserNotifications

/// 2.32 签名快到期时提醒：自签的包 7 天一续，没续上到时候 App 就打不开，以前一点提示都没有。
/// 服务器平时剩 3 天就续了，所以剩不到 2 天还没续上才算不正常
enum Signing {
    static let DAY: TimeInterval = 86400, warn: TimeInterval = 2 * DAY, id = "fittime-sign"
    struct Note: Equatable { var title = "", text = ""; var url: URL? }

    /// 安装包里带的描述文件：外面是签名，中间夹着一段 plist，里面有到期时间。模拟器、商店装的没有这个文件
    static func expiry(_ data: Data) -> Date? {
        guard let a = data.range(of: Data("<plist".utf8)), let b = data.range(of: Data("</plist>".utf8), in: a.lowerBound..<data.endIndex) else { return nil }
        let p = try? PropertyListSerialization.propertyList(from: data.subdata(in: a.lowerBound..<b.upperBound), format: nil) as? [String: Any]
        return p?["ExpirationDate"] as? Date
    }
    static let current: Date? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) }.flatMap(expiry)

    private static func days(_ from: Date, _ to: Date) -> Int { Fmt.cal.dateComponents([.day], from: Fmt.cal.startOfDay(for: from), to: Fmt.cal.startOfDay(for: to)).day ?? 0 }

    /// 首页那条提示；还早、没有到期时间就是 nil
    static func note(_ exp: Date?, now: Date, site: String?) -> Note? {
        guard let e = exp, e.timeIntervalSince(now) <= warn else { return nil }
        let c = Fmt.cal.dateComponents([.month, .day], from: e), n = days(now, e)
        return Note(title: n <= 0 ? "App 签名今天到期" : "App 签名还有 \(n) 天到期",
                    text: "\(c.month!)月\(c.day!)日 \(Fmt.hm(Fmt.ms(e))) 后会打不开。一般会自动续签，这次还没续上。", url: manage(site))
    }
    /// 2.42 签名管理网页的地址：服务器签名时写进安装包 Info.plist 的 SideloadURL（servers 仓库 sideload/stamp.py），
    /// 管理网页换了端口，下次续签就跟着变；代码里不写地址和端口。没写（别处签的包）就不放按钮
    static let site = Bundle.main.object(forInfoDictionaryKey: "SideloadURL") as? String
    static func manage(_ site: String?) -> URL? {
        guard let s = site?.trimmingCharacters(in: .whitespaces), let u = URL(string: s),
              ["http", "https"].contains(u.scheme?.lowercased() ?? ""), !(u.host ?? "").isEmpty else { return nil }
        return u
    }
    /// 到期前一天发一条通知；碰上半夜（22 点到 9 点）提前到晚上 8 点。已经过了就不发
    static func alert(_ exp: Date?, now: Date) -> (at: Date, title: String)? {
        guard let e = exp else { return nil }
        var at = e.addingTimeInterval(-DAY)
        let h = Fmt.cal.component(.hour, from: at)
        if h >= 22 || h < 9 {
            let day = h < 9 ? Fmt.cal.date(byAdding: .day, value: -1, to: at)! : at
            at = Fmt.cal.date(bySettingHour: 20, minute: 0, second: 0, of: day)!
        }
        guard at > now else { return nil }
        return (at, "FitTime 签名\(days(at, e) >= 2 ? "后天" : "明天")到期")
    }
    /// 打开 App 时按现在这个包的到期时间重排（续过签的，旧的那条就换掉了）
    static func schedule(_ exp: Date? = current, now: Date = Date()) {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [id])
        if note(exp, now: now, server: "") == nil { c.removeDeliveredNotifications(withIdentifiers: [id]) }
        guard let a = alert(exp, now: now) else { return }
        let ct = UNMutableNotificationContent()
        ct.title = a.title; ct.body = "打开 App 看一下续上没有，没续上会打不开。"; ct.sound = .default
        c.add(UNNotificationRequest(identifier: id, content: ct, trigger: UNTimeIntervalNotificationTrigger(timeInterval: a.at.timeIntervalSince(now), repeats: false)))
    }
}
