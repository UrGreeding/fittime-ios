import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

// 锁屏实时活动的样子，和小组件共用的颜色、计时、进度条。App 也编进这个文件（只给测试量尺寸、截图用）

// MARK: 颜色、图标、按钮：每个阶段一种底色（锁屏实时活动、训练小组件都用）

let armOrange = Color(red: 1, green: 0.62, blue: 0.04) // 「再点一下开始」
let blue = Color(red: 0x33 / 255, green: 0x8c / 255, blue: 0xed / 255)
let phaseBg: [String: Color] = [
    "rest": Color(red: 0.11, green: 0.36, blue: 0.70),   // 休息：蓝
    "set": Color(red: 0.80, green: 0.40, blue: 0.08),    // 做组：橙
    "done": Color(red: 0.10, green: 0.56, blue: 0.30),   // 休息够了 / 计划做完：绿
    "paused": Color(red: 0.30, green: 0.30, blue: 0.33), // 暂停：灰
    "ready": Color(red: 0.16, green: 0.22, blue: 0.34),  // 刚开始：深蓝灰
]

func url(_ act: String) -> URL { URL(string: "fittime://action/\(act)")! }

func rgb(_ h: UInt32, _ a: Double = 1) -> Color {
    Color(red: Double(h >> 16 & 0xff) / 255, green: Double(h >> 8 & 0xff) / 255, blue: Double(h & 0xff) / 255).opacity(a)
}

/// 小组件、锁屏的一套颜色，跟着手机的深浅色走：浅色是白底、阶段颜色只用在标题、进度条和按钮上；
/// 深色是这个阶段的深色底、白字、白按钮
struct Pal {
    let bg: Color, fg: Color, sub: Color, accent: Color, track: Color, bar: Color
    let btn: Color, btnText: Color, btn2: Color, btn2Text: Color

    static func of(_ key: String, _ scheme: ColorScheme, lock: Bool = false) -> Pal {
        if scheme == .dark && !lock {
            let bg: [String: UInt32] = ["rest": 0x1c3f73, "set": 0x6b3308, "done": 0x145c33, "paused": 0x3a3a3c, "ready": 0x22304a]
            let ac: [String: UInt32] = ["rest": 0x9cc8ff, "set": 0xffc58f, "done": 0x8fe0a8]
            let b = rgb(bg[key] ?? 0x22304a)
            return Pal(bg: b, fg: .white, sub: .white.opacity(0.78), accent: rgb(ac[key] ?? 0xd8d8dc), track: .white.opacity(0.22), bar: .white,
                       btn: .white, btnText: b, btn2: .white.opacity(0.2), btn2Text: .white)
        }
        if lock { return .lockScreen(key, scheme) }
        let ac: [String: UInt32] = ["rest": 0x0a6cd6, "set": 0xc2570c, "done": 0x1a8a46, "paused": 0x636366, "ready": 0x34507a]
        let a = rgb(ac[key] ?? 0x34507a)
        return Pal(bg: lock ? .white.opacity(0.92) : .white, fg: rgb(0x1c1c1e), sub: rgb(0x6e6e73), accent: a, track: rgb(0xe5e5ea), bar: a,
                   btn: a, btnText: .white, btn2: a.opacity(0.13), btn2Text: a)
    }
}

extension Pal {
    /// 锁屏实时活动（苹果的规范）：不自己画整块底色，用系统的底（和通知一样半透明、跟着深浅色），
    /// 字用系统的主要 / 次要颜色；阶段颜色（系统蓝 / 橙 / 绿 / 灰）只用在图标、进度条和按钮上
    /// 深色：黑色半透明底、白字；浅色：白色半透明底、黑字（颜色写死成一对，不靠系统去猜，免得白底白字）
    static func lockScreen(_ key: String, _ scheme: ColorScheme) -> Pal {
        let dark = scheme == .dark
        let hex: [String: (UInt32, UInt32)] = ["rest": (0x007aff, 0x0a84ff), "set": (0xff9500, 0xff9f0a), "done": (0x34c759, 0x30d158), "paused": (0x8e8e93, 0x98989d)]
        let h = hex[key] ?? (0x007aff, 0x0a84ff)
        let a = rgb(dark ? h.1 : h.0)
        let fg = dark ? Color.white : rgb(0x1c1c1e)
        return Pal(bg: dark ? Color.black.opacity(0.45) : Color.white.opacity(0.6), fg: fg, sub: fg.opacity(0.62), accent: a, track: fg.opacity(0.15), bar: a,
                   btn: a, btnText: .white, btn2: a.opacity(dark ? 0.28 : 0.16), btn2Text: a)
    }
}

