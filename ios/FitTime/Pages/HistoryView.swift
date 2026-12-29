import SwiftUI

/// 记录页：按月收起（本月、上个月展开，更早的一行「10月 · 18 次 · 14 小时」，点开再看），月里按天分组的系统列表；点一条看详情（原生），左滑删除（先问一下），右上「＋」补录（网页的补录表单，翻译成原生的面板）
struct HistoryView: View {
    @Environment(\.horizontalSizeClass) private var hSize
    @ObservedObject var pages: PagesModel
    @State private var askDel: HItem?
    @State private var q: String // 2.32 搜动作
    init(pages: PagesModel, q: String = "") { self.pages = pages; _q = State(initialValue: q) }

    /// 搜到的动作：点进去看每次练了多少
    @MainActor @ViewBuilder private var found: some View {
        let hit = FT.shared.exFound(q).arr ?? []
        if hit.isEmpty {
            Text("没练过「\(q.trimmingCharacters(in: .whitespaces))」").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemGroupedBackground))
        } else {
            List {
                ForEach(hit, id: \.text) { x in
                    NavigationLink(value: ExLogKey(ex: x.s("ex"))) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(x.s("ex")).font(.headline)
                                Text(x.s("s")).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 6)
                            Text(x.s("n")).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .listStyle(.insetGrouped).readableWidth()
        }
    }

    /// 一天：小标题（今天 / 12月14日 周日 · 当天总时长）+ 当天的每条记录
    private func day(_ g: HGroup) -> some View {
        Section {
            ForEach(g.rows(pages.openRows)) { r in
                switch r {
                case .item(let it):
                    NavigationLink(value: it.id) { HistoryRow(it: it) }
                        .swipeActions { Button("删除", role: .destructive) { askDel = it } }
                case .multi(let m, let open):
                    MultiRow(m: m, open: open) { pages.toggleRow(m.k) }
                case .sub(let s):
                    NavigationLink(value: s.id) { SubRow(s: s) }
                        .swipeActions { Button("删除", role: .destructive) { askDel = pages.item(s.id) } }
                }
            }
        } header: {
            HStack { Text(g.t); Spacer(); Text(g.sum).monospacedDigit() }
        }
    }

    /// 一个月那一行：点一下展开 / 收起（网页记着哪几个月展开了）
    private func monthRow(_ m: HMonth) -> some View {
        Button { pages.page("month", m.key) } label: {
            HStack(spacing: 10) {
                Text(m.t).font(.headline)
                Spacer()
                Text(m.sum).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(m.open ? 180 : 0))
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityLabel("\(m.t)，\(m.sum)")
        .accessibilityHint(m.open ? "收起这个月" : "展开这个月")
    }

    var body: some View {
        NavigationStack {
            Group {
                if !FT.exQuery(q).isEmpty { found } else if pages.history.isEmpty && pages.months.isEmpty {
                    VStack(spacing: 10) {
                        IcoView(s: "🏁", font: .system(size: 48))
                        Text("还没有记录，去「计时」开始第一次训练吧").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
                } else {
                    List {
                        if pages.months.isEmpty {
                            ForEach(pages.history) { g in day(g) }
                        } else {
                            ForEach(pages.months) { m in
                                Section { monthRow(m) }
                                if m.open { ForEach(pages.history.filter { $0.m == m.key }) { g in day(g) } }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .readableWidth()
                }
            }
            .navigationTitle("记录")
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜动作，看以前练了多少")
            .autocorrectionDisabled()
            .navigationDestination(for: ExLogKey.self) { ExLogView(ex: $0.ex) }
            .navigationDestination(for: String.self) { id in RecordView(pages: pages, id: id) }
            .toolbar {
                // 2.56 手机上由浮着的底栏右边的圆「＋」补录；平板（宽屏）底栏贴底，还在右上角
                if hSize == .regular {
                    ToolbarItem(placement: .primaryAction) {
                        Button { pages.page("new", nil) } label: { Label("补录", systemImage: "plus") }
                    }
                }
            }
            .confirmationDialog("删除这条记录？", isPresented: Binding(get: { askDel != nil }, set: { if !$0 { askDel = nil } }), titleVisibility: .visible) {
                Button("删除", role: .destructive) { if let it = askDel { pages.page("del", it.id) }; askDel = nil }
                Button("取消", role: .cancel) { askDel = nil }
            } message: { Text(askDel.map { "\($0.title) · \($0.sub)" } ?? "") }
        }
    }
}

struct HistoryRow: View {
    let it: HItem
    var body: some View {
        HStack(spacing: 12) {
            IcoView(s: it.ico)
            VStack(alignment: .leading, spacing: 3) {
                Text(it.t).font(.headline)
                Text(it.s).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            Text(it.d).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// 2.35 同一天做了几次的运动：「爬楼梯 · 3 次」，点一下展开 / 收起每次
struct MultiRow: View {
    let m: HMulti
    let open: Bool
    let tap: () -> Void
    var body: some View {
        Button { withAnimation(A11y.anim(.snappy(duration: 0.25))) { tap() } } label: {
            HStack(spacing: 12) {
                IcoView(s: m.ico)
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.t).font(.headline)
                    Text(m.s).font(.footnote).monospacedDigit().foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 6)
                Text(m.d).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(open ? "收起每次" : "展开每次")
    }
}

/// 展开后的每次：「第 1 次　08:10–08:18」+ 组数、RPE、备注，往里缩一点
struct SubRow: View {
    let s: HMulti.Sub
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(s.t).font(.body).monospacedDigit()
                if !s.s.isEmpty { Text(s.s).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 6)
            Text(s.d).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.leading, 40).padding(.vertical, 2)
    }
}

/// 一次训练的详情：标题、日期时间、时长 / 组数 / 容量 / RPE、每个动作的各组、备注；右上「编辑」打开网页的编辑表单
struct RecordView: View {
    @ObservedObject var pages: PagesModel
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var askDel = false
    @State private var waited = false

    var body: some View {
        if let it = pages.item(id) {
            List {
                Section {
                    HStack(spacing: 14) {
                        IcoView(s: it.ico, font: .system(size: 40))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(it.title).font(.title3.weight(.semibold))
                            Text(it.sub).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(it.stats, id: \.self) { s in
                            VStack(spacing: 2) {
                                Text(s.k).font(.footnote).foregroundStyle(.secondary)
                                Text(s.v).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                                if !s.s.isEmpty { Text(s.s).font(.footnote).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 4)
                }
                if !it.parts.isEmpty {
                    Section("分 \(it.parts.count) 段练") {
                        ForEach(it.parts, id: \.self) { p in
                            HStack { Text(p.k).monospacedDigit(); Spacer(); Text(p.v).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                }
                if !it.ex.isEmpty {
                    Section("动作") {
                        ForEach(it.ex, id: \.self) { e in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack { Text(e.n).font(.headline); Spacer(); Text("\(e.sets.count) 组").foregroundStyle(.secondary) }
                                Flow(spacing: 6) {
                                    ForEach(Array(e.sets.enumerated()), id: \.offset) { i, s in
                                        HStack(spacing: 4) {
                                            Text("\(i + 1)").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                                            Text(s).font(.subheadline).monospacedDigit()
                                        }
                                        .padding(.horizontal, 9).padding(.vertical, 5)
                                        .background(Capsule().fill(Color(.tertiarySystemFill)))
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                if !it.note.isEmpty { Section("备注") { Text(it.note) } }
                Section {
                    Button("删除这条记录", role: .destructive) { askDel = true }
                }
            }
            .listStyle(.insetGrouped).readableWidth()
            .navigationTitle(it.t)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("编辑") { pages.page("edit", id) } } }
            .confirmationDialog("删除这条记录？", isPresented: $askDel, titleVisibility: .visible) {
                Button("删除", role: .destructive) { pages.page("del", id); dismiss() }
                Button("取消", role: .cancel) {}
            }
        } else {
            // 统计日历点开的记录可能在收起的月份里：先问网页要那个月的数据；等一会儿还没有才是真删掉了
            Group {
                if waited { Text("这条记录已经删掉了").foregroundStyle(.secondary) } else { ProgressView() }
            }
            .task {
                pages.page("need", id)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                waited = true
            }
        }
    }
}
