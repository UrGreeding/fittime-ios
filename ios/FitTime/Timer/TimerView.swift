import SwiftUI
import UIKit

/// 原生计时页的数据：网页给的训练状态 + 补充信息 + 今天的计划；点了什么交给 send
@MainActor
final class TimerModel: ObservableObject {
    @Published var session: OfflineSession?
    @Published var info = TimerInfo()
    @Published var plan: [PlanItem] = []
    /// App 2.0：网页计时页上的计划面板、一起练的卡片，翻译成一串原生的行（web/native.js 的 tp）；nil = 网页上没有这块
    @Published var panel: [MNode]?
    @Published var room: [MNode]?
    /// 要打开计划面板（「先选一个动作」）
    @Published var showPanel = false
    /// 2.32 签名快到期还没续上：开始前顶上一条提示
    @Published var sign: Signing.Note?
    /// 2.22：要换到别的页（比如「管理周期和我存的计划 ›」去设置）：计时页自己弹的面板（计划、全部组）也收掉。
    /// 以前只关了上面那层「换」，下面的计划面板还盖着，看着点了没反应
    @Published var closeSheets = 0
    /// 2.28 点了「开始第 N 组」：到这个时刻之前能撤销
    @Published var undoUntil: Date?
    static let undoSec: TimeInterval = 5
    func canUndo(_ now: Date) -> Bool { (undoUntil.map { $0 > now } ?? false) && session?.can(.unset) == true }
    /// 正在重量 / 次数框里打字（键盘开着）：显示键盘上方的「完成」
    @Published var editing = false
    /// 2.22：重量 / 次数框里打了、还没收键盘的数（weight, 值）。点别的按钮前先记下它（以前要收了键盘才记：
    /// 打完重量直接点「记一组」，这组记的是旧重量）
    var typed: (Bool, Double)?
    /// 收键盘（不管焦点在哪个框）
    func endEditing() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
    /// 面板里点了 / 改了：回到网页的同一个元素上做（ftMirror）
    var act: (String, String, Any?) -> Void = { _, _, _ in }
    /// 截图测试用：固定时间（平时 nil = 跟着走）
    var fixedNow: Date?
    var send: (TimerCommand) -> Void = { _ in }

    func face(_ now: Date) -> TimerFace {
        var f = TimerFace.make(session, info: info, plan: plan, now: fixedNow ?? now)
        // 2.22 圆环匀速走：数字每秒才变一次，外圈这一秒就用整秒时间匀速走到下一秒的位置（以前 0.5 秒走完、停 0.5 秒，一顿一顿）。
        // 下一秒换了阶段（休息够了、换组）就不走，到时候直接跳
        if fixedNow == nil, let s = session, s.started, !s.paused {
            let n = TimerFace.make(session, info: info, plan: plan, now: now.addingTimeInterval(1))
            if n.key == f.key && abs(n.progress - f.progress) < 0.2 { f.ringTo = n.progress }
        }
        return f
    }
}

extension TimerFace.Tint {
    var color: Color {
        switch self {
        case .gray: return Color(.systemGray3)
        case .blue: return Color(.systemBlue)
        case .purple: return Color(.systemPurple)
        case .green: return Color(.systemGreen)
        case .orange: return Color(.systemOrange)
        case .red: return Color(.systemRed)
        }
    }
}

/// 计时页：上面标题，中间圆环，下面当前动作卡片（重量次数 ＋ −）、大按钮、暂停 / 结束、计划。
/// 「计划 ›」「全部组 ›」从下面拉出面板；右上角进专注模式（只留圆环和大按钮，标签栏藏起来）
struct TimerView: View {
    @ObservedObject var m: TimerModel
    @State private var sheet: TimerSheet?
    @State private var focus = false
    @State private var auto = FocusAuto()

