import UIKit
import UserNotifications
import WidgetKit

/// App 里只有一份的状态：给小组件的数据、不打开 App 也能点按钮用的训练状态（网页给的）、
/// 锁屏 / 小组件上点过还没交给网页的操作、休息提醒。按钮的意图（LiveActivityIntent）在 App 进程里调 run
@MainActor
final class AppState {
    static let shared = AppState()
    static let alertIds = (0..<Native.maxAlerts).map { "fittime-rest-\($0)" }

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
            if var l = widget.live { l.ok = session?.started == true ? session?.okActs : nil; widget.live = l }
        }
        save()
        hub?.root?.update(session: session, info: TimerInfo.from(d["t"]), plan: widget.items)
    }

    func pageLive(_ v: Any?) {
        guard pending.isEmpty else { return }
        var s = FitTimeAttributes.ContentState.from(v)
        if s != nil { s?.ok = session?.started == true ? session?.okActs : nil }
        LiveActivity.apply(s)
        widget.live = s; save()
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

    private var lastLap = Date.distantPast

    @discardableResult
    func tap(_ a: SessionAct) -> Bool {
        if case .lap = a, Date().timeIntervalSince(lastLap) < 1 { return false } // 1 秒内连点两次「记一组」只算一次
        guard var s = session, var p = s.apply(a) else { return false }
        if case .lap = a { lastLap = Date(); widget.countLap(p.ex) }
        p.q = true
        session = s
        pending = PendingAct.queue(pending, add: p, sending: sending)
        persist()
        let live = s.live()
        widget.live = live; widget.startOK = false
        LiveActivity.apply(live)
        save(upload: false)
        hub?.root?.update(session: s, info: nil, plan: widget.items)
        hub?.flushPending()
        return true
    }

    // MARK: 锁屏 / 小组件 / 通知上的按钮：照网页给的「接下来每一组」自己往下走

    func run(_ act: String) async -> Bool {
        // 控制中心 / 操作按钮的 next：做现在该做的那一步
        guard let a = act == "next" ? session?.nextAct : SessionAct(act) else { return false }
        return await run(a)
    }

    /// 2.23：Siri 还能多休息、加减重量次数、换动作
    func run(_ a: SessionAct) async -> Bool {
        guard var s = session, let p = s.apply(a) else { return false }
        session = s; pending.append(p); persist()
        if case .lap = a { widget.countLap(p.ex) }
        let live = s.live()
        widget.live = live; widget.startOK = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // 先把本机能改的都改了马上刷新（小组件、锁屏一起），按钮立刻有反应；
        // 传服务器放后面：小组件能读共享文件时不用等它（以前要等上传完才算点完，最多 10 秒，期间再点就没反应）
        let local = save(upload: false)
        restAlert(live)
        async let la: Void = LiveActivity.set(live)
        if local { upload() } else { await uploadNow() }
        await la
        if UIApplication.shared.applicationState == .active { hub?.flushPending() }
        return true
    }

    /// 2.23：通知也用设置里选的提示音（系统只认放在 Library/Sounds 里的文件）。提示音关了、写不成：系统默认那一声
    static func alertSound(pre: Bool) -> UNNotificationSound {
        let ft = FT.shared, s = ft.settings, fm = FileManager.default
        guard s.b("soundOn"), let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask).first else { return .default }
        let dir = lib.appendingPathComponent("Sounds", isDirectory: true), kind = pre ? "ft-pre-" : "ft-done-"
        let name = kind + "\(s.s("sound"))-\(Int(s.d("volume")))-\(Int(s.d("soundRepeat"))).wav", file = dir.appendingPathComponent(name)
        if !fm.fileExists(atPath: file.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for old in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where old.hasPrefix(kind) { try? fm.removeItem(at: dir.appendingPathComponent(old)) }
            do { try ft.soundData(pre: pre).write(to: file, options: .atomic) } catch { return .default }
        }
        return UNNotificationSound(named: UNNotificationSoundName(name))
    }

    /// 锁屏上记了一组：原来排的提醒（按点之前算的）不要了，休息到点响一次；点这条通知直接开始下一组
    private func restAlert(_ s: FitTimeAttributes.ContentState?) {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: Self.alertIds)
        guard let s = s, s.phase == "rest", let e = s.restEnd, e.timeIntervalSinceNow > 1 else { return }
        let ct = UNMutableNotificationContent()
        ct.title = "休息够了"
        ct.body = "开始第 \(s.setNo) 组" + (s.ex.isEmpty ? "" : "：\(s.ex)") + (s.tgt.map { " \($0)" } ?? "")
        ct.sound = Self.alertSound(pre: false); ct.interruptionLevel = .timeSensitive
        ct.threadIdentifier = "fittime-rest"
        ct.userInfo = ["act": "setstart"]
        c.add(UNNotificationRequest(identifier: Self.alertIds[0], content: ct,
                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: e.timeIntervalSinceNow, repeats: false)))
    }

    /// 网页给的提醒（切后台时）排成本机通知；空的 = 全取消
    func schedule(_ alerts: [RestAlert]) {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: Self.alertIds)
        if alerts.isEmpty { c.removeDeliveredNotifications(withIdentifiers: Self.alertIds); return }
        for (i, a) in alerts.enumerated() {
            let ct = UNMutableNotificationContent()
            ct.title = a.title
            ct.body = a.body
            ct.sound = Self.alertSound(pre: alerts.count > 1 && i == 0); ct.interruptionLevel = .timeSensitive
            ct.threadIdentifier = "fittime-rest"
            if i == alerts.count - 1 { ct.userInfo = ["act": "setstart"] } // 点「休息够了」这条：直接开始下一组
            let tr = UNTimeIntervalNotificationTrigger(timeInterval: max(1, Double(a.inMs) / 1000), repeats: false)
            c.add(UNNotificationRequest(identifier: Self.alertIds[i], content: ct, trigger: tr))
        }
    }

    // MARK: 存给小组件：共享文件（能用的话）+ 服务器中转

    private var uploading = false, uploadAgain = false

    /// 存好返回「共享文件写成了」（小组件直接读它，不用等服务器）
    @discardableResult
    private func save(upload: Bool = true) -> Bool {
        widget.at = Date()
        defaults.set(try? JSONEncoder().encode(widget), forKey: "widget.cache")
        let ok = SharedStore.write(widget)
        if ok { WidgetCenter.shared.reloadAllTimelines() }
        if upload { self.upload() }
        return ok
    }

    /// 一次只传一份，传的时候又变了就传完再传最新的
    private func upload() {
        if uploading { uploadAgain = true; return }
        uploading = true; uploadAgain = false
        // App 在后台被按钮叫起来时：多要一点时间把这次传完，不会传一半就被挂起
        let bg = UIApplication.shared.beginBackgroundTask(withName: "fittime-upload")
        SharedStore.upload(widget, server: Native.server) { ok in
            Task { @MainActor in
                if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
                self.uploading = false
                if ok { WidgetCenter.shared.reloadAllTimelines() }
                if self.uploadAgain { self.upload() }
            }
        }
    }

    /// 按钮按下后：等传完再让小组件刷新（小组件从服务器取）
    private func uploadNow() async {
        let w = widget
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SharedStore.upload(w, server: Native.server) { c.resume(returning: $0) }
        }
        if ok { WidgetCenter.shared.reloadAllTimelines() }
    }
}
