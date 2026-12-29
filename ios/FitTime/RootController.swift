import UIKit
import SwiftUI

/// 底部原生标签栏（计时 / 记录 / 统计 / 设置），四个页面和所有弹窗都是原生的。
/// 2.19 起 App 里没有网页了：数据和规则在 FT（Core/），界面的内容由 Hub 给，弹窗按打开顺序一层层弹
final class RootController: UIViewController, UITabBarDelegate, UIAdaptivePresentationControllerDelegate {
    static let views = ["timer", "history", "stats", "settings"]

    let model: TimerModel
    let pages: PagesModel
    let nav: RootNav
    private let host: UIHostingController<TimerView>
    private let pagesHost: UIHostingController<PagesRoot>
    private let bar = UITabBar()
    /// 2.56 底栏浮起来（iOS 26 的样子，三个 App 一样，用户 2026-12-29 定）：手机上一条圆角条离开底边浮着
    /// （左右各 12、离底边「安全区 + 14」、高 62），半透明虚化、细边、淡阴影；记录页右边单独一个圆形主色「＋」（= 补录）。
    /// 平板（宽屏）还是贴底的整条
    let barWrap = UIView()
    private let barGlass = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    let addButton = UIButton(type: .system)
    static let fbarH: CGFloat = 62, fbarB: CGFloat = 14, fbarGap: CGFloat = 10
    private var floatCs: [NSLayoutConstraint] = [], flatCs: [NSLayoutConstraint] = []
    private var barRight: NSLayoutConstraint!
    /// 弹窗后面虚化的一层，盖住页面、底栏和「＋」
    private(set) lazy var blur = BackBlur(root: self)
    var floating: Bool { traitCollection.horizontalSizeClass != .regular }
    private let toastBar = ToastBar()
    /// 2.41：计时页的提示条放顶上（底部是「开始训练」，会被盖住），别的页在底部，和安卓一样
    private var toastTop: NSLayoutConstraint!, toastBottom: NSLayoutConstraint!
    private(set) var tabIndex = 0
    let nativeTabs = true
    /// 现在弹着的网页弹窗（翻译成原生的），按打开顺序
    private var shown: [(id: String, vc: UIViewController)] = []
    private var syncing = false
    private var syncSeq = 0
    /// 已经在 App 上答过 / 关掉的框（id → 内容）：网页那边真的关掉之前不再弹（不然确认框会弹两次）
    private var answered: [String: String] = [:]
    private func sig(_ d: MDialog) -> String { d.t + "|" + d.nodes.prefix(3).map(\.t).joined(separator: "|") }
    func markAnswered(_ d: MDialog) { answered[d.id] = sig(d) }
    /// 2.26：这个弹窗还要留着（「继续编辑」、保存没成功、又点开一次）：面板已经被拉下去了就重新弹出来
    func unanswer(_ id: String) { if answered.removeValue(forKey: id) != nil { syncDialogs() } }

