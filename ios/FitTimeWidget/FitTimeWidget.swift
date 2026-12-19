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
        StaticControlConfiguration(kind: "next", provider: NextProvider()) { armed in
            // 2.28 轮到「开始」时按两下才算：第一下变成「再按一下开始」，5 秒没按第二下就变回去
            ControlWidgetButton(action: TrainingActionIntent("next")) {
                Label(armed ? "再按一下开始" : "FitTime 下一步", systemImage: "figure.strengthtraining.traditional")
            }
        }
        .displayName("FitTime 下一步")
        .description("做完记一组、换右边、继续：按现在该做的那一步；「开始」要按两下")
    }
}

/// 「开始」是不是按过一下、等第二下
@available(iOS 18.0, *)
struct NextProvider: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { SharedStore.read()?.armed() ?? false }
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

/// 大按钮（方案 A）：整块都能点。iOS 17 起能不打开 App 就做的直接做，别的打开 App 再替你点。
/// 「开始训练」「开始第 N 组」要点两下：armed = 已经点过一下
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
            TapButton(intent: TrainingActionIntent(act)) { label($0, ask: armed || ($0 && act == "setstart")) }
        } else {
            Link(destination: url(act)) { label(false, ask: act == "start" && armed) }
        }
    }
    /// busy = 刚点下去还没做完；ask = 「开始训练」点过一下了（第一下点完马上就是这个样子）
    private func label(_ busy: Bool, ask confirm: Bool) -> some View {
        let wait = busy && !(confirm && !armed)
        return ButtonFace(text: wait ? SessionAct.busyText(act) : confirm ? "再点一下开始" : title,
                          fg: confirm ? .black : primary ? p.btnText : p.btn2Text,
                          bg: confirm ? Color(red: 1, green: 0.62, blue: 0.04) : primary ? p.btn : p.btn2,
                          height: height, corner: corner, busy: wait)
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
    var armed = false // 「开始第 N 组」点过一下
    var body: some View {
        if #available(iOS 17.0, *), offline {
            TapButton(intent: TrainingActionIntent(act)) { label($0) }
        } else {
            Link(destination: url(act)) { label(false) }
        }
    }
    private func label(_ busy: Bool) -> some View {
        let ask = armed || (busy && act == "setstart"), wait = busy && (armed || act != "setstart")
        return Text(wait ? SessionAct.busyText(act) : ask ? "再点一下开始" : title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .background(ask ? armOrange : filled ? Color.white : Color.white.opacity(0.22), in: Capsule())
            .foregroundColor(ask ? .black : filled ? tint : .white)
            .opacity(wait ? 0.6 : 1)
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
                    ActionPill(title: b.title, act: b.act, tint: tint, offline: s.offline(b.act), filled: i == 0, armed: b.act == "setstart" && s.armed())
                }
            }
        }
    }
}

struct FitTimeLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FitTimeAttributes.self) { ctx in
            LockView(s: ctx.state, stale: ctx.state.over(ctx.isStale)) // 底色（半透明，深浅色各一种）在 LockView 里按深浅色设；圆角是系统画的
                .widgetURL(url("open"))
        } dynamicIsland: { ctx in
            let s = ctx.state, stale = s.over(ctx.isStale), c = s.bg(stale)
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
        completion(context.isPreview ? placeholder(in: context) : Entry(date: Date(), data: SharedStore.read()?.shown()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // 直接读 App 存在共用文件夹里的；App 有变化会叫小组件刷新，不用定时来取
        let now = Date(), d = SharedStore.read()?.shown(now), arm = StartArm.until
        var entries = [Entry(date: now, data: d, armed: arm != nil)]
        if let a = arm { entries.append(Entry(date: a, data: d)) } // 5 秒没点第二下：变回「开始训练」
        if let a = d?.live?.arm, a > now { entries.append(Entry(date: a, data: d)) } // 「开始第 N 组」也一样
        // 休息到点那一刻换成「休息够了」；过了半夜换成新的一天
        if let e = d?.live?.restEnd, e > now { entries.append(Entry(date: e, data: d)) }
        let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(86400))
        entries.append(Entry(date: midnight, data: d?.shown(midnight)))
        if let u = d?.liveUntil, u > now { entries.append(Entry(date: u, data: d?.shown(u))) } // 太久没变化：当作已经结束
        entries.sort { $0.date < $1.date }
        // 2.31 训练中隔一会自己再读一次；没在训练就等 App 叫
        completion(Timeline(entries: entries, policy: (d?.nextRead(now)).map { .after($0) } ?? .never))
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
                        if let b = list.first { BigButton(title: b.title, act: b.act, p: p, offline: s.offline(b.act), armed: b.act == "setstart" && s.armed(entry.date)) }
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
                                    BigButton(title: b.title, act: b.act, p: p, primary: i == 0, offline: s.offline(b.act), height: nil, corner: 16, armed: b.act == "setstart" && s.armed(entry.date))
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
        StaticConfiguration(kind: "training", provider: Provider()) { TrainingView(entry: $0).hardSwitch($0) }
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
                            BigButton(title: b.title, act: b.act, p: p, primary: i == 0, offline: s.offline(b.act), height: 52, corner: 16, armed: b.act == "setstart" && s.armed(entry.date))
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
        StaticConfiguration(kind: "plan", provider: Provider()) { PlanEntryView(entry: $0).hardSwitch($0) }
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
    /// 2.31 训练中 ↔ 没在训练是两个画面：直接换，不渐变（系统晚了才换时，不会新旧叠在一起）
    func hardSwitch(_ e: Entry) -> some View { id(e.data?.live != nil).transition(.identity) }

    /// iOS 17 起小组件要用 containerBackground，16 用普通背景
    @ViewBuilder func widgetBackground(_ c: Color) -> some View {
        if #available(iOS 17.0, *) { containerBackground(c, for: .widget) } else { padding().background(c) }
    }
}

// MARK: 锁屏小组件（时间下面那排）：圆形 = 今天做了几组 / 休息倒数；长条 = 下一个动作或训练中的状态；一行 = 时间上面那行字。
// 只看、不放按钮（防误触）；点一下打开 App。颜色由系统统一着色（锁屏上只有单色）

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lock", provider: Provider()) { LockWidgetView(entry: $0).hardSwitch($0) }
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
