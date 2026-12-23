import SwiftUI

/// 记录页搜动作点进去的那一页
struct ExLogKey: Hashable { let ex: String }

/// 2.32 一个动作以前每次练了多少（只能看）：记录页搜动作点进来，或者计时页「以前练的」弹出来
@MainActor
struct ExLogView: View {
    let ex: String
    private var ft: FT { .shared }
    @State private var all = false
    static let first = 20

    var body: some View {
        let d = ft.exLogData(ex), list = d.a("list"), show = all ? list : Array(list.prefix(Self.first))
        List {
            Section {
                HStack(spacing: 8) {
                    ForEach([["最佳", d.s("best")], ["练过", d.s("n")], ["上次", d.s("last")]], id: \.self) { x in
                        VStack(spacing: 2) {
                            Text(x[0]).font(.footnote).foregroundStyle(.secondary)
                            Text(x[1]).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity).layoutPriority(x[0] == "最佳" ? 1 : 0)
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                if list.count > 1 { Text("最佳先比重量，再比这个重量一共做了几次").font(.footnote) }
            }
            Section {
                ForEach(show, id: \.text) { x in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(x.s("d")).font(.subheadline.weight(.semibold))
                            if x.b("top") {
                                Text("最佳").font(.footnote.weight(.semibold)).foregroundColor(.white).padding(.horizontal, 7).padding(.vertical, 1)
                                    .background(Color(.systemBlue), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            Spacer(minLength: 6)
                            Text(x.s("ago")).font(.footnote).foregroundStyle(.secondary)
                        }
                        Text(x.s("s")).font(.body).monospacedDigit()
                    }
                    .padding(.vertical, 2)
                }
                if show.count < list.count { Button("更早的 \(list.count - show.count) 次") { Haptic.tap(); all = true }.frame(maxWidth: .infinity) }
            }
        }
        .listStyle(.insetGrouped).readableWidth()
        .navigationTitle(ex)
        .navigationBarTitleDisplayMode(.inline)
    }
}