    var body: some View {
        ZStack(alignment: .bottom) {
            // 键盘出来时页面不跟着缩（不然顶上一排、圆环都被压变形）；输入框在卡片里，键盘挡不到
            // 训练中每 0.5 秒刷新；没开始 / 暂停时没有走动的数字，30 秒一次就够（省电：不然开着 App 不练也一直重算整页）
            TimelineView(.periodic(from: Self.anchor(m.session), by: Self.tick(m.session))) { ctx in
                content(m.face(ctx.date))
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            if m.editing { doneBar }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .onChange(of: sheet != nil) { if $0 { Hub.shared.root?.blur.start() } } // 2.56 弹窗后面虚化
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .plan:
                    if m.panel != nil { PanelSheet(m: m, close: { sheet = nil }) } else { PlanSheet(m: m, close: { sheet = nil }) }
                case .sets: SetsSheet(m: m)
                case .room: RoomSheet(m: m, close: { sheet = nil })
                case .log: NavigationStack {
                    ExLogView(ex: m.info.cur)
                        .toolbar { if UIDevice.current.userInterfaceIdiom != .phone { ToolbarItem(placement: .confirmationAction) { Button("完成") { sheet = nil } } } } // 2.51 只能看的：手机上往下拉关，不放「完成」
                }
                }
            }
            .background(SheetFitter(training: m.session?.started == true))
            // 2.22：一弹出来就是这几档（训练中半屏、没开始满屏），不先满屏再缩，背景不跳
            .presentationDetents(m.session?.started == true ? [.medium, .large] : [.large])
        }
        .fullScreenCover(isPresented: $focus) { FocusView(m: m, close: { focus = false; auto.closed() }, onSize: { orient($0) }) }
        // iPhone 训练中横过来：自动进专注模式；转回竖屏自动退出（只退自动进的那次）。iPad 不自动
        .background(GeometryReader { g in
            Color.clear
                .onAppear { orient(g.size) }
                .onChange(of: g.size) { orient($0) }
        })
        .onChange(of: m.session?.started == true) { on in
            if !on { focus = false; sheet = nil; auto = FocusAuto() } else { orient(nil) }
        }
        .onChange(of: m.closeSheets) { _ in sheet = nil; focus = false }
        .onChange(of: m.showPanel) { on in if on { m.showPanel = false; focus = false; sheet = .plan } }
    }

    @State private var lastSize: CGSize = .zero
    @State private var midH: CGFloat = 0 // 2.49 卡片要多高（量出来的）
    /// 2.22 训练中 / 暂停都每秒刷新一次，正好在数字变的那一刻（以前每 0.5 秒、对不上整秒：一个数字有时停 0.5 秒、有时 1.5 秒）
    static func tick(_ s: OfflineSession?) -> TimeInterval { s?.started != true ? 30 : 1 }
    /// 秒数是四舍五入的：训练中在 开始 + 暂停总长 + k.5 秒时变，暂停时在 暂停那刻 − 以前暂停总长 + k.5 秒时变；多等 30 毫秒保证已经变了
    static func anchor(_ s: OfflineSession?) -> Date {
        guard let s = s, s.started else { return .now }
        let ms = s.pausedAt.map { $0 - s.pausedMs.truncatingRemainder(dividingBy: 1000) } ?? (s.startedAt + s.pausedMs)
        // 起点挪到最近一次「数字变」的时刻（不晚于现在）：从很久以前起算，系统可能要从那时一秒一秒数过来
        let now = Date().timeIntervalSince1970 * 1000, at = ms + 530
        let back = (now - at).truncatingRemainder(dividingBy: 1000)
        return Date(timeIntervalSince1970: (now - (back < 0 ? back + 1000 : back)) / 1000)
    }

    private func orient(_ size: CGSize?) {
        if let size = size { lastSize = size }
        guard lastSize != .zero else { return }
        let want = auto.update(phone: UIDevice.current.userInterfaceIdiom == .phone, land: lastSize.width > lastSize.height,
                               started: m.session?.started == true && m.session != nil, focus: focus)
        // 2.55 开着窗口（改一组…）时不自动进：系统会把窗口一起关掉，Hub 还当它开着，之后又突然弹出来
        if want == true, !focus, !(AppState.shared.hub?.stack.isEmpty ?? true) { return }
        if let w = want, w != focus { if w { sheet = nil; m.endEditing() }; focus = w }
    }

    /// 键盘上方一条「完成」（跟着键盘走）
    private var doneBar: some View {
        HStack {
            Spacer()
            Button { m.endEditing() } label: { Text("完成").font(.body.weight(.semibold)).padding(.horizontal, 16).frame(height: 44) }
        }
        .background(.bar)
        .transition(.opacity)
    }

    /// 排版跟着屏幕：横屏（iPhone 横过来、iPad 横屏）左右两栏 —— 左边圆环，右边动作卡片和按钮（同网页平板横屏）；
    /// 竖屏一列，iPad 竖屏太宽时内容最宽 640、居中
    @ViewBuilder private func content(_ f: TimerFace) -> some View {
        GeometryReader { g in
            if g.size.width > g.size.height && g.size.width >= 600 {
                wide(f, g.size)
            } else {
                tall(f, rect: !Self.roomy(g.size)).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
        }
    }

    /// 2.23：平板地方够，还是圆环；手机用矩形（圆一被挤小，里面的字就看不清、压到圈上）
    static func roomy(_ s: CGSize) -> Bool { min(s.width, s.height) >= 600 }

    private func wide(_ f: TimerFace, _ size: CGSize) -> some View {
        let short = size.height < 500 // iPhone 横屏：顶上一行小标题
        let rect = !Self.roomy(size)
        let side = min(460, max(320, size.width * 0.44))
        return VStack(spacing: 0) {
            header(f, compact: short, rect: rect)
            HStack(alignment: .center, spacing: short ? 20 : 32) {
                VStack(spacing: 10) {
                    GeometryReader { r in
                        Group {
                            if rect { TimerRect(f: f, height: min(r.size.height, TimerRect.full + 18)) }
                            else { TimerRing(f: f, size: max(120, min(r.size.width - 8, r.size.height - 8, 520))) }
                        }
                        .frame(width: r.size.width, height: r.size.height)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if m.editing { m.endEditing() } }
                    if !f.roomLine.isEmpty { roomStrip(f) }
                }
                .frame(maxWidth: .infinity)
                // 放得下就竖着居中；放不下（iPhone 横屏）只有右边这一栏上下滑
                ViewThatFits(in: .vertical) {
                    controls(f)
                    ScrollView(showsIndicators: false) { controls(f).padding(.vertical, 8) }
                }
                .frame(width: side)
                .frame(maxHeight: .infinity)
            }
            .padding(.top, short ? 4 : 12)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    /// 右边一栏：登录提示、动作卡片 / 开始前选运动、加时间、按钮
    private func controls(_ f: TimerFace) -> some View {
        VStack(spacing: 0) {
            if !m.info.auth.isEmpty && m.session?.started != true { authBanner.padding(.bottom, 10) }
            if let s = m.sign, m.session?.started != true { signBanner(s).padding(.bottom, 10) }
            if m.session?.started == true { card(f) } else { StartCard(m: m, f: f) }
            buttons(f)
        }
    }

    /// 2.45（照网页 1.37.14）休息时：[+30秒 ▾] 和「开始第 N 组」一排；「直接记一组」按钮；计划、全部组、暂停、结束一排四个
    @ViewBuilder private func buttons(_ f: TimerFace) -> some View {
        UndoRow(m: m, f: f).padding(.top, m.undoUntil == nil && !f.doing ? 0 : 10)
        if let b = f.main {
            HStack(spacing: 10) {
                if f.adds { RestPick(m: m).frame(width: 124) }
                MainButton(m: m, b: b)
            }.padding(.top, 12)
        } else if f.adds { AddsRow(m: m).padding(.top, 10) }
        if let l = f.link {
            Button { m.send(l.cmd) } label: { Text(l.title).font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 44) }
                .foregroundColor(.accentColor)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, 10)
        }
        if !f.row.isEmpty && (!f.footLeft.isEmpty || !f.footRight.isEmpty) {
            HStack(spacing: 8) {
                if !f.footLeft.isEmpty { FootButton(title: Self.shortFoot(f.footLeft)) { sheet = .plan } }
                if !f.footRight.isEmpty { FootButton(title: f.footRight) { sheet = .sets } }
                ForEach(f.row, id: \.title) { RowButton(m: m, b: $0, height: 40) }
            }.padding(.top, 10)
        } else {
            if !f.row.isEmpty {
                HStack(spacing: 10) { ForEach(f.row, id: \.title) { RowButton(m: m, b: $0) } }.padding(.top, 10)
            }
            foot(f).padding(.top, 10)
        }
    }

    /// 一排四个时「计划 3 / 5 · 还要约 18 分钟」只写「计划 3 / 5」（还要多久计时卡片里有）
    static func shortFoot(_ t: String) -> String {
        t.components(separatedBy: " · ").first.map { $0.hasSuffix("›") ? $0 : $0 + " ›" } ?? t
    }

    @ViewBuilder private func tall(_ f: TimerFace, rect: Bool) -> some View {
        VStack(spacing: 0) {
            header(f, rect: rect)
            if !m.info.auth.isEmpty && m.session?.started != true { authBanner.padding(.top, 8) }
            if let s = m.sign, m.session?.started != true { signBanner(s).padding(.top, 8) }
            if rect {
                // 2.48 矩形占满剩下的高度（下面的卡片、按钮挨在一起放到底），大时间跟着变大；东西多放不下时矩形收成两行
                // 2.49 矩形和中间的卡片一起分这块高度：卡片放得下 → 矩形拿剩下的；放不下 → 矩形收到最小、卡片里面上下滑，
                // 下面的按钮一直在底栏上面（用户截图：计划 8 个动作时「今天的计划 ›」被底栏挡住）
                GeometryReader { g in
                    let s = Self.split(g.size.height, mid: midH)
                    VStack(spacing: 0) {
                        TimerRect(f: f, height: s.rect)
                            .contentShape(Rectangle())
                            .onTapGesture { if m.editing { m.endEditing() } }
                            .padding(.top, 10).padding(.bottom, 10)
                        ScrollView(.vertical, showsIndicators: s.scroll) {
                            mid(f).background(GeometryReader { p in Color.clear.preference(key: MidHeight.self, value: p.size.height) })
                        }
                        .frame(height: s.mid).scrollDisabled(!s.scroll)
                        // 2.50 要滑时这块按卡片的圆角切：以前下边缘被直接切平，像没画完
                        .clipShape(RoundedRectangle(cornerRadius: s.scroll ? 14 : 0, style: .continuous))
                    }
                }
                .frame(minHeight: TimerRect.small + 20)
                .onPreferenceChange(MidHeight.self) { midH = $0 }
            } else {
                GeometryReader { g in
                    TimerRing(f: f, size: max(120, min(ringSize(f), g.size.height - 20)))
                        .frame(width: g.size.width, height: g.size.height)
                }
                .frame(minHeight: 140)
                .contentShape(Rectangle())
                .onTapGesture { if m.editing { m.endEditing() } } // 点圆环那块也收键盘
                mid(f)
            }
            VStack(spacing: 0) { buttons(f) }.fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    /// 计时下面、按钮上面：一起练那条 + 卡片
    private func mid(_ f: TimerFace) -> some View {
        VStack(spacing: 0) {
            if !f.roomLine.isEmpty { roomStrip(f).padding(.bottom, 10) }
            Group { if m.session?.started == true { card(f) } else { StartCard(m: m, f: f) } }.fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 2.49 手机竖屏：矩形（上下各 10 空）和卡片分 total 这么高。mid = 卡片要多高。返回矩形高、卡片那块高、卡片要不要滑
    static func split(_ total: CGFloat, mid: CGFloat) -> (rect: CGFloat, mid: CGFloat, scroll: Bool) {
        let rect = max(TimerRect.small, total - 20 - mid), room = max(0, total - 20 - rect)
        return (rect, room, mid > room + 0.5)
    }

    private func header(_ f: TimerFace, compact: Bool = false, rect: Bool = false) -> some View {
        let inRect = rect && m.session?.started != true // 还没开始：今天练什么、今日 / 本周 / 连续都在矩形里，标题下面不重复
        return HStack(alignment: compact ? .center : .top) {
            if compact { // iPhone 横屏：标题和副标题一行，省出高度给圆环
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("训练").font(.title2.bold())
                    Text(inRect ? "" : [f.subtitle, f.sum].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.8).monospacedDigit()
                }
            } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("训练").font(.largeTitle.bold())
                if !inRect { Text(f.subtitle).font(.subheadline).foregroundColor(.secondary).lineLimit(1).monospacedDigit() }
                if !f.sum.isEmpty && !rect { Text(f.sum).font(.footnote).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.8).monospacedDigit() }
            }
            }
            Spacer()
            HStack(alignment: .center, spacing: 8) { // 同步和专注按钮一样高、在一条线上（2.12）
                if let c = f.sync { syncPill(f.syncText, c) }
                if m.session?.started == true && !f.ro {
                    Button { focus = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.body.weight(.semibold)).frame(width: 36, height: 36)
                            .background(Color.btnFill, in: Circle())
                    }
                    .accessibilityLabel("专注模式")
                }
            }
            .padding(.top, compact ? 0 : 3)
        }
        .padding(.top, compact ? 8 : 39)
    }

    /// 顶上的同步状态（和网页顶栏一样：点 + 字）。2.20：点一下直接同步（和网页一样）；只在本机记录时点了去登录。
    /// 以前（2.12～2.19）是个小菜单：立即同步 / 同步设置，多点一下
    private func syncPill(_ t: String, _ c: TimerFace.Tint) -> some View {
        Button { m.send(.syncNow) } label: {
            HStack(spacing: 6) {
                Circle().fill(c == .green ? Color.green : c == .orange ? Color.orange : c == .red ? Color.red : Color.gray).frame(width: 8, height: 8)
                Text(t).font(.footnote.weight(.medium)).foregroundColor(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background(Color.btnFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("同步：\(t)")
    }

    /// 圆环大小：多了一行（顶上三个数、一起练、登录提示）就小一点，整页不挤
    private func ringSize(_ f: TimerFace) -> CGFloat {
        let started = m.session?.started == true
        if !started { return !m.info.auth.isEmpty ? 176 : 208 } // 2.12：大一点 // 还没开始：圆里只有「还没开始 00:00」，小一点给下面的卡片让地方（2.7）
        var s: CGFloat = !f.sum.isEmpty ? 220 : 236
        if !f.roomLine.isEmpty { s -= started ? 24 : 12 }
        if !m.info.auth.isEmpty && !started { s = min(s, 200) }
        return s
    }

    /// 「这台服务器需要登录」：点「登录」去设置里的云端同步
    private var authBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("这台服务器需要登录").font(.subheadline.weight(.semibold))
            Text(m.info.auth).font(.footnote).foregroundColor(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { m.send(.login) } label: { Text("登录").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 44) }
                    .foregroundColor(.white).background(Color(.systemBlue), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button { m.send(.localOnly) } label: { Text("只在本机记录").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 44) }
                    .foregroundColor(.accentColor).background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 2.32「App 签名还有 1 天到期」：点「去续签」打开服务器上的签名管理网页（要连着家里网络）
    private func signBanner(_ s: Signing.Note) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(s.title, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundColor(Color(.systemOrange))
            Text(s.text).font(.footnote).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            if let u = s.url {
                Link(destination: u) { Text("去续签").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 44) }
                    .foregroundColor(.accentColor).background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 一起练：房间号、轮到谁；点开是房间卡片（每个人在做什么、轮到我 / 跳过 / 离开）
    private func roomStrip(_ f: TimerFace) -> some View {
        HStack(spacing: 10) {
            Button { if m.room != nil { sheet = .room } } label: {
                HStack {
                    Text(f.roomLine).font(.subheadline.weight(.semibold)).foregroundColor(.primary).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
            }
            if f.take {
                Button { m.send(.room("take")) } label: { Text("轮到我").font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(height: 34) }
                    .foregroundColor(.white).background(Color(.systemBlue), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 2.22：这个动作这次已经做了的组（网页卡片下面那块，只放当前动作的；别的动作在「全部组」里），点一下改
    @ViewBuilder private var doneChips: some View {
        if let s = m.session, s.strength, let ex = s.head?.ex {
            let ds = Array((s.done ?? []).enumerated().filter { $0.element.ex == ex })
            if !ds.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(ds.enumerated()).reversed(), id: \.offset) { n, x in // 2.28 新的在最前：刚做完的那组不用滑就能点
                            SwiftUI.Button { m.send(.editSet(x.offset)) } label: {
                                Text("\(n + 1)  \(SetsSheet.value(x.element, s))").font(.subheadline.weight(.semibold)).monospacedDigit()
                                    .lineLimit(1).padding(.horizontal, 12).frame(height: 32)
                                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain).foregroundColor(.primary)
                            .accessibilityLabel("改第 \(n + 1) 组")
                        }
                    }
                }
                .id("\(ex)\(ds.count)") // 记了新的一组、换了动作：回到最左边
            }
        }
    }

    private func card(_ f: TimerFace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Ico.text(f.cardTitle).font(.headline).lineLimit(1)
                Spacer()
                Text(f.cardCount).font(.subheadline).foregroundColor(.secondary).monospacedDigit()
            }
            if f.segOf > 0 { SetSegs(done: f.segDone, of: f.segOf) }
            if let w = f.weight, let r = f.reps {
                HStack(spacing: 10) {
                    WeightStepper(m: m, value: w, weight: true)
                    WeightStepper(m: m, value: r, weight: false)
                }
            }
            if !f.prog.isEmpty {
                HStack(alignment: .center, spacing: 10) {
                    Ico.text(f.prog).font(.footnote).foregroundColor(f.progUp ? .green : .orange).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let b = f.useProg {
                        SwiftUI.Button { m.send(b.cmd) } label: {
                            Text(b.title).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 34)
                                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain).foregroundColor(.accentColor)
                    }
                }
            }
            if !f.hint.isEmpty || m.info.lg {
                HStack(spacing: 10) {
                    Text(f.hint).font(.footnote).foregroundColor(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    if m.info.lg {
                        SwiftUI.Button { m.endEditing(); sheet = .log } label: {
                            Text("以前练的").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 34).fixedSize()
                                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain).foregroundColor(.accentColor)
                    }
                }
            }
            doneChips
            if !f.next.isEmpty { Label(f.next, systemImage: "arrow.turn.down.right").font(.footnote).foregroundColor(.secondary).lineLimit(1) }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 最下面「计划」「全部组」：灰底按钮（和暂停 / 结束同一种），点开面板
    @ViewBuilder private func foot(_ f: TimerFace) -> some View {
        if !f.footLeft.isEmpty || !f.footRight.isEmpty {
            HStack(spacing: 10) {
                if !f.footLeft.isEmpty { FootButton(title: f.footLeft) { sheet = .plan } }
                if !f.footRight.isEmpty { FootButton(title: f.footRight) { sheet = .sets }.frame(width: 104) } // 「全部组」固定宽，计划占剩下的
            }
        }
    }
}

/// 2.23 正在第几组：计划几组就几格，做完绿、现在蓝（高一点）、没做灰
struct SetSegs: View {
    let done: Int, of: Int
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<of, id: \.self) { i in
                Capsule().fill(i < done ? Color.green : i == done ? Color(.systemBlue) : Color(.systemGray4)).frame(height: i == done ? 10 : 6)
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

/// 2.49 量卡片要多高
struct MidHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

enum TimerSheet: String, Identifiable { case plan, sets, room, log; var id: String { rawValue } }

/// 2.23 手机计时页的矩形（和手机网页一样）：边框 = 这一组 / 这次休息，里面细线 = 整个训练还剩多少
struct TimerRect: View {
    static let full: CGFloat = 178, small: CGFloat = 104
    let f: TimerFace
    let height: CGFloat
    /// 矮到居中的大时间放不下：第几组和时间放一行。休息时按钮多一排，矩形约 155 高，时间小一号照样居中
    static func isCompact(_ h: CGFloat) -> Bool { h < 140 }
    /// 2.48 矩形能比 178 高（占满剩下的地方）：再高时大时间慢慢变大，最大 96
    static func timeSize(_ h: CGFloat) -> CGFloat { isCompact(h) ? 38 : h <= full ? min(62, (h - 91) / 1.2) : min(96, 62 + (h - full) * 0.25) }
    private var compact: Bool { Self.isCompact(height) }
    @Environment(\.colorScheme) private var scheme

    private var started: Bool { f.noTint != nil }
    private var line: CGFloat { 8 }
    private var bigColor: Color { f.bigTint?.color ?? (f.ring == .red ? .red : f.ring == .orange && !f.doing ? f.ring.color : .primary) }

    private var no: some View {
        Text(f.no).font(.system(size: compact ? 22 : 25, weight: .heavy)).foregroundColor(f.noTint?.color ?? .primary).lineLimit(1).minimumScaleFactor(0.6).layoutPriority(1)
    }
    private var right: some View {
        HStack(spacing: 6) {
            Text(f.right).font(.system(size: compact ? 14 : 16, weight: .semibold)).foregroundColor(started ? .primary : .secondary)
                .multilineTextAlignment(compact ? .leading : .trailing).lineLimit(2).minimumScaleFactor(0.75)
            if !f.side.isEmpty { SideTag(text: f.side, size: 13) }
        }
    }
    private var time: some View {
        Text(f.big).font(.system(size: Self.timeSize(height), weight: .bold, design: .rounded)).monospacedDigit().foregroundColor(bigColor)
            .opacity(f.dim ? 0.45 : 1).lineLimit(1).minimumScaleFactor(0.5)
    }

    var body: some View {
        VStack(spacing: 0) {
            if compact {
                HStack(spacing: 10) { no; right; Spacer(minLength: 0); time.layoutPriority(1) }
            } else {
                HStack(spacing: 10) { no; Spacer(minLength: 0); right }.frame(minHeight: 30)
                Spacer(minLength: 0)
                time
            }
            Spacer(minLength: 0)
            if let i = f.inner {
                // 走得慢：不加动画，省电
                GeometryReader { g in
                    Capsule().fill(Color(.systemGray5))
                    Capsule().fill(TimerRing.allColor(scheme)).frame(width: g.size.width * CGFloat(max(0, min(1, i))))
                }
                .frame(height: 5).padding(.bottom, 6)
            }
            HStack(spacing: 8) {
                if started {
                    Text(f.left).foregroundColor(.secondary)
                    Spacer(minLength: 0)
                    Text(f.innerText).foregroundColor(TimerRing.allColor(scheme))
                } else {
                    ForEach(Array(f.sums.enumerated()), id: \.offset) { i, t in
                        if i > 0 { Spacer(minLength: 0) }
                        Text(t).foregroundColor(.secondary)
                    }
                }
            }
            .font(.system(size: 14)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).frame(minHeight: 17)
        }
        .padding(.horizontal, 22).padding(.top, compact ? 14 : 17).padding(.bottom, compact ? 14 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity).frame(height: height)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .circular))
        .overlay {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .circular).strokeBorder(Color(.systemGray5), lineWidth: line)
                RingArc(from: f.progress, to: f.ringTo, key: f.key, color: UIColor(TimerRing.outer(f, scheme)), width: line, corner: 24)
            }
            .allowsHitTesting(false)
        }
    }
}

/// 左边 / 右边：紫色标签
struct SideTag: View {
    let text: String, size: CGFloat
    var body: some View {
        Text(text).font(.system(size: size, weight: .bold)).foregroundColor(.white).lineLimit(1).fixedSize()
            .padding(.horizontal, size * 0.6).padding(.vertical, size * 0.18)
            .background(Color(red: 0x8b / 255, green: 0x45 / 255, blue: 0xc9 / 255), in: Capsule())
    }
}

/// 圆环 + 中间三行字
struct TimerRing: View {
    let f: TimerFace
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    /// 外圈颜色：休息倒数时跟着剩下的比例 青 → 黄 → 橙（网页 restHue：hsl(25 + 165 × 剩下, 85%, 55%)，浅色时调深）
    private var outer: Color { Self.outer(f, scheme) }
    static func outer(_ f: TimerFace, _ scheme: ColorScheme) -> Color {
        guard let h = f.hue else { return f.ring.color }
        return Color(hue: (25 + 165 * max(0, min(1, h))) / 360, saturation: scheme == .light ? 0.9 : 0.75, brightness: scheme == .light ? 0.6 : 0.93)
    }
    private var innerColor: Color { Self.allColor(scheme) }
    static func allColor(_ scheme: ColorScheme) -> Color { scheme == .light ? Color(red: 0x7c / 255, green: 0x5c / 255, blue: 0xdb / 255) : Color(red: 0xa7 / 255, green: 0x8b / 255, blue: 0xfa / 255) }

    var body: some View {
        let line = size * 0.055, big = size * 0.235
        let hasInner = f.inner != nil, iw = size * 0.032, gap = size * 0.03
        let innerSize = size - 2 * (line + gap) - iw
        ZStack {
            // 外圈：这一组 / 这次休息（分 4 段）
            Circle().stroke(Color(.systemGray5), lineWidth: line)
            // 2.22 外圈交给系统动画层画（RingArc）：每秒一次，系统在后台用 1 秒匀速走到下一秒的位置，限 20~30 帧；
            // App 不用每帧重算（以前 SwiftUI 动画每帧在主线程重画，走 0.5 秒停 0.5 秒）
            RingArc(from: f.progress, to: f.ringTo, key: f.key, color: UIColor(outer), width: line)
            Ticks(n: 4, width: line).stroke(Color(.systemGroupedBackground), lineWidth: max(2, size * 0.011))
            // 内圈：整个训练还剩多少（分 6 段）
            if let inner = f.inner {
                Group {
                    Circle().stroke(Color(.systemGray6), lineWidth: iw)
                    // 内圈走得慢：不加动画、按千分之一跳（看不出来；加动画会一直按屏幕刷新率重画，费电）
                    Circle().trim(from: 0, to: (max(0, min(1, inner)) * 1000).rounded() / 1000)
                        .stroke(innerColor, style: StrokeStyle(lineWidth: iw, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                    Ticks(n: 6, width: iw).stroke(Color(.systemGroupedBackground), lineWidth: max(2, size * 0.011))
                }
                .frame(width: innerSize, height: innerSize)
            }
            VStack(spacing: 3) {
                // 2.23：第几组写大号粗体蓝字（放不下自动缩，不超出圆环）；暂停、一起练等别人时还是写状态（小灰字）
                Text(f.top).font(.system(size: size * (f.bigNo ? 0.1 : 0.064), weight: f.bigNo ? .heavy : .regular))
                    .foregroundColor(f.doing ? Color(.systemOrange) : f.bigNo ? Color(.systemBlue) : .secondary).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: size * 0.5)
                // 2.21：动作名单独一行（分左右的「左边 / 右边」跟在后面）；名字长就缩小，最多两行，不截断
                if !f.exName.isEmpty || !f.side.isEmpty {
                    HStack(alignment: .center, spacing: size * 0.02) {
                        if !f.exName.isEmpty {
                            Text(f.exName).font(.system(size: size * 0.062, weight: .semibold)).multilineTextAlignment(.center)
                                .lineLimit(2).minimumScaleFactor(0.6)
                        }
                        if !f.side.isEmpty { // 2.23：左边 / 右边是紫色标签（和网页一样），和动作名上下居中
                            SideTag(text: f.side, size: size * 0.05)
                        }
                    }
                }
                Text(f.big)
                    .font(.system(size: big, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundColor(f.bigTint?.color ?? (f.ring == .red ? Color.red : f.ring == .orange && !f.dim && !f.doing ? f.ring.color : f.ring != .gray && !f.doing && size > 260 ? Color.green : .primary))
                    .opacity(f.dim ? 0.45 : 1).lineLimit(1).minimumScaleFactor(0.5)
                // 2.23：「预计还要」挪到圆外：圆里越往下越窄，「1 小时 25 分」会压到圈上。没有上组可比时空着一行，大数字位置不动
                Text(f.bottom.isEmpty ? " " : f.bottom).font(.system(size: size * 0.052)).foregroundColor(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, size * (hasInner ? 0.17 : 0.13))
        }
        .frame(width: size, height: size)
    }
}

/// 圆环上的分段细缝：从顶上开始等分 n 份
struct Ticks: Shape {
    let n: Int
    let width: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), rad = min(r.width, r.height) / 2
        for i in 0..<n {
            let a = Double(i) / Double(n) * 2 * .pi - .pi / 2
            let d = CGPoint(x: cos(a), y: sin(a))
            p.move(to: CGPoint(x: c.x + d.x * (rad - width / 2 - 1), y: c.y + d.y * (rad - width / 2 - 1)))
            p.addLine(to: CGPoint(x: c.x + d.x * (rad + width / 2 + 1), y: c.y + d.y * (rad + width / 2 + 1)))
        }
        return p
    }
}

/// 开始前：选运动、选训练日（力量），下面是绿色「开始训练」
struct StartCard: View {
    @ObservedObject var m: TimerModel
    let f: TimerFace
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Ico.text(f.cardTitle).font(.headline).lineLimit(1)
                Spacer()
                Text(f.cardCount).font(.subheadline).foregroundColor(.secondary)
            }
            if !f.hint.isEmpty { Text(f.hint).font(.footnote).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !f.carry.isEmpty { Text(f.carry).font(.subheadline.weight(.medium)).foregroundColor(.green).fixedSize(horizontal: false, vertical: true) }
            if m.info.types.count > 1 {
                Text("运动").font(.footnote).foregroundColor(.secondary)
                pills(m.info.types.map { ($0.id, [$0.ico, $0.name].filter { !$0.isEmpty }.joined(separator: " ")) }, on: m.info.type) { m.send(.pickType($0)) }
            }
            if f.planList {
                // 2.27：首页只展示——按计划顺序列出来、标着「先练」，不跳位置、不会误点
                // 2.49：全部列出来（以前超过 5 个只列 5 个 +「还有 3 个」），只读，点了不打开计划（计划有自己的按钮「今天的计划 ›」）；
                // 放不下时卡片里面上下滑
                let cur = m.info.cur.isEmpty ? (m.session?.queue.first?.ex ?? m.plan.first?.ex ?? "") : m.info.cur
                let list = m.plan
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(list, id: \.ex) { it in
                        HStack(spacing: 8) {
                            Text(it.ex).font(.subheadline).foregroundColor(.primary).lineLimit(1)
                            if it.ex == cur { Text("先练").font(.caption.weight(.semibold)).foregroundColor(Color(.systemBlue)) }
                            Spacer(minLength: 6)
                            Text(m.session?.queue.first(where: { $0.ex == it.ex }).map { "\(it.sets) 组 · \(Self.setText($0))" } ?? "\(it.sets) 组")
                                .font(.footnote).foregroundColor(.secondary).lineLimit(1)
                        }
                        .frame(minHeight: 32)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            if m.info.all && m.info.type == "strength" && !m.info.pm.isEmpty {
                // 换训练日和换计划都只有这一个入口；能跳过时旁边放「跳过」
                HStack(spacing: 12) {
                    Button { m.send(.openPick) } label: { Text("换").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 40) }
                        .foregroundColor(.accentColor).background(Color.btnFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.btnEdge, lineWidth: 1))
                    if !f.skip.isEmpty {
                        Button { m.send(.skipDay) } label: { Text(f.skip).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 40) }
                            .foregroundColor(.accentColor).background(Color.btnFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.btnEdge, lineWidth: 1))
                    }
                }
            } else if !m.info.days.isEmpty {
                Text("训练日").font(.footnote).foregroundColor(.secondary)
                pills(m.info.days.map { ($0.id, $0.name + ($0.id == m.info.sug ? " · 建议" : "")) }, on: m.info.day) { m.send(.pickDay($0)) }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 2.20：和编辑记录一样的写法「自重 × 8」「+10kg × 6」「60kg × 8」「60 秒」，没填重量的器械动作「? × 12」
    static func setText(_ q: QueuedSet) -> String {
        let r = TimerFace.num(q.r), w = TimerFace.num(q.w)
        if q.k == "s" { return "\(r) 秒" }
        if q.k == "b" { return q.w > 0 ? "+\(w)kg × \(r)" : "自重 × \(r)" }
        return q.w > 0 ? "\(w)kg × \(r)" : "? × \(r)"
    }

    /// 一排放不下就换行（2.7：以前横着滑，最后一个被切掉看不到）
    private func pills(_ list: [(String, String)], on: String, tap: @escaping (String) -> Void) -> some View {
        FlowLayout(spacing: 8) {
                ForEach(list, id: \.0) { item in
                    Button { tap(item.0) } label: {
                        Text(item.1).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 34)
                            .foregroundColor(item.0 == on ? .white : .primary)
                            .background(item.0 == on ? Color(.systemBlue) : Color(.tertiarySystemGroupedBackground), in: Capsule())
                    }
                }
        }
    }
}

/// 从左往右排，一行放不下就换下一行
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.map(\.w).max() ?? 0, height: rows.reduce(0) { $0 + $1.h } + spacing * CGFloat(max(0, rows.count - 1)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items { let s = subviews[i].sizeThatFits(.unspecified); subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s)); x += s.width + spacing }
            y += row.h + spacing
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], w: CGFloat, h: CGFloat)] {
        var rows: [(items: [Int], w: CGFloat, h: CGFloat)] = []
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if let last = rows.last, last.w + spacing + s.width <= width {
                rows[rows.count - 1].items.append(i); rows[rows.count - 1].w += spacing + s.width; rows[rows.count - 1].h = max(last.h, s.height)
            } else { rows.append(([i], s.width, s.height)) }
        }
        return rows
    }
}