    @MainActor init() {
        UserDefaults.standard.removeObject(forKey: "timer.web") // 2.6 起没有「一直用网页的」了
        let m = TimerModel()
        model = m
        host = UIHostingController(rootView: TimerView(m: m))
        let p = PagesModel(), n = RootNav()
        pagesHost = UIHostingController(rootView: PagesRoot(pages: p, nav: n))
        pages = p; nav = n
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }


    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        model.send = { [weak self] c in if c == .openPanel { self?.model.showPanel = true } else { Hub.shared.timer(c) } }
        model.act = { r, op, v in Hub.shared.mirror(r, op, v) }
        pages.act = { r, op, v in Hub.shared.mirror(r, op, v) }
        pages.page = { op, v in Hub.shared.page(op, v) }
        LiveActivity.onFail = { [weak self] m in
            guard let self = self else { return }
            let a = UIAlertController(title: "锁屏实时活动没开起来", message: m, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "好", style: .cancel))
            var top: UIViewController = self
            while let p = top.presentedViewController { top = p }
            top.present(a, animated: true)
        }
        for h in [host as UIViewController, pagesHost] {
            addChild(h); view.addSubview(h.view); h.didMove(toParent: self)
            h.view.backgroundColor = .clear
        }
        pagesHost.view.backgroundColor = .systemGroupedBackground
        view.addSubview(barWrap)
        barWrap.addSubview(barGlass); barWrap.addSubview(bar)
        bar.delegate = self
        let icons = ["timer", "list.bullet", "chart.bar", "gearshape"], titles = ["计时", "记录", "统计", "设置"]
        bar.items = (0..<4).map { UITabBarItem(title: titles[$0], image: UIImage(systemName: icons[$0]), tag: $0) }
        bar.selectedItem = bar.items?.first
        for v in [host.view!, pagesHost.view!, bar, barWrap, barGlass, addButton] { v.translatesAutoresizingMaskIntoConstraints = false }
        // 圆角条：玻璃底（圆角、裁边）+ 细边，阴影画在外面那层（不裁边）
        barGlass.layer.cornerRadius = Self.fbarH / 2; barGlass.layer.cornerCurve = .continuous; barGlass.clipsToBounds = true
        barGlass.layer.borderWidth = 0.5; barGlass.layer.borderColor = UIColor.separator.cgColor
        barWrap.layer.shadowColor = UIColor.black.cgColor; barWrap.layer.shadowOpacity = 0.12; barWrap.layer.shadowRadius = 14; barWrap.layer.shadowOffset = CGSize(width: 0, height: 8)
        let ap = UITabBarAppearance(); ap.configureWithTransparentBackground()
        bar.standardAppearance = ap; bar.scrollEdgeAppearance = ap
        // 右边的圆「＋」
        var cfg = UIButton.Configuration.filled(); cfg.cornerStyle = .capsule
        cfg.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold))
        addButton.configuration = cfg
        addButton.accessibilityLabel = "补录训练"
        addButton.layer.shadowColor = UIColor.black.cgColor; addButton.layer.shadowOpacity = 0.18; addButton.layer.shadowRadius = 12; addButton.layer.shadowOffset = CGSize(width: 0, height: 8)
        addButton.addAction(UIAction { [weak self] _ in self?.pages.page("new", nil) }, for: .touchUpInside)
        view.addSubview(addButton)
        var cs: [NSLayoutConstraint] = [
            barGlass.topAnchor.constraint(equalTo: barWrap.topAnchor), barGlass.bottomAnchor.constraint(equalTo: barWrap.bottomAnchor),
            barGlass.leadingAnchor.constraint(equalTo: barWrap.leadingAnchor), barGlass.trailingAnchor.constraint(equalTo: barWrap.trailingAnchor),
            bar.leadingAnchor.constraint(equalTo: barWrap.leadingAnchor, constant: 6), bar.trailingAnchor.constraint(equalTo: barWrap.trailingAnchor, constant: -6),
            addButton.widthAnchor.constraint(equalToConstant: Self.fbarH), addButton.heightAnchor.constraint(equalToConstant: Self.fbarH),
            addButton.centerYAnchor.constraint(equalTo: barWrap.centerYAnchor),
            addButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
        ]
        for h in [host.view!, pagesHost.view!] {
            cs += [h.topAnchor.constraint(equalTo: view.topAnchor), h.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                   h.trailingAnchor.constraint(equalTo: view.trailingAnchor), h.bottomAnchor.constraint(equalTo: view.bottomAnchor)]
        }
        NSLayoutConstraint.activate(cs)
        // 手机：浮着；内容一直铺到屏幕底（条后面能看到内容），底下用 additionalSafeAreaInsets 让出条的高度
        barRight = barWrap.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12)
        floatCs = [
            barWrap.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12), barRight,
            barWrap.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Self.fbarB),
            barWrap.heightAnchor.constraint(equalToConstant: Self.fbarH),
            bar.centerYAnchor.constraint(equalTo: barWrap.centerYAnchor), bar.heightAnchor.constraint(equalToConstant: 49),
        ]
        // 平板：贴底的整条（和以前一样）
        flatCs = [
            barWrap.leadingAnchor.constraint(equalTo: view.leadingAnchor), barWrap.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            barWrap.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            barWrap.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -49),
            bar.topAnchor.constraint(equalTo: barWrap.topAnchor), bar.bottomAnchor.constraint(equalTo: barWrap.bottomAnchor),
        ]
        layoutBar()
        blur.frame = view.bounds; blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(blur)

        // 网页的小提示（toast）：原生页上也看得到
        toastBar.translatesAutoresizingMaskIntoConstraints = false
        toastBar.alpha = 0
        toastBar.addTarget(self, action: #selector(toastTapped), for: .touchUpInside)
        view.addSubview(toastBar)
        NSLayoutConstraint.activate([
            toastBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastBar.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
        ])
        toastTop = toastBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)
        toastBottom = toastBar.bottomAnchor.constraint(equalTo: barWrap.topAnchor, constant: -16)
        refresh()
    }

    /// 手机浮着 / 平板贴底：换约束、换样子；「＋」只在手机的记录页
    func layoutBar() {
        let f = floating
        NSLayoutConstraint.deactivate(f ? flatCs : floatCs); NSLayoutConstraint.activate(f ? floatCs : flatCs)
        barGlass.layer.cornerRadius = f ? Self.fbarH / 2 : 0; barGlass.layer.borderWidth = f ? 0.5 : 0
        barWrap.layer.shadowOpacity = f ? 0.12 : 0
        if !f { let ap = UITabBarAppearance(); ap.configureWithDefaultBackground(); bar.standardAppearance = ap; bar.scrollEdgeAppearance = ap; barGlass.isHidden = true }
        else { let ap = UITabBarAppearance(); ap.configureWithTransparentBackground(); bar.standardAppearance = ap; bar.scrollEdgeAppearance = ap; barGlass.isHidden = false }
        let add = f && tabIndex == 1
        addButton.isHidden = !add
        barRight.constant = add ? -(12 + Self.fbarH + Self.fbarGap) : -12
        // 页面底下让出条的高度（条高 + 离底边 + 一点空），最后一张卡片能滚到条上面；平板贴底时内容本来就在条上面
        let inset: CGFloat = f ? Self.fbarH + Self.fbarB + 8 : 49
        for h in [host, pagesHost] as [UIViewController] where h.additionalSafeAreaInsets.bottom != inset { h.additionalSafeAreaInsets.bottom = inset }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.horizontalSizeClass != traitCollection.horizontalSizeClass { layoutBar() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let w = view.window, !(w.gestureRecognizers ?? []).contains(where: { $0 is KeyboardTap }) {
            let g = KeyboardTap(target: w, action: #selector(UIView.endEditing(_:)))
            g.cancelsTouchesInView = false; g.delegate = KeyboardTap.gate
            w.addGestureRecognizer(g)
        }
        syncDialogs()
    }

    /// 训练状态变了
    @MainActor func update(session: OfflineSession?, info: TimerInfo?, plan: [PlanItem]) {
        model.session = session
        if let i = info { model.info = i }
        model.plan = plan
        refresh()
    }

    /// 计时标签上显示计时页吗（别的标签显示记录 / 统计 / 设置）
    var showsNative: Bool { tabIndex == 0 }
    var pagesNative: Bool { tabIndex != 0 }
    let covering = true

    func refresh() {
        guard isViewLoaded else { return }
        host.view.isHidden = !showsNative
        pagesHost.view.isHidden = !pagesNative
        if toastBar.superview === view { toastTop.isActive = tabIndex == 0; toastBottom.isActive = tabIndex != 0 }
        layoutBar()
        if nav.tab != tabIndex { nav.tab = tabIndex }
        syncDialogs()
    }

    func select(_ i: Int) {
        tabIndex = i; bar.selectedItem = bar.items?[i]
        if i != 0 { Hub.shared.refreshPages() }
        refresh()
    }

    func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
        if item.tag == 3 && tabIndex == 3 { pages.setPath = [] }                      // 再点一下设置：回一级
        select(item.tag)
    }

    /// 换到某一页（比如「去登录」→ 设置里的云端同步）
    func go(_ v: String, sec: String) {
        guard let i = Self.views.firstIndex(of: v) else { return }
        if i != tabIndex { model.closeSheets += 1 }
        if i == 3 { pages.setPath = sec.isEmpty ? [] : [sec] }
        select(i)
    }

    /// follow = 设置里选的是「跟随系统」：不锁深浅色（锁了的话网页问到的「系统是深色还是浅色」就是锁的那个，
    /// 从深色切回跟随系统会一直切不回来，手机自己变深浅色也不跟；2.9 以前只有重开 App 才对）
    func setLight(_ light: Bool, follow: Bool = false) {
        let style = Self.style(light: light, follow: follow)
        overrideUserInterfaceStyle = style
        view.window?.overrideUserInterfaceStyle = style // 弹出来的面板、提示框也跟着
    }

    static func style(light: Bool, follow: Bool) -> UIUserInterfaceStyle { follow ? .unspecified : light ? .light : .dark }

    // MARK: 网页的弹窗 → 原生的面板 / 提示框（按打开顺序一层盖一层；网页关了这边也关）

    private var waiting = false // 正在等一个弹 / 收的动画结束

    private var topController: UIViewController {
        var c: UIViewController = self
        while let p = c.presentedViewController, !p.isBeingDismissed { c = p }
        return c
    }

    func syncDialogs() {
        // 有没保存的改动：往下拉不直接关（系统会叫 presentationControllerDidAttemptToDismiss，再问保存不保存）
        for s in shown { s.vc.isModalInPresentation = pages.dialog(s.id)?.dirty ?? false }
        guard !syncing, isViewLoaded, view.window != nil else { return }
        // 有框正在弹出 / 收起（比如提示框点了按钮自己在收）：这时再弹 / 关会被系统忽略，面板就留着不关、过一会才跳。等它动完再做
        var c: UIViewController? = self
        while let v = c {
            if v.isBeingPresented || v.isBeingDismissed || (v !== self && v.transitionCoordinator != nil) {
                // 2.22 等它动完马上接着做（以前每 0.08 秒看一次：提示框收完、下面的面板要顿一下才往下收）
                if let tc = v.transitionCoordinator, !waiting {
                    waiting = true
                    tc.animate(alongsideTransition: nil) { [weak self] _ in DispatchQueue.main.async { self?.waiting = false; self?.syncDialogs() } }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in // 万一回调没来，1 秒后照常再看
                        guard let self = self, self.waiting else { return }
                        self.waiting = false; self.syncDialogs()
                    }
                } else if !waiting {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.syncDialogs() }
                }
                return
            }
            c = v.presentedViewController
        }
        let all = covering ? pages.dialogs : []
        answered = answered.filter { k, v in all.contains { $0.id == k && sig($0) == v } }
        let want = all.filter { answered[$0.id] != sig($0) }
        var keep = 0
        while keep < shown.count, keep < want.count, shown[keep].id == want[keep].id, shown[keep].vc.presentingViewController != nil { keep += 1 }
        if keep < shown.count {
            let vc = shown[keep].vc
            shown.removeSubrange(keep...)
            if let p = vc.presentingViewController, !vc.isBeingDismissed {
                syncing = true; unstick()
                p.dismiss(animated: true) { [weak self] in self?.syncing = false; self?.syncDialogs() }
                return
            }
        }
        guard shown.count < want.count else { return }
        let d = want[shown.count]
        let vc = d.ask ? alert(d) : sheet(d)
        shown.append((d.id, vc))
        syncing = true; unstick(); blur.start()
        topController.present(vc, animated: true) { [weak self] in self?.syncing = false; self?.syncDialogs() }
    }

    /// 弹 / 关的完成回调万一没来（系统忽略了这次），1 秒后放开，不让后面的框一直卡着
    private func unstick() {
        syncSeq &+= 1
        let n = syncSeq
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self = self, self.syncing, self.syncSeq == n else { return }
            self.syncing = false; self.syncDialogs()
        }
    }

    private func sheet(_ d: MDialog) -> UIViewController {
        // 高度（2.18）：训练中半屏；没开始按内容高度（MirrorSheet 里的 SheetFitter 定）。以前按行数猜（6 行以内半屏），常常切掉一截
        let vc = UIHostingController(rootView: MirrorSheet(pages: pages, id: d.id, timer: model))
        vc.modalPresentationStyle = .pageSheet
        if let s = vc.sheetPresentationController {
            // 2.22 统一：没开始训练都满屏（和记录页一样，后面的页面往后缩）；训练中先半屏、看得到计时
            s.detents = model.session?.started == true ? [.medium(), .large()] : [.large()]
            s.prefersGrabberVisible = true
        }
        vc.presentationController?.delegate = self
        return vc
    }

    /// 确认框、输入一句话、几个选一个（网页的 ask）：系统提示框
    private func alert(_ d: MDialog) -> UIViewController {
        var msg: [String] = [], field: MCtl?, buttons: [MCtl] = []
        for n in d.nodes {
            switch n.k {
            case "p": msg.append(n.t)
            case "row":
                if let c = n.c {
                    if c.c == "txt" { field = c }
                    else if c.c == "chips" || c.c == "seg" { buttons += c.opts.map { var b = MCtl(c: "btn", r: $0.r, t: $0.t); b.st = "g"; return b } }
                    else if c.c == "btn" { buttons.append(c) }
                }
            case "btn": if let c = n.c { buttons.append(c) }
            case "line": buttons += n.parts.filter { $0.c == "btn" }
            default: break
            }
        }
        let a = UIAlertController(title: d.t, message: msg.isEmpty ? nil : msg.joined(separator: "\n"), preferredStyle: .alert)
        if let f = field { a.addTextField { t in t.text = f.v; t.placeholder = f.ph } }
        // 取消：叫「取消」的按钮；没有的话，有主要按钮时排在前面的普通按钮（「再练一会」）
        let cancelIdx = buttons.firstIndex { $0.t == "取消" } ?? (buttons.contains { $0.st == "p" || $0.st == "d" } ? buttons.firstIndex { $0.st == "g" } : nil)
        for (i, b) in buttons.enumerated() {
            let style: UIAlertAction.Style = i == cancelIdx ? .cancel : b.st == "d" ? .destructive : .default
            a.addAction(UIAlertAction(title: b.t, style: style) { [weak self, weak a] _ in
                self?.markAnswered(d)
                if let f = field { self?.pages.act(f.r, "input", a?.textFields?.first?.text ?? "") }
                self?.pages.act(b.r, "click", nil)
            })
        }
        if buttons.isEmpty { a.addAction(UIAlertAction(title: "好", style: .cancel) { [weak self] _ in self?.markAnswered(d); self?.pages.act(d.r, "close", nil) }) }
        if let p = buttons.firstIndex(where: { $0.st == "p" || $0.st == "d" }) { a.preferredAction = a.actions[p] }
        return a
    }

    /// 2.20：有改动时往下拉 → 不关，交给 Hub 问「保存 / 不保存 / 继续编辑」
    func presentationControllerDidAttemptToDismiss(_ pc: UIPresentationController) {
        guard let s = shown.first(where: { $0.vc === pc.presentedViewController }), let d = pages.dialog(s.id) else { return }
        pages.act(d.r, "close", nil)
    }

    /// 下拉关掉了面板：告诉网页关掉那个弹窗（网页不让关的会再弹出来）
    func presentationControllerDidDismiss(_ pc: UIPresentationController) {
        guard let i = shown.firstIndex(where: { $0.vc === pc.presentedViewController }) else { return }
        let id = shown[i].id
        shown.removeSubrange(i...)
        if let d = pages.dialog(id) { markAnswered(d); pages.act(d.r, "close", nil) }
        syncDialogs()
    }

    // MARK: 小提示、导出文件

    private var toastHide: DispatchWorkItem?
    private var toastAct: (() -> Void)?
    /// 2.20：带一个动作的提示条（「已跳过『拉』… 撤销」）：点提示条就做，5 秒后消失
    func toast(_ s: String, action: (t: String, run: () -> Void)?) {
        toast(s, act: action?.t, keep: action == nil ? 2.4 : 5)
        toastAct = action?.run
    }
    @objc private func toastTapped() {
        guard let a = toastAct else { return }
        toastAct = nil; toastBar.isUserInteractionEnabled = false; toastBar.alpha = 0; a()
    }
    func toast(_ s: String) { toast(s, act: nil, keep: 2.4) }
    /// 2.47 Siri 的回复长一些，多停一会
    func toast(_ s: String, keep: Double) { toast(s, act: nil, keep: keep) }
    private func toast(_ s: String, act: String?, keep: Double) {
        guard covering, !s.isEmpty else { return }
        toastAct = nil
        toastBar.set(s, act: act)
        seatToast()
        UIView.animate(withDuration: 0.2) { self.toastBar.alpha = 1 }
        toastHide?.cancel()
        let w = DispatchWorkItem { [weak self] in UIView.animate(withDuration: 0.3) { self?.toastBar.alpha = 0 } }
        toastHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + keep, execute: w)
    }

    /// 2.51 提示条挂在最上面那层：弹窗开着时挂到弹窗上（贴弹窗顶），以前挂在主界面上被弹窗整个盖住，弹窗里的提示、撤销都看不到
    private func seatToast() {
        var top: UIViewController = self
        while let p = top.presentedViewController, !p.isBeingDismissed, !(p is UIAlertController) { top = p }
        let host: UIView = top === self ? view : top.view
        if toastBar.superview !== host {
            toastBar.removeFromSuperview(); host.addSubview(toastBar)
            NSLayoutConstraint.activate([
                toastBar.centerXAnchor.constraint(equalTo: host.centerXAnchor),
                toastBar.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -48),
            ])
            if host === view {
                toastTop = toastBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)
                toastBottom = toastBar.bottomAnchor.constraint(equalTo: barWrap.topAnchor, constant: -16)
                toastTop.isActive = tabIndex == 0; toastBottom.isActive = tabIndex != 0
            } else {
                toastBar.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor, constant: 8).isActive = true
            }
        }
        host.bringSubviewToFront(toastBar)
    }

    /// 在最上面弹一个（提示框等）
    func present(top vc: UIViewController) { blur.start(); topController.present(vc, animated: true) }

    func share(name: String, text: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { return }
        let a = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        topController.present(a, animated: true)
    }
}

