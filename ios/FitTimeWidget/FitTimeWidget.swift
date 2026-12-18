import SwiftUI
import UIKit
import WidgetKit
import ActivityKit
import AppIntents

@main
struct FitTimeWidgets: WidgetBundle {
    var body: some Widget {
        FitTimeLive()
        TrainingWidget()
        PlanWidget()
        LockWidget()
        if #available(iOS 18.0, *) {
            NextControl()
            OpenControl()
        }
    }
}

// MARK: 控制中心 / 操作按钮（iOS 18 起，App 2.6）。「下一步」= 现在该做的那一步（开始训练 / 开始这组 / 换右边 / 记一组 / 继续），不打开 App

@available(iOS 18.0, *)
struct NextControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "next") {
            ControlWidgetButton(action: TrainingActionIntent("next")) {
                Label("FitTime 下一步", systemImage: "figure.strengthtraining.traditional")
            }
        }
        .displayName("FitTime 下一步")
        .description("开始训练、开始这组、记一组：按现在该做的那一步")
    }
}

@available(iOS 18.0, *)
struct OpenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "open") {
            ControlWidgetButton(action: OpenFitTimeIntent()) {
                Label("打开 FitTime", systemImage: "timer")
            }
        }
        .displayName("打开 FitTime")
    }
}

// MARK: 颜色、图标、按钮：每个阶段一种底色（锁屏实时活动、训练小组件都用）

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

/// 「开始训练」防误触：小组件按钮苹果不给弹确认框，所以点两下才开始。第一下只是「准备好」（在小组件扩展里跑，
/// 记在扩展自己的存储里，5 秒内有效），按钮变成橙色「再点一下开始」；5 秒内再点才真的开始，过了自己变回去
enum StartArm {
    static let key = "armStart", secs: TimeInterval = 5
    static var until: Date? {
        let t = UserDefaults.standard.double(forKey: key)
        return t > Date().timeIntervalSince1970 ? Date(timeIntervalSince1970: t) : nil
    }
}

@available(iOS 17.0, *)
struct ArmStartIntent: AppIntent {
    static var title: LocalizedStringResource = "FitTime 准备开始训练"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Date().addingTimeInterval(StartArm.secs).timeIntervalSince1970, forKey: StartArm.key)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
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

/// 大按钮（方案 A）：整块都能点。iOS 17 起能不打开 App 就做的直接做，别的打开 App 再替你点。
/// 「开始训练」（act start）要点两下：armed = 已经点过一下
struct BigButton: View {
    let title: String
    let act: String
    let p: Pal
    var primary = true
    var offline = false
    var height: CGFloat? = 36
    var corner: CGFloat = 18
    var armed = false
    var body: some View {
        if #available(iOS 17.0, *), act == "start", !armed {
            TapButton(intent: ArmStartIntent()) { label($0, ask: $0) }
        } else if #available(iOS 17.0, *), offline {
            TapButton(intent: TrainingActionIntent(act)) { label($0, ask: act == "start" && armed) }
        } else {
            Link(destination: url(act)) { label(false, ask: act == "start" && armed) }
        }
    }
    /// busy = 刚点下去还没做完；ask = 「开始训练」点过一下了（第一下点完马上就是这个样子）
    private func label(_ busy: Bool, ask confirm: Bool) -> some View {
        let wait = busy && !(confirm && !armed)
        return Text(wait ? SessionAct.busyText(act) : confirm ? "再点一下开始" : title).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height ?? .infinity)
            .foregroundColor(confirm ? .black : primary ? p.btnText : p.btn2Text)
            .background(confirm ? Color(red: 1, green: 0.62, blue: 0.04) : primary ? p.btn : p.btn2, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .opacity(wait ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// 顶上那行：图标 + 阶段（阶段颜色），右边第几组
struct PhaseLine: View {
    let s: FitTimeAttributes.ContentState
    let stale: Bool
    let p: Pal
    var withSets = false
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: s.icon(stale)).font(.system(size: 12, weight: .bold))
            Text(withSets && !s.setsText.isEmpty ? "\(s.short(stale)) · 第 \(s.setsText)" : s.short(stale)).lineLimit(1).minimumScaleFactor(0.7)
            if !withSets {
                Spacer(minLength: 2)
                Text(s.setsText).fontWeight(.medium).foregroundColor(p.sub).lineLimit(1)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(p.accent)
    }
}

/// 圆角按钮。iOS 17 起能不打开 App 就做的（offline）直接做；别的点了打开 App 再替你点
struct ActionPill: View {
    let title: String
    let act: String
    let tint: Color
    var offline = false
    var filled = true
    var body: some View {
        if #available(iOS 17.0, *), offline {
            TapButton(intent: TrainingActionIntent(act)) { label($0) }
        } else {
            Link(destination: url(act)) { label(false) }
        }
    }
    private func label(_ busy: Bool) -> some View {
        Text(busy ? SessionAct.busyText(act) : title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .background(filled ? Color.white : Color.white.opacity(0.22), in: Capsule())
            .foregroundColor(filled ? tint : .white)
            .opacity(busy ? 0.6 : 1)
    }
}

/// 现在能点的按钮（第一个实心、第二个半透明），最多 max 个
struct ButtonsRow: View {
    let s: FitTimeAttributes.ContentState
    let tint: Color
    var max = 2
    var body: some View {
        let list = Array(s.buttons.prefix(max))
        if !list.isEmpty {
            HStack(spacing: 8) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, b in
                    ActionPill(title: b.title, act: b.act, tint: tint, offline: s.offline(b.act), filled: i == 0)
                }
            }
        }
    }
}

