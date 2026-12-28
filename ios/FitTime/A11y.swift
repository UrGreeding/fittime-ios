import SwiftUI
import UIKit

/// 跟着系统的辅助功能设置走（苹果设计规范：文字大小、减弱动态效果）
enum A11y {
    /// 系统设置里开了「减弱动态效果」
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    /// 开了「减弱动态效果」就不做动画（直接变过去）
    static func anim(_ a: Animation) -> Animation? { reduceMotion ? nil : a }
    /// 写死的字号跟着系统「字体大小」变：最多放大 cap 倍、最少缩到 0.85 倍（计时卡片高度固定，放太大挤不下）
    static func size(_ s: CGFloat, _ d: DynamicTypeSize, style: UIFont.TextStyle = .body, cap: CGFloat = 1.3) -> CGFloat {
        let t = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(d))
        return max(s * 0.85, min(UIFontMetrics(forTextStyle: style).scaledValue(for: s, compatibleWith: t), s * cap))
    }
}