/// 小提示条：深浅跟背景一致（浅色时浅蓝底黑字，深色时深蓝底白字，和网页 1.37.5 一样）；带动作的右边一个有底色的按钮，点整条都算
final class ToastBar: UIControl {
    static let tint = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0x10 / 255, green: 0x29 / 255, blue: 0x4A / 255, alpha: 1) : UIColor(red: 0xE1 / 255, green: 0xEF / 255, blue: 1, alpha: 1) }
    static let actColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0x40 / 255, green: 0x9C / 255, blue: 1, alpha: 1) : UIColor(red: 0, green: 0x62 / 255, blue: 0xCC / 255, alpha: 1) }
    static let actBack = UIColor { $0.userInterfaceStyle == .dark ? .secondarySystemBackground : .systemBackground }
    let label = UILabel(), act = PaddedLabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Self.tint
        layer.cornerRadius = 14
        layer.shadowColor = UIColor.black.cgColor; layer.shadowOpacity = 0.18; layer.shadowRadius = 12; layer.shadowOffset = CGSize(width: 0, height: 6)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .label
        label.numberOfLines = 0
        label.textAlignment = .center
        act.inset = UIEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        act.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        act.textColor = Self.actColor
        act.backgroundColor = Self.actBack
        act.layer.cornerRadius = 8; act.layer.masksToBounds = true
        act.setContentCompressionResistancePriority(.required, for: .horizontal)
        act.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, act])
        row.spacing = 12; row.alignment = .center; row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
        ])
        isAccessibilityElement = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ s: String, act t: String?) {
        label.text = s; act.text = t; act.isHidden = t == nil
        isUserInteractionEnabled = t != nil
        accessibilityLabel = t.map { "\(s)，\($0)" } ?? s
        accessibilityTraits = t == nil ? .staticText : .button
    }
}

