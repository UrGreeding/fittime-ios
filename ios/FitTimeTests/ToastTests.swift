import XCTest
import UIKit
@testable import FitTime

/// 2.40 提示条：深浅跟背景一致、字看得清、「撤销」有自己的底色；SNAP_DIR 设了就截图
@MainActor
final class ToastTests: XCTestCase {
    private func lum(_ c: UIColor, _ s: UIUserInterfaceStyle) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.resolvedColor(with: UITraitCollection(userInterfaceStyle: s)).getRed(&r, green: &g, blue: &b, alpha: &a)
        let f = { (v: CGFloat) -> CGFloat in v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }
    private func contrast(_ a: UIColor, _ b: UIColor, _ s: UIUserInterfaceStyle) -> CGFloat {
        let x = lum(a, s), y = lum(b, s); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testTone() {
        XCTAssertGreaterThan(lum(ToastBar.tint, .light), 0.5); XCTAssertLessThan(lum(ToastBar.tint, .dark), 0.2)
        for s in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThan(contrast(ToastBar.tint, .label, s), 4.5)
            XCTAssertGreaterThan(contrast(ToastBar.actBack, ToastBar.actColor, s), 4.5)
        }
    }

    func testAction() {
        let t = ToastBar()
        t.set("已保存", act: nil)
        XCTAssertTrue(t.act.isHidden); XCTAssertFalse(t.isUserInteractionEnabled); XCTAssertEqual(t.accessibilityLabel, "已保存")
        t.set("已跳过「拉」", act: "撤销")
        XCTAssertFalse(t.act.isHidden); XCTAssertTrue(t.isUserInteractionEnabled); XCTAssertEqual(t.act.text, "撤销")
        // 字很长：按钮不被挤掉，提示条不超出给的宽度
        t.set(String(repeating: "很长的提示", count: 12), act: "撤销")
        t.frame.size = t.systemLayoutSizeFitting(CGSize(width: 320, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel); t.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(t.act.frame.width, t.act.intrinsicContentSize.width - 0.5)
        XCTAssertGreaterThan(t.label.frame.height, 30)
    }

    /// 整个 App 里点「撤销」：做一次，点完就收起
    func testTapInApp() throws {
        let root = RootController(), w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = root; w.makeKeyAndVisible(); defer { w.isHidden = true }
        root.view.layoutIfNeeded()
        var n = 0
        for (name, s) in [("浅", UIUserInterfaceStyle.light), ("深", .dark)] {
            w.overrideUserInterfaceStyle = s
            root.toast("已跳过「拉」", action: ("撤销", { n += 1 }))
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let bar = try XCTUnwrap(root.view.subviews.compactMap { $0 as? ToastBar }.first)
            XCTAssertEqual(bar.alpha, 1)
            let p = root.view.convert(CGPoint(x: bar.act.bounds.midX, y: bar.act.bounds.midY), from: bar.act)
            XCTAssertTrue(root.view.hitTest(p, with: nil) === bar, "撤销点得到")
            if let dir = ProcessInfo.processInfo.environment["SNAP_DIR"], !dir.isEmpty {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                try XCTUnwrap(img.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("50-提示条-\(name).png"))
            }
            bar.sendActions(for: .touchUpInside)
            XCTAssertEqual(bar.alpha, 0)
        }
        XCTAssertEqual(n, 2)
    }
}
