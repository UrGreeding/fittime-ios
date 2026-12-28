import SwiftUI

/// next（苹果设计规范：图标用 SF Symbols，不用 emoji）：数据里的 emoji（运动图标、提示前面的小图）画的时候换成系统图标。
/// 只换画法，数据、和网页 / 安卓对拍的字不变；认不出的 emoji 照旧显示
enum Ico {
    static let map: [String: String] = [
        "🏋️": "figure.strengthtraining.traditional", "🏋": "figure.strengthtraining.traditional",
        "🏃": "figure.run", "🚶": "figure.walk", "🚴": "figure.outdoor.cycle", "🏊": "figure.pool.swim",
        "🪜": "figure.stairs", "🧘": "figure.yoga", "⚽": "figure.soccer", "⚽️": "figure.soccer",
        "😴": "bed.double.fill", "🔥": "flame.fill", "🔗": "link", "💾": "externaldrive.fill", "👥": "person.2.fill",
        "🎙️": "mic.fill", "🎙": "mic.fill", "✨": "sparkles", "☁️": "icloud.fill", "☁": "icloud.fill",
        "🏁": "flag.checkered", "📈": "chart.line.uptrend.xyaxis", "⏱": "timer", "⏱️": "timer", "💪": "hand.thumbsup.fill",
    ]
    /// emoji → 系统图标名（认不出 nil）
    static func sym(_ s: String) -> String? { map[s.trimmingCharacters(in: .whitespaces)] }

    /// 开头是认得的 emoji（后面跟空格）：拆成图标名 + 后面的字
    static func split(_ s: String) -> (sym: String, rest: String)? {
        guard let sp = s.firstIndex(of: " "), let n = sym(String(s[..<sp])) else { return nil }
        return (n, String(s[s.index(after: sp)...]))
    }

    /// 一行字：开头的 emoji 换成系统图标，别的照写；能和别的 Text 拼
    static func text(_ s: String) -> Text {
        guard let (n, rest) = split(s) else { return Text(s) }
        return Text(Image(systemName: n)) + Text(" " + rest) // 图标跟着这行字的颜色（加重建议绿字时图标也绿）
    }
}

/// 单独一个图标（记录列表、详情、导航行前面的）：认得的画系统图标，认不出照写 emoji
struct IcoView: View {
    let s: String
    var font: Font = .title2
    var body: some View {
        if let n = Ico.sym(s) {
            Image(systemName: n).font(font).foregroundStyle(Color.accentColor).symbolRenderingMode(.hierarchical)
                .frame(minWidth: 30).accessibilityHidden(true)
        } else {
            Text(s).font(font)
        }
    }
}
