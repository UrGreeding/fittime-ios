import Foundation

/// 本机存储（2.19 起代替网页的 localStorage）：一个键一个 JSON 文件，键名和网页一样（ft_workouts、ft_active……），
/// 放在 App 自己的 Application Support/ft/ 下。写入是整文件原子替换
final class KV {
    static let shared = KV()
    let dir: URL
    private var cache: [String: JSON] = [:]

    init(dir: URL? = nil) {
        let base = dir ?? (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!).appendingPathComponent("ft", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.dir = base
    }
    private func file(_ k: String) -> URL { dir.appendingPathComponent(k + ".json") }

    func get(_ k: String) -> JSON? {
        if let v = cache[k] { return v }
        guard let v = JSON.parse(try? Data(contentsOf: file(k))) else { return nil }
        cache[k] = v
        return v
    }
    func load(_ k: String, _ d: JSON) -> JSON { let v = get(k); return v == nil || v!.isNull ? d : v! }
    func set(_ k: String, _ v: JSON?) {
        guard let v = v, !v.isNull else { remove(k); return }
        cache[k] = v
        try? v.data.write(to: file(k), options: .atomic)
    }
    func remove(_ k: String) { cache.removeValue(forKey: k); try? FileManager.default.removeItem(at: file(k)) }
    func has(_ k: String) -> Bool { cache[k] != nil || FileManager.default.fileExists(atPath: file(k).path) }
    func clearCache() { cache = [:] }
}

/// 存储键：和网页 app.js 的 K 一样（换账号时 USER_KEYS 这些清掉）
enum Key {
    static let workouts = "ft_workouts", active = "ft_active", settings = "ft_settings", sync = "ft_sync", lastType = "ft_last_type",
               exLib = "ft_exlib", templates = "ft_templates", plans = "ft_plans", rcjPlan = "ft_rcjplan", pick = "ft_pick",
               rcjQueue = "ft_rcjqueue", typed = "ft_typed", devId = "ft_devid", cycles = "ft_cycles", prefs = "ft_prefs"
    /// 从网页搬过来的全部键
    static let all = [workouts, active, settings, sync, lastType, exLib, templates, plans, rcjPlan, pick, rcjQueue, typed, devId, cycles, prefs]
    /// 换账号时清掉的（app.js USER_KEYS）
    static let user = [workouts, active, sync, templates, plans, cycles, prefs, rcjPlan, pick, rcjQueue]
}
