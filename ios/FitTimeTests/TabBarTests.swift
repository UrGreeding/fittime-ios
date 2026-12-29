import XCTest
import UIKit
@testable import FitTime

/// 2.56 底栏浮起来（三个 App 一样，用户 2026-12-29 定）：手机上一条圆角条离开底边浮着，记录页右边一个圆「＋」
final class TabBarTests: XCTestCase {
    private func root() -> (RootController, UIWindow) {
        let r = RootController(), w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = r; w.makeKeyAndVisible(); r.view.layoutIfNeeded()
        return (r, w)
    }

    func testFloats() throws {
        let (r, w) = root(); defer { w.isHidden = true }
        try XCTSkipUnless(r.floating, "只在手机（窄屏）上浮着")
        let f = r.barWrap.frame, v = r.view!
        XCTAssertEqual(f.height, RootController.fbarH, accuracy: 0.5, "条高 62")
        XCTAssertEqual(v.bounds.height - f.maxY, v.safeAreaInsets.bottom + RootController.fbarB, accuracy: 0.5, "离底边 = 安全区 + 14")
        XCTAssertEqual(f.minX, v.safeAreaInsets.left + 12, accuracy: 0.5, "左边留 12")
    }

    func testAddOnlyOnHistory() throws {
        let (r, w) = root(); defer { w.isHidden = true }
        try XCTSkipUnless(r.floating)
        let v = r.view!
        r.select(0); v.layoutIfNeeded()
        XCTAssertTrue(r.addButton.isHidden, "计时页没有「＋」")
        XCTAssertEqual(v.bounds.width - r.barWrap.frame.maxX, v.safeAreaInsets.right + 12, accuracy: 0.5, "没有「＋」时条占满")
        r.select(1); v.layoutIfNeeded()
        XCTAssertFalse(r.addButton.isHidden, "记录页有「＋」")
        XCTAssertEqual(r.addButton.frame.width, RootController.fbarH, accuracy: 0.5, "圆的，和条一样高")
        XCTAssertLessThanOrEqual(r.barWrap.frame.maxX + RootController.fbarGap, r.addButton.frame.minX + 0.5, "条让出「＋」的位置，不重叠")
        XCTAssertEqual(r.addButton.frame.midY, r.barWrap.frame.midY, accuracy: 0.5, "和条对齐")
        r.select(2); v.layoutIfNeeded()
        XCTAssertTrue(r.addButton.isHidden, "统计页没有")
    }

    /// 页面底下让出条的高度：最后一张卡片、计时页的「开始训练」能放到条上面
    func testContentAboveBar() throws {
        let (r, w) = root(); defer { w.isHidden = true }
        for i in [0, 1] {
            r.select(i); r.view.layoutIfNeeded()
            let kid = r.children[i]
            let safeBottom = kid.view.convert(CGPoint(x: 0, y: kid.view.bounds.height - kid.view.safeAreaInsets.bottom), to: r.view).y
            XCTAssertLessThanOrEqual(safeBottom, r.barWrap.frame.minY + 0.5, "第 \(i) 页的内容区在条上面")
        }
    }
}
