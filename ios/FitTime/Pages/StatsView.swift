import SwiftUI
import Charts

/// 统计页（2.30 重做，和网页同一套）：按「每次怎么加量」显示不同的卡片，力量、有氧分开看。
/// 内容都是 FT+Stats.swift 算好的，这里只画；哪几张卡、什么顺序照网页 ST_ORDER
struct StatsView: View {
    @ObservedObject var pages: PagesModel
    /// 在看哪种：s 力量、c 有氧
    @State var kind = "s"
    /// 动作进步里展开了哪个动作的曲线
    @State var openEx = ""
    /// 「保持」最下面的「动作曲线和个人最佳」展开了没有
    @State var moreOpen = false
    @State private var allEx = false
    @State private var openTip = ""
    @State private var byMin = false
    @State private var calDay: String?
    @State private var pickBar: String?
    @State private var pickPt: Double?

    init(pages: PagesModel, kind: String = "s", openEx: String = "", moreOpen: Bool = false) {
        self.pages = pages
        _kind = State(initialValue: kind); _openEx = State(initialValue: openEx); _moreOpen = State(initialValue: moreOpen)
    }

    private var st: Stats { pages.stats }
    private var cardio: Bool { !(kind == "s" && st.s != nil) && st.c != nil }
    private var side: Stats.Side { (cardio ? st.c : st.s) ?? Stats.Side(J(nil)) }

    static let order: [String: [String]] = [
        "plan": ["sum", "tips", "mus", "cal", "trend", "more"],
        "reps": ["sum", "tips", "ex", "mus", "rec", "cal", "trend"],
        "progress": ["sum", "tips", "ex", "mus", "rec", "ref", "cal", "trend"],
        "c": ["sum", "tips", "sport", "cal", "trend"],
    ]
    private static let left: Set<String> = ["sum", "tips", "ex", "sport", "trend"]
    private var cards: [String] {
        (Self.order[cardio ? "c" : side.mode] ?? []).filter { !($0 == "ref" && side.ref.isEmpty) && !($0 == "tips" && side.tips.isEmpty) }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                ScrollView {
                    VStack(spacing: 14) {
                        if st.kinds.count > 1 {
                            Picker("看哪种训练", selection: Binding(get: { cardio ? "c" : "s" }, set: { kind = $0; pickBar = nil })) {
                                Text("力量").tag("s"); Text(st.c?.name ?? "有氧").tag("c")
                            }
                            .pickerStyle(.segmented)
                        }
                        // 宽屏（iPad、大屏 iPhone 横屏）：左右两列；手机一列
                        if g.size.width >= 700 {
                            HStack(alignment: .top, spacing: 14) {
                                VStack(spacing: 14) { ForEach(cards.filter { Self.left.contains($0) }, id: \.self) { view($0) } }
                                VStack(spacing: 14) { ForEach(cards.filter { !Self.left.contains($0) }, id: \.self) { view($0) } }
                            }
                        } else {
                            ForEach(cards, id: \.self) { view($0) }
                        }
                    }
                    .frame(maxWidth: 1100).frame(maxWidth: .infinity)
                    .padding(.horizontal, g.size.width >= 700 ? 20 : 16).padding(.top, 4).padding(.bottom, 24)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("统计")
            .navigationDestination(for: String.self) { id in RecordView(pages: pages, id: id) }
        }
    }

    @ViewBuilder private func view(_ k: String) -> some View {
        switch k {
        case "sum": card(cardio ? "近 7 天\(side.name)" : "近 7 天") { sumView }
        case "tips": card("建议", note: cardio ? "" : "按「\(side.name)」") { tipsView }
        case "ex": card("动作进步", note: side.mode == "reps" ? "次数 / 上限 · 近 4 周" : "近 4 周") { exView }
        case "sport": card("每种运动", note: "近 4 周") { sportView }
        case "mus": card("各部位", note: "近 7 天") { partsView }
        case "rec": card("最近破的纪录", note: "更重或做得更多") { recView }
        case "ref": card("练多重参考", note: "按最近成绩估算") { refView }
        case "cal": card("训练日历", note: st.calNote) { calendar }
        case "trend": trendCard
        default: moreCard
        }
    }