// MARK: 锁屏实时活动

/// 锁屏上的样子：整块底色跟着阶段变。熄屏显示（屏幕变暗）时不能点按钮：去掉按钮，多显示几行字
struct LockView: View {
    @Environment(\.isLuminanceReduced) var dim
    @Environment(\.colorScheme) var scheme
    let s: FitTimeAttributes.ContentState
    let stale: Bool
    var body: some View {
        if dim {
            // 熄屏显示：黑底白字、字大，不放走秒的计时和按钮（变暗时一分钟才刷新一次，也点不了）；阶段只用图标颜色分
            let lines = s.dimLines(stale: stale)
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: s.icon(stale)).font(.title2.weight(.semibold)).foregroundColor(s.dimTint(stale))
                VStack(alignment: .leading, spacing: 4) {
                    Text(lines[0]).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                    if lines.count > 1 { Text(lines[1]).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7) }
                    if lines.count > 2 { Text(lines[2]).font(.subheadline).opacity(0.65).lineLimit(1).minimumScaleFactor(0.7) }
                }
                Spacer(minLength: 0)
            }
            .foregroundColor(scheme == .dark ? .white : rgb(0x1c1c1e))
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .activityBackgroundTint(scheme == .dark ? Color.black.opacity(0.45) : Color.white.opacity(0.6))
        } else {
            // 方案 A：圆形图标、标题和动作、右边大计时；下面进度条、已练 / 预计；最下面大按钮
            let p = Pal.of(s.key(stale), scheme, lock: true)
            // 高度由内容决定（不撑满）：有通知的时候系统也不会把它压小；整块的圆角和底色由系统画
            VStack(alignment: .leading, spacing: 10) {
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
                RestBar(s: s, stale: stale, tint: p.bar)
                Footer(s: s).font(.system(size: 13)).foregroundColor(p.sub)
                let list = Array(s.buttons.prefix(2))
                if !list.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(list.enumerated()), id: \.offset) { i, b in
                            BigButton(title: b.title, act: b.act, p: p, primary: i == 0, offline: s.offline(b.act), height: 44, corner: 12)
                        }
                    }
                }
            }
            .foregroundColor(p.fg)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .activityBackgroundTint(p.bg)
            .activitySystemActionForegroundColor(p.fg)
        }
    }
}

