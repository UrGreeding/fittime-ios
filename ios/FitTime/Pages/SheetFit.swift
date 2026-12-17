import SwiftUI
import UIKit

/// 底部面板开多高（2.18）：
/// - 训练开始了：先开半屏（看得到后面的计时），往上拉满屏；
/// - 没开始：满屏（2.22 起，和记录页一样；以前按内容高度，背景一会儿缩一会儿不缩）。
/// 放在面板内容的 .background 里：找到这个面板的 UISheetPresentationController 和里面的列表，
/// 盯着列表内容的高度，直接设面板的高度档位（SwiftUI 的 .presentationDetents 只有固定几档、量不到内容高度）。
struct SheetFitter: UIViewRepresentable {
    let training: Bool
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; v.training = training; return v }
    func updateUIView(_ v: Probe, context: Context) { v.training = training; v.hook() }

    final class Probe: UIView {
        static let fitID = UISheetPresentationController.Detent.Identifier("fit")
        var training = false { didSet { if oldValue != training { mode = nil; DispatchQueue.main.async { self.hook() } } } }
        private var mode: Bool? // 上次按哪种设的（nil = 还没设）

        override func didMoveToWindow() { super.didMoveToWindow(); DispatchQueue.main.async { self.hook() } }

        /// 面板本身（被弹出来、不是别人的子控制器的那个）
        private var sheetVC: UIViewController? {
            var r: UIResponder? = self
            while let x = r { if let vc = x as? UIViewController, vc.parent == nil, vc.presentingViewController != nil { return vc }; r = x.next }
            return nil
        }

        func hook() {
            guard window != nil, let s = sheetVC?.sheetPresentationController, mode != training else { return }
            mode = training
            s.prefersGrabberVisible = true
            // 2.22 统一：没开始训练时所有面板都满屏弹（和记录页一样，后面的页面往后缩）。
            // 以前按内容高度弹：系统只在满屏时才让后面的页面往后缩，矮的不缩、高的缩，弹的时候先缩又弹回来，看着背景跳一下
            // 弹的时候已经是这几档（RootController / .presentationDetents 一开始就设好了）就不动，免得弹到一半换档、背景跳
            let want: [UISheetPresentationController.Detent.Identifier] = training ? [.medium, .large] : [.large]
            guard s.detents.map(\.identifier) != want else { return }
            s.animateChanges {
                s.detents = training ? [.medium(), .large()] : [.large()]
                s.selectedDetentIdentifier = training ? .medium : .large
            }
        }
    }
}