extension FitTimeAttributes.ContentState {
    func done(_ stale: Bool) -> Bool { phase == "fin" || (phase == "rest" && (stale || (restEnd.map { $0 <= Date() } ?? false))) }
    func key(_ stale: Bool) -> String { done(stale) ? "done" : phase }
    func bg(_ stale: Bool) -> Color { phaseBg[key(stale)] ?? Color(white: 0.12) }
    /// 熄屏显示时图标的颜色（黑底上要亮一点）
    func dimTint(_ stale: Bool) -> Color {
        switch key(stale) {
        case "rest": return Color(red: 0.40, green: 0.70, blue: 1.0)
        case "set": return Color(red: 1.0, green: 0.62, blue: 0.25)
        case "done": return Color(red: 0.35, green: 0.85, blue: 0.50)
        default: return Color(white: 0.8)
        }
    }
    /// 「休息中」「做组中 · 左边」「休息够了」……（小组件顶上那行）
    func short(_ stale: Bool) -> String {
        if phase == "fin" { return "计划做完了" }
        if done(stale) { return "休息够了" }
        switch phase {
        case "set": return lr == 1 ? "做组中 · 左边" : lr == 2 ? "做组中 · 右边" : "做组中"
        case "paused": return "已暂停"
        case "rest": return "休息中"
        default: return "准备开始"
        }
    }
    var setsText: String { phase == "fin" ? "" : setOf > 0 ? "\(setNo)/\(setOf) 组" : "第 \(setNo) 组" }
    /// 计时下面那行：休息 / 准备时是下一组做什么，做组时是这组的动作和重量
    var detail: String {
        let what = [ex, tgt ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        switch phase {
        case "rest", "ready": return what.isEmpty ? "" : "下一组 " + what
        case "set": return what
        default: return subtitle
        }
    }
    func icon(_ stale: Bool) -> String {
        phase == "fin" ? "checkmark.circle.fill" : done(stale) ? "bell.fill" : phase == "set" ? "dumbbell.fill" : phase == "paused" ? "pause.fill" : phase == "rest" ? "hourglass" : "figure.strengthtraining.traditional"
    }
}

/// 主计时：休息倒数（到点后往上数超出的时间）、做组往上数、暂停不走；刚开始、计划做完时是训练总时长
struct MainTimer: View {
    let s: FitTimeAttributes.ContentState
    let stale: Bool
    var body: some View {
        Group {
            if s.phase == "paused" {
                Text(clock(s.pausedSec ?? 0))
            } else if s.phase == "set", let a = s.setAt {
                Text(a, style: .timer)
            } else if s.phase == "rest", let a = s.restAt {
                if let e = s.restEnd, !s.done(stale), e > a {
                    Text(timerInterval: a...e, countsDown: true)
                } else if let e = s.restEnd {
                    Text(e, style: .timer)
                } else {
                    Text(a, style: .timer)
                }
            } else {
                Text(s.startAt, style: .timer)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

func clock(_ sec: Int) -> String {
    sec >= 3600 ? String(format: "%d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60) : String(format: "%d:%02d", sec / 60, sec % 60)
}

/// 左边「已练多久」，右边「预计几点结束」：各占一边，不会挤掉（刚开始时大计时就是总时长，不重复）
struct Footer: View {
    let s: FitTimeAttributes.ContentState
    var body: some View {
        HStack(spacing: 4) {
            if s.phase == "paused" {
                Text("已练 \(clock(s.pausedSec ?? 0))")
            } else if s.phase != "ready" && s.phase != "fin" {
                Text("已练")
                Text(s.startAt, style: .timer).monospacedDigit()
            } else {
                Text("\(s.startAt.formatted(date: .omitted, time: .shortened)) 开始训练") // 刚开始 / 做完：大计时就是总时长
            }
            Spacer(minLength: 6)
            if let e = s.endAt { Text("预计 \(e.formatted(date: .omitted, time: .shortened)) 结束").layoutPriority(1) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// 2.54：灵动岛缩起时左边 / 只剩一个小圆时：休息中图标外面一圈倒数，跟着时间一点点变短（系统自己走，不用 App 刷新）
struct RestRing: View {
    let s: FitTimeAttributes.ContentState
    let stale: Bool
    let tint: Color
    var body: some View {
        if s.phase == "rest", let a = s.restAt, let e = s.restEnd, e > a, !s.done(stale) {
            ProgressView(timerInterval: a...e, countsDown: true) { EmptyView() } currentValueLabel: {
                Image(systemName: s.icon(stale)).font(.system(size: 9, weight: .bold)).foregroundColor(tint)
            }
            .progressViewStyle(.circular)
            .tint(tint)
            .frame(width: 22, height: 22)
        } else {
            Image(systemName: s.icon(stale)).foregroundColor(s.done(stale) ? .green : tint)
        }
    }
}

struct RestBar: View {
    let s: FitTimeAttributes.ContentState
    let stale: Bool
    var tint: Color = .white
    var body: some View {
        if s.phase == "rest", let a = s.restAt, let e = s.restEnd, e > a, !s.done(stale) {
            ProgressView(timerInterval: a...e, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .tint(tint)
        }
    }
}

/// 2.24 点下去马上有反应：按钮要等系统叫醒 App、记完、重画才变，中间看着像没点上。
/// 用 Toggle 的样子画按钮：手指一点系统就先换成 busy 的样子（不等 App），做完重画时变回来
@available(iOS 17.0, *)
struct TapStyle<L: View>: ToggleStyle {
    @ViewBuilder let label: (Bool) -> L
    func makeBody(configuration: Configuration) -> some View { label(configuration.isOn) }
}

@available(iOS 17.0, *)
struct TapButton<I: AppIntent, L: View>: View {
    let intent: I
    @ViewBuilder let label: (Bool) -> L
    var body: some View { Toggle(isOn: false, intent: intent) { EmptyView() }.toggleStyle(TapStyle(label: label)) }
}

/// 大按钮的样子（小组件、锁屏都用）
struct ButtonFace: View {
    let text: String, fg: Color, bg: Color
    var height: CGFloat? = 36
    var corner: CGFloat = 18
    var busy = false
    var body: some View {
        Text(text).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height ?? .infinity)
            .foregroundColor(fg)
            .background(bg, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .opacity(busy ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

// MARK: 锁屏实时活动

/// 锁屏上的样子。熄屏显示（屏幕变暗）时不能点按钮：换成几行大字。
/// 2.26：两种样子一样大——亮屏那份一直在（熄屏时只是看不见），熄屏的字盖在上面。以前熄屏只有三行字、矮一截，
/// 通知把屏幕点亮时系统还用熄屏那个尺寸，亮屏的内容放不下被切掉；亮屏那份也收矮一点（系统最高 160，以前正好贴着）
struct LockView: View {
    @Environment(\.isLuminanceReduced) var dim
    @Environment(\.colorScheme) var scheme
    let s: FitTimeAttributes.ContentState
    let stale: Bool
    var body: some View {
        let p = Pal.of(s.key(stale), scheme, lock: true)
        lit(p)
            .opacity(dim ? 0 : 1).accessibilityHidden(dim)
            .overlay(alignment: .leading) { if dim { dark } }
            .foregroundColor(p.fg)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .activityBackgroundTint(p.bg)
            .activitySystemActionForegroundColor(p.fg)
    }

    /// 熄屏显示：字大，不放走秒的计时和按钮（变暗时一分钟才刷新一次，也点不了）；阶段只用图标颜色分
    private var dark: some View {
        let lines = s.dimLines(stale: stale)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: s.icon(stale)).font(.system(size: 22, weight: .semibold)).foregroundColor(s.dimTint(stale))
            VStack(alignment: .leading, spacing: 4) {
                Text(lines[0]).font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                if lines.count > 1 { Text(lines[1]).font(.system(size: 17, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7) }
                if lines.count > 2 { Text(lines[2]).font(.system(size: 15)).opacity(0.65).lineLimit(1).minimumScaleFactor(0.7) }
            }
        }
    }

    /// 亮屏（方案 A）：圆形图标、标题和动作、右边大计时；下面进度条、已练 / 预计；最下面大按钮
    private func lit(_ p: Pal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: s.icon(stale)).font(.system(size: 16, weight: .bold))
                    .foregroundColor(p.accent)
                    .frame(width: 34, height: 34)
                    .background(p.accent.opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.title(stale: stale)).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(s.subtitle).font(.system(size: 13)).foregroundColor(p.sub).lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer(minLength: 4)
                MainTimer(s: s, stale: stale)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundColor(p.fg)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 96, alignment: .trailing)
            }
            .frame(height: 38) // 行高写死：熄屏时系统把走秒的数字换成占位的，会矮 4 点
            RestBar(s: s, stale: stale, tint: p.bar).frame(height: 4)
            Footer(s: s).font(.system(size: 13)).foregroundColor(p.sub).frame(height: 16)
            let list = Array(s.buttons.prefix(2)), armed = s.armed()
            if !list.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(list.enumerated()), id: \.offset) { i, b in button(b.title, b.act, p, primary: i == 0, armed: armed && b.act == "setstart") }
                }
            }
        }
    }

    @ViewBuilder private func button(_ title: String, _ act: String, _ p: Pal, primary: Bool, armed: Bool) -> some View {
        let face = { (busy: Bool) in
            let ask = armed || (busy && act == "setstart"), wait = busy && (armed || act != "setstart") // 第一下点完马上就是「再点一下开始」
            return ButtonFace(text: wait ? SessionAct.busyText(act) : ask ? "再点一下开始" : title, fg: ask ? .black : primary ? p.btnText : p.btn2Text,
                              bg: ask ? armOrange : primary ? p.btn : p.btn2, height: 40, corner: 12, busy: wait)
        }
        if #available(iOS 17.0, *), s.offline(act) { TapButton(intent: TrainingActionIntent(act)) { face($0) } }
        else { Link(destination: url(act)) { face(false) } }
    }
}