struct FitTimeLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FitTimeAttributes.self) { ctx in
            LockView(s: ctx.state, stale: ctx.isStale) // 底色（半透明，深浅色各一种）在 LockView 里按深浅色设；圆角是系统画的
                .widgetURL(url("open"))
        } dynamicIsland: { ctx in
            let s = ctx.state, stale = ctx.isStale, c = s.bg(stale)
            return DynamicIsland {
                // 展开：上面图标 + 阶段、右边计时；下面动作一行、进度条、按钮（少一行「已练 / 预计」，15 Pro 上放得下、不被圆角切掉）
                DynamicIslandExpandedRegion(.leading) {
                    Label { Text(s.title(stale: stale)).lineLimit(1).minimumScaleFactor(0.7) } icon: { Image(systemName: s.icon(stale)).foregroundColor(c) }
                        .font(.subheadline.weight(.semibold))
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    MainTimer(s: s, stale: stale)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(s.done(stale) ? .green : .white)
                        .multilineTextAlignment(.trailing)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: 84, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.subtitle).font(.footnote).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                        RestBar(s: s, stale: stale)
                        ButtonsRow(s: s, tint: c)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: s.icon(stale)).foregroundColor(s.done(stale) ? .green : c)
            } compactTrailing: {
                // 缩起时右边地方很小（15 Pro 约 50pt）：字小一点、固定宽、放不下就缩
                MainTimer(s: s, stale: stale)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(s.done(stale) ? .green : .white)
                    .multilineTextAlignment(.trailing)
                    .minimumScaleFactor(0.6)
                    .frame(width: 46, alignment: .trailing)
            } minimal: {
                Image(systemName: s.icon(stale)).foregroundColor(s.done(stale) ? .green : c)
            }
            .widgetURL(url("open"))
            .keylineTint(c)
        }
    }
}

// MARK: 主屏幕小组件（数据是 App 存的，App 有变化时刷新）

struct Entry: TimelineEntry {
    let date: Date
    let data: WidgetData?
    var armed = false   // 「开始训练」点过一下，等第二下
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), data: WidgetData(day: WidgetData.today(), items: [PlanItem(ex: "杠铃卧推", sets: 4, done: 2), PlanItem(ex: "哑铃划船", sets: 3, done: 0)]))
    }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Entry(date: Date(), data: SharedStore.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // 直接读 App 存在共用文件夹里的；App 有变化会叫小组件刷新，不用定时来取
        let d = SharedStore.read(), now = Date(), arm = StartArm.until
        var entries = [Entry(date: now, data: d, armed: arm != nil)]
        if let a = arm { entries.append(Entry(date: a, data: d)) } // 5 秒没点第二下：变回「开始训练」
        // 休息到点那一刻换成「休息够了」；过了半夜换成新的一天
        if let e = d?.live?.restEnd, e > now { entries.append(Entry(date: e, data: d)) }
        entries.append(Entry(date: Calendar.current.startOfDay(for: now.addingTimeInterval(86400)), data: d))
        entries.sort { $0.date < $1.date }
        completion(Timeline(entries: entries, policy: .never))
    }
}

/// 本周、连续几天、上次练的什么：一行一条
struct InfoLines: View {
    let info: WidgetInfo?
    let now: Date
    var rows = 3
    var body: some View {
        if let i = info {
            VStack(alignment: .leading, spacing: 2) {
                let lines = [
                    "本周 \(i.weekMin)" + (i.goalMin > 0 ? "/\(i.goalMin)" : "") + " 分钟",
                    i.streak > 0 ? "已连续练 \(i.streak) 天" : nil,
                    i.lastText(now),
                ].compactMap { $0 }
                ForEach(Array(lines.prefix(rows).enumerated()), id: \.offset) { _, t in Text(t).lineLimit(1).minimumScaleFactor(0.8) }
            }
        }
    }
}

