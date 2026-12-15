import UIKit
import SwiftUI

/// 底部原生标签栏（计时 / 记录 / 统计 / 设置）。
/// App 1.7：计时是原生页（TimerView），别的三个是同一个网页切到那一页。
/// App 1.8（网页给原生页的数据，web/native.js）：四个页面都是原生的，网页的弹窗也翻译成原生的面板 / 提示框，网页在后面照常跑、不露面。
/// App 2.0：「一起练」、只在看别的设备、日常记今天休息也是原生的，计划面板、房间卡片也翻译过来（网页太老时这几种还是让给网页的计时页）。
/// 网页太老（没有 ftNativeTabs）就整页都是网页，和 1.6 一样
final class RootController: UIViewController, UITabBarDelegate, UIAdaptivePresentationControllerDelegate {
    static let views = ["timer", "history", "stats", "settings"]

    let web: UIViewController
    let model: TimerModel
    let pages: PagesModel
    let nav: RootNav
    private let host: UIHostingController<TimerView>
    private let pagesHost: UIHostingController<PagesRoot>
    private let bar = UITabBar()
    private let toastLabel = PaddedLabel()
    private var webBottom: NSLayoutConstraint!
    private var webToBar: NSLayoutConstraint!
    private(set) var tabIndex = 0
    private(set) var nativeTabs = false
    /// 点了「还没做成原生的」：计时标签先显示网页的计时页，再点一下计时标签回原生
    private var webTimer = false
    /// 菜单里选了「一直用网页的计时页」（点两下底部「计时」换回来）
    private(set) var alwaysWeb = UserDefaults.standard.bool(forKey: "timer.web")
    /// 现在弹着的网页弹窗（翻译成原生的），按打开顺序
    private var shown: [(id: String, vc: UIViewController)] = []
    private var syncing = false
    private var syncSeq = 0
    /// 已经在 App 上答过 / 关掉的框（id → 内容）：网页那边真的关掉之前不再弹（不然确认框会弹两次）
    private var answered: [String: String] = [:]
    private func sig(_ d: MDialog) -> String { d.t + "|" + d.nodes.prefix(3).map(\.t).joined(separator: "|") }
    func markAnswered(_ d: MDialog) { answered[d.id] = sig(d) }

