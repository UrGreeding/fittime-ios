import UIKit
import UserNotifications
import WidgetKit

/// App 里只有一份的状态：给小组件的数据、不打开 App 也能点按钮用的训练状态（网页给的）、
/// 锁屏 / 小组件上点过还没交给网页的操作、休息提醒。按钮的意图（LiveActivityIntent）在 App 进程里调 run
@MainActor
final class AppState {
    static let shared = AppState()
    static let alertIds = AlertPlan.Key.allCases.map { "fittime-rest-\($0.rawValue)" }
    /// 2.27 以前用的编号：升级后第一次排的时候一起清掉
    private static let oldIds = (0..<Native.maxAlerts).map { "fittime-rest-\($0)" }

    weak var hub: Hub?
    private(set) var widget: WidgetData
    private(set) var session: OfflineSession?
    private(set) var pending: [PendingAct]
    /// 今天的训练日（网页给的计时页标题，例「推（胸、肩）」）：Siri 开始训练前问的时候说
    var dayTitle: String {
        get { defaults.string(forKey: "siri.day") ?? "" }
        set { defaults.set(newValue, forKey: "siri.day") }
    }
    private let defaults = UserDefaults.standard

    private init() {
        let dec = JSONDecoder()
        widget = SharedStore.read() ?? defaults.data(forKey: "widget.cache").flatMap { try? dec.decode(WidgetData.self, from: $0) } ?? WidgetData()
        shownLive = widget.live != nil
        session = defaults.data(forKey: "offline.session").flatMap { try? dec.decode(OfflineSession.self, from: $0) }
        pending = defaults.data(forKey: "offline.pending").flatMap { try? dec.decode([PendingAct].self, from: $0) } ?? []
    }

    private func persist() {
        let enc = JSONEncoder()
        defaults.set(session.flatMap { try? enc.encode($0) }, forKey: "offline.session")
        defaults.set(try? enc.encode(pending), forKey: "offline.pending")
    }

    // MARK: 网页发来的（锁屏 / 小组件上点过、还没补记给网页时不听：网页那边还是点之前的样子）

    func pageWidget(_ v: Any?) {
        guard let d = v as? [String: Any], let p = WidgetData.plan(d) else { return }
        if let info = p.info { widget.info = info }
        if let t = TimerInfo.from(d["t"])?.title, !t.isEmpty { dayTitle = t }
        if pending.isEmpty {
            widget.day = p.day; widget.rest = p.rest; widget.items = p.items
            session = OfflineSession.from(d["s"]); persist()
            widget.startOK = session.map { $0.can("start") } ?? false
            widget.startName = session?.started == false ? session?.name : nil
            if var l = widget.live { l.ok = session?.started == true ? session?.okActs : nil; widget.live = l }
        }
        save()
        hub?.root?.update(session: session, info: TimerInfo.from(d["t"]), plan: widget.items)
    }

    func pageLive(_ v: Any?, now: Date = Date()) {
        guard pending.isEmpty else { return }
        var s = FitTimeAttributes.ContentState.from(v)
        if s != nil { s?.ok = session?.started == true ? session?.okActs : nil }
        // 2.53 「再点一下」只要还在、阶段没变就留着：到点由 arm() 里排的 disarm 清掉（读的地方都用 armed(now) 看过没过期）。
        // 以前这里用当下时间判断过没过期：锁屏更新慢（云上模拟器 5 秒以上）时网页的新状态一来就把刚设的清掉了（testMisstart 偶尔失败）
        // 2.55：过期 10 秒以上的不抄（App 在 5 秒内被杀、disarm 没跑时，过期的会一直留着，锁屏休息到点也不变「休息够了」）
        if let l = widget.live, l.armed(now.addingTimeInterval(-10)), s?.phase == l.phase { s?.arm = l.arm }
        LiveActivity.apply(s)
        widget.live = s; save(); syncAlerts()
    }

    /// 网页补记完了
    /// 正在交给网页的前几个（交的时候又点了的排在后面，不跟着删）
    private(set) var sending = 0