/// 训练小组件（方案 A）：顶上阶段和第几组，中间大计时，下面进度条和下一组；按钮做成大块（中号在右边上下排）。
/// 颜色跟着手机深浅色。只有按钮做动作；点别的地方就是打开 App（widgetURL open，不会开始训练）
struct TrainingView: View {
    @Environment(\.widgetFamily) var family
    @Environment(\.colorScheme) var scheme
    let entry: Entry
    var body: some View {
        let d = entry.data, live = d?.live, stale = (live?.restEnd).map { $0 <= entry.date } ?? false
        let small = family == .systemSmall
        let p = Pal.of(live?.key(stale) ?? "ready", scheme)
        Group {
            if let s = live {
                let list = Array(s.buttons.prefix(small ? 1 : 2))
                if small {
                    VStack(alignment: .leading, spacing: 4) {
                        PhaseLine(s: s, stale: stale, p: p)
                        MainTimer(s: s, stale: stale).font(.system(size: 38, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                        RestBar(s: s, stale: stale, tint: p.bar)
                        Text(s.detail).font(.system(size: 12)).foregroundColor(p.sub).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        if let b = list.first { BigButton(title: b.title, act: b.act, p: p, offline: s.offline(b.act)) }
                    }
                } else {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            PhaseLine(s: s, stale: stale, p: p, withSets: true)
                            MainTimer(s: s, stale: stale).font(.system(size: 44, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                            RestBar(s: s, stale: stale, tint: p.bar)
                            Text(s.detail).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Footer(s: s).font(.system(size: 11)).foregroundColor(p.sub)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !list.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(Array(list.enumerated()), id: \.offset) { i, b in
                                    BigButton(title: b.title, act: b.act, p: p, primary: i == 0, offline: s.offline(b.act), height: nil, corner: 16)
                                }
                            }
                            .frame(width: 112)
                        }
                    }
                }
            } else {
                // 没在训练：今天的情况 + 「开始训练」大按钮；休息日只有信息
                let today = d.map { $0.isToday(entry.date) } ?? false
                let restDay = today && d?.rest == true
                let showStart = d != nil && !restDay
                let startBtn = BigButton(title: today && d?.allDone == true ? "再练一会" : "开始训练", act: "start", p: p,
                                         offline: d?.startOK == true && today, height: small ? 36 : nil, corner: small ? 18 : 16, armed: entry.armed)
                let info = VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: restDay ? "moon.zzz.fill" : "timer").font(.system(size: 12, weight: .bold))
                        Text(restDay ? "今天休息" : "FitTime")
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(p.accent)
                    if d == nil {
                        Text("打开 FitTime 一次就会显示").font(.system(size: 13)).foregroundColor(p.sub)
                    } else if restDay {
                        Text("好好恢复").font(.system(size: 20, weight: .bold))
                        Spacer(minLength: 0)
                        InfoLines(info: d?.info, now: entry.date, rows: small ? 3 : 3).font(.system(size: 12)).foregroundColor(p.sub)
                    } else if today, let d = d, d.allDone {
                        Text("今天练完了").font(.system(size: 20, weight: .bold))
                        InfoLines(info: d.info, now: entry.date, rows: small ? 1 : 2).font(.system(size: 12)).foregroundColor(p.sub)
                    } else {
                        Text("没在训练").font(.system(size: 20, weight: .bold))
                        if today, let n = d?.next {
                            Text("下一个 \(n.ex) \(n.done)/\(n.sets)").font(.system(size: 12)).foregroundColor(p.sub).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        if !small { InfoLines(info: d?.info, now: entry.date, rows: 1).font(.system(size: 12)).foregroundColor(p.sub) }
                    }
                }
                if small {
                    VStack(alignment: .leading, spacing: 4) {
                        info
                        Spacer(minLength: 0)
                        if showStart { startBtn }
                    }
                } else {
                    HStack(spacing: 12) {
                        info.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        if showStart { startBtn.frame(width: 112) }
                    }
                }
            }
        }
        .foregroundColor(p.fg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(url("open"))
        .widgetBackground(p.bg)
    }
}

struct TrainingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "training", provider: Provider()) { TrainingView(entry: $0) }
            .configurationDisplayName("训练计时")
            .description("训练中显示休息 / 做组的计时；开始这组、记一组不用打开 App")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// 今天的计划：不列动作，只显示今天做了几组 / 共几组、进度条和下一个动作；中号再加本周练了多少和大按钮。
