import SwiftUI
import UIKit

/// 跟着系统的辅助功能设置走（苹果设计规范：减弱动态效果；字号用户 2026-12-28 定了不跟系统字体大小变）
enum A11y {
    /// 系统设置里开了「减弱动态效果」
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    /// 开了「减弱动态效果」就不做动画（直接变过去）
    static func anim(_ a: Animation) -> Animation? { reduceMotion ? nil : a }
}
