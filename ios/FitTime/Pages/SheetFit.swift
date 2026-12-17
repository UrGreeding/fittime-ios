import SwiftUI
import UIKit

/// 底部面板开多高（2.18）：
/// - 训练开始了：先开半屏（看得到后面的计时），往上拉满屏；
/// - 没开始：按里面内容的高度开（放不下才满屏，再在里面滚），也能往上拉满。
/// 放在面板内容的 .background 里：找到这个面板的 UISheetPresentationController 和里面的列表，
/// 盯着列表内容的高度，直接设面板的高度档位（SwiftUI 的 .presentationDetents 只有固定几档、量不到内容高度）。
struct SheetFitter: UIViewRepresentable {
    let training: Bool
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; v.training = training; return v }
    func updateUIView(_ v: Probe, context: Context) { v.training = training; v.hook() }

    final class Probe: UIView {
        static let fitID = UISheetPresentationController.Detent.Identifier("fit")
        var training = false { didSet { if oldValue != training { mode = nil; DispatchQueue.main.async { self.hook() } } } }
        private var height: CGFloat?
        private var changed = false // 量到的高度变了、还没告诉面板
        private var mode: Bool? // 上次按哪种设的（nil = 还没设）
        private var obs: NSKeyValueObservation?
        private weak var scroll: UIScrollView?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { first() }
            DispatchQueue.main.async { self.hook() }
        }

        /// 2.22 面板刚放进窗口、还没开始往上弹：马上量好内容多高，直接按这个高度弹（以前先按满屏弹、弹到一半再缩回内容高度，看着跳一下）
        private func first() {
            guard mode == nil, !training, let vc = sheetVC, let s = vc.sheetPresentationController else { return }
            vc.view.layoutIfNeeded()
            guard let sv = Self.biggestScroll(in: vc.view) else { return }
            scroll = sv
            obs = sv.observe(\.contentSize, options: [.new]) { [weak self] _, _ in DispatchQueue.main.async { self?.measure() } }
            measure(apply: false)
            guard height != nil else { return }
            mode = false
            s.prefersGrabberVisible = true
            s.detents = [.custom(identifier: Self.fitID) { [weak self] ctx in min(self?.height ?? ctx.maximumDetentValue, ctx.maximumDetentValue) }, .large()]
            s.selectedDetentIdentifier = Self.fitID
        }

        /// 面板本身（被弹出来、不是别人的子控制器的那个）
        private var sheetVC: UIViewController? {
            var r: UIResponder? = self
            while let x = r { if let vc = x as? UIViewController, vc.parent == nil, vc.presentingViewController != nil { return vc }; r = x.next }
            return nil
        }

        func hook() {
            guard window != nil, let vc = sheetVC, let s = vc.sheetPresentationController else { return }
            if !training, scroll?.window == nil, let sv = Self.biggestScroll(in: vc.view) {
                scroll = sv
                obs = sv.observe(\.contentSize, options: [.new]) { [weak self] _, _ in DispatchQueue.main.async { self?.measure() } }
            }
            if !training { measure(apply: false) }
            apply(s)
        }

        private func measure(apply again: Bool = true) {
            guard let sv = scroll, let root = sheetVC?.view, let sup = sv.superview else { return }
            let top = sup.convert(sv.frame.origin, to: root).y
            let h = ceil(top + sv.contentSize.height + sv.adjustedContentInset.top + sv.adjustedContentInset.bottom)
            guard h > 80, abs((height ?? 0) - h) > 1 else { return }
            height = h; changed = true
            if again, let s = sheetVC?.sheetPresentationController { apply(s) }
        }

        private func apply(_ s: UISheetPresentationController) {
            s.prefersGrabberVisible = true
            if training {
                guard mode != true else { return }
                mode = true
                s.animateChanges { s.detents = [.medium(), .large()]; s.selectedDetentIdentifier = .medium }
                return
            }
            guard height != nil else { return }
            if mode == false { if changed { changed = false; s.animateChanges { s.invalidateDetents() } }; return } // 内容变了：高度跟着变，不改用户拉到的那档（没变不动，免得拉的时候被打断）
            mode = false
            s.animateChanges {
                s.detents = [.custom(identifier: Self.fitID) { [weak self] ctx in min(self?.height ?? ctx.maximumDetentValue, ctx.maximumDetentValue) }, .large()]
                s.selectedDetentIdentifier = Self.fitID
            }
        }

        /// 面板里最大的那个能滚的（列表 / ScrollView）
        static func biggestScroll(in v: UIView) -> UIScrollView? {
            var best: UIScrollView?, queue = [v]
            while !queue.isEmpty {
                let x = queue.removeFirst()
                if let s = x as? UIScrollView, !(s is UITextView), s.bounds.width * s.bounds.height > (best.map { $0.bounds.width * $0.bounds.height } ?? 0) { best = s }
                queue += x.subviews
            }
            return best
        }
    }
}
