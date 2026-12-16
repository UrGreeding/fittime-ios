import Foundation
import HealthKit

// App 2.11：练完写进 Apple「健康」（设置里打开才写，默认关）。
// 网页随记录页的数据一起给一份每次训练的时间、时长、种类（pages 里的 hk）；App 照着写：
//  · 打开以后新出现的训练（练完保存的、补录的）自动写；打开那一刻已经有的算「以前的」，点「把以前的训练写进去」才写
//  · 在 FitTime 里改了时间 / 时长 / 种类 → 「健康」里那条删了重写；删了 → 跟着删（只动 FitTime 自己写的）
//  · 只写体能训练，不读、不写卡路里
// 状态回报给网页 ftHealth({ st, last, todo })：st = on / denied / unavail / nosign / wait

/// 网页给的一次训练
struct HKItem: Equatable {
    var id: String
    var ty: String
    var at: Double      // 开始（毫秒）
    var sec: Int
    var nm: String
    var n: Int
    var vol: Double

    /// 写进去的样子：这几样变了就要重写
    var sig: String { "\(Int(at))|\(sec)|\(ty)" }

    static func list(_ v: Any?) -> [HKItem]? {
        guard let a = v as? [Any] else { return nil }
        return a.compactMap { x in
            guard let o = x as? [String: Any], let id = o["id"] as? String, !id.isEmpty,
                  let at = (o["at"] as? NSNumber)?.doubleValue, let sec = (o["sec"] as? NSNumber)?.intValue, at > 0, sec > 0 else { return nil }
            return HKItem(id: id, ty: o["ty"] as? String ?? "other", at: at, sec: sec, nm: o["nm"] as? String ?? "",
                          n: (o["n"] as? NSNumber)?.intValue ?? 0, vol: (o["vol"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    static func activity(_ ty: String) -> HKWorkoutActivityType {
        switch ty {
        case "strength": return .traditionalStrengthTraining
        case "run": return .running
        case "cycle": return .cycling
        case "swim": return .swimming
        case "hiit": return .highIntensityIntervalTraining
        case "yoga": return .yoga
        case "walk": return .walking
        case "stairs": return .stairClimbing
        case "ball": return .play // 球类：苹果没有通用「球类」，用「游戏 / 玩耍」类
        default: return .other
        }
    }
}

/// 要写 / 要删哪些（纯逻辑，有单元测试）
enum HKPlan {
    /// done：已经写过的（id → sig）；old：打开时已经有的（不自动写）；backfill：这次连以前的一起写
    static func diff(_ list: [HKItem], done: [String: String], old: Set<String>, backfill: Bool) -> (write: [HKItem], delete: [String]) {
        let ids = Set(list.map { $0.id })
        var write: [HKItem] = [], delete: [String] = []
        for w in list {
            if let s = done[w.id] {
                if s != w.sig { delete.append(w.id); write.append(w) } // 改了：删了重写
            } else if backfill || !old.contains(w.id) {
                write.append(w)
            }
        }
        for id in done.keys.sorted() where !ids.contains(id) { delete.append(id) } // FitTime 里删了
        return (write, delete)
    }

    /// 以前的还有几次没写
    static func todo(_ list: [HKItem], done: [String: String]) -> Int { list.filter { done[$0.id] == nil }.count }
}

@MainActor
final class HealthSync {
    static let shared = HealthSync()
    private let store = HKHealthStore()
    private let d = UserDefaults.standard
    private var list: [HKItem]?
    private var busy = false, again = false
    private var noSign = false
    /// 把状态告诉设置页（st、last、todo）
    var onReport: (([String: Any]) -> Void)?

    private var on: Bool { get { d.bool(forKey: "hk.on") } set { d.set(newValue, forKey: "hk.on") } }
    private var done: [String: String] { get { d.dictionary(forKey: "hk.done") as? [String: String] ?? [:] } set { d.set(newValue, forKey: "hk.done") } }
    private var old: Set<String> { get { Set(d.stringArray(forKey: "hk.old") ?? []) } set { d.set(Array(newValue), forKey: "hk.old") } }
    private var last: String { get { d.string(forKey: "hk.last") ?? "" } set { d.set(newValue, forKey: "hk.last") } }

    private var available: Bool { HKHealthStore.isHealthDataAvailable() }
    private var authorized: Bool { available && store.authorizationStatus(for: .workoutType()) == .sharingAuthorized }

    /// 设置页发来的：on（开关）、backfill（把以前的写进去）、hello（打开时告诉开没开）
    func message(_ m: [String: Any]) {
        if let v = m["on"] as? Bool {
            if v && !on { old = Set((list ?? []).map { $0.id }).subtracting(done.keys) } // 打开那一刻已经有的 = 以前的
            on = v
            // 刚打开开关；或者设置里开着但这台还没问过权限（换了手机、重装）：问系统要权限
            if v && (m["hello"] == nil || (available && store.authorizationStatus(for: .workoutType()) == .notDetermined)) { Task { await ask() } }
        }
        if m["backfill"] as? Bool == true { old = []; sync(force: true) }
        report()
        sync()
    }

    /// 记录页的数据来了（有 hk）
    func pages(_ v: Any?) {
        guard let l = HKItem.list(v) else { return }
        if list == nil && !on { old = Set(l.map { $0.id }) } // 还没打开过：现在有的都算以前的
        list = l
        sync()
    }

    private func ask() async {
        guard available else { report(); return }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [])
            noSign = false
        } catch {
            noSign = true // 多半是安装包的签名没带「健康」权限
        }
        report()
        sync()
    }

    private func status() -> String {
        if !available { return "unavail" }
        if noSign { return "nosign" }
        switch store.authorizationStatus(for: .workoutType()) {
        case .sharingAuthorized: return "on"
        case .sharingDenied: return "denied"
        default: return "wait"
        }
    }

    func report() {
        let l = list ?? []
        let todo = on ? HKPlan.todo(l.filter { old.contains($0.id) }, done: done) : 0
        onReport?(["st": on ? status() : "", "last": last, "todo": todo])
    }

    func sync(force: Bool = false) {
        guard on, authorized, let l = list else { return }
        if busy { again = true; return }
        let plan = HKPlan.diff(l, done: done, old: old, backfill: force)
        guard !plan.write.isEmpty || !plan.delete.isEmpty else { return }
        busy = true
        Task {
            var done = self.done
            for id in plan.delete {
                if await remove(id) { done[id] = nil }
            }
            for w in plan.write {
                if await write(w) { done[w.id] = w.sig; last = Self.label(w) }
            }
            self.done = done
            busy = false
            report()
            if again { again = false; sync() }
        }
    }

    static func label(_ w: HKItem) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日 HH:mm"
        return f.string(from: Date(timeIntervalSince1970: w.at / 1000)) + " " + w.nm
    }

    private func write(_ w: HKItem) async -> Bool {
        let start = Date(timeIntervalSince1970: w.at / 1000), end = start.addingTimeInterval(TimeInterval(w.sec))
        var meta: [String: Any] = [HKMetadataKeyExternalUUID: w.id, "FitTime": w.nm]
        if w.n > 0 { meta["FitTime 组数"] = "\(w.n)" }
        if w.vol > 0 { meta["FitTime 总容量 kg"] = "\(Int(w.vol))" }
        let wk = HKWorkout(activityType: HKItem.activity(w.ty), start: start, end: end, duration: TimeInterval(w.sec),
                           totalEnergyBurned: nil, totalDistance: nil, metadata: meta)
        return await withCheckedContinuation { c in store.save(wk) { ok, _ in c.resume(returning: ok) } }
    }

    /// 只删 FitTime 自己写的那条（别的 App 写的删不了）
    private func remove(_ id: String) async -> Bool {
        let p = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id])
        return await withCheckedContinuation { c in
            store.deleteObjects(of: .workoutType(), predicate: p) { ok, _, _ in c.resume(returning: ok) }
        }
    }
}
