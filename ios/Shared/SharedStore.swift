import Foundation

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
    var startName: String?          // 2.46 点「开始」开始的是哪种运动（训练页上选的；App 每次打开回到力量）
    var arm: Date? = nil            // 2.28 还没开始训练时，控制中心的按钮按过一下：到这个时刻之前再按一下才开始

    /// 2.46 小组件「开始」按钮上的字：写明是哪种运动。力量（今天计划做完了是「再练一会」）、别的「开始爬楼梯」
    func startTitle(allDone: Bool) -> String {
        let n = startName ?? ""
        if n.isEmpty { return allDone ? "再练一会" : "开始训练" }  // 老数据：App 还没写运动名
        if n == "力量" { return allDone ? "再练一会" : "开始力量训练" }
        return "开始" + (n.first?.isASCII == true ? " " : "") + n
    }

    func armed(_ now: Date = Date()) -> Bool { (arm.map { $0 > now } ?? false) || live?.armed(now) == true }

    /// 2.31 训练中的画面不会一直留着：隔一会自己再读一次（App 叫刷新那一下系统可能拖着不办）；
    /// 这么久一点变化都没有，就当已经结束了（在别的设备上结束、这台的 App 没开着）
    static let rereadSec: TimeInterval = 15 * 60, oldSec: TimeInterval = 4 * 3600
    func nextRead(_ now: Date = Date()) -> Date? { live == nil ? nil : now.addingTimeInterval(Self.rereadSec) }
    /// 训练中的画面最晚留到什么时候
    var liveUntil: Date? { live == nil ? nil : at.addingTimeInterval(Self.oldSec) }
    /// 这个时刻小组件该显示的
    func shown(_ now: Date = Date()) -> WidgetData {
        guard let u = liveUntil, u <= now else { return self }
        var w = self; w.live = nil; return w
    }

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
        // plumesign 签名：App 的包名后面加了团队编号，共享文件夹也跟着改名（group.<App 包名>）；小组件的包名再多一截 .widget，去掉
        for b in bundles { if let id = b.bundleIdentifier { list += signedGroups(id) } }
        list.append(group)
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    static func signedGroups(_ id: String) -> [String] {
        let app = id.hasSuffix(".widget") ? String(id.dropLast(".widget".count)) : id
        return app.hasPrefix("com.fittime.ios") ? ["group." + app] : []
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

    @discardableResult
    static func write(_ w: WidgetData) -> Bool {
        guard let f = file, let d = try? JSONEncoder().encode(w) else { return false }
        return (try? d.write(to: f, options: .atomic)) != nil
    }
}