/// 有内边距的标签（小提示的按钮用）
final class PaddedLabel: UILabel {
    var inset = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + inset.left + inset.right, height: s.height + inset.top + inset.bottom)
    }
}


/// 点任何地方都收键盘（整个窗口，面板里也算）：点在输入框上不算；不挡按钮本身的点击
final class KeyboardTap: UITapGestureRecognizer {
    static let gate = Gate()
    final class Gate: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive t: UITouch) -> Bool {
            var v = t.view
            while let x = v { if x is UITextField || x is UITextView { return false }; v = x.superview }
            // 2.26：点在数字框的空白处（单位、两边）也算点在输入框上。以前这里收键盘、框又同时要开始输入，两边抢，键盘收了或者点了没反应
            if FieldArea.hit({ t.location(in: $0) }, t.window) { return false }
            return ((g.view as? UIWindow) ?? g.view?.window)?.findFirstResponder != nil
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
}

/// 放在数字框的 .background 里：记住整个框在哪（SwiftUI 的框不是 UITextField，只有中间的数字是）
struct FieldArea: UIViewRepresentable {
    private static let all = NSHashTable<UIView>.weakObjects()
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear; Self.all.add(v); return v }
    func updateUIView(_ v: UIView, context: Context) {}
    /// 点在哪个框里（盖在别的面板下面的不算）
    static func hit(_ at: (UIView) -> CGPoint, _ w: UIWindow?) -> Bool {
        guard let w = w else { return false }
        return all.allObjects.contains { v in
            guard v.window === w, v.bounds.contains(at(v)) else { return false }
            var r: UIResponder? = v
            while let x = r { if let vc = x as? UIViewController { return vc.presentedViewController == nil }; r = x.next }
            return true
        }
    }
}

private extension UIView {
    var findFirstResponder: UIView? {
        if isFirstResponder { return self }
        for v in subviews { if let r = v.findFirstResponder { return r } }
        return nil
    }
}
