import Foundation
import HealthKit

// App 2.11：练完写进 Apple「健康」（设置里打开才写，默认关）。
// 网页随记录页的数据一起给一份每次训练的时间、时长、种类（pages 里的 hk）；App 照着写：
//  · 打开以后新出现的训练（练完保存的、补录的）自动写；打开那一刻已经有的算「以前的」，点「把以前的训练写进去」才写
//  · 在 FitTime 里改了时间 / 时长 / 种类 → 「健康」里那条删了重写；删了 → 跟着删（只动 FitTime 自己写的）
//  · 只写体能训练，不读、不写卡路里
//  · 2.37：每个动作做了什么写进细则（元数据「动作 1」「动作 2」…；苹果没有放动作的地方，列表上不显示）；自己加的运动、球类按名字对上苹果的种类
//    以前写过、现在不一样的（有动作的力量、爬楼梯、自己加的运动）删了重写一次；在「健康」里手动删掉的不再写回来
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
    var kd: [String] = []   // 按哪些名字找苹果的种类（自己加的运动、球类、其他）
    var mv: [String] = []   // 每个动作一句：杠铃卧推 60 kg × 8/8/7
    var end: Double? = nil  // 2.51 分几段练的（早上一段、晚上接着练）：结束的时刻（毫秒）。写成开始到结束、实际练的时长；只有一段的没有

    /// 写进去的样子：这几样变了就要重写。种类和 2.36 以前一样、没有动作的，写法也和以前一样（不用重写）
    var sig: String {
        let k = kind == Self.before237(ty) ? "" : "|k\(kind.rawValue)"
        return "\(Int(at))|\(sec)|\(ty)\(k)" + (mv.isEmpty ? "" : "|m\(Self.hash(mv.joined(separator: "\n")))") + (end.map { "|e\(Int($0))" } ?? "")
    }
    /// 每次算出来都一样的短码（系统的 hashValue 每次打开 App 都不同，不能存）
    static func hash(_ s: String) -> String { String(s.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }, radix: 36) }

    static func list(_ v: Any?) -> [HKItem]? {
        guard let a = v as? [Any] else { return nil }
        return a.compactMap { x in
            guard let o = x as? [String: Any], let id = o["id"] as? String, !id.isEmpty,
                  let at = (o["at"] as? NSNumber)?.doubleValue, let sec = (o["sec"] as? NSNumber)?.intValue, at > 0, sec > 0 else { return nil }
            return HKItem(id: id, ty: o["ty"] as? String ?? "other", at: at, sec: sec, nm: o["nm"] as? String ?? "",
                          n: (o["n"] as? NSNumber)?.intValue ?? 0, vol: (o["vol"] as? NSNumber)?.doubleValue ?? 0, kd: o["kd"] as? [String] ?? [], mv: o["mv"] as? [String] ?? [],
                          end: ((o["end"] as? NSNumber)?.doubleValue).flatMap { $0 > at + Double(sec) * 1000 ? $0 : nil })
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
        case "stairs": return .stairs // 「楼梯」；.stairClimbing 是「踏步机」（爬楼机），2.36 以前用错了
        case "ball": return .play // 球类：苹果没有通用「球类」，用「游戏 / 玩耍」类
        default: return .other
        }
    }
    static func before237(_ ty: String) -> HKWorkoutActivityType { ty == "stairs" ? .stairClimbing : activity(ty) }
    /// 自带的按类型；自己加的运动、球类、其他：按名字（再按日常记里写成的动作）找，找不到才用上面的
    var kind: HKWorkoutActivityType {
        for n in kd { if let k = Self.named(n) { return k } }
        return Self.activity(ty)
    }
    /// 名字里带着哪个词 → 苹果的哪一种。从上往下找，长的、容易混的放前面（爬楼机在爬楼前面、乒乓球在球前面）
    static let NAMES: [(String, HKWorkoutActivityType)] = [
        ("羽毛球", .badminton), ("篮球", .basketball), ("足球", .soccer), ("乒乓", .tableTennis), ("网球", .tennis), ("排球", .volleyball), ("高尔夫", .golf), ("飞盘", .discSports),
        ("匹克球", .pickleball), ("壁球", .squash), ("保龄球", .bowling), ("棒球", .baseball), ("橄榄球", .rugby), ("手球", .handball), ("冰球|曲棍球", .hockey),
        ("跳绳", .jumpRope), ("爬楼机|踏步机|登山机", .stairClimbing), ("爬楼|楼梯", .stairs), ("椭圆机", .elliptical), ("划船机", .rowing), ("徒步|登山|爬山|越野", .hiking),
        ("骑马|马术", .equestrianSports), ("单车|骑行|骑车|自行车", .cycling), ("有氧操|健身操|跳操", .mixedCardio), ("舞|尊巴", .cardioDance), ("搏击", .kickboxing), ("拳击|打拳", .boxing), ("太极", .taiChi), ("武术|跆拳道|柔道", .martialArts),
        ("攀岩", .climbing), ("单板", .snowboarding), ("滑雪", .downhillSkiing), ("滑冰|轮滑|滑板|溜冰", .skatingSports), ("冲浪", .surfingSports), ("桨板|皮划艇|划艇", .paddleSports),
        ("普拉提", .pilates), ("瑜伽", .yoga), ("泡沫轴|放松", .cooldown), ("拉伸", .flexibility), ("核心", .coreTraining), ("HIIT|hiit|间歇", .highIntensityIntervalTraining),
        ("跑", .running), ("游泳|蛙泳|自由泳|仰泳|蝶泳", .swimming), ("走|散步|遛狗", .walking)]
    static func named(_ n: String) -> HKWorkoutActivityType? {
        let k = n.replacingOccurrences(of: " ", with: "")
        return NAMES.first { k.range(of: $0.0, options: .regularExpression) != nil }?.1
    }
    /// 细则里的字：训练名、组数、总重量，每个动作一行（两位数编号，健康里按名字排也不会乱）
    var meta: [String: Any] {
        var m: [String: Any] = [HKMetadataKeyExternalUUID: id, "FitTime": nm]
        if n > 0 { m["FitTime 组数"] = "\(n)" }
        if vol > 0 { m["FitTime 总容量 kg"] = "\(Int(vol))" }
        for (i, x) in mv.enumerated() { m["动作 " + (mv.count > 9 && i < 9 ? "0" : "") + "\(i + 1)"] = x }
        return m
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
    /// 2.51 打开开关（或退出登录）时记录页还没算好：等记录来了，那时已经有的都算以前的（不自动写）
    private var pendingOld = false
    /// 把状态告诉设置页（st、last、todo）
    var onReport: (([String: Any]) -> Void)?

    private var on: Bool { get { d.bool(forKey: "hk.on") } set { d.set(newValue, forKey: "hk.on") } }
    private(set) var done: [String: String] { get { d.dictionary(forKey: "hk.done") as? [String: String] ?? [:] } set { d.set(newValue, forKey: "hk.done") } }
    private(set) var old: Set<String> { get { Set(d.stringArray(forKey: "hk.old") ?? []) } set { d.set(Array(newValue), forKey: "hk.old") } }
    private var last: String { get { d.string(forKey: "hk.last") ?? "" } set { d.set(newValue, forKey: "hk.last") } }

    private var available: Bool { HKHealthStore.isHealthDataAvailable() }
    private var authorized: Bool { available && store.authorizationStatus(for: .workoutType()) == .sharingAuthorized }

    /// 设置页发来的：on（开关）、backfill（把以前的写进去）、hello（打开时告诉开没开）
    func message(_ m: [String: Any]) {
        if let v = m["on"] as? Bool {
            if v && !on { if let l = list { old = Set(l.map { $0.id }).subtracting(done.keys) } else { pendingOld = true } } // 打开那一刻已经有的 = 以前的（记录还没来：来了再算，以前会当成没有以前的，全写进去）
            on = v
            // 刚打开开关；或者设置里开着但这台还没问过权限（换了手机、重装）：问系统要权限
            if v && (m["hello"] == nil || (available && store.authorizationStatus(for: .workoutType()) == .notDetermined)) { Task { await ask() } }
        }
        if m["backfill"] as? Bool == true { old = []; sync(force: true) }
        report()
        sync()
    }

    /// 2.51 退出登录 / 换账号：这台不再跟踪以前写过的（不去删「健康」里的）。以前记录一清空，会当成都在 FitTime 里删了，把「健康」里写过的全删掉
    func forget() {
        done = [:]; old = []; list = nil; pendingOld = true; gen += 1
    }
    /// 2.51 退出登录时正在写的那一批：写完别把旧账号的「写过的」带回来（不然下一个人的记录来了，会把这些当成删了、去删「健康」里的）
    private var gen = 0

    /// 记录页的数据来了（有 hk）
    func pages(_ v: Any?) {
        guard let l = HKItem.list(v) else { return }
        if list == nil && !on { old = Set(l.map { $0.id }) } // 还没打开过：现在有的都算以前的
        else if pendingOld { old = Set(l.map { $0.id }).subtracting(done.keys); pendingOld = l.isEmpty } // 退出登录后是空的：等下一个人的记录来了再算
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
        guard !plan.write.isEmpty || !plan.delete.isEmpty else { report(); return } // 2.51 没东西写也报一下权限（去系统设置里允许了，回来按钮就能点）
        busy = true
        let g = gen
        Task {
            var done = self.done
            let had = Set(done.keys)
            for id in plan.delete {
                guard let n = await remove(id) else { continue }
                if n == 0, let w = plan.write.first(where: { $0.id == id }) { done[id] = w.sig } // 在「健康」里手动删掉了：不再写回来
                else { done[id] = nil }
            }
            for w in plan.write where !(had.contains(w.id) && done[w.id] != nil) { // 旧的没删掉就先不写，免得变成两条
                // 2.55 写以前的：退出登录 / 重装后「写过哪些」清空了，「健康」里可能已经有这条（以前会变成两条）→ 先删同一个编号的
                if force, !had.contains(w.id), await remove(w.id) == nil { continue }
                if await write(w) { done[w.id] = w.sig; last = Self.label(w) }
            }
            if g == gen { self.done = done }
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
        let start = Date(timeIntervalSince1970: w.at / 1000), end = w.end.map { Date(timeIntervalSince1970: $0 / 1000) } ?? start.addingTimeInterval(TimeInterval(w.sec))
        let wk = HKWorkout(activityType: w.kind, start: start, end: end, duration: TimeInterval(w.sec),
                           totalEnergyBurned: nil, totalDistance: nil, metadata: w.meta)
        return await withCheckedContinuation { c in store.save(wk) { ok, _ in c.resume(returning: ok) } }
    }

    /// 只删 FitTime 自己写的那条（别的 App 写的删不了）。返回删了几条，nil = 没删成（手机锁着等），下次再试
    private func remove(_ id: String) async -> Int? {
        let p = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id])
        return await withCheckedContinuation { c in
            store.deleteObjects(of: .workoutType(), predicate: p) { ok, n, _ in c.resume(returning: ok ? n : nil) }
        }
    }
}
