import SwiftUI
import UniformTypeIdentifiers

/// 把网页翻译过来的一串行画成系统的设置表格：小标题分段，每行是开关 / 数字 / 下拉 / 分段选择 / 按钮……
/// 改了、点了什么都交给 act（回到网页的同一个元素上去做），网页改完会再发一份新的过来
/// iPad / 大屏横屏：列表不拉满整个屏幕宽，最宽 720 居中（两边是同色的底），同网页桌面版居中一栏
struct ReadableWidth: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: 720).frame(maxWidth: .infinity).background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}
extension View { func readableWidth() -> some View { modifier(ReadableWidth()) } }

struct MirrorForm: View {
    let nodes: [MNode]
    let act: (String, String, Any?) -> Void

    struct Sec: Identifiable { var id: Int; var title: String; var rows: [MNode] }

    static func sections(_ nodes: [MNode]) -> [Sec] {
        var out: [Sec] = []
        for n in nodes {
            if n.k == "h" { out.append(Sec(id: out.count, title: n.t, rows: [])); continue }
            if out.isEmpty { out.append(Sec(id: 0, title: "", rows: [])) }
            out[out.count - 1].rows.append(n)
        }
        return out.filter { !$0.rows.isEmpty }
    }

    var body: some View {
        Form {
            ForEach(Self.sections(nodes)) { sec in
                Section {
                    ForEach(sec.rows) { n in MirrorRow(n: n, act: act) }
                } header: {
                    if !sec.title.isEmpty { Text(sec.title) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            }
        }
    }
}

struct MirrorRow: View {
    let n: MNode
    let act: (String, String, Any?) -> Void

    var body: some View {
        switch n.k {
        case "p":
            Text(n.t)
                .font(n.s == "m" ? .footnote : n.s == "b" ? .body.weight(.semibold) : .body)
                .foregroundStyle(n.s == "m" ? Color.secondary : n.s == "e" ? Color.red : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        case "tip": // 只看的一行：大字 + 小字说明
            MirrorLabel(t: n.t, s: n.s)
        case "nav":
            NavigationLink(value: n.to) {
                HStack(spacing: 12) {
                    if !n.ico.isEmpty { IcoView(s: n.ico, font: .title3) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.t)
                        if !n.s.isEmpty { Text(n.s).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }
            }
        case "btn":
            if let c = n.c { MirrorButton(c: c, act: act, full: true) }
        case "line":
            MirrorLine(parts: n.parts, act: act)
        case "item":
            MirrorItem(n: n, act: act)
        case "row":
            if let c = n.c { MirrorControl(t: n.t, s: n.s, c: c, act: act) }
        default:
            EmptyView()
        }
    }
}

/// 计划里的一个动作（App 2.0 的计划面板）：✓ 做完 / ▶ 正在做，名字、右边「2/3 组 · 3×8」；
/// 点一下换过去，编辑时后面是「3×8 · 60kg」↑ ✕ 几个按钮
struct MirrorItem: View {
    let n: MNode
    let act: (String, String, Any?) -> Void

    var body: some View {
        if let c = n.c {
            Button { act(c.r, "click", nil) } label: { content }.buttonStyle(.plain)
        } else { content }
    }

    @ViewBuilder private var content: some View {
        if n.ico == "gap" {
            // 动作之间换下一个前的休息：浅色小字一行，缩进到名字下面
            HStack(spacing: 6) {
                Image(systemName: "timer").font(.footnote)
                Text(n.t).font(.footnote).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.leading, 30)
            .contentShape(Rectangle())
        } else { row }
    }

    private var row: some View {
        HStack(spacing: 10) {
            // 2.20 单选（radio / radio-on / radio-dis）：选中的圆圈填满、名字蓝色粗体；ico = none 不放图标，别的字（emoji）照写
            if n.ico == "none" || n.ico == "under" { EmptyView() }
            else if !["", "done", "cur", "radio", "radio-on", "radio-dis"].contains(n.ico) { IcoView(s: n.ico, font: .title3) }
            else { Image(systemName: n.ico == "done" ? "checkmark.circle.fill" : n.ico == "cur" ? "play.circle.fill" : n.ico == "radio-on" ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(n.ico == "done" ? Color(.systemGreen) : n.ico == "cur" ? Color(.systemBlue) : n.ico == "radio-on" ? Color.accentColor : Color(.systemGray3))
                .font(n.ico.hasPrefix("radio") ? .title3 : .body) }
            if n.ico == "under" { under } else { // 2.34 编辑计划：说明写在名字下面，字完整（以前放右边被截成「…」）
            Ico.text(n.t).fontWeight(n.ico == "cur" || n.ico == "radio-on" ? .semibold : .regular).lineLimit(2)
                .foregroundStyle(n.ico == "radio-on" ? Color.accentColor : n.ico == "radio-dis" ? Color.secondary : Color.primary)
            Spacer(minLength: 6)
            if !n.s.isEmpty { Text(n.s).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
            }
            ForEach(n.parts) { p in
                Button { act(p.r, "click", nil) } label: {
                    Text(p.t).monospacedDigit().padding(.horizontal, 8).frame(minWidth: 34)
                }
                .buttonStyle(MirrorLineButton(kind: p.t == "✕" || p.st == "d" ? .danger : .soft, small: true))
                .disabled(p.dis)
            }
        }
        .contentShape(Rectangle())
    }
    /// 名字下面一行一行写说明；第二行（练法）用蓝字
    private var under: some View {
        let ls = n.s.components(separatedBy: "\n")
        return VStack(alignment: .leading, spacing: 2) {
            Text(n.t)
            ForEach(ls.indices, id: \.self) { i in
                Text(ls[i]).font(.footnote).monospacedDigit().foregroundStyle(i == 0 ? Color.secondary : Color.accentColor).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 标题 + 小字说明
struct MirrorLabel: View {
    let t: String, s: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !t.isEmpty { Ico.text(t) }
            if !s.isEmpty { Text(s).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// 网页翻译过来的按钮，和计时页一样有底色（不要纯文字按钮）：一个占一行的 44 高；夹在文字中间的（「编辑」「+ 添加」）34 高
struct MirrorButton: View {
    let c: MCtl
    let act: (String, String, Any?) -> Void
    var full = false

    var body: some View {
        Button { act(c.r, "click", nil) } label: {
            Text(c.t).lineLimit(2).padding(.horizontal, full ? 12 : 10).frame(maxWidth: full ? .infinity : nil)
        }
        .disabled(c.dis)
        .buttonStyle(MirrorLineButton(kind: .of(c), small: !full))
    }
}

/// 横着一排：几个小控件 + 文字（「卧推 3 组 ✕」、「重量 [ ] 次数 [ ]」、「取消 保存」）
struct MirrorLine: View {
    let parts: [MCtl]
    let act: (String, String, Any?) -> Void

    var allButtons: Bool { parts.allSatisfy { $0.c == "btn" || $0.c == "file" } }

    var body: some View {
        if allButtons && parts.contains(where: { $0.st.hasPrefix("set") }) {
            // 2.20 编辑记录里的组：一排 3 个一样宽的方块（不够 3 个也一样宽）
            HStack(spacing: 8) {
                ForEach(parts) { SetBlock(c: $0, act: act) }
                ForEach(0..<max(0, 3 - parts.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
        } else if allButtons && parts.count > 1 {
            // 一排按钮，一样宽，和网页一样的顺序（「放弃 / 继续训练 / 保存」在同一排）：
            // 只有主按钮实心蓝，其余灰底；危险的（放弃、删除）灰底红字
            HStack(spacing: 12) { ForEach(parts) { lineButton($0) } }
        } else if let st = stepper {
            // 「组数 ……… [−] [4 组] [+]」：名字在左，加减和数字框在右，一行
            HStack(spacing: 8) {
                if let l = st.label { Text(l.t).font(.body) }
                Spacer(minLength: 8)
                stepBtn(st.minus)
                NumField(c: st.num, act: act, unit: st.num.u)
                stepBtn(st.plus)
            }
        } else if parts.count == 1, let p = parts.first, p.c == "btn" {
            MirrorButton(c: p, act: act, full: true)
        } else if parts.count == 1, let p = parts.first, p.c == "file" {
            FileButton(c: p, act: act)
        } else {
            // 框上面有名字（「重量 kg」）时底对齐；没有名字、前面是「开始」「用时」这种标签时居中，标签和框对齐（2.45）
            HStack(alignment: named ? .bottom : .center, spacing: 10) {
                ForEach(parts) { p in
                    switch p.c {
                    case "lbl": Text(p.t).fontWeight(p.bold ? .semibold : .regular).foregroundStyle(p.bold ? .primary : .secondary)
                    case "btn": MirrorButton(c: p, act: act)
                    case "file": FileButton(c: p, act: act)
                    case "num":
                        // 「重量 kg」「这组用时 秒」：名字在上面，单位放进框里
                        let (name, unit) = NumField.split(p.t, p.u)
                        VStack(alignment: .leading, spacing: 4) {
                            if !name.isEmpty { Text(name).font(.footnote).foregroundStyle(.secondary) }
                            NumField(c: p, act: act, unit: unit, wide: true)
                        }
                    case "tog":
                        Toggle(isOn: Binding(get: { p.on }, set: { act(p.r, "set", $0) })) { Text(p.t) }.disabled(p.dis)
                    default:
                        MirrorControl(t: p.t, s: "", c: p, act: act)
                    }
                }
            }
        }
    }
}

extension MirrorLine {
    var named: Bool { parts.contains { $0.c == "num" && !NumField.split($0.t, $0.u).0.isEmpty } }
    /// [名字] − 数字 + 的一排（网页的加减器）
    var stepper: (label: MCtl?, minus: MCtl, num: MCtl, plus: MCtl)? {
        let p = parts.first?.c == "lbl" ? Array(parts.dropFirst()) : parts
        guard p.count == 3, p[0].c == "btn", p[1].c == "num", p[2].c == "btn", ["−", "-"].contains(p[0].t), p[2].t == "+" else { return nil }
        return (parts.first?.c == "lbl" ? parts.first : nil, p[0], p[1], p[2])
    }
    func stepBtn(_ b: MCtl) -> some View {
        Button { act(b.r, "click", nil) } label: { Image(systemName: b.t == "+" ? "plus" : "minus").frame(width: 34) }
            .buttonStyle(MirrorLineButton(kind: .soft, small: true))
            .disabled(b.dis)
            .accessibilityLabel((b.t == "+" ? "加" : "减") + (stepper?.label.map { $0.t } ?? ""))
    }

    @ViewBuilder func lineButton(_ p: MCtl) -> some View {
        if p.c == "file" { FileButton(c: p, act: act).frame(maxWidth: .infinity) }
        else {
            let k = MirrorLineButton.Kind.of(p)
            Button { act(p.r, "click", nil) } label: { Text(p.t).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }
                .buttonStyle(MirrorLineButton(kind: k == .danger ? .dangerPlain : k == .soft && parts.contains { $0.st == "p" } ? .plain : k))
                .disabled(p.dis)
        }
    }
}

/// 按钮的样子（iOS 风格规范）：主按钮实心蓝白字；次要浅蓝底蓝字；危险浅红底红字；取消 / 关闭这种灰底正文颜色字。
/// 44 高、圆角 12、16 号半粗；列表行里的小按钮 34 高、圆角 10
struct MirrorLineButton: ButtonStyle {
    enum Kind {
        case primary, soft, danger, plain, dangerPlain // dangerPlain：一排里的危险按钮，灰底红字
        static func of(_ c: MCtl) -> Kind {
            c.st == "p" ? .primary : c.st == "d" ? .danger : ["取消", "关闭", "继续训练", "再练一会", "不用了"].contains(c.t) ? .plain : .soft
        }
    }
    var kind: Kind
    var small = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let fg: Color = kind == .primary ? .white : kind == .danger || kind == .dangerPlain ? Color(.systemRed) : kind == .plain ? .primary : .accentColor
        let bg: Color = kind == .primary ? .accentColor : kind == .danger ? Color(.systemRed).opacity(0.16) : kind == .plain || kind == .dangerPlain ? Color.btnFill : Color.accentColor.opacity(0.16)
        configuration.label
            .font(small ? .subheadline.weight(.semibold) : .body.weight(.semibold))
            .foregroundStyle(fg)
            .frame(minHeight: small ? 34 : 44)
            .background(RoundedRectangle(cornerRadius: small ? 10 : 12, style: .continuous).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: small ? 10 : 12, style: .continuous).strokeBorder(kind == .primary ? Color.clear : Color.btnEdge, lineWidth: 1))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !A11y.reduceMotion ? 0.97 : 1) // 2.53 按下就缩一点（apple-design §1）
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// 说明 + 一个控件
struct MirrorControl: View {
    let t: String, s: String
    let c: MCtl
    let act: (String, String, Any?) -> Void

    var body: some View {
        switch c.c {
        case "tog":
            Toggle(isOn: Binding(get: { c.on }, set: { act(c.r, "set", $0) })) { MirrorLabel(t: t, s: s) }.disabled(c.dis)
        case "num":
            HStack {
                MirrorLabel(t: t, s: s)
                Spacer(minLength: 8)
                NumField(c: c, act: act, unit: c.u)
            }
        case "txt":
            VStack(alignment: .leading, spacing: 4) {
                if !t.isEmpty { MirrorLabel(t: t, s: "") }
                TextBox(c: c, act: act)
                if !s.isEmpty { Text(s).font(.footnote).foregroundStyle(.secondary) }
            }
        case "sel":
            SelectRow(t: t, s: s, c: c, act: act)
        case "seg":
            VStack(alignment: .leading, spacing: 6) {
                if !t.isEmpty || !s.isEmpty { MirrorLabel(t: t, s: s) }
                Picker(t, selection: Binding(get: { c.opts.firstIndex { $0.on } ?? -1 }, set: { i in if let o = c.opts[safe: i], !o.dis { act(o.r, "click", nil) } })) {
                    ForEach(Array(c.opts.enumerated()), id: \.offset) { i, o in Text(o.t).tag(i) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(!c.opts.isEmpty && c.opts.allSatisfy(\.dis)) // 2.51 不能点的（比如在房间里时「几个人轮流」）：以前照样能点、能改
            }
        case "chips":
            VStack(alignment: .leading, spacing: 8) {
                if !t.isEmpty || !s.isEmpty { MirrorLabel(t: t, s: s) }
                Flow(spacing: 8) {
                    ForEach(c.opts) { o in
                        Button { act(o.r, "click", nil) } label: {
                            Text(o.t).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 7)
                                .foregroundStyle(o.on ? Color.white : Color.primary)
                                .background(Capsule().fill(o.on ? Color.accentColor : Color(.tertiarySystemFill)))
                        }
                        .buttonStyle(.borderless)
                        .disabled(o.dis)
                    }
                }
            }
        case "rng":
            RangeRow(t: t, s: s, c: c, act: act)
        case "dt":
            DateRow(t: t, c: c, act: act)
        case "btns":
            HStack {
                MirrorLabel(t: t, s: s)
                Spacer()
                ForEach(c.b) { b in MirrorButton(c: b, act: act) }
            }
        case "btn":
            if t.isEmpty { MirrorButton(c: c, act: act, full: true) }
            else { // 2.21 带名字的一行（记录里「计划  推拉腿 ›」）：左边名字，右边现在的值，整行能点，像 iPhone 设置
                Button { act(c.r, "click", nil) } label: {
                    HStack(spacing: 6) {
                        MirrorLabel(t: t, s: s)
                        Spacer(minLength: 8)
                        Text(c.t.hasSuffix(" ›") ? String(c.t.dropLast(2)) : c.t).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(c.dis)
            }
        case "file":
            FileButton(c: c, act: act)
        case "lbl":
            Text(c.t)
        default:
            MirrorLabel(t: t, s: s)
        }
    }
}

/// 数字框：打字时一个字一个字交给网页（input），打完（回车、点别处、点「完成」）才算改好（change）
/// 数字框：数字居中、单位（kg、秒、分钟）在框里面数字后面；和正文一样 17 号；点框任何地方都进输入
struct NumField: View {
    let c: MCtl
    let act: (String, String, Any?) -> Void
    var unit = ""
    var wide = false // 一排里几个框平分（改一组的重量 / 次数 / 用时）
    @State private var text = ""
    @FocusState private var focused: Bool

    static let units: Set<String> = ["kg", "秒", "分钟", "次", "组", "分", "小时", "%", "cm"]
    /// 网页的「这组用时 秒」：名字和单位分开（单位放进框里）
    static func split(_ t: String, _ u: String) -> (String, String) {
        if !u.isEmpty { return (t, u) }
        let parts = t.split(separator: " ").map(String.init)
        if parts.count > 1, let last = parts.last, units.contains(last) { return (parts.dropLast().joined(separator: " "), last) }
        return (t, "")
    }

    var body: some View {
        HStack(spacing: 4) {
            // 数字和单位一起居中在框里（「60 kg」），点框任何地方都进输入
            if wide { Spacer(minLength: 0) }
            TextField(c.ph.isEmpty ? "0" : c.ph, text: $text)
                .keyboardType(c.dec ? .decimalPad : .numberPad)
                .multilineTextAlignment(.center)
                .fixedSize()
                .frame(minWidth: 24)
                .focused($focused)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
            if wide { Spacer(minLength: 0) }
        }
        .font(.body)
        .monospacedDigit()
        .padding(.horizontal, 12)
        .frame(minWidth: wide ? nil : 96, maxWidth: wide ? .infinity : nil, minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.tertiarySystemFill)))
        .background(FieldArea())
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
            .disabled(c.dis)
            .onAppear { text = c.v }
            .onChange(of: c.v) { v in if !focused { text = v } }
            .onChange(of: text) { v in if focused { act(c.r, "input", v.replacingOccurrences(of: ",", with: ".")) } }
            .onChange(of: focused) { f in if !f { act(c.r, "set", text.replacingOccurrences(of: ",", with: ".")) } }
            .onSubmit { act(c.r, "set", text) }
    }
}

struct TextBox: View {
    let c: MCtl
    let act: (String, String, Any?) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if c.sec {
                SecureField(c.ph, text: $text)
            } else if c.multi {
                TextField(c.ph, text: $text, axis: .vertical).lineLimit(2...6)
            } else {
                TextField(c.ph, text: $text)
                    .keyboardType(c.kb == "url" ? .URL : c.kb == "email" ? .emailAddress : c.kb == "time" ? .numbersAndPunctuation : .default) // 2.44「12:28:11」
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .focused($focused)
        .disabled(c.dis)
        .onAppear { text = c.v }
        .onChange(of: c.v) { v in if !focused { text = v } }
        .onChange(of: text) { v in
            if c.maxLen > 0 && v.count > c.maxLen { text = String(v.prefix(c.maxLen)); return }
            if focused { act(c.r, "input", v) }
        }
        .onChange(of: focused) { f in if !f { act(c.r, "set", text) } }
        .onSubmit { act(c.r, "set", text) }
    }
}

/// 下拉：选项少的弹菜单，多的（比如动作库）点进去一页选，按肌群分组
struct SelectRow: View {
    let t: String, s: String
    let c: MCtl
    let act: (String, String, Any?) -> Void

    var groups: [String] {
        var seen: [String] = []
        for o in c.opts where !seen.contains(o.g) { seen.append(o.g) }
        return seen
    }

    var body: some View {
        let sel = Binding(get: { c.v }, set: { act(c.r, "set", $0) })
        if c.opts.count > 12 {
            Picker(selection: sel) {
                ForEach(groups, id: \.self) { g in
                    Section(g) { ForEach(c.opts.filter { $0.g == g }) { o in Text(o.t).tag(o.v) } }
                }
            } label: { MirrorLabel(t: t.isEmpty ? "选择" : t, s: s) }
            .pickerStyle(.navigationLink)
            .disabled(c.dis)
        } else if (c.opts.first { $0.v == c.v }?.t ?? "").count > 8 {
            // 2.19：选中的值长（比如「三分化（推 / 拉 / 腿）」）就上下排，值单独一行写完整，不折行
            VStack(alignment: .leading, spacing: 6) {
                if !t.isEmpty || !s.isEmpty { MirrorLabel(t: t, s: s) }
                Menu {
                    Picker(selection: sel) { ForEach(c.opts) { o in Text(o.t).tag(o.v) } } label: { EmptyView() }
                        .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Text(c.opts.first { $0.v == c.v }?.t ?? "").lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .disabled(c.dis)
            }
        } else {
            Picker(selection: sel) {
                ForEach(c.opts) { o in Text(o.t).tag(o.v) }
            } label: { MirrorLabel(t: t, s: s) }
            .pickerStyle(.menu)
            .disabled(c.dis)
        }
    }
}

struct RangeRow: View {
    let t: String, s: String
    let c: MCtl
    let act: (String, String, Any?) -> Void
    @State private var v = 0.0
    @State private var dragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { MirrorLabel(t: t, s: s); Spacer(); Text(dragging ? "\(Int(v))%" : c.u).monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: $v, in: (c.min ?? 0)...max((c.min ?? 0) + 1, c.max ?? 100), step: c.step) { e in
                dragging = e
                if !e { act(c.r, "set", TimerFace.num(v)) }
            }
        }
        .onAppear { v = Double(c.v) ?? 0 }
        .onChange(of: c.v) { x in if !dragging { v = Double(x) ?? v } }
    }
}

/// 日期时间（网页的值是 2026-12-14T17:51）
struct DateRow: View {
    let t: String
    let c: MCtl
    let act: (String, String, Any?) -> Void

    static let fmt: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"; return f
    }()

    var body: some View {
        DatePicker(t.isEmpty ? "时间" : t,
                   selection: Binding(get: { Self.fmt.date(from: String(c.v.prefix(16))) ?? Date() }, set: { act(c.r, "set", Self.fmt.string(from: $0)) }),
                   in: ...Date(), displayedComponents: [.date, .hourAndMinute])
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .disabled(c.dis)
    }
}

/// 导入 JSON：系统的选文件，读出来交给网页
struct FileButton: View {
    let c: MCtl
    let act: (String, String, Any?) -> Void
    @State private var picking = false

    var body: some View {
        Button(c.t) { picking = true }
            .buttonStyle(.borderless)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .plainText, .data]) { r in
                guard case .success(let url) = r else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let s = try? String(contentsOf: url, encoding: .utf8) { act(c.r, "file", s) }
            }
    }
}

/// 一排放不下就换行（选项小块、RPE 1–10）
struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > w { x = 0; y += line + spacing; line = 0 }
            x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > b.minX && x + s.width > b.maxX { x = b.minX; y += line + spacing; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; line = max(line, s.height)
        }
    }
}

/// 网页的弹窗（补录、完成训练、改一组、模板、动作设置……）：底部面板，内容是翻译过来的行
struct MirrorSheet: View {
    @ObservedObject var pages: PagesModel
    let id: String
    @ObservedObject var timer: TimerModel = TimerModel() // 测试里不给就当没开始
    @State private var last: MDialog?

    var body: some View {
        let d = pages.dialog(id) ?? last
        NavigationStack {
            MirrorForm(nodes: d?.nodes ?? [], act: pages.act)
                .navigationTitle(d?.t ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // 2.20：不再放「完成」（以前点了只是关掉、不保存）。有草稿的弹窗左「取消」右「保存」；只是看 / 选的往下拉就关
                    ToolbarItem(placement: .cancellationAction) {
                        // 2.51 手机上不放「取消」：往下拉就是取消（有改动会先问）；iPad 留着
                        if let l = d?.lt, !(l.t == "取消" && UIDevice.current.userInterfaceIdiom == .phone) { Button(l.t) { pages.act(l.r, "click", nil) }.disabled(l.dis) }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if let r = d?.rt { Button(r.t) { pages.act(r.r, "click", nil) }.fontWeight(.semibold).disabled(r.dis) }
                    }
                }
                .modifier(SheetSearch(c: d?.sr, act: pages.act))
        }
        .background(SheetFitter(training: timer.session?.started == true))
        .onAppear { last = pages.dialog(id) }
        .onChange(of: pages.dialog(id)) { v in if let v = v { last = v } }
    }
}

/// 2.21 弹窗顶上的搜索栏（搜动作）：系统的 .searchable，在列表外面，打字时列表跟着变也不丢焦点
struct SheetSearch: ViewModifier {
    let c: MCtl?
    let act: (String, String, Any?) -> Void
    @State private var q = ""
    func body(content: Content) -> some View {
        if let c = c {
            content
                .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: c.ph)
                .onAppear { q = c.v }
                .onChange(of: q) { v in act(c.r, "input", v) }
                .onSubmit(of: .search) { act(c.r, "set", q) }
        } else { content }
    }
}

/// 2.20：灰底按钮的颜色。深色模式提亮到 #3A3A3C、加一圈细边（以前的 systemGray5 和面板底色几乎一样黑，并排的按钮糊成一条）；浅色不变
extension Color {
    static let btnFill = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 58 / 255, green: 58 / 255, blue: 60 / 255, alpha: 1) : .systemGray5 })
    static let btnEdge = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : .clear })
}

/// 编辑记录里的一组：小字「第 1 组」+ 大字「自重 × 20」；setm 没填重量（橙色）；setadd「＋ 一组」（虚线框蓝字）
struct SetBlock: View {
    let c: MCtl
    let act: (String, String, Any?) -> Void
    var body: some View {
        let lines = c.t.components(separatedBy: "\n"), add = c.st == "setadd"
        Button { act(c.r, "click", nil) } label: {
            VStack(spacing: 2) {
                if lines.count > 1 { Text(lines[0]).font(.caption2).foregroundStyle(.secondary) }
                Text(lines.last ?? "").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(add ? Color.accentColor : c.st == "setm" ? Color.orange : Color.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(add ? Color.clear : Color(.secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(.separator), style: StrokeStyle(lineWidth: 1, dash: add ? [4, 3] : [])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(c.dis)
    }
}
