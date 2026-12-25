import UIKit

/// 2.22：点按钮的震动（轻轻一下）。生成器提前准备好，点下去马上震（临时 new 一个，第一下常常慢半拍或不震）
@MainActor
enum Haptic {
    private static let light: UIImpactFeedbackGenerator = { let g = UIImpactFeedbackGenerator(style: .light); g.prepare(); return g }()
    static func tap() { light.impactOccurred(); light.prepare() }
}