    /// 要交给网页了：返回这一批（正在交的时候不再交）
    func beginFlush() -> [PendingAct]? {
        guard sending == 0, !pending.isEmpty else { return nil }
        sending = pending.count
        return pending
    }

    /// 网页补记完了这一批（n 个）；没成功 n = 0
    func flushed(_ n: Int) {
        pending.removeFirst(min(n, pending.count)); sending = 0; persist()
    }

    // MARK: 原生计时页上点的（App 1.7）：先照「接下来每一组」改好本机的状态和锁屏，计时页马上变；再排队交给网页记
    // （网页没准备好就和锁屏上点的一样等它好了再补记）。没交完之前网页发来的旧状态不听

    /// 主按钮点完马上换成下一步的按钮（做完，记一组 → 开始第 N 组），手快多点一下会误点：这么多秒内再点主按钮不算
    static let tapGap: TimeInterval = 1
    private var lastMain = Date.distantPast
    private static func isMain(_ a: SessionAct) -> Bool { a == .lap || a == .setstart || a == .side }

    @discardableResult
    func tap(_ a: SessionAct, now: Date = Date()) -> Bool {
        let main = Self.isMain(a)
        if main, abs(now.timeIntervalSince(lastMain)) < Self.tapGap { return false }
        guard var s = session, var p = s.apply(a, now: now) else { return false }
        if main { lastMain = now }
        if case .lap = a { widget.countLap(p.ex) }
        p.q = true
        session = s
        pending = PendingAct.queue(pending, add: p, sending: sending)
        persist()
        let live = s.live()
        widget.live = live; widget.startOK = false
        LiveActivity.apply(live)
        save(); syncAlerts()
        hub?.root?.update(session: s, info: nil, plan: widget.items)
        hub?.flushPending()
        return true
    }

    // MARK: 锁屏 / 小组件 / 通知上的按钮：照网页给的「接下来每一组」自己往下走

    /// 2.28 锁屏、灵动岛、小组件、控制中心上的按钮（Siri 不走这里）：「开始第 N 组」点两下才算，不小心碰到不会开始
    func press(_ act: String, now: Date = Date()) async -> Bool {
        if act == "setstart1" { // 2.39 灵动岛：点一下就开始；刚记完一组 1 秒内多点的那一下不算
            guard abs(now.timeIntervalSince(lastMain)) >= Self.tapGap, await run("setstart") else { return false }
            lastMain = now; return true
        }
        let a = act == "next" ? session?.nextAct : SessionAct(act)
        // 2.51 「做完，记一组」只在做组时算：小组件常常没来得及重画，休息时按到旧画面上的按钮以前会多记一组（没有用时）
        if a == .lap, act != "next", !Self.lapOK(session) { return false }
        // 小组件上的「开始训练」（start）自己会问第二下（ArmStartIntent），控制中心的（next）在这里问
        if a == .setstart || (a == .start && act == "next"), !widget.armed(now) { return await arm(now) }
        if let a = a, Self.isMain(a) {
            if a != .setstart, abs(now.timeIntervalSince(lastMain)) < Self.tapGap { return false }
            lastMain = now
        }
        return await run(act)
    }

