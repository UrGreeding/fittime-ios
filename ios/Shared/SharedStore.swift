import Foundation
import UIKit
import CryptoKit

/// 今天计划里的一个动作：做了几组 / 共几组
struct PlanItem: Codable, Hashable {
    var ex: String
    var sets: Int
    var done: Int
}

/// App 存给主屏幕小组件看的东西：今天的计划 + 训练中的状态（和实时活动同一份）
struct WidgetData: Codable, Equatable {
    var day: String = ""            // 计划是哪天的（yyyy-MM-dd）
    var rest = false                // 日常记今天休息
    var items: [PlanItem] = []
    var live: FitTimeAttributes.ContentState?
    var at = Date()
    var info: WidgetInfo?           // 本周练了多少、连续几天、上次练的什么（休息日、没在训练时看）
    var startOK: Bool?              // 「开始训练」不用打开 App 就能点

    static func today(_ now: Date = Date()) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }

    /// 网页 widgetState() 发来的计划；不对的返回 nil（不覆盖）
    static func plan(_ v: Any?) -> (day: String, rest: Bool, items: [PlanItem], info: WidgetInfo?)? {
        guard let d = v as? [String: Any], let day = d["day"] as? String else { return nil }
        let items: [PlanItem] = (d["items"] as? [Any] ?? []).compactMap { x in
            guard let o = x as? [String: Any], let ex = o["ex"] as? String, !ex.isEmpty else { return nil }
            let sets = max(0, (o["sets"] as? NSNumber)?.intValue ?? 0)
            return PlanItem(ex: ex, sets: sets, done: min(sets, max(0, (o["done"] as? NSNumber)?.intValue ?? 0)))
        }
        return (day, (d["rest"] as? Bool) ?? false, Array(items.prefix(20)), WidgetInfo.from(d["info"]))
    }

    var doneSets: Int { items.reduce(0) { $0 + $1.done } }
    var totalSets: Int { items.reduce(0) { $0 + $1.sets } }
    var next: PlanItem? { items.first { $0.done < $0.sets } }
    var allDone: Bool { !items.isEmpty && next == nil }
    func isToday(_ now: Date = Date()) -> Bool { day == Self.today(now) }

    /// 锁屏 / 小组件上记了一组：这个动作做过的组 +1
    mutating func countLap(_ ex: String?) {
        guard let ex = ex, let i = items.firstIndex(where: { $0.ex == ex && $0.done < $0.sets }) ?? items.firstIndex(where: { $0.ex == ex }) else { return }
        items[i].done = min(items[i].sets, items[i].done + 1)
    }
}

/// App 和小组件扩展共用的文件（App Group）。AltStore / Sideloadly 签名时会把 App Group 的名字改成带自己的后缀，
/// 写在 Info.plist 的 ALTAppGroups 里：先用它，再用原来的名字；都没有权限就不存（小组件显示「打开 FitTime 一次」）
enum SharedStore {
    static let group = "group.com.fittime.ios"

    static func groups(_ bundles: [Bundle] = defaultBundles()) -> [String] {
        var list: [String] = []
        for b in bundles { list += (b.object(forInfoDictionaryKey: "ALTAppGroups") as? [String]) ?? [] }
        list.append(group)
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    /// 小组件扩展在 FitTime.app/PlugIns/xxx.appex 里：也看外面 App 的 Info.plist
    static func defaultBundles() -> [Bundle] {
        var b = [Bundle.main]
        if Bundle.main.bundleURL.pathExtension == "appex",
           let app = Bundle(url: Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) { b.append(app) }
        return b
    }

    static var file: URL? {
        for g in groups() { if let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) { return u.appendingPathComponent("widget.json") } }
        return nil
    }

    static func read() -> WidgetData? {
        guard let f = file, let d = try? Data(contentsOf: f) else { return nil }
        return try? JSONDecoder().decode(WidgetData.self, from: d)
    }

    // MARK: 共享文件用不了时（AltStore 自签名装的就是这样）：经 FitTime 服务器中转
    // 钥匙是本机编号（App 和小组件一样）的 SHA-256；服务器地址小组件拿不到 App 里改过的，用默认的

    /// 默认的服务器地址：不写在代码里。安装包 Info.plist 的 FTServer（家里服务器装到手机前由 scripts/ios-server.sh 填进去）；
    /// 没填就用一个占位的，App 里会提示「连不上，可以改地址」
    static var defaultServer: String {
        for b in defaultBundles() { if let s = b.object(forInfoDictionaryKey: "FTServer") as? String, !s.isEmpty { return s } }
        return "http://fittime.local:3023"
    }

    static var deviceKey: String? {
        guard let v = UIDevice.current.identifierForVendor?.uuidString else { return nil }
        return SHA256.hash(data: Data(v.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func remoteURL(_ server: URL, key: String? = deviceKey) -> URL? {
        key.map { server.appendingPathComponent("api/widget/\($0)") }
    }

    static func upload(_ w: WidgetData, server: URL, done: @escaping (Bool) -> Void) {
        guard let u = remoteURL(server), let body = try? JSONEncoder().encode(w) else { return done(false) }
        var r = URLRequest(url: u, timeoutInterval: 10)
        r.httpMethod = "POST"; r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        URLSession.shared.dataTask(with: r) { _, resp, _ in done((resp as? HTTPURLResponse)?.statusCode == 200) }.resume()
    }

    /// 取服务器上的：没存过返回 (nil, true)，连不上返回 (nil, false)。
    /// 自签名装的小组件算出来的本机编号和 App 的不一样（苹果按包名算，小组件的包名多一截），
    /// 按编号取不到就取服务器上最近存的那份（latest，网页 1.35.46 起有）
    static func fetch(server: URL, done: @escaping (WidgetData?, Bool) -> Void) {
        func get(_ u: URL, _ next: @escaping (WidgetData?, Int?) -> Void) {
            URLSession.shared.dataTask(with: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)) { d, resp, _ in
                let code = (resp as? HTTPURLResponse)?.statusCode
                next(code == 200 ? d.flatMap { try? JSONDecoder().decode(WidgetData.self, from: $0) } : nil, code)
            }.resume()
        }
        let latest = server.appendingPathComponent("api/widget/latest")
        guard let u = remoteURL(server) else { return get(latest) { d, c in done(d, c != nil) } }
        get(u) { d, code in
            if d != nil || code == nil { return done(d, code != nil) }
            get(latest) { d2, c2 in done(d2, c2 != nil || code != nil) }
        }
    }

    @discardableResult
    static func write(_ w: WidgetData) -> Bool {
        guard let f = file, let d = try? JSONEncoder().encode(w) else { return false }
        return (try? d.write(to: f, options: .atomic)) != nil
    }
}