    private func card<C: View>(_ t: String, note: String = "", @ViewBuilder _ c: () -> C) -> some View {
        let inner = c()
        return box {
            HStack(alignment: .firstTextBaseline) {
                Text(t).font(.headline)
                Spacer()
                if !note.isEmpty { small(note).multilineTextAlignment(.trailing) }
            }
            inner
        }
    }
    private func box<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { c() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemGroupedBackground)))
    }
    private func small(_ t: String) -> Text { Text(t).font(.footnote).foregroundColor(.secondary) }

    // MARK: 近 7 天
    private var sumView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(side.tiles.enumerated()), id: \.offset) { _, t in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(t.v).font(.title.weight(.bold)).monospacedDigit()
                            small(t.u)
                        }
                        if !t.s.isEmpty { small(t.s) }
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let g = side.goal {
                bar(g.p, g.ok ? .green : .accentColor).frame(height: 8)
                Text(g.t).font(.footnote)
                if !g.s.isEmpty { small(g.s) }
            }
            if !side.note.isEmpty { small(side.note) }
        }
    }

    // MARK: 建议：有依据的点开看依据和来源
    private var tipsView: some View {
        VStack(spacing: 0) {
            ForEach(Array(side.tips.enumerated()), id: \.offset) { i, t in
                if i > 0 { Divider() }
                VStack(alignment: .leading, spacing: 8) {
                    if t.b.isEmpty { tipRow(t) } else {
                        Button { withAnimation(A11y.anim(.easeOut(duration: 0.2))) { openTip = openTip == t.t ? "" : t.t } } label: { tipRow(t) }
                            .buttonStyle(.plain).accessibilityHint("看依据")
                        if openTip == t.t {
                            VStack(alignment: .leading, spacing: 6) {
                                small(t.b).fixedSize(horizontal: false, vertical: true)
                                if let u = URL(string: t.u), !t.u.isEmpty { Link("看来源", destination: u).font(.footnote.weight(.semibold)) }
                            }
                            .padding(.leading, 40)
                        }
                    }
                }
                .padding(.vertical, 10)
            }
        }
    }
    private func tipRow(_ t: Stats.Tip) -> some View {
        let c: Color = t.c == "w" ? .orange : t.c == "g" ? .green : .accentColor
        return HStack(spacing: 12) {
            Text(t.i).font(.subheadline.weight(.bold)).foregroundStyle(c).frame(width: 28, height: 28)
                .background(Circle().fill(c.opacity(0.16))).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.t).font(.body.weight(.semibold))
                Text(t.s).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !t.b.isEmpty { arrow(openTip == t.t) }
        }
        .contentShape(Rectangle())
    }
    private func arrow(_ open: Bool) -> some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(open ? 90 : 0))
    }

    // MARK: 动作进步：点一个动作，曲线在它下面展开
    private var exFold: Bool { side.rows.count > 8 }
    private var exShown: [Stats.Row] { exFold && !allEx ? Array(side.rows.prefix(6)) : side.rows }
    @ViewBuilder private var exView: some View {
        if side.rows.isEmpty { small("练几次以后，这里会列出每个动作有没有进步") } else {
            VStack(spacing: 0) {
                ForEach(exShown, id: \.ex) { r in
                    if r.ex != side.rows[0].ex { Divider() }
                    Button { toggle(r.ex) } label: { exRow(r) }.buttonStyle(.plain).accessibilityHint("看完整曲线")
                    if openEx == r.ex {
                        if st.curve.ex == r.ex { curve(pick: false).padding(.bottom, 12) } else { ProgressView().frame(maxWidth: .infinity).padding(.bottom, 12) }
                    }
                }
            }
            if exFold {
                Button { allEx.toggle() } label: {
                    Text(allEx ? "收起" : "看全部 \(side.rows.count) 个").font(.body.weight(.semibold)).foregroundStyle(Color.accentColor)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }
            small("点一个动作看完整曲线")
        }
    }
    private func toggle(_ ex: String) {
        pickPt = nil; openEx = openEx == ex ? "" : ex
        if !openEx.isEmpty { pages.page("prog", ex) }
    }
    private func exRow(_ r: Stats.Row) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.ex).font(.body.weight(.semibold))
                small(r.v)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            if side.mode == "reps" && r.cap > 0 {
                VStack(alignment: .trailing, spacing: 3) {
                    bar(r.n / r.cap, color(r.c)).frame(width: 62, height: 8)
                    small("\(Fmt.n(r.n))/\(Fmt.n(r.cap))").monospacedDigit()
                }
            } else {
                ZStack {
                    Spark(p: r.pts).stroke(color(r.c), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    Spark(p: r.pts, dot: true).fill(color(r.c))
                }
                .frame(width: 62, height: 26)
            }
            chip(r.c, r.st).frame(minWidth: 76, alignment: .trailing)
        }
        .padding(.vertical, 9).contentShape(Rectangle())
    }
    private func color(_ c: String) -> Color {
        switch c {
        case "up": return .green
        case "stuck", "down": return .orange
        case "cap": return .accentColor
        default: return .secondary
        }
    }
    private func chip(_ c: String, _ t: String) -> some View {
        Text(t).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().foregroundStyle(color(c))
            .padding(.horizontal, 9).padding(.vertical, 5).background(RoundedRectangle(cornerRadius: 8).fill(color(c).opacity(0.16)))
    }
    private func bar(_ p: Double, _ c: Color, mark: Double = 0) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                Capsule().fill(c).frame(width: g.size.width * min(1, max(0, p)))
                if mark > 0 { Rectangle().fill(Color.secondary).frame(width: 1.5).offset(x: g.size.width * min(1, mark)) }
            }
        }
    }

    // MARK: 每种运动、纪录、参考重量、各部位
    private func line(_ i: Int, _ t: String, _ s: String, _ v: String, _ c: String, _ st: String) -> some View {
        VStack(spacing: 0) {
            if i > 0 { Divider() }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) { Ico.text(t).font(.body.weight(.semibold)); small(s) }.lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Text(v).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).fixedSize()
                chip(c, st).frame(minWidth: 76, alignment: .trailing)
            }
            .padding(.vertical, 9)
        }
    }
    @ViewBuilder private var sportView: some View {
        if !side.sport.isEmpty {
            VStack(spacing: 0) { ForEach(Array(side.sport.enumerated()), id: \.offset) { i, x in line(i, x.t, x.s, x.v, x.c, x.st) } }
        }
        if !side.sportNote.isEmpty { small(side.sportNote) }
    }
    @ViewBuilder private var recView: some View {
        if side.rec.isEmpty { small("近 60 天还没有新纪录") } else {
            VStack(spacing: 0) { ForEach(Array(side.rec.enumerated()), id: \.offset) { i, x in line(i, x.ex, x.d, x.v, "up", x.c) } }
        }
    }
    private var refView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { small("动作"); Spacer(); small("最大约").frame(width: 76, alignment: .trailing); small("练力量用").frame(width: 88, alignment: .trailing) }
            ForEach(side.ref, id: \.ex) { x in
                Divider()
                HStack {
                    Text(x.ex).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer()
                    Text(x.m).font(.subheadline).frame(width: 76, alignment: .trailing)
                    Text(x.w).font(.subheadline.weight(.semibold)).frame(width: 88, alignment: .trailing)
                }
                .monospacedDigit()
            }
            small("练力量常用最大重量的 80% 左右，每个动作 2–3 组；长肌肉不用这么重")
        }
    }
    private var partsView: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(side.parts, id: \.t) { x in
                HStack(spacing: 8) {
                    Text(x.t).font(.subheadline).frame(width: 44, alignment: .leading)
                    bar(x.n / side.top, x.ok ? .green : .accentColor, mark: side.mark / side.top).frame(height: 10)
                    Text(x.v).font(.subheadline).monospacedDigit().frame(width: 48, alignment: .trailing)
                    Text(x.s).font(.footnote.weight(.semibold)).foregroundStyle(x.ok ? Color.green : .orange).frame(width: 54, alignment: .trailing)
                }
                .lineLimit(1)
            }
            small(side.partNote).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 「保持」最下面：动作曲线和个人最佳，平时收着
    private var moreCard: some View {
        box {
            Button { withAnimation(A11y.anim(.easeOut(duration: 0.2))) { moreOpen.toggle() } } label: {
                HStack { Text("动作曲线和个人最佳").font(.headline); Spacer(); arrow(moreOpen) }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if moreOpen {
                curve(pick: true)
                Text("个人最佳").font(.subheadline.weight(.semibold)).padding(.top, 6)
                prs
            }
        }
    }
    private var prs: some View {
        VStack(spacing: 0) {
            if st.prs.isEmpty { small("记录力量训练的重量后，这里会显示各动作的最大重量").frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(Array(st.prs.enumerated()), id: \.offset) { i, p in
                Button { pickPt = nil; pages.page("prog", p.ex) } label: {
                    HStack {
                        Text(p.ex).foregroundStyle(.primary)
                        Spacer()
                        Text(p.t).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
                        small(p.d).frame(width: 52, alignment: .trailing)
                    }
                    .padding(.vertical, 9).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if i < st.prs.count - 1 { Divider() }
            }
        }
    }

    // MARK: 每周趋势：力量看组数 / 时长，有氧看分钟（强度高的算两倍）和建议的 150 分钟
    private var trendCard: some View {
        box {
            HStack {
                Text(cardio ? (side.G > 0 ? "每周有氧（强度高的算两倍）" : "每周\(side.name)（分钟）") : "每周趋势").font(.headline)
                Spacer()
                if !cardio {
                    Picker("看什么", selection: $byMin) { Text("组数").tag(false); Text("时长").tag(true) }.pickerStyle(.segmented).frame(width: 130)
                }
            }
            trend
        }
    }
    private var trend: some View {
        let bars = side.bars, sets = !cardio && !byMin, unit = sets ? "组" : "分钟"
        let val = { (b: Stats.Bar) -> Int in sets ? b.sets : b.m }
        return Chart {
            ForEach(Array(bars.enumerated()), id: \.offset) { i, b in
                BarMark(x: .value("周", b.l), y: .value("量", val(b)), width: .ratio(0.55))
                    .foregroundStyle(i == bars.count - 1 ? Color.accentColor.opacity(0.55) : Color.accentColor)
                    .cornerRadius(4)
                    // next（不只靠颜色）：本周这根还没满，浅色之外写上「本周」；读屏念出哪周多少
                    .annotation(position: .top) { barTag(i == bars.count - 1 && pickBar == nil) }
                    .accessibilityLabel(barSay(b, now: i == bars.count - 1))
                    .accessibilityValue(Text(verbatim: "\(val(b)) \(unit)"))
            }
            if side.G > 0 {
                RuleMark(y: .value("目标", side.G))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.green)
                    .annotation(position: .top, alignment: .trailing) { Text("建议 \(side.G)").font(.caption2).foregroundStyle(.secondary) }
            }
            if let p = pickBar, let b = bars.first(where: { $0.l == p }) {
                RuleMark(x: .value("周", b.l))
                    .foregroundStyle(Color.secondary.opacity(0.3))
                    .annotation(position: .top) {
                        VStack(spacing: 1) { Text(b.r).font(.caption2); Text("\(val(b)) \(unit) · \(b.n) 次").font(.caption.weight(.semibold)) }
                            .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Color(.systemBackground)).shadow(radius: 2))
                    }
            }
        }
        .chartYAxisLabel(unit)
        .chartXAxis {
            AxisMarks(values: bars.enumerated().compactMap { i, b in (bars.count <= 6 || (bars.count - 1 - i) % 2 == 0) ? b.l : nil }) { _ in AxisValueLabel() }
        }
        .chartOverlay { proxy in
            GeometryReader { g in
                // 轻点看这根柱子（再点一下收起）；按住一下再左右拖挨个看。不用一碰就抢的拖动手势：手指从图上开始上下滑，页面照常滑
                let at = { (x: CGFloat) in proxy.value(atX: x - g[proxy.plotAreaFrame].origin.x, as: String.self) }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .simultaneousGesture(SpatialTapGesture().onEnded { e in let v = at(e.location.x); pickBar = pickBar == v ? nil : v })
                    .gesture(LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { v in if case .second(true, let d?) = v { pickBar = at(d.location.x) } })
            }
        }
        .frame(height: 180)
    }

    // MARK: 一个动作的曲线：折线 + 点，最好的那次标绿。上重量的能切最大重量 / 估算 1RM，自重、计时的看次数 / 秒
    private func curve(pick: Bool) -> some View {
        let p = st.curve
        return VStack(alignment: .leading, spacing: 10) {
            if !p.exs.isEmpty && (pick || p.kg) {
                HStack {
                    if pick {
                        Picker("动作", selection: Binding(get: { p.ex }, set: { pickPt = nil; pages.page("prog", $0) })) {
                            ForEach(p.exs, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.menu)
                        Spacer()
                    }
                    if p.kg {
                        Picker("指标", selection: Binding(get: { p.metric }, set: { pickPt = nil; pages.page("metric", $0) })) {
                            Text("最大重量").tag("top"); Text("估算 1RM").tag("e1rm")
                        }
                        .pickerStyle(.segmented).frame(maxWidth: 190)
                    }
                }
            }
            Text(p.sum).font(.footnote).foregroundStyle(p.exs.isEmpty ? Color.secondary : Color.primary)
            if !p.note.isEmpty { small(p.note) } else if p.pts.count > 1 { curveChart(p) }
        }
    }
    // next：图表的小标注拆成单独的函数（写在图表里面编译器推导太慢，云上编译卡住）
    @ViewBuilder private func barTag(_ on: Bool) -> some View {
        if on { Text("本周").font(.caption2).foregroundStyle(.secondary) }
    }
    @ViewBuilder private func bestTag(_ on: Bool) -> some View {
        if on { Text("最好").font(.caption2.weight(.semibold)).foregroundStyle(Color.green) }
    }
    private func barSay(_ b: Stats.Bar, now: Bool) -> Text { Text(verbatim: now ? "本周 " + b.r : b.r) }
    private func ptSay(_ pt: Stats.Pt, best: Bool) -> Text { Text(verbatim: best ? pt.d + " 最好" : pt.d) }

    private func curveChart(_ p: Stats.Curve) -> some View {
        let lo = p.pts.map(\.v).min() ?? 0, hi = p.pts.map(\.v).max() ?? 1, pad = max(2.5, (hi - lo) * 0.15)
        return Chart {
            ForEach(Array(p.pts.enumerated()), id: \.offset) { i, pt in
                LineMark(x: .value("日期", Date(timeIntervalSince1970: pt.at / 1000)), y: .value("成绩", pt.v))
                    .foregroundStyle(Color.accentColor)
                PointMark(x: .value("日期", Date(timeIntervalSince1970: pt.at / 1000)), y: .value("成绩", pt.v))
                    .foregroundStyle(i == p.best ? Color.green : Color.accentColor)
                    .symbol(i == p.best ? BasicChartSymbolShape.diamond : BasicChartSymbolShape.circle) // next（不只靠颜色）：最好那次绿色之外换成菱形、写「最好」
                    .symbolSize(i == p.best ? 90 : 40)
                    .annotation(position: .top) { bestTag(i == p.best && pickPt == nil) }
                    .accessibilityLabel(ptSay(pt, best: i == p.best))
                    .accessibilityValue(Text(verbatim: pt.tip))
            }
            if let at = pickPt, let pt = p.pts.min(by: { abs($0.at - at) < abs($1.at - at) }) {
                RuleMark(x: .value("日期", Date(timeIntervalSince1970: pt.at / 1000)))
                    .foregroundStyle(Color.secondary.opacity(0.3))
                    .annotation(position: .top) {
                        VStack(spacing: 1) { Text(pt.d).font(.caption2); Text(pt.tip).font(.caption2.weight(.semibold)) }
                            .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Color(.systemBackground)).shadow(radius: 2))
                    }
            }
        }
        .chartYScale(domain: max(0, lo - pad)...(hi + pad))
        .chartOverlay { proxy in
            GeometryReader { g in
                // 同上：轻点看这个点（再点一下收起），按住一下再拖；不挡页面上下滑
                let at = { (x: CGFloat) -> Double? in
                    guard let d: Date = proxy.value(atX: x - g[proxy.plotAreaFrame].origin.x) else { return nil }
                    return d.timeIntervalSince1970 * 1000
                }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .simultaneousGesture(SpatialTapGesture().onEnded { e in
                        guard let v = at(e.location.x) else { return }
                        pickPt = pickPt.map { abs($0 - v) < 12 * 3600_000 } == true ? nil : v
                    })
                    .gesture(LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { v in if case .second(true, let d?) = v, let t = at(d.location.x) { pickPt = t } })
            }
        }
        .frame(height: 180)
    }

    // 训练日历：一列一周（周一在上），颜色越深练得越久；点一天看那天的记录
    private var calendar: some View {
        let cs: CGFloat = 15, gap: CGFloat = 3
        let day = calDay.flatMap { k in st.cells.first { $0.k == k } }
        return VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    ZStack(alignment: .topLeading) {
                        ForEach(st.months, id: \.self) { m in
                            Text(m.t).font(.caption2).foregroundStyle(.secondary).offset(x: CGFloat(m.w) * (cs + gap))
                        }
                    }
                    .frame(height: 12, alignment: .topLeading)
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(0..<max(1, st.weeks), id: \.self) { w in
                            VStack(spacing: gap) {
                                ForEach(0..<7, id: \.self) { d in
                                    if let c = st.cells[safe: w * 7 + d] {
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(level(c.l))
                                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(calDay == c.k ? Color.primary : .clear, lineWidth: 1.5))
                                            .frame(width: cs, height: cs)
                                            .onTapGesture { calDay = calDay == c.k ? nil : c.k }
                                    } else {
                                        Color.clear.frame(width: cs, height: cs)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                Text("0").font(.caption2).foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { l in RoundedRectangle(cornerRadius: 2).fill(level(l)).frame(width: 11, height: 11) }
                Text("75+ 分钟").font(.caption2).foregroundStyle(.secondary)
            }
            if let d = day {
                Divider()
                let grp = pages.history.first { $0.key == d.k }, items = grp?.items ?? []
                HStack { Text(d.t).font(.subheadline.weight(.semibold)); Spacer(); if !items.isEmpty { Text("\(d.m) 分钟 · \(items.count) 次").font(.footnote).foregroundStyle(.secondary) } }
                if items.isEmpty && d.m > 0 {
                    // 2.14：这天在收起的月份里，网页没发它的记录：先要那个月的数据
                    ProgressView().frame(maxWidth: .infinity).task(id: d.k) { pages.page("needday", d.k) }
                } else if items.isEmpty { Text("这天没有训练").font(.footnote).foregroundStyle(.secondary) }
                ForEach(grp?.rows(pages.openRows) ?? []) { r in
                    switch r {
                    case .item(let it): NavigationLink(value: it.id) { HistoryRow(it: it) }.buttonStyle(.plain)
                    case .multi(let m, let open): MultiRow(m: m, open: open) { pages.toggleRow(m.k) }
                    case .sub(let s): NavigationLink(value: s.id) { SubRow(s: s) }.buttonStyle(.plain)
                    }
                }
            } else {
                Text("点日历上的某一天，看那天的训练记录").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func level(_ l: Int) -> Color {
        l == 0 ? Color(.tertiarySystemFill) : Color.green.opacity([0, 0.3, 0.5, 0.75, 1][min(4, l)])
    }
}

/// 动作进步一行里的小折线（照网页 sparkline）；dot = 只画最后那个点
struct Spark: Shape {
    let p: [Double]
    var dot = false
    func path(in r: CGRect) -> Path {
        var out = Path()
        guard p.count > 1, let lo = p.min(), let hi = p.max() else { return out }
        let k = max(hi - lo, hi * 0.06, 1), mid = (lo + hi) / 2, step = (r.width - 8) / CGFloat(p.count - 1)
        let at = { (i: Int) -> CGPoint in CGPoint(x: 3 + CGFloat(i) * step, y: r.midY - CGFloat((p[i] - mid) / k) * (r.height - 8)) }
        if dot {
            let c = at(p.count - 1)
            out.addEllipse(in: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)); return out
        }
        out.move(to: at(0))
        for i in 1..<p.count { out.addLine(to: at(i)) }
        return out
    }
}
