import UIKit

/// 2.56 弹窗后面虚化（三个 App 一样，用户 2026-12-29 定）：变暗由系统的弹窗管，这里只加一层轻轻的虚化，表示「点后面就关」。
/// 跟着弹窗的位置走：弹上来慢慢变虚，往下拉慢慢变清楚；开了「降低透明度」或「增强对比度」不虚化
final class BackBlur: UIView {
    /// 系统的模糊没法直接给半径：.regular 的动画停在这一截，大约是网页的 6px
    static let light: CGFloat = 0.22
    private let fx = UIVisualEffectView(effect: nil)
    private var anim: UIViewPropertyAnimator?
    private var link: CADisplayLink?
    private var idle: CFTimeInterval = 0
    /// 现在有多虚：0 清楚，1 全虚
    private(set) var amount: CGFloat = 0
    weak var root: UIViewController?

    init(root: UIViewController) {
        self.root = root
        super.init(frame: .zero)
        isUserInteractionEnabled = false; isHidden = true; accessibilityElementsHidden = true
        fx.autoresizingMask = [.flexibleWidth, .flexibleHeight]; addSubview(fx)
        NotificationCenter.default.addObserver(self, selector: #selector(back), name: UIApplication.willEnterForegroundNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { link?.invalidate(); let a = anim; MainActor.assumeIsolated { a?.stopAnimation(true) } } // 停着的动画不收掉就释放会闪退

    static var allowed: Bool { !UIAccessibility.isReduceTransparencyEnabled && !UIAccessibility.isDarkerSystemColorsEnabled }

    /// 弹窗顶边在 top、屏幕高 height 时有多虚：露出来不到 45% 时按比例变清楚（半屏、全屏停着时都是全虚）
    static func progress(top: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0 else { return 0 }
        return min(1, max(0, (height - top) / (height * 0.45)))
    }

    /// 要弹窗了：开始跟着它，关完自己停
    func start() {
        guard Self.allowed, link == nil else { return }
        idle = 0
        let l = CADisplayLink(target: Tick(self), selector: #selector(Tick.tick(_:)))
        l.add(to: .main, forMode: .common); link = l
    }

    /// CADisplayLink 会抓住目标不放：隔一层，免得这一层释放不掉
    @MainActor private final class Tick {
        weak var b: BackBlur?
        init(_ b: BackBlur) { self.b = b }
        @objc func tick(_ l: CADisplayLink) { if let b = b { b.step(l.duration) } else { l.invalidate() } }
    }

    private func step(_ dt: CFTimeInterval) {
        guard let vc = root?.presentedViewController, let v = vc.viewIfLoaded, let w = v.window else {
            set(0); idle += dt
            if idle > 1 { link?.invalidate(); link = nil } // 关了（或者没弹成）：1 秒后停下，不费电
            return
        }
        idle = 0
        if vc is UIAlertController { set(vc.isBeingDismissed ? 0 : 1); return }
        // 动画途中、手指拉着时的真实位置（presentation 是屏幕上正画着的那一帧）
        let l = v.layer.presentation() ?? v.layer
        let top = l.convert(l.bounds, to: nil).minY
        set(Self.progress(top: top, height: w.bounds.height))
    }

    private func set(_ a: CGFloat) {
        guard abs(a - amount) > 0.004 || (a == 0) != (amount == 0) || (a == 1) != (amount == 1) else { return }
        amount = a; isHidden = a == 0
        if a == 0 { drop(); return }
        if anim == nil {
            let p = UIViewPropertyAnimator(duration: 1, curve: .linear) { [fx] in fx.effect = UIBlurEffect(style: .regular) }
            p.pausesOnCompletion = true; anim = p
        }
        anim?.fractionComplete = a * Self.light
    }
    private func drop() { anim?.stopAnimation(true); anim = nil; fx.effect = nil }

    /// 从后台回来：系统会把停着的动画直接放完（变成很虚），重做一次
    @objc private func back() { guard amount > 0 else { return }; let a = amount; drop(); amount = 0; set(a) }
}
