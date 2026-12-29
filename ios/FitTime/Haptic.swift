import UIKit

/// 2.22 起：按钮的震动。生成器提前准备好，点下去马上震（临时 new 一个，第一下常常慢半拍或不震）
@MainActor
enum Haptic {
    // 2.53（apple-design §13：震动要和画面同一下、只给要紧的事）：开始一组 / 继续用中等一下，记好一组用「成功」
    private static let medium: UIImpactFeedbackGenerator = { let g = UIImpactFeedbackGenerator(style: .medium); g.prepare(); return g }()
    private static let note: UINotificationFeedbackGenerator = { let g = UINotificationFeedbackGenerator(); g.prepare(); return g }()
    static func firm() { medium.impactOccurred(); medium.prepare() }
    static func success() { note.notificationOccurred(.success); note.prepare() }
    /// 计时页的动作震哪一种：记一组 → 成功；开始、开始一组、继续 → 中等；别的（暂停、+30 秒、撤销…）不震
    /// 2.54：用户定「不要紧的按钮不震」，以前别的都轻震一下（+30 秒还连震两下）
    enum Kind: Equatable { case success, firm, quiet }
    nonisolated static func kind(_ a: SessionAct) -> Kind {
        switch a { case .lap: return .success; case .start, .setstart, .resume: return .firm; default: return .quiet }
    }
    static func play(_ a: SessionAct) { switch kind(a) { case .success: success(); case .firm: firm(); case .quiet: break } }
}