/// 休息日显示本周、连续几天、上次练的。颜色用系统的（跟着深浅色变）
struct PlanView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        let d = entry.data, small = family == .systemSmall
        let blueC = Color(uiColor: .systemBlue)
        let today = d.map { $0.isToday(entry.date) } ?? false
        let left = VStack(alignment: .leading, spacing: 4) {
            Text(today && d?.rest == true ? "今天休息" : "今天的计划").font(.system(size: 13, weight: .semibold)).foregroundColor(.secondary)
            if d == nil {
                Text("打开 FitTime 一次就会显示").font(.caption).foregroundColor(.secondary)
            } else if !today {
                Text("打开 FitTime 更新今天的计划").font(.caption).foregroundColor(.secondary)
            } else if let d = d, d.rest {
                Text("好好恢复").font(.system(size: 20, weight: .bold))
                Spacer(minLength: 0)
                InfoLines(info: d.info, now: entry.date, rows: 3).font(.system(size: 12)).foregroundColor(.secondary)
            } else if let d = d, d.items.isEmpty {
                Text("今天没有计划").font(.system(size: 17, weight: .semibold))
                Spacer(minLength: 0)
                InfoLines(info: d.info, now: entry.date, rows: 2).font(.system(size: 12)).foregroundColor(.secondary)
            } else if let d = d {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(d.doneSets)").font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("/\(d.totalSets) 组").font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundColor(.secondary)
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                ProgressView(value: Double(d.doneSets), total: Double(max(1, d.totalSets))).tint(d.allDone ? .green : blueC)
                Spacer(minLength: 0)
                if let n = d.next {
                    if small {
                        Text("下一个").font(.system(size: 12)).foregroundColor(.secondary)
                        Text("\(n.ex) \(n.done)/\(n.sets) 组").font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    } else {
                        Text("下一个：\(n.ex) \(n.done)/\(n.sets)").font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                } else {
                    Text("今天练完了").font(.system(size: 14, weight: .semibold)).foregroundColor(.green)
                }
            }
        }
        HStack(spacing: 16) {
            left.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if !small, let d = d, today, !d.rest {
                VStack(alignment: .leading, spacing: 6) {
                    InfoLines(info: d.info, now: entry.date, rows: 2).font(.system(size: 12)).foregroundColor(.secondary)
                    Spacer(minLength: 0)
                    let p = Pal(bg: .clear, fg: .primary, sub: .secondary, accent: blueC, track: .clear, bar: blueC,
                                btn: blueC, btnText: .white, btn2: blueC.opacity(0.15), btn2Text: blueC)
                    if d.live != nil {
                        BigButton(title: "训练中 · 回去", act: "open", p: p, height: 56, corner: 16)
                    } else {
                        BigButton(title: d.allDone ? "再练一会" : "开始训练", act: "start", p: p, offline: d.startOK == true, height: 56, corner: 16, armed: entry.armed)
                    }
                }
                .frame(width: 130)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(url("open"))
        .widgetBackground(Color(uiColor: .systemBackground))
    }
}

/// 大号（App 2.6，iPad 主屏幕常用）：上面一块训练中是大计时 + 按钮（没在训练是做了几组 + 开始训练），下面列出今天整个计划
struct PlanLargeView: View {
    @Environment(\.colorScheme) var scheme
    let entry: Entry
    var body: some View {
        let d = entry.data, today = d.map { $0.isToday(entry.date) } ?? false
        let blueC = Color(uiColor: .systemBlue)
        let plain = Pal(bg: .clear, fg: .primary, sub: .secondary, accent: blueC, track: .clear, bar: blueC,
                        btn: blueC, btnText: .white, btn2: blueC.opacity(0.15), btn2Text: blueC)
        VStack(alignment: .leading, spacing: 10) {
            if let s = d?.live {
                let stale = s.restEnd.map { $0 <= entry.date } ?? false
                let p = Pal.of(s.key(stale), scheme)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        PhaseLine(s: s, stale: stale, p: p, withSets: true)
                        MainTimer(s: s, stale: stale).font(.system(size: 52, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                        RestBar(s: s, stale: stale, tint: p.bar)
                        Text(s.detail).font(.system(size: 13)).foregroundColor(p.sub).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: 8) {
                        ForEach(Array(s.buttons.prefix(2).enumerated()), id: \.offset) { i, b in
                            BigButton(title: b.title, act: b.act, p: p, primary: i == 0, offline: s.offline(b.act), height: 52, corner: 16)
                        }
                    }
                    .frame(width: 130)
                }
                .foregroundColor(p.fg)
                .padding(12)
                .background(p.bg, in: RoundedRectangle(cornerRadius: 16))
            } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(today && d?.rest == true ? "今天休息" : "今天的计划").font(.system(size: 13, weight: .semibold)).foregroundColor(.secondary)
                        if let d = d, today, !d.items.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(d.doneSets)").font(.system(size: 40, weight: .bold, design: .rounded))
                                Text("/\(d.totalSets) 组").font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundColor(.secondary)
                            }
                            .monospacedDigit()
                            ProgressView(value: Double(d.doneSets), total: Double(max(1, d.totalSets))).tint(d.allDone ? .green : blueC)
                        } else if d == nil {
                            Text("打开 FitTime 一次就会显示").font(.caption).foregroundColor(.secondary)
                        } else if !today {
                            Text("打开 FitTime 更新今天的计划").font(.caption).foregroundColor(.secondary)
                        } else {
                            Text(d?.rest == true ? "好好恢复" : "今天没有计划").font(.system(size: 20, weight: .bold))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let d = d, today, !d.rest {
                        BigButton(title: d.allDone ? "再练一会" : "开始训练", act: "start", p: plain, offline: d.startOK == true, height: 52, corner: 16, armed: entry.armed)
                            .frame(width: 130)
                    }
                }
            }
            if let d = d, today, !d.items.isEmpty {
                Divider()
                let cur = d.live?.ex ?? d.next?.ex
                VStack(spacing: 7) {
                    ForEach(Array(d.items.prefix(7).enumerated()), id: \.offset) { _, it in
                        let done = it.done >= it.sets, now = !done && it.ex == cur
                        HStack(spacing: 8) {
                            Image(systemName: done ? "checkmark.circle.fill" : now ? "play.circle.fill" : "circle")
                                .foregroundColor(done ? .green : now ? blueC : .secondary)
                            Text(it.ex).font(.system(size: 15, weight: now ? .semibold : .regular)).lineLimit(1)
                                .foregroundColor(done ? .secondary : .primary)
                            Spacer(minLength: 4)
                            Text("\(it.done)/\(it.sets) 组").font(.system(size: 14)).monospacedDigit().foregroundColor(.secondary)
                        }
                    }
                    if d.items.count > 7 {
                        Text("还有 \(d.items.count - 7) 个动作").font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Spacer(minLength: 0)
            InfoLines(info: d?.info, now: entry.date, rows: 3).font(.system(size: 12)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(url("open"))
        .widgetBackground(Color(uiColor: .systemBackground))
    }
}

struct PlanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "plan", provider: Provider()) { PlanEntryView(entry: $0) }
            .configurationDisplayName("今天的计划")
            .description("今天做了几组、下一个动作；大号列出整个计划，训练中显示大计时")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct PlanEntryView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        if family == .systemLarge { PlanLargeView(entry: entry) } else { PlanView(entry: entry) }
    }
}

