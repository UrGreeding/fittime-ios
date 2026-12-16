import SwiftUI
import Charts

/// 统计页：六个数字 + 每周时长、训练日历、动作进步、运动类型、各部位、个人最佳（和网页同一份数字，网页算好的）
struct StatsView: View {
    @ObservedObject var pages: PagesModel
    @State private var muscle30 = false
    @State private var calDay: String?
    @State private var pickBar: String?
    @State private var pickPt: Double?

    private var st: Stats { pages.stats }

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                ScrollView {
                    // 宽屏（iPad、大屏 iPhone 横屏）：上面一排数字，下面卡片分左右两列（同网页平板 / 桌面的统计页）
                    if g.size.width >= 700 {
                        VStack(spacing: 14) {
                            tiles(3)
                            HStack(alignment: .top, spacing: 14) {
                                VStack(spacing: 14) { weekCard; calCard; typesCard }
                                VStack(spacing: 14) { progCard; muscleCard; prCard }
                            }
                        }
                        .frame(maxWidth: 1100).frame(maxWidth: .infinity)
                        .padding(.horizontal, 20).padding(.bottom, 24)
                    } else {
                        VStack(spacing: 14) { tiles; weekCard; calCard; progCard; typesCard; muscleCard; prCard }
                            .padding(.horizontal, 16).padding(.bottom, 24)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("统计")
            .navigationDestination(for: String.self) { id in RecordView(pages: pages, id: id) }
        }
    }

    private var weekCard: some View { card("每周训练时长（分钟）", note: st.weekNote) { weekChart } }
    private var calCard: some View { card("训练日历", note: st.calNote) { calendar } }
    private var progCard: some View { card("动作进步", note: "每次训练的最好成绩") { progress } }
    @ViewBuilder private var typesCard: some View {
        if st.types.count >= 2 { card("运动类型分布（分钟）", note: "近 30 天") { hbars(st.types.map { ($0.t, $0.n, "", false) }, top: Double(st.types.first?.n ?? 1), mark: 0, unit: "") } }
    }
    private var muscleCard: some View { card("力量 · 各部位训练量", note: "") { muscles } }
    private var prCard: some View { card("个人最佳", note: "最大重量 · 点一下看进步曲线") { prs } }