    static let armSec: TimeInterval = 5
    /// 真实时间过多久自己变回去（测试里调长：云上模拟器更新锁屏要十几秒，还没查就先变回去了）
    static var disarmWait = armSec + 0.2
    /// 第一下：按钮变成橙色「再点一下开始」，5 秒没点第二下就变回去
    private func arm(_ now: Date) async -> Bool {
        guard let s = session else { return false }
        let until = now.addingTimeInterval(Self.armSec)
        if s.started {
            guard var l = widget.live ?? s.live() else { return false }
            l.arm = until; widget.live = l; save()
            await LiveActivity.set(l)
        } else { widget.arm = until; save(reload: false); Self.reloadNext() }
        let bg = UIApplication.shared.beginBackgroundTask(withName: "arm")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.disarmWait * 1e9))
            await disarm(until)
            UIApplication.shared.endBackgroundTask(bg)
        }
        return true
    }
    func disarm(_ until: Date) async {
        if widget.arm == until { widget.arm = nil; save(reload: false); Self.reloadNext() }
        guard var l = widget.live, l.arm == until else { return }
        l.arm = nil; widget.live = l
        save(reload: false); Self.reloadNext() // 小组件排好了到点自己变回去，不用再刷
        await LiveActivity.set(l)
    }

    func run(_ act: String, haptic: Bool = true) async -> Bool {
        // 控制中心 / 操作按钮的 next：做现在该做的那一步
        guard let a = act == "next" ? session?.nextAct : SessionAct(act) else { return false }
        return await run(a, haptic: haptic)
    }

    /// 2.23：Siri 还能多休息、加减重量次数、换动作
    func run(_ a: SessionAct, haptic: Bool = true) async -> Bool {
        // 2.51 过了半夜还没打开过 App：存的是昨天的计划，开始了会照昨天的动作练（主屏小组件早就这样拦着，控制中心、Siri 没拦）
        if a == .start, !startFresh { return false }
        guard var s = session, let p = s.apply(a) else { return false }
        session = s; widget.arm = nil; pending.append(p); persist()
        if case .lap = a { widget.countLap(p.ex) }
        let live = s.live()
        widget.live = live; widget.startOK = false
        if haptic { Haptic.play(a) } // 2.54：和计时页一样，只有开始 / 记一组震；2.55 Siri 自己在回复时震，这里不再震（不连震两下）
        save() // 小组件、锁屏一起马上刷新，按钮立刻有反应
        await LiveActivity.set(live) // 先更新锁屏、灵动岛，再排提醒（2.24：提醒要准备提示音，别让锁屏等它）
        syncAlerts()
        if UIApplication.shared.applicationState == .active { hub?.flushPending() }
        return true
    }

    /// 锁屏 / 小组件上的「做完，记一组」：在做组（或者连续记的）才算
    nonisolated static func lapOK(_ s: OfflineSession?) -> Bool { s.map { $0.setAt != nil || $0.isCont } ?? false }

    /// 能不能在后台开始：App 开着（计划是现在的）或者存的计划是今天的
    var startFresh: Bool { widget.isToday() || UIApplication.shared.applicationState == .active }

    /// 2.24：通知用的提示音提前做好（打开 App、改提示音时），锁屏 / 小组件上记一组时不用现做
    static func prepareSounds() { _ = alertSound() }

    /// 2.23：通知也用设置里选的提示音（系统只认放在 Library/Sounds 里的文件）。提示音关了、写不成：系统默认那一声
    static func alertSound() -> UNNotificationSound {
        let ft = FT.shared, s = ft.settings, fm = FileManager.default
        guard s.b("soundOn"), let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask).first else { return .default }
        let dir = lib.appendingPathComponent("Sounds", isDirectory: true), kind = "ft-done-"
        let name = kind + "\(s.s("sound"))-\(Int(s.d("volume")))-\(Int(s.d("soundRepeat"))).wav", file = dir.appendingPathComponent(name)
        if !fm.fileExists(atPath: file.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for old in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where old.hasPrefix(kind) || old.hasPrefix("ft-pre") { try? fm.removeItem(at: dir.appendingPathComponent(old)) }
            do { try ft.soundData().write(to: file, options: .atomic) } catch { return .default }
        }
        return UNNotificationSound(named: UNNotificationSoundName(name))
    }

    /// 2.28 照现在的训练状态排好通知；和上次排的一样就不动。App 开着也排着，到时候按 showing 决定弹不弹。
    /// 换了阶段（开始下一组、记了一组、暂停）：通知栏里旧的「休息够了」也清掉
    /// 2.51 声音设置变了：已经排好的提醒按新设置重排（以前要等下一组才换，换了声音时旧的声音文件已经删了、响成系统默认音）
    func resetAlerts() { planned = nil; alertStage = nil; syncAlerts() }
    func syncAlerts(now: Date = Date()) {
        defer { if UIApplication.shared.applicationState != .active { LockSound.shared.sync(active: false) } }
        let set = FT.shared.settings, last = session.map { $0.strength ? 0 : AlertPlan.lastSet(FT.shared.workouts, type: $0.type, before: $0.id) } ?? 0
        let items = AlertPlan.make(session, remind: set.b("lateWarn"), last: last, now: now)
        let stage = session.map { "\($0.id)|\($0.laps)|\($0.setAt ?? -1)|\($0.paused)" } ?? ""
        let moved = stage != alertStage
        if !moved, let old = planned, AlertPlan.same(old, items, now: now) { return }
        alertStage = stage; planned = items
        let c = UNUserNotificationCenter.current(), ids = Self.alertIds + Self.oldIds
        // 2.39 只删这次不再要的：删除是系统在后台慢慢做的，删了马上用同一个编号重排，新排的可能被一起删掉（锁屏时有时无）。同编号的直接盖掉旧的
        c.removePendingNotificationRequests(withIdentifiers: Self.stale(ids, items))
        if moved { c.removeDeliveredNotifications(withIdentifiers: ids) }
        for i in items { Self.post(i, now: now) }
    }
    /// 排一条通知（同编号的直接盖掉）。silent：App 自己放声音（LockSound），通知只弹不响
    static func post(_ i: AlertPlan.Item, silent: Bool = false, now: Date = Date()) {
        let ct = UNMutableNotificationContent()
        ct.title = i.title; ct.body = i.body; ct.threadIdentifier = "fittime-rest"
        if !silent { ct.sound = alertSound() }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "fittime-rest-\(i.key.rawValue)", content: ct,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(0.5, i.at.timeIntervalSince(now)), repeats: false)))
    }
    static func stale(_ ids: [String], _ items: [AlertPlan.Item]) -> [String] {
        let keep = Set(items.map { "fittime-rest-\($0.key.rawValue)" })
        return ids.filter { !keep.contains($0) }
    }
    private var alertStage: String?
    private(set) var planned: [AlertPlan.Item]?

    /// App 开着时通知怎么出：2.39 休息到点不弹（屏幕上就有倒计时，声音 App 自己放），只有「忘了」那两条弹横幅、让系统响。
    /// active = 正在前台用。正在锁屏、拉着通知中心时 App 自己不放声音（Hub.tick），这时要让系统弹、系统响，不然一点动静都没有
    static func showing(_ id: String, sound: Bool, quiet: Bool = false, active: Bool = true) -> UNNotificationPresentationOptions {
        guard !quiet, (active ? [AlertPlan.Key.late, .long] : AlertPlan.Key.allCases).contains(where: { id == "fittime-rest-\($0.rawValue)" }) else { return [] }
        return sound ? [.banner, .sound] : [.banner]
    }

    // MARK: 存给小组件：写进和小组件共用的文件夹（2.23 起小组件直接读，不再经服务器中转）

    /// 存好返回「共享文件写成了」（小组件直接读它，不用等服务器）
    @discardableResult
    private func save(reload: Bool = true) -> Bool {
        // 2.28 看起来没变就不存、不刷（省电）：一次 Siri / 锁屏操作以前会连着刷两三次一样的内容
        if let old = saved {
            var w = widget; w.at = old.at
            if let a = w.live, let b = old.live, a.near(b) { w.live = b }
            if w == old { return true }
        }
        widget.at = Date()
        defaults.set(try? JSONEncoder().encode(widget), forKey: "widget.cache")
        let live = widget.live != nil
        if live != shownLive { shownLive = live; switched = true }
        let ok = SharedStore.write(widget)
        if ok { saved = widget; saves += 1 }
        if ok && reload {
            WidgetCenter.shared.reloadAllTimelines()
            Self.reloadNext()
        }
        return ok
    }
    /// 2.31 离开 App 回桌面：刚开始 / 刚结束过训练就再叫小组件刷新一次。
    /// App 开着时叫的那次，系统对不在眼前的小组件常常先不画，划到那一页才看到它从旧画面换过来
    @discardableResult
    func left() -> Bool {
        guard switched else { return false }
        switched = false
        WidgetCenter.shared.reloadAllTimelines()
        return true
    }
    private var shownLive = false, switched = false
    private static func reloadNext() { if #available(iOS 18.0, *) { ControlCenter.shared.reloadControls(ofKind: "next") } }
    private var saved: WidgetData?
    private(set) var saves = 0 // 真的存了几次（测试用）
}