extension View {
    /// iOS 17 起小组件要用 containerBackground，16 用普通背景
    @ViewBuilder func widgetBackground(_ c: Color) -> some View {
        if #available(iOS 17.0, *) { containerBackground(c, for: .widget) } else { padding().background(c) }
    }
}

// MARK: 锁屏小组件（时间下面那排）：圆形 = 今天做了几组 / 休息倒数；长条 = 下一个动作或训练中的状态；一行 = 时间上面那行字。
// 只看、不放按钮（防误触）；点一下打开 App。颜色由系统统一着色（锁屏上只有单色）

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lock", provider: Provider()) { LockWidgetView(entry: $0) }
            .configurationDisplayName("FitTime 锁屏")
            .description("今天练了几组、下一个动作；训练中显示休息倒数")
            .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockWidgetView: View {
    let entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            default: inline
            }
        }
        .widgetURL(url("open"))
        .modifier(ClearBackground())
    }

    private var d: WidgetData? { entry.data }
    private var live: FitTimeAttributes.ContentState? { d?.live }
    private var stale: Bool { (live?.restEnd).map { $0 <= entry.date } ?? false }
    private var today: Bool { d?.isToday(entry.date) ?? false }
    private var resting: Bool { live?.phase == "rest" && !stale && live?.restAt != nil && live?.restEnd != nil }

    // 圆形：训练中休息 = 倒数圆环；没在训练 = 今天的组数
    @ViewBuilder private var circular: some View {
        if let l = live, resting, let a = l.restAt, let e = l.restEnd {
            ProgressView(timerInterval: a...e, countsDown: true) { Image(systemName: "hourglass") } currentValueLabel: {
                Text(timerInterval: a...e, countsDown: true).monospacedDigit().minimumScaleFactor(0.5)
            }
            .progressViewStyle(.circular)
        } else if let l = live {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: l.icon(stale)).font(.system(size: 13, weight: .bold))
                    Text(l.setsText.replacingOccurrences(of: " 组", with: "")).font(.system(size: 14, weight: .bold)).monospacedDigit().minimumScaleFactor(0.6)
                }
            }
        } else if today, let d = d, d.rest {
            ZStack { AccessoryWidgetBackground(); Image(systemName: "moon.zzz.fill").font(.system(size: 20)) }
        } else if today, let d = d, d.totalSets > 0 {
            Gauge(value: Double(d.doneSets), in: 0...Double(d.totalSets)) { Image(systemName: "dumbbell.fill") } currentValueLabel: {
                Text("\(d.doneSets)/\(d.totalSets)").monospacedDigit().minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircularCapacity)
        } else {
            ZStack { AccessoryWidgetBackground(); Image(systemName: "figure.strengthtraining.traditional").font(.system(size: 20)) }
        }
    }

    // 长条：三行
    @ViewBuilder private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let l = live {
                Label(l.short(stale) + (l.setsText.isEmpty ? "" : " · " + l.setsText), systemImage: l.icon(stale)).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                if resting, let e = l.restEnd {
                    Text(timerInterval: entry.date...max(entry.date, e), countsDown: true).font(.system(size: 22, weight: .bold)).monospacedDigit()
                } else if l.phase == "set", let a = l.setAt {
                    Text(a, style: .timer).font(.system(size: 22, weight: .bold)).monospacedDigit()
                } else {
                    Text(l.startAt, style: .timer).font(.system(size: 22, weight: .bold)).monospacedDigit()
                }
                if !l.detail.isEmpty { Text(l.detail).font(.caption).lineLimit(1).minimumScaleFactor(0.7) }
            } else if today, let d = d, d.rest {
                Label("今天休息", systemImage: "moon.zzz.fill").font(.headline)
                Text("好好恢复").font(.body)
                if let i = d.info { Text("本周 \(i.weekMin)" + (i.goalMin > 0 ? "/\(i.goalMin)" : "") + " 分钟").font(.caption) }
            } else if today, let d = d, d.totalSets > 0 {
                Label(d.allDone ? "今天的计划做完了" : "今天 \(d.doneSets)/\(d.totalSets) 组", systemImage: d.allDone ? "checkmark.circle.fill" : "dumbbell.fill").font(.headline).lineLimit(1)
                if let n = d.next { Text("下一个 \(n.ex)").font(.body).lineLimit(1).minimumScaleFactor(0.7); Text("\(n.done)/\(n.sets) 组").font(.caption) }
                else if let i = d.info { Text("本周 \(i.weekMin)" + (i.goalMin > 0 ? "/\(i.goalMin)" : "") + " 分钟").font(.caption) }
            } else {
                Label("FitTime", systemImage: "timer").font(.headline)
                if let i = d?.info {
                    Text("本周 \(i.weekMin)" + (i.goalMin > 0 ? "/\(i.goalMin)" : "") + " 分钟").font(.body)
                    if i.streak > 0 { Text("已连续练 \(i.streak) 天").font(.caption) }
                } else { Text("打开 FitTime 一次就会显示").font(.caption) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // 一行（时间上面）：系统只显示一行字和一个图标
    @ViewBuilder private var inline: some View {
        if let l = live, resting, let e = l.restEnd {
            Text("\(Image(systemName: "hourglass")) 休息 \(Text(timerInterval: entry.date...max(entry.date, e), countsDown: true))")
        } else if let l = live {
            Text("\(Image(systemName: l.icon(stale))) \(l.short(stale)) \(l.setsText)")
        } else if today, let d = d, d.rest {
            Text("\(Image(systemName: "moon.zzz.fill")) 今天休息")
        } else if today, let d = d, d.totalSets > 0 {
            let t = "\(d.doneSets)/\(d.totalSets) 组" + (d.next.map { " · \($0.ex)" } ?? "")
            Text("\(Image(systemName: "dumbbell.fill")) \(t)")
        } else {
            Text("\(Image(systemName: "timer")) FitTime")
        }
    }
}

/// iOS 17 起小组件要声明背景：锁屏的用透明（系统自己画）
struct ClearBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) { content.containerBackground(for: .widget) { Color.clear } } else { content }
    }
}
