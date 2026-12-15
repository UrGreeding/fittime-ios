import SwiftUI

/// 记录页：按天分组的系统列表；点一条看详情（原生），左滑删除（先问一下），右上「＋」补录（网页的补录表单，翻译成原生的面板）
struct HistoryView: View {
    @ObservedObject var pages: PagesModel
    @State private var askDel: HItem?

    var body: some View {
        NavigationStack {
            Group {
                if pages.history.isEmpty {
                    VStack(spacing: 10) {
                        Text("🏁").font(.system(size: 48))
                        Text("还没有记录，去「计时」开始第一次训练吧").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
                } else {
                    List {
                        ForEach(pages.history) { g in
                            Section {
                                ForEach(g.items) { it in
                                    NavigationLink(value: it.id) { HistoryRow(it: it) }
                                        .swipeActions { Button("删除", role: .destructive) { askDel = it } }
                                }
                            } header: {
                                HStack { Text(g.t); Spacer(); Text(g.sum).monospacedDigit() }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .readableWidth()
                }
            }
            .navigationTitle("记录")
            .navigationDestination(for: String.self) { id in RecordView(pages: pages, id: id) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { pages.page("new", nil) } label: { Label("补录", systemImage: "plus") }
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
            Text(it.ico).font(.title2)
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

/// 一次训练的详情：标题、日期时间、时长 / 组数 / 容量 / RPE、每个动作的各组、备注；右上「编辑」打开网页的编辑表单
struct RecordView: View {
    @ObservedObject var pages: PagesModel
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var askDel = false

    var body: some View {
        if let it = pages.item(id) {
            List {
                Section {
                    HStack(spacing: 14) {
                        Text(it.ico).font(.system(size: 40))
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
            Text("这条记录已经删掉了").foregroundStyle(.secondary)
        }
    }
}