    @MainActor init(web: UIViewController) {
        self.web = web
        let m = TimerModel()
        model = m
        host = UIHostingController(rootView: TimerView(m: m))
        let p = PagesModel(), n = RootNav()
        pagesHost = UIHostingController(rootView: PagesRoot(pages: p, nav: n))
        pages = p; nav = n
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var childForStatusBarStyle: UIViewController? { web }

    private var wvc: WebViewController? { web as? WebViewController }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        model.send = { [weak self] c in if c == .openPanel { self?.model.showPanel = true } else { self?.wvc?.timer(c) } }
        model.act = { [weak self] r, op, v in self?.wvc?.mirror(r, op, v) }
        pages.act = { [weak self] r, op, v in self?.wvc?.mirror(r, op, v) }
        pages.page = { [weak self] op, v in self?.wvc?.page(op, v) }
        LiveActivity.onFail = { [weak self] m in
            guard let self = self else { return }
            let a = UIAlertController(title: "锁屏实时活动没开起来", message: m, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "好", style: .cancel))
            var top: UIViewController = self
            while let p = top.presentedViewController { top = p }
            top.present(a, animated: true)
        }
        addChild(web); view.addSubview(web.view); web.didMove(toParent: self)
        for h in [host as UIViewController, pagesHost] {
            addChild(h); view.addSubview(h.view); h.didMove(toParent: self)
            h.view.backgroundColor = .clear
        }
        pagesHost.view.backgroundColor = .systemGroupedBackground
        view.addSubview(bar)
        bar.delegate = self
        let icons = ["timer", "list.bullet", "chart.bar", "gearshape"], titles = ["计时", "记录", "统计", "设置"]
        bar.items = (0..<4).map { UITabBarItem(title: titles[$0], image: UIImage(systemName: icons[$0]), tag: $0) }
        bar.selectedItem = bar.items?.first
        for v in [web.view!, host.view!, pagesHost.view!, bar] { v.translatesAutoresizingMaskIntoConstraints = false }
        webBottom = web.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        webToBar = web.view.bottomAnchor.constraint(equalTo: bar.topAnchor)
        var cs: [NSLayoutConstraint] = [
            web.view.topAnchor.constraint(equalTo: view.topAnchor),
            web.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webBottom,
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -49),
        ]
        for h in [host.view!, pagesHost.view!] {
            cs += [h.topAnchor.constraint(equalTo: view.topAnchor), h.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                   h.trailingAnchor.constraint(equalTo: view.trailingAnchor), h.bottomAnchor.constraint(equalTo: bar.topAnchor)]
        }
        NSLayoutConstraint.activate(cs)

        // 网页的小提示（toast）：原生页上也看得到
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = .preferredFont(forTextStyle: .subheadline)
        toastLabel.textColor = .label
        toastLabel.numberOfLines = 0
        toastLabel.textAlignment = .center
        toastLabel.backgroundColor = .secondarySystemBackground
        toastLabel.layer.cornerRadius = 14
        toastLabel.layer.masksToBounds = true
        toastLabel.alpha = 0
        view.addSubview(toastLabel)
        NSLayoutConstraint.activate([
            toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            toastLabel.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -16),
        ])
        refresh()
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

    /// 网页加载好了：支持原生标签栏就打开（网页藏起自己的标签栏）
    func setNativeTabs(_ on: Bool) {
        nativeTabs = on
        if isViewLoaded { refresh() }
    }

    /// 网页自己换了页（比如结束面板保存后回计时）：标签栏跟着选
    func webShowed(_ v: String) {
        guard let i = Self.views.firstIndex(of: v), i != tabIndex else { return }
        select(i, tellWeb: false)
    }

    /// 网页给的训练状态变了
    @MainActor func update(session: OfflineSession?, info: TimerInfo?, plan: [PlanItem]) {
        model.session = session
        if let i = info { model.info = i }
        model.plan = plan
        if session == nil || session?.started == false { webTimer = false }
        refresh()
    }

    /// 计时标签上显示原生页吗
    var showsNative: Bool {
        guard nativeTabs, tabIndex == 0, !webTimer, !alwaysWeb else { return false }
        guard model.info.all || (!model.info.room && !model.info.viewing) else { return false }
        return model.session != nil || pages.ready // 1.8：结束面板填着、日常记今天休息时也是原生页（面板盖在上面）
    }

    /// 网页发来的翻译：设置、弹窗；App 2.0 起还有计时页上的计划面板、一起练的卡片
    @MainActor func setMirror(_ v: Any?) {
        pages.setMirror(v)
        let tp = J(J(v).d["tp"])
        let list = { (k: String) -> [MNode]? in tp.d[k] is [Any] ? MNode.list(tp.a(k)) : nil }
        let p = list("panel"), r = list("room")
        if p != model.panel { model.panel = p }
        if r != model.room { model.room = r }
        syncDialogs()
    }

    /// 记录 / 统计 / 设置显示原生页吗
    var pagesNative: Bool { nativeTabs && tabIndex != 0 && pages.ready }

    /// 网页现在整个被原生页盖着（网页的弹窗要翻译成原生的弹出来）
    var covering: Bool { showsNative || pagesNative }

    func refresh() {
        guard isViewLoaded else { return }
        bar.isHidden = !nativeTabs
        if nativeTabs { webBottom.isActive = false; webToBar.isActive = true } else { webToBar.isActive = false; webBottom.isActive = true }
        host.view.isHidden = !showsNative
        pagesHost.view.isHidden = !pagesNative
        if nav.tab != tabIndex { nav.tab = tabIndex }
        syncDialogs()
    }

    private func select(_ i: Int, tellWeb: Bool) {
        tabIndex = i; bar.selectedItem = bar.items?[i]
        if tellWeb { wvc?.show(Self.views[i]) }
        if i != 0 { wvc?.refreshPages() }
        refresh()
    }

    func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
        if item.tag == 0 && tabIndex == 0 { webTimer = false; setAlwaysWeb(false) } // 再点一下计时：回原生
        if item.tag == 3 && tabIndex == 3 { pages.setPath = [] }                      // 再点一下设置：回一级
        select(item.tag, tellWeb: true)
    }

    /// 网页让换到某一页（比如「去登录」→ 设置里的云端同步）
    func go(_ v: String, sec: String) {
        guard let i = Self.views.firstIndex(of: v) else { return }
        if i == 3 { pages.setPath = sec.isEmpty ? [] : [sec] }
        select(i, tellWeb: true)
    }

    /// 计时页上「还没做成原生的」：打开网页的计时页
    func openWebTimer() {
        webTimer = true; tabIndex = 0; bar.selectedItem = bar.items?.first
        wvc?.show("timer")
        refresh()
    }

    func setAlwaysWeb(_ on: Bool) {
        alwaysWeb = on; UserDefaults.standard.set(on, forKey: "timer.web")
        if on { wvc?.show("timer") }
        refresh()
    }

    func setLight(_ light: Bool) {
        overrideUserInterfaceStyle = light ? .light : .dark
        view.window?.overrideUserInterfaceStyle = light ? .light : .dark // 弹出来的面板、提示框也跟着
    }

    // MARK: 网页的弹窗 → 原生的面板 / 提示框（按打开顺序一层盖一层；网页关了这边也关）

    private var topController: UIViewController {
        var c: UIViewController = self
        while let p = c.presentedViewController, !p.isBeingDismissed { c = p }
        return c
    }

    func syncDialogs() {
        guard !syncing, isViewLoaded, view.window != nil else { return }
        // 有框正在弹出 / 收起（比如提示框点了按钮自己在收）：这时再弹 / 关会被系统忽略，面板就留着不关、过一会才跳。等它动完再做
        var c: UIViewController? = self
        while let v = c {
            if v.isBeingPresented || v.isBeingDismissed || (v !== self && v.transitionCoordinator != nil) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.syncDialogs() }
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
        syncing = true; unstick()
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
        let vc = UIHostingController(rootView: MirrorSheet(pages: pages, id: d.id))
        vc.modalPresentationStyle = .pageSheet
        if let s = vc.sheetPresentationController {
            s.detents = d.nodes.count <= 6 ? [.medium(), .large()] : [.large()]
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
    func toast(_ s: String) {
        guard covering, !s.isEmpty else { return }
        toastLabel.text = s
        view.bringSubviewToFront(toastLabel)
        UIView.animate(withDuration: 0.2) { self.toastLabel.alpha = 1 }
        toastHide?.cancel()
        let w = DispatchWorkItem { [weak self] in UIView.animate(withDuration: 0.3) { self?.toastLabel.alpha = 0 } }
        toastHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: w)
    }

    func share(name: String, text: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { return }
        let a = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        topController.present(a, animated: true)
    }
}

/// 有内边距的标签（小提示用）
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
            return ((g.view as? UIWindow) ?? g.view?.window)?.findFirstResponder != nil
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
}

private extension UIView {
    var findFirstResponder: UIView? {
        if isFirstResponder { return self }
        for v in subviews { if let r = v.findFirstResponder { return r } }
        return nil
    }
}
