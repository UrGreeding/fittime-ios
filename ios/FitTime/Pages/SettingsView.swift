import SwiftUI

/// 设置页：一级 = 训练、休息提醒、外观直接改，云端同步 / 账号和成员 / 日常记 / 数据点进二级；
/// 内容都是网页的设置翻译过来的（改了什么回到网页的同一个开关 / 输入框上去改，规则只有网页那一份）
struct SettingsView: View {
    @ObservedObject var pages: PagesModel

    var body: some View {
        NavigationStack(path: $pages.setPath) {
            MirrorForm(nodes: pages.settings["main"] ?? [], act: pages.act)
                .readableWidth()
                .navigationTitle("设置")
                .navigationDestination(for: String.self) { key in
                    MirrorForm(nodes: pages.settings[key] ?? [], act: pages.act)
                        .readableWidth()
                        .navigationTitle(pages.titles[key] ?? "")
                        .navigationBarTitleDisplayMode(.inline)
                }
        }
    }
}

/// 计时页之外的三个原生页（计时页是 TimerView，RootController 管着切换）
struct PagesRoot: View {
    @ObservedObject var pages: PagesModel
    @ObservedObject var nav: RootNav

    var body: some View {
        switch nav.tab {
        case 1: HistoryView(pages: pages)
        case 2: StatsView(pages: pages)
        default: SettingsView(pages: pages)
        }
    }
}

/// 现在在哪个标签（原生页跟着换）
@MainActor
final class RootNav: ObservableObject {
    @Published var tab = 0
}