/// − 60 kg ＋：点一下一档，按住连续加；点中间的数字直接输入
struct WeightStepper: View {
    @ObservedObject var m: TimerModel
    let value: String
    let weight: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    /// 「60 kg」「0 kg」→ 数字、单位 kg；「自重」「— 次」→ 空的数字（占位字「自重」/「0」）
    private var parts: (num: String, unit: String, ph: String) {
        let p = value.split(separator: " ").map(String.init)
        let unit = p.count > 1 ? p.last! : (weight ? "kg" : "")
        let n = p.first.flatMap { Double($0) != nil ? $0 : nil } ?? ""
        return (n, unit, value == "自重" ? "自重" : "0")
    }
    var body: some View {
        HStack(spacing: 0) {
            RepeatButton(action: { m.endEditing(); m.send(.bump(weight: weight, up: false)) }) { Image(systemName: "minus").frame(width: 44, height: 44) }
                .accessibilityLabel(weight ? "减重量" : "减次数")
            // 点数字就是键盘（不弹框）：数字居中，单位在后面；收键盘时记下
            HStack(spacing: 4) {
                // 2.15：没在输入时直接显示现在的值（以前另存一份，只在值变了时同步：被专注模式盖住时漏掉，回来还是旧数）
                TextField(parts.ph, text: Binding(get: { focused ? text : parts.num }, set: {
                    text = $0
                    if focused { m.typed = TimerFace.typed($0, weight: weight).map { (weight, $0) } }
                }))
                    .keyboardType(weight ? .decimalPad : .numberPad)
                    .multilineTextAlignment(.center)
                    .fixedSize()
                    .focused($focused)
                if !parts.unit.isEmpty && !((focused ? text : parts.num).isEmpty && value == "自重") { Text(parts.unit).foregroundColor(.secondary) }
            }
            .font(.body.weight(.semibold)).monospacedDigit().foregroundColor(.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(FieldArea())
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            RepeatButton(action: { m.endEditing(); m.send(.bump(weight: weight, up: true)) }) { Image(systemName: "plus").frame(width: 44, height: 44) }
                .accessibilityLabel(weight ? "加重量" : "加次数")
        }
        .onChange(of: focused) { f in
            m.editing = f
            // 2.55 从另一个框直接点过来：那个框打的数先交掉（两个框共用 typed，失焦那边有时后跑、读到的已经被这里清空了）
            if f { if let t = m.typed, t.0 != weight { m.send(.setValue(weight: t.0, v: t.1)) }; text = parts.num; m.typed = nil; return }
            // 2.51 只交还没交过的：点 ＋ − / 记一组时已经先把打的数记下了（typed 清空），收键盘时不再交一次（以前把 ＋ 撤回、或者写到下一个动作上）
            let t = m.typed; m.typed = nil
            if let t = t, t.0 == weight, text != parts.num { m.send(.setValue(weight: weight, v: t.1)) }
        }

        .foregroundColor(.accentColor)
        .font(.title3.weight(.semibold))
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 2.28「第 N 组已开始 · 撤销」：开始后 5 秒内，和加时一个位置（做组时没有加时），在主按钮上面
struct UndoRow: View {
    @ObservedObject var m: TimerModel
    let f: TimerFace
    var body: some View {
        if f.doing, m.undoUntil != nil, m.session?.can(.unset) == true {
            HStack {
                Text(f.no.replacingOccurrences(of: "正在做", with: "") + "已开始").font(.subheadline).lineLimit(1)
                Spacer(minLength: 8)
                Button { m.undoUntil = nil; m.send(.act(.unset)) } label: {
                    Text("撤销").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 32)
                }
                .foregroundColor(.accentColor).background(Color.btnFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHint("回到休息，休息时间接着算")
            }
            .padding(.leading, 14).padding(.trailing, 4).frame(height: 40)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .task(id: m.undoUntil) { // 到时间自己收起来
                guard let u = m.undoUntil, m.fixedNow == nil else { return }
                try? await Task.sleep(nanoseconds: UInt64(max(0, u.timeIntervalSinceNow) * 1e9))
                if !Task.isCancelled, m.undoUntil == u { m.undoUntil = nil }
            }
        }
        // 2.44 撤销时间过了还在做：「这组 20:09:40 开始 · 改」，开始晚了当场改（照网页 1.37.11）
        else if f.doing, m.undoUntil == nil, let x = m.session, let sa = x.setAt, x.pausedAt == nil, m.session?.can(.unset) == true {
            HStack {
                Text("这组 \(Fmt.hms(((x.startedAt + x.pausedMs + Double(sa) * 1000) / 1000).rounded() * 1000)) 开始").font(.subheadline).lineLimit(1)
                Spacer(minLength: 8)
                Button { m.send(.setStart) } label: {
                    Text("改").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 32)
                }
                .foregroundColor(.accentColor).background(Color.btnFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHint("改这组几点开始的")
            }
            .padding(.leading, 14).padding(.trailing, 4).frame(height: 40)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct AddsRow: View {
    @ObservedObject var m: TimerModel
    var focus = false // 专注模式：大一点、按内容宽度（网页专注模式的样子）
    var body: some View {
        HStack(spacing: 10) {
            ForEach([10, 20, 30], id: \.self) { n in
                Button { m.send(.act(.rest(n))) } label: {
                    Text("+\(n)秒").font(focus ? .body.weight(.bold) : .subheadline.weight(.semibold)).foregroundColor(focus ? .primary : .accentColor)
                        .padding(.horizontal, focus ? 18 : 0)
                        .frame(maxWidth: focus ? nil : .infinity).frame(height: focus ? 42 : 38)
                }
                .background(Color.btnFill, in: Capsule())
            }
        }
    }
}

/// 2.45 休息时「开始」左边：点「+30秒」加默认的秒数；▾ 选 +10 / +20 / +30 / +60 秒，选的马上加上，以后就是默认
struct RestPick: View {
    @ObservedObject var m: TimerModel
    @AppStorage("ft.restAdd") private var def = 30
    var body: some View {
        HStack(spacing: 0) {
            Button { m.send(.act(.rest(def))) } label: {
                Text("+\(def)秒").font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 56)
            }
            Rectangle().fill(Color(.separator)).frame(width: 1, height: 26)
            Menu {
                Section("多休息多久（选的就是以后的默认）") {
                    ForEach([10, 20, 30, 60], id: \.self) { n in
                        Button { def = n; m.send(.act(.rest(n))) } label: {
                            if n == def { Label("+\(n) 秒", systemImage: "checkmark") } else { Text("+\(n) 秒") }
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down").font(.subheadline.weight(.bold)).frame(width: 36, height: 56)
            }
            .accessibilityLabel("换加多少")
        }
        .foregroundColor(.accentColor)
        .background(Color.btnFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct MainButton: View {
    @ObservedObject var m: TimerModel
    let b: TimerFace.Button
    var height: CGFloat = 56
    var corner: CGFloat = 14
    var big = false
    /// next：按钮只用一种主色（苹果规范：一种强调色）。开始、记一组、继续、结束训练都是蓝底白字，
    /// 结束这类危险的红底，灰的照旧；绿 / 橙只留给圆环、组号这些状态（旁边都有字）
    static func fill(_ t: TimerFace.Tint) -> Color { t == .gray ? Color(.systemGray3) : t == .red ? Color(.systemRed) : .accentColor }
    var body: some View {
        Button { m.send(b.cmd) } label: {
            Text(b.title).font(big ? .system(size: 22, weight: .bold) : .title3.bold())
                .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity).frame(height: height)
                .foregroundColor(b.tint == .gray ? .primary : .white) // 2.51 灰底用正文色（以前白字，浅色下几乎看不清）
                .background(Self.fill(b.tint), in: RoundedRectangle(cornerRadius: corner, style: .continuous)) // 2.53 底色放进按钮里：按下连底色一起缩
        }
        .buttonStyle(PressStyle())
    }
}

/// 计时页最下面打开面板的按钮：灰底白字，去掉「›」
struct FootButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button { action() } label: {
            Text(title.replacingOccurrences(of: " ›", with: "").replacingOccurrences(of: "›", with: ""))
                .font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                .foregroundColor(.primary).padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 40)
                .background(Color.btnFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

struct RowButton: View {
    @ObservedObject var m: TimerModel
    let b: TimerFace.Button
    var height: CGFloat = 46
    var corner: CGFloat = 12
    var body: some View {
        Button { m.send(b.cmd) } label: {
            Text(b.title).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity).frame(height: height)
                .foregroundColor(b.tint == .red ? Color(.systemRed) : .accentColor)
                .background(Color.btnFill, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

/// 计划面板：今天的动作、做了几组；点一个换过去
struct PlanSheet: View {
    @ObservedObject var m: TimerModel
    var close: () -> Void = {}
    var body: some View {
        NavigationView {
            List {
                if m.info.est > 0 { Section { Text("按计划还要约 \(TimerFace.est(m.info.est))").foregroundColor(.secondary) } }
                Section {
                    ForEach(m.plan, id: \.ex) { it in
                        let cur = m.session?.head?.ex == it.ex, done = it.done >= it.sets
                        Button {
                            if !cur { m.send(.pickEx(it.ex)) }
                            close()
                        } label: {
                            HStack {
                                Image(systemName: done ? "checkmark.circle.fill" : cur ? "play.circle.fill" : "circle")
                                    .foregroundColor(done ? Color(.systemGreen) : cur ? Color(.systemBlue) : Color(.systemGray3))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(it.ex).foregroundColor(.primary).fontWeight(cur ? .semibold : .regular)
                                    if let t = m.session?.queue.first(where: { $0.ex == it.ex })?.tgt, !t.isEmpty, !done {
                                        Text(t).font(.footnote).foregroundColor(.secondary)
                                    }
                                }
                                Spacer()
                                Text("\(it.done) / \(it.sets) 组").foregroundColor(.secondary).monospacedDigit()
                            }
                        }
                    }
                } footer: { Text("点一个动作先练它；正在做一组时不能换") }
            }
            .navigationTitle("今天的计划")
            .navigationBarTitleDisplayMode(.inline)  // 2.20：不放「完成」，往下拉就关
        }
    }
}

/// App 2.0：计划面板 = 网页计时页上那块翻译过来（分化方案、训练日、模板、计划、编辑、选别的动作、＋ 动作）。
/// 开着时网页那块整个展开；点一个动作换过去后收起
struct PanelSheet: View {
    @ObservedObject var m: TimerModel
    var close: () -> Void = {}
    var body: some View {
        NavigationStack {
            MirrorForm(nodes: m.panel ?? [], act: { r, op, v in
                m.act(r, op, v)
                if op == "click", (m.panel ?? []).contains(where: { $0.k == "item" && $0.c?.r == r }) { close() }
            })
            .navigationTitle("今天的计划")
            .navigationBarTitleDisplayMode(.inline)  // 2.20：不放「完成」，往下拉就关
        }
        .onAppear { m.send(.panel(true)) }
        .onDisappear { m.send(.panel(false)) }
    }
}

/// App 2.0：一起练的房间卡片（翻译过来的）：房间号、轮到谁、每个人在做什么、开房间 / 加入 / 轮到我 / 跳过 / 离开
struct RoomSheet: View {
    @ObservedObject var m: TimerModel
    var close: () -> Void = {}
    var body: some View {
        NavigationStack {
            MirrorForm(nodes: m.room ?? [], act: m.act)
                .navigationTitle("一起练")
                .navigationBarTitleDisplayMode(.inline)  // 2.20：往下拉就关
        }
        .onChange(of: m.room == nil) { gone in if gone { close() } }
    }
}

/// 这次已记的组：左滑删除，点一下改重量次数（2.21：分不分左右在设置 →「动作」的名单里定，这里不再有开关）
struct SetsSheet: View {
    @ObservedObject var m: TimerModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        Button { if r.edit { m.send(.editSet(r.i)) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.title).foregroundColor(.primary)
                                    if !r.sub.isEmpty { Text(r.sub).font(.footnote).foregroundColor(.secondary).monospacedDigit() }
                                }
                                Spacer()
                                Text(r.value).foregroundColor(.secondary).monospacedDigit()
                            }
                        }
                        .swipeActions { Button(role: .destructive) { m.send(.deleteSet(r.i)) } label: { Label("删除", systemImage: "trash") } }
                    }
                } footer: { Text(rows.isEmpty ? "还没记" : "左滑删除" + (m.session?.strength == true ? (m.info.all ? "，点一下改重量次数、实际用时和休息" : "，点一下改重量次数") : "")) }
            }
            .navigationTitle(m.session?.isCont == true ? "这次的圈" : "这次已记的组")
            .navigationBarTitleDisplayMode(.inline)  // 2.20：往下拉就关
        }
    }

    struct Row { var i: Int; var title: String; var sub: String; var value: String; var edit: Bool } // edit：点了能改（力量的组；2.45 起有氧有用时的组也能改开始和用时）

    /// 一组怎么写：「60×8」「+10×6」「自重70×8」「30秒」（「全部组」和计时卡片里的小块共用）
    static func value(_ d: DoneSet, _ s: OfflineSession) -> String {
        let ex = d.ex ?? "", w = d.w ?? 0, r = TimerFace.num(d.r ?? 0)
        // 动作类型：网页 1.35.61 起每组带 k；老网页看后面还要做的组
        let k = d.k ?? (s.queue + [s.extra].compactMap { $0 }).first { $0.ex == ex }?.k
        let bwEx = k == "b" // 自重动作加的负重写「+10×6」
        // 2.15：重量 0 按动作分——自重动作「自重70×8」，器械动作「0×8」（老网页不知道类型：照旧写自重）
        return k == "s" ? (w > 0 ? "\(TimerFace.num(w))kg " : "") + "\(r)秒"
            : w > 0 ? (bwEx ? "+" : "") + "\(TimerFace.num(w))×\(r)"
            : d.k != nil && !bwEx ? "0×\(r)"
            : (d.bw ?? 0) > 0 ? "自重\(TimerFace.num(d.bw!))×\(r)" : "自重×\(r)"
    }

    /// 最新的在上面
    var rows: [Row] {
        guard let s = m.session else { return [] }
        let done = s.done ?? []
        var n: [String: Int] = [:]
        var out: [Row] = []
        for (i, d) in done.enumerated() {
            let ex = d.ex ?? ""
            n[ex, default: 0] += 1
            var sub: [String] = []
            if let x = d.d { sub.append("用时 \(TimerFace.clock(x))" + (d.lr.map { "（左 \(TimerFace.clock($0.first ?? 0)) 右 \(TimerFace.clock($0.last ?? 0))）" } ?? "")) }
            else if !s.isCont { sub.append("直接记的 · 第 \(TimerFace.clock(d.t))") }
            if let rb = d.rb { sub.append("前面休息 \(TimerFace.clock(rb))") }
            if s.strength {
                let v = Self.value(d, s)
                out.append(Row(i: i, title: "\(ex) 第 \(n[ex]!) 组", sub: sub.joined(separator: " · "), value: v, edit: true))
            } else {
                let lap = d.t - (i > 0 ? done[i - 1].t : 0)
                out.append(Row(i: i, title: "第 \(i + 1) \(s.isCont ? "圈" : "组")", sub: sub.joined(separator: " · "), value: TimerFace.clock(s.isCont ? lap : d.d ?? lap), edit: d.d != nil))
            }
        }
        return out.reversed()
    }
}

/// 专注模式（照网页的专注模式）：总时长、大圆环、圆环下面「退出专注模式」、动作名大字 + 「这组 60 kg × 8」小胶囊、
/// 加时间、大按钮。竖屏从上到下排；横屏左右两栏：左边圆环 + 退出，右边总时长、动作、加时、按钮。屏幕常亮（训练中本来就常亮）
struct FocusView: View {
    @ObservedObject var m: TimerModel
    var close: () -> Void = {}
    var onSize: (CGSize) -> Void = { _ in } // 转屏：告诉计时页（横屏自动专注、转回竖屏退出）
    @Environment(\.colorScheme) private var scheme
    @State private var touched = Date()
    @State private var editing = false // 点「这组 60 kg × 8」：小面板里 − ＋ 改重量次数（2.12）
    var body: some View {
        GeometryReader { geo in
            TimelineView(.periodic(from: TimerView.anchor(m.session), by: 1)) { ctx in
                let f = m.face(ctx.date)
                let w = geo.size.width, h = geo.size.height
                if w > h { // 横屏：左右两栏，各自居中
                    let ring = max(160, min(h - 70, (w - 100) * 0.5, 600))
                    HStack(alignment: .center, spacing: 40) {
                        VStack(spacing: 10) { TimerRing(f: f, size: ring); exitButton }
                        VStack(spacing: 0) {
                            total(f, ctx.date, small: h < 500)
                            exercise(f).padding(.top, 10)
                            if f.adds { AddsRow(m: m, focus: true).padding(.top, 10) }
                            UndoRow(m: m, f: f).padding(.top, m.undoUntil == nil && !f.doing ? 0 : 10)
                            buttons(f, small: h < 500).padding(.top, 14)
                        }
                        .frame(maxWidth: 400)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 24)
                } else {
                    let ring = max(160, min(w - 36, h * 0.42, 380))
                    VStack(spacing: 0) {
                        total(f, ctx.date, small: false).padding(.top, 8)
                        Spacer(minLength: 8)
                        TimerRing(f: f, size: ring)
                        exitButton.padding(.top, 12)
                        exercise(f).padding(.top, 18)
                        if f.adds { AddsRow(m: m, focus: true).padding(.top, 14) }
                        UndoRow(m: m, f: f).padding(.top, m.undoUntil == nil && !f.doing ? 0 : 14)
                        Spacer(minLength: 12)
                        buttons(f, small: false)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 8)
                }
            }
            // 只在尺寸变了（转屏）时报，不是每次刷新都报
            .onAppear { onSize(geo.size) }
            .onChange(of: geo.size) { onSize($0) }
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        // 2.28 30 秒没碰就调暗（盖一层黑，OLED 屏越暗越省电；不改系统亮度，退出 App 不会留在暗的状态）。点得到下面的按钮，碰一下就亮
        .overlay {
            TimelineView(.periodic(from: TimerView.anchor(m.session), by: 1)) { ctx in
                let d = editing ? 0 : FocusDim.level(m.session, touched: touched, now: m.fixedNow ?? ctx.date)
                Color.black.opacity(d).animation(.easeInOut(duration: 0.5), value: d)
            }
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in if Date().timeIntervalSince(touched) > 0.5 { touched = Date() } })
        .onChange(of: editing) { _ in touched = Date() }
    }

    private var exitButton: some View {
        Button(action: close) {
            Text("退出专注模式").font(.body.weight(.semibold)).foregroundColor(.primary)
                .padding(.horizontal, 22).frame(height: 42)
                .background(Color.btnFill, in: Capsule())
        }
    }
    private func total(_ f: TimerFace, _ now: Date, small: Bool) -> some View {
        HStack(alignment: .top, spacing: small ? 28 : 40) {
            VStack(spacing: 0) {
                Text("总时长").font(small ? .caption : .subheadline).foregroundColor(.secondary)
                Text(TimerFace.clock(m.session?.sec(m.fixedNow ?? now) ?? 0)).font(.system(size: small ? 26 : 34, weight: .bold)).monospacedDigit()
            }
            if !f.innerText.isEmpty { // 2.23：从圆里挪上来；数字大、单位小，一小时以上也放得下
                let e = Self.estParts(f.innerText)
                VStack(spacing: 0) {
                    Text(e.0).font(small ? .caption : .subheadline).foregroundColor(.secondary)
                    Self.estText(e.1, size: small ? 26 : 34).monospacedDigit().foregroundColor(TimerRing.allColor(scheme))
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
    /// 「预计还要 1 小时 25 分」→ 上面小字、下面大字；做完了 →「计划」「全部完成 🏁」
    static func estParts(_ t: String) -> (String, String) {
        t.hasPrefix("预计还要 ") ? ("预计还要", String(t.dropFirst("预计还要 ".count))) : ("计划", t.replacingOccurrences(of: "计划", with: ""))
    }
    static func estText(_ t: String, size: CGFloat) -> Text {
        var out = Text("")
        for c in t {
            let s: CGFloat = c.isNumber ? size : size * 0.56
            out = out + Text(String(c)).font(.system(size: s, weight: .bold))
        }
        return out
    }
    @ViewBuilder private func exercise(_ f: TimerFace) -> some View {
        if m.session?.strength == true, !f.cardTitle.isEmpty {
            VStack(spacing: 6) {
                Ico.text(f.cardTitle).font(.system(size: 28, weight: .bold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                HStack(spacing: 10) {
                    if !f.cardCount.isEmpty { Text(f.cardCount).foregroundColor(.secondary) }
                    if let w = f.weight, let r = f.reps {
                        let canEdit = m.session?.started == true && !f.ro
                        Button { editing = true } label: {
                            HStack(spacing: 6) {
                                Text("这组 \(w) × \(r)").fontWeight(.bold)
                                if canEdit { Image(systemName: "pencil").font(.system(size: 14, weight: .semibold)).foregroundColor(.secondary) }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .background(Color.btnFill, in: Capsule())
                        }
                        .buttonStyle(.plain).disabled(!canEdit)
                        .accessibilityLabel("改这组的重量次数")
                        .sheet(isPresented: $editing) { FocusEdit(m: m) }
                    }
                }
                .font(.system(size: 18)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
    /// 按钮：主按钮整行（高 64），别的两个一排（高 52），和网页专注模式一样
    @ViewBuilder private func buttons(_ f: TimerFace, small: Bool) -> some View {
        VStack(spacing: 10) {
            if let b = f.main { MainButton(m: m, b: b, height: small ? 52 : 64, corner: 18, big: true) }
            if !f.row.isEmpty {
                // 两个一排；单出来的那个占满一行
                ForEach(Array(stride(from: 0, to: f.row.count, by: 2)), id: \.self) { i in
                    HStack(spacing: 10) {
                        ForEach(f.row[i..<min(i + 2, f.row.count)], id: \.title) { RowButton(m: m, b: $0, height: small ? 44 : 52, corner: 16) }
                    }
                }
            }
        }
        .frame(maxWidth: 520)
    }
}

/// 点一下做一次；按住 0.45 秒后每 0.1 秒做一次，松手停
struct RepeatButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var pressed = false
    @State private var timer: Timer?
    /// 2.55 系统打断手势（来电、拉控制中心、弹系统提示）时不调 onEnded：靠它变回 false 停下（以前一直加到 1000 kg）
    @GestureState private var holding = false

    private func stop() { pressed = false; timer?.invalidate(); timer = nil }

    var body: some View {
        label()
            .opacity(pressed ? 0.45 : 1)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($holding) { _, st, _ in st = true }
                .onChanged { _ in
                    guard !pressed else { return }
                    pressed = true
                    action()
                    timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { _ in
                        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in action() }
                    }
                }
                .onEnded { _ in stop() })
            .onChange(of: holding) { h in if !h { stop() } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in stop() }
            .onDisappear { stop() }
    }
}

/// iPhone 横屏自动专注：横过来（训练中）进专注；转回竖屏只退出自动进的那次；在横屏里自己点了「退出专注模式」，
/// 这次横屏就不再自动进，转回竖屏再横过来才会。返回 nil = 不动，true / false = 进 / 退
/// 2.28 专注模式自动调暗：30 秒没碰、也没换阶段就调暗；休息快到（还剩 10 秒）到超过 30 秒都亮着。纯逻辑，单元测试直接测
enum FocusDim {
    static let idle = 30.0, dark = 0.6
    static func level(_ s: OfflineSession?, touched: Date, now: Date) -> Double {
        guard let s = s, s.started, now.timeIntervalSince(touched) >= idle else { return 0 }
        let t = s.sec(now)
        if s.paused { return dark }
        if let a = s.setAt { return t - max(a, s.sideAt ?? 0) < Int(idle) ? 0 : dark } // 锁屏 / Siri 开始的也算刚动过
        guard let l = s.lastT, !s.isCont else { return dark }
        if t - l < Int(idle) { return 0 }
        let left = l + s.lastRest - t
        return s.lastRest > 0 && left <= 10 && left > -Int(idle) ? 0 : dark
    }
}

struct FocusAuto: Equatable {
    var entered = false   // 这次专注是横过来自动进的
    var declined = false  // 横屏里自己退出了：等转回竖屏
    mutating func update(phone: Bool, land: Bool, started: Bool, focus: Bool) -> Bool? {
        guard phone else { return nil }
        if !land {
            declined = false
            if entered { entered = false; return focus ? false : nil }
            return nil
        }
        if started && !focus && !declined { entered = true; return true }
        return nil
    }
    /// 点了「退出专注模式」
    mutating func closed() { if entered { entered = false; declined = true } }
}

/// 专注模式里改这一组的重量次数（2.16 重做）：重量、次数各一张卡片——点大数字直接输入（重量能输小数），
/// − ＋ 点一下一档、按住连续；下面的快捷按钮：「自重」/「0 kg」、有加重建议时「建议 62.5 kg」「建议 8 次」。改了马上生效；往下拉关掉
struct FocusEdit: View {
    @ObservedObject var m: TimerModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let f = m.face(ctx.date)
            let k = m.session?.head?.k
            let st = f.reps?.hasSuffix("秒") == true
            let pg = m.info.pg
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.session?.head?.ex ?? f.cardTitle).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7)
                            if !f.cardCount.isEmpty { Text(f.cardCount).font(.subheadline).foregroundColor(.secondary) }
                        }
                        Spacer()
                        // 改了马上记上（边输边记），所以右上角是「完成」= 改好了、关掉；也能往下拉关
                        Button("完成") { dismiss() }.font(.body.weight(.semibold))
                    }
                    FocusField(m: m, value: f.weight ?? "", weight: true, label: k == "b" ? "负重 kg" : "重量 kg",
                               chips: [(k == "b" ? "自重" : "0 kg", 0)] + ((pg?.w ?? 0) > 0 ? [("建议 \(TimerFace.num(pg!.w)) kg", pg!.w)] : []))
                    FocusField(m: m, value: f.reps ?? "", weight: false, label: st ? "时长（秒）" : "次数",
                               chips: (pg?.r ?? 0) > 0 ? [("建议 \(TimerFace.num(pg!.r)) \(st ? "秒" : "次")", pg!.r)] : [])
                }
                .padding(20)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// 专注模式小面板里的一张卡片：标题、− 大数字 ＋（点数字弹数字键盘）、快捷按钮
struct FocusField: View {
    @ObservedObject var m: TimerModel
    let value: String
    let weight: Bool
    let label: String
    let chips: [(String, Double)]
    @State private var text = ""
    @FocusState private var focused: Bool

    /// 「60 kg」「+10 kg」「0 kg」「8 次」→ 数字；「自重」「— 次」→ 空（占位字「自重」/「0」）
    private var num: String {
        let n = value.split(separator: " ").first.map(String.init) ?? ""
        return Double(n) != nil ? n : ""
    }
    /// 2.17：边输边记（以前收键盘 / 关面板时才记，关面板那一下在 onDisappear 里读 @FocusState，
    /// 面板已经拆掉了，系统直接把 App 停掉——看起来像「退回桌面」）
    private func commit(_ t: String) {
        guard t != num, let v = TimerFace.typed(t, weight: weight) else { return }
        m.send(.setValue(weight: weight, v: v))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(label).font(.subheadline.weight(.semibold)).foregroundColor(.secondary)
            HStack(spacing: 12) {
                step("minus", up: false)
                TextField(value == "自重" ? "自重" : "0", text: Binding(get: { focused ? text : num }, set: { text = $0; commit($0) }))
                    .keyboardType(weight ? .decimalPad : .numberPad)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    .focused($focused)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .background(FieldArea())
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                    .accessibilityLabel(label)
                step("plus", up: true)
            }
            if !chips.isEmpty {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.0) { c in
                        Button { m.endEditing(); m.send(.setValue(weight: weight, v: c.1)) } label: {
                            Text(c.0).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                                .padding(.horizontal, 14).frame(height: 36)
                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                        }
                        .buttonStyle(.plain).foregroundColor(.accentColor)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onChange(of: focused) { f in
            m.editing = f
            if f { text = num }
        }
        .onSubmit { focused = false }
        .onDisappear { m.editing = false }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { focused = false }.font(.body.weight(.semibold)) } }
    }
    private func step(_ icon: String, up: Bool) -> some View {
        RepeatButton(action: { m.endEditing(); m.send(.bump(weight: weight, up: up)) }) {
            Image(systemName: icon).font(.system(size: 22, weight: .bold)).frame(width: 56, height: 56)
                .background(Color.btnFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel((up ? "加" : "减") + (weight ? "重量" : "次数"))
    }
}


/// 2.22 计时页外圈：CAShapeLayer 的 strokeEnd 动画（系统渲染进程里插值，不占 App 主线程）。
/// to 不为空：从现在的位置用 1 秒匀速走到 to；key 变了（换阶段 / 换组）或 to 为空：直接到位，不倒着扫
struct RingArc: UIViewRepresentable {
    let from: Double
    let to: Double?
    let key: String
    let color: UIColor
    let width: CGFloat
    var corner: CGFloat? = nil // 2.23：不空 = 圆角矩形的边框（从顶上中间顺时针），线画在边以内

    func makeUIView(context: Context) -> V { let v = V(); v.corner = corner; v.isUserInteractionEnabled = false; v.backgroundColor = .clear; return v }
    func updateUIView(_ v: V, context: Context) { v.set(from: from, to: to, key: key, color: color, width: width) }

    final class V: UIView {
        private let arc = CAShapeLayer()
        var corner: CGFloat?
        private var key = "", width: CGFloat = 0, last: (Double, Double?, UIColor)?
        override init(frame: CGRect) {
            super.init(frame: frame)
            arc.fillColor = nil; arc.lineCap = .butt; arc.strokeStart = 0; arc.strokeEnd = 0
            layer.addSublayer(arc)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            arc.frame = bounds
            if let c = corner { arc.path = Self.rectPath(bounds, inset: width / 2, corner: c); CATransaction.commit(); return }
            let r = min(bounds.width, bounds.height) / 2 // 和底下灰圈（SwiftUI Circle().stroke）一样：线压在边上，不往里缩半个线宽
            arc.path = r > 0 ? UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: r,
                                            startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath : nil
            CATransaction.commit()
        }

        static func rectPath(_ b: CGRect, inset i: CGFloat, corner: CGFloat) -> CGPath? {
            let b = b.insetBy(dx: i, dy: i); guard b.width > 0, b.height > 0 else { return nil }
            let r = max(0, min(corner - i, b.height / 2, b.width / 2)), p = UIBezierPath()
            p.move(to: CGPoint(x: b.midX, y: b.minY))
            p.addLine(to: CGPoint(x: b.maxX - r, y: b.minY))
            p.addArc(withCenter: CGPoint(x: b.maxX - r, y: b.minY + r), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: true)
            p.addLine(to: CGPoint(x: b.maxX, y: b.maxY - r))
            p.addArc(withCenter: CGPoint(x: b.maxX - r, y: b.maxY - r), radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: true)
            p.addLine(to: CGPoint(x: b.minX + r, y: b.maxY))
            p.addArc(withCenter: CGPoint(x: b.minX + r, y: b.maxY - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
            p.addLine(to: CGPoint(x: b.minX, y: b.minY + r))
            p.addArc(withCenter: CGPoint(x: b.minX + r, y: b.minY + r), radius: r, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
            p.addLine(to: CGPoint(x: b.midX, y: b.minY))
            return p.cgPath
        }

        func set(from: Double, to: Double?, key: String, color: UIColor, width: CGFloat) {
            // 同一秒里别的原因又画了一次（数据变了）：目标没变就不打断正在走的动画
            if key == self.key, let l = last, l.0 == from, l.1 == to, l.2 == color, width == self.width { return }
            last = (from, to, color)
            let newPart = key != self.key // 换阶段 / 换组：从这一段自己的起点开始，不从上一段画到的地方倒着扫
            self.key = key
            CATransaction.begin(); CATransaction.setDisableActions(true)
            arc.strokeColor = color.cgColor
            if width != self.width { self.width = width; arc.lineWidth = width; setNeedsLayout() }
            let now = (arc.presentation()?.strokeEnd).map(Double.init) ?? from
            arc.removeAnimation(forKey: "go")
            if let t = to {
                // 接着现在画到的地方走（不回退一下）；差太多（刚加了时间、刚回到前台）就从 from 起
                let start = !newPart && abs(now - from) < 0.05 ? now : from
                arc.strokeEnd = CGFloat(clamp(t))
                let a = CABasicAnimation(keyPath: "strokeEnd")
                a.fromValue = clamp(start); a.toValue = clamp(t); a.duration = 1
                a.timingFunction = CAMediaTimingFunction(name: .linear)
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24) // 一秒走一小格，24 帧就很顺，也省电
                arc.add(a, forKey: "go")
            } else {
                arc.strokeEnd = CGFloat(clamp(from)) // 暂停、截图、下一秒换阶段：直接到位
            }
            CATransaction.commit()
        }
        private func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
    }
}
