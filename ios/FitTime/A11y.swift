import SwiftUI
import UIKit

/// 跟着系统的辅助功能设置走（苹果设计规范：减弱动态效果；字号用户 2026-12-28 定了不跟系统字体大小变）
enum A11y {
    /// 系统设置里开了「减弱动态效果」
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    /// 开了「减弱动态效果」就不做动画（直接变过去）
    static func anim(_ a: Animation) -> Animation? { reduceMotion ? nil : a }
}

/// 2.53（apple-design §1）：按下的那一下就有反应：缩到 0.96，0.1 秒到位；减弱动态效果时不缩、只变暗（2.56 三个 App 一样：平时不变暗）
struct PressStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .scaleEffect(c.isPressed && !A11y.reduceMotion ? 0.96 : 1)
            .opacity(c.isPressed && A11y.reduceMotion ? 0.8 : 1)
            .animation(.easeOut(duration: 0.1), value: c.isPressed)
    }
}