    @ViewBuilder private func card<C: View>(_ t: String, note: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(t).font(.headline)
                Spacer()
                if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
            }
            c()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemGroupedBackground)))
    }

    private var tiles: some View { tiles(2) }
    private func tiles(_ n: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: n), spacing: 10) {
            ForEach(st.tiles, id: \.self) { t in
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.k).font(.footnote).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(t.v).font(.title2.weight(.bold)).monospacedDigit()
                        Text(t.u).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let p = t.p {
                        ProgressView(value: min(1, max(0, p))).tint(p >= 1 ? .green : .accentColor)
                    } else if !t.s.isEmpty {
                        Text(t.s).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemGroupedBackground)))
            }
        }
        .padding(.top, 4)
    }

    // 每周时长：柱子 + 目标虚线，按住看那周是几号到几号、多少分钟
    private var weekChart: some View {
        let bars = st.bars
        return Chart {
            ForEach(Array(bars.enumerated()), id: \.offset) { i, b in
                BarMark(x: .value("周", b.l), y: .value("分钟", b.m), width: .ratio(0.55))
                    .foregroundStyle(i == bars.count - 1 ? Color.accentColor : Color.accentColor.opacity(0.55))
                    .cornerRadius(4)
            }
            RuleMark(y: .value("目标", st.goal))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .foregroundStyle(Color.green)
                .annotation(position: .top, alignment: .trailing) { Text("目标 \(st.goal)").font(.caption2).foregroundStyle(.secondary) }
            if let p = pickBar, let b = bars.first(where: { $0.l == p }) {
                RuleMark(x: .value("周", b.l))
                    .foregroundStyle(Color.secondary.opacity(0.3))
                    .annotation(position: .top) {
                        VStack(spacing: 1) { Text(b.r).font(.caption2); Text("\(b.m) 分钟 · \(b.n) 次").font(.caption.weight(.semibold)) }
                            .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Color(.systemBackground)).shadow(radius: 2))
                    }
            }
        }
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
                let items = pages.history.first { $0.key == d.k }?.items ?? []
                HStack { Text(d.t).font(.subheadline.weight(.semibold)); Spacer(); if !items.isEmpty { Text("\(d.m) 分钟 · \(items.count) 次").font(.footnote).foregroundStyle(.secondary) } }
                if items.isEmpty && d.m > 0 {
                    // 2.14：这天在收起的月份里，网页没发它的记录：先要那个月的数据
                    ProgressView().frame(maxWidth: .infinity).task(id: d.k) { pages.page("needday", d.k) }
                } else if items.isEmpty { Text("这天没有训练").font(.footnote).foregroundStyle(.secondary) }
                ForEach(items) { it in
                    NavigationLink(value: it.id) { HistoryRow(it: it) }.buttonStyle(.plain)
                }
            } else {
                Text("点日历上的某一天，看那天的训练记录").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func level(_ l: Int) -> Color {
        l == 0 ? Color(.tertiarySystemFill) : Color.green.opacity([0, 0.3, 0.5, 0.75, 1][min(4, l)])
    }

    // 动作进步：选动作、最大重量 / 估算 1RM，折线 + 点，最好的那次标绿
    private var progress: some View {
        let p = st.prog
        return VStack(alignment: .leading, spacing: 10) {
            if p.exs.isEmpty {
                Text(p.sum).font(.footnote).foregroundStyle(.secondary)
            } else {
                HStack {
                    Picker("动作", selection: Binding(get: { p.ex }, set: { pages.page("prog", $0) })) {
                        ForEach(p.exs, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    Picker("指标", selection: Binding(get: { p.metric }, set: { pages.page("metric", $0) })) {
                        Text("最大重量").tag("top"); Text("估算 1RM").tag("e1rm")
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 190)
                }
                Text(p.sum).font(.footnote)
                if !p.note.isEmpty {
                    Text(p.note).font(.footnote).foregroundStyle(.secondary)
                } else {
                    let lo = p.pts.map(\.v).min() ?? 0, hi = p.pts.map(\.v).max() ?? 1, pad = max(2.5, (hi - lo) * 0.15)
                    Chart {
                        ForEach(Array(p.pts.enumerated()), id: \.offset) { i, pt in
                            LineMark(x: .value("日期", Date(timeIntervalSince1970: pt.at / 1000)), y: .value("kg", pt.v))
                                .foregroundStyle(Color.accentColor)
                            PointMark(x: .value("日期", Date(timeIntervalSince1970: pt.at / 1000)), y: .value("kg", pt.v))
                                .foregroundStyle(i == p.best ? Color.green : Color.accentColor)
                                .symbolSize(i == p.best ? 80 : 40)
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
                    .chartYScale(domain: (lo - pad)...(hi + pad))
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
            }
        }
    }

    // 横条：名字、条、数字、右边小字；mark = 竖线（每周 10 组）
    private func hbars(_ rows: [(String, Int, String, Bool)], top: Double, mark: Double, unit: String) -> some View {
        VStack(spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(spacing: 8) {
                    Text(r.0).font(.subheadline).frame(width: 74, alignment: .leading).lineLimit(1)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(.tertiarySystemFill))
                            Capsule().fill(r.3 ? Color.green : Color.accentColor).frame(width: max(0, g.size.width * min(1, Double(r.1) / max(1, top))))
                            if mark > 0 { Rectangle().fill(Color.secondary).frame(width: 1.5).offset(x: g.size.width * min(1, mark / max(1, top))) }
                        }
                    }
                    .frame(height: 10)
                    Text("\(r.1)\(unit)").font(.subheadline).monospacedDigit().frame(width: 46, alignment: .trailing)
                    if !r.2.isEmpty { Text(r.2).font(.footnote).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing).lineLimit(1) }
                }
            }
        }
    }

    private var muscles: some View {
        let m = muscle30 ? st.muscle30 : st.muscleWeek
        return VStack(alignment: .leading, spacing: 10) {
            Picker("时间范围", selection: $muscle30) { Text("本周").tag(false); Text("近 30 天").tag(true) }.pickerStyle(.segmented)
            hbars(m.rows.map { ($0.t, $0.n, $0.s, $0.ok) }, top: m.top, mark: m.mark, unit: " 组")
            Text(m.note).font(.footnote).foregroundStyle(.secondary)
            if !m.warn.isEmpty { Text(m.warn).font(.footnote).foregroundStyle(.orange) }
        }
    }

    private var prs: some View {
        VStack(spacing: 0) {
            if st.prs.isEmpty {
                Text("记录力量训练的重量后，这里会显示各动作的最大重量").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(st.prs.enumerated()), id: \.offset) { i, p in
                Button { pages.page("prog", p.ex) } label: {
                    HStack {
                        Text(p.ex).foregroundStyle(.primary)
                        Spacer()
                        Text(p.t).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
                        Text(p.d).font(.footnote).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                    }
                    .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                if i < st.prs.count - 1 { Divider() }
            }
        }
    }
}
