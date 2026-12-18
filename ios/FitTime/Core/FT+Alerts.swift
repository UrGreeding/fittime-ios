import Foundation

/// 休息提醒和提示音（照 web/app.js soundTones / renderSound / wavBase64 / pushAlerts / 每秒的提醒检查）
enum Sound {
    static let names: [(id: String, name: String)] = [("beep", "嘀嘀"), ("digital", "电子表"), ("alarm", "闹铃"), ("whistle", "哨声"),
                                                      ("boxing", "拳击铃"), ("bell", "铃声"), ("chime", "叮咚"), ("rise", "上行音阶"),
                                                      ("chord", "和弦"), ("double", "双响"), ("woodblock", "木鱼"), ("marimba", "马林巴"), ("radar", "雷达"), ("drop", "水滴"), ("musicbox", "八音盒"), ("harp", "竖琴"), ("cuckoo", "布谷鸟"), ("phone", "老电话"), ("race", "起跑"), ("horn", "号角"), ("laser", "激光")]
    /// [开始秒, 频率, 时长, 波形, 音量, 滑到的频率]
    typealias Tone = (t: Double, f: Double, d: Double, w: String, v: Double, to: Double)
    private static func bell(_ t: Double, _ f: Double, _ d: Double) -> [Tone] {
        [(t, f, d, "sine", 0.6, 0), (t, f * 2.5, d * 0.6, "sine", 0.25, 0), (t, f * 4.1, d * 0.35, "sine", 0.12, 0)]
    }
    /// 一串音：f(第几个, 值) → 这个音的几个成分
    private static func seq(_ a: [Double], _ f: (Double, Double) -> [Tone]) -> [Tone] {
        var out: [Tone] = []
        for (i, x) in a.enumerated() { out += f(Double(i), x) }
        return out
    }
    static func tones(_ kind: String, pre: Bool) -> [Tone] {
        switch kind {
        case "bell": return pre ? bell(0, 880, 0.7) : [0, 0.6].flatMap { bell($0, 660, 1.5) }
        case "chime": return pre ? [(0, 1047, 0.4, "sine", 0.5, 0)] : [(0, 1319, 0.8, "sine", 0.6, 0), (0.38, 1047, 1.1, "sine", 0.6, 0)]
        case "whistle": return pre ? [(0, 1900, 0.18, "triangle", 0.45, 0)] : [(0, 1900, 0.28, "triangle", 0.55, 2600), (0.36, 1900, 0.55, "triangle", 0.55, 2900)]
        case "alarm": return pre ? [(0, 988, 0.12, "square", 0.3, 0)] : (0..<8).map { (Double($0) * 0.13, $0 % 2 == 1 ? 784 : 988, 0.12, "square", 0.3, 0) }
        case "rise": return pre ? [(0, 1568, 0.3, "triangle", 0.5, 0)] : [1047.0, 1319, 1568, 2093].enumerated().map { (Double($0.offset) * 0.15, $0.element, $0.offset == 3 ? 0.7 : 0.4, "triangle", 0.5, 0) }
        case "boxing": return pre ? bell(0, 1250, 0.6) : [0, 0.18, 0.36, 0.54].flatMap { bell($0, 1250, 0.6) }
        case "digital": return (pre ? [0, 0.1] : [0, 0.1, 0.2, 0.3, 0.6, 0.7, 0.8, 0.9]).map { ($0, 2400, 0.07, "square", 0.25, 0) }
        // 2.23 / 网页 1.35.71 新加的 13 种
        case "chord":
            if pre { return [(0, 1319, 0.35, "sine", 0.4, 0)] }
            return [(0, 1047, 0.9, "sine", 0.45, 0), (0.12, 1319, 0.8, "sine", 0.45, 0), (0.24, 1568, 0.9, "sine", 0.45, 0)]
        case "double": return seq(pre ? [0] : [0, 0.16]) { _, k in [(k, 1760, 0.12, "triangle", 0.55, 0)] }
        case "woodblock": return seq(pre ? [0] : [0, 0.22]) { _, k in [(k, 820, 0.12, "sine", 0.7, 0), (k, 1640, 0.06, "sine", 0.2, 0)] }
        case "marimba": return seq(pre ? [1175] : [784, 988, 1175]) { i, f in [(i * 0.14, f, 0.5, "sine", 0.6, 0), (i * 0.14, f * 4, 0.15, "sine", 0.2, 0)] }
        case "radar": return seq(pre ? [0, 0.3] : [0, 0.3, 0.55, 0.75, 0.9, 1.02, 1.12]) { i, k in [(k, 1400, 0.08, "sine", pre ? 0.4 : 0.2 + i * 0.4 / 6, 0)] }
        case "drop": return seq(pre ? [0] : [0, 0.22, 0.5]) { i, k in [(k, 500 + i * 120, 0.16, "sine", 0.6, 1500 + i * 250)] }
        case "musicbox": return seq(pre ? [2093] : [1568, 2093, 1976, 1568, 2093]) { i, f in [(i * 0.18, f, 0.6, "sine", 0.5, 0), (i * 0.18, f * 3, 0.2, "sine", 0.12, 0)] }
        case "harp": return seq(pre ? [1568, 2093] : [523, 659, 784, 1047, 1319, 1568, 2093]) { i, f in [(i * 0.07, f, 0.9, "triangle", 0.4, 0)] }
        case "cuckoo":
            if pre { return [(0, 1175, 0.2, "triangle", 0.55, 0)] }
            return [(0, 1175, 0.25, "triangle", 0.55, 0), (0.3, 932, 0.4, "triangle", 0.55, 0), (0.95, 1175, 0.25, "triangle", 0.55, 0), (1.25, 932, 0.4, "triangle", 0.55, 0)]
        case "phone": return seq([Double](repeating: 0, count: pre ? 6 : 20)) { i, _ in
            [(i * 0.05 + (i >= 10 ? 0.25 : 0), Int(i) % 2 == 1 ? 1480 : 1245, 0.06, "triangle", 0.5, 0)] }
        case "race":
            if pre { return [(0, 880, 0.15, "triangle", 0.5, 0)] }
            return [(0, 880, 0.18, "triangle", 0.5, 0), (0.45, 880, 0.18, "triangle", 0.5, 0), (0.9, 1760, 0.7, "triangle", 0.6, 0)]
        case "horn":
            let notes: [(Double, Double, Double)] = pre ? [(0, 784, 0.25)] : [(0, 523, 0.18), (0.18, 659, 0.18), (0.36, 784, 0.3), (0.68, 659, 0.16), (0.85, 784, 0.8)]
            var out: [Tone] = []
            for n in notes { out.append((n.0, n.1, n.2, "square", 0.22, 0)); out.append((n.0, n.1 * 2, n.2, "triangle", 0.2, 0)) }
            return out
        case "laser": return seq(pre ? [0] : [0, 0.2, 0.4]) { _, k in [(k, 2600, 0.17, "triangle", 0.5, 500)] }
        default: return pre ? [(0, 880, 0.14, "square", 0.25, 0)] : [0, 0.2, 0.4].map { ($0, 1000, 0.15, "square", 0.3, 0) }
        }
    }
    static func render(_ kind: String, pre: Bool, volume: Double, repeat rep: Int, rate: Double = 44100) -> [Float] {
        let one = tones(kind, pre: pre), cycle = one.map { $0.t + $0.d }.max() ?? 0, n = pre ? 1 : min(3, max(1, rep))
        var ts: [Tone] = []
        for k in 0..<n { for t in one { ts.append((t.t + Double(k) * (cycle + 0.3), t.f, t.d, t.w, t.v, t.to)) } }
        let len = Int(((ts.map { $0.t + $0.d }.max() ?? 0) + 0.08) * rate) + 1
        var buf = [Float](repeating: 0, count: len)
        for t in ts {
            let st = Int(t.t * rate), m = Int(t.d * rate); var ph = 0.0
            for i in 0..<m where st + i < len {
                let x = Double(i) / rate, f = t.to > 0 ? t.f * exp(log(t.to / t.f) * x / t.d) : t.f
                ph += 2 * .pi * f / rate
                let p = (ph / (2 * .pi)).truncatingRemainder(dividingBy: 1)
                let w = t.w == "square" ? (p < 0.5 ? 1.0 : -1.0) : t.w == "triangle" ? 4 * abs(p - 0.5) - 1 : sin(ph)
                let env = x < 0.006 ? 0.0001 * pow(t.v / 0.0001, x / 0.006) : t.v * pow(0.0001 / t.v, (x - 0.006) / max(0.001, t.d - 0.006))
                buf[st + i] += Float(w * env)
            }
        }
        let peak = Double(buf.map { abs($0) }.max() ?? 0).clamped(min: 1e-6)
        let a = 0.97 * min(volume, 100) / 100 * (pre ? 0.7 : 1), g = a / peak, k = volume > 100 ? 1 + (min(volume, 200) - 100) / 100 * 3 : 0
        for i in 0..<len { let v = Double(buf[i]); buf[i] = Float(k > 0 ? a * tanh(k * v * g / a) / tanh(k) : v * g) }
        return buf
    }
    static func wav(_ data: [Float], rate: Int = 44100) -> Data {
        var d = Data(); let n = data.count
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 2))
        var pcm = [Int16](repeating: 0, count: n)
        for i in 0..<n { pcm[i] = Int16(max(-1, min(1, data[i])) * 0x7fff).littleEndian }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}
extension Double { func clamped(min a: Double) -> Double { Swift.max(self, a) } }

extension FT {
    static let ALERT_LATE = 3.0
    var nextSetNo: Int { (active?.s("type") == "strength" ? doneSets(curEx) : active?.a("laps").count ?? 0) + 1 }
    /// 现在要不要响：每秒调一次。返回 "pre"（还剩 10 秒）/ "done"（休息够了）/ nil
    func alertTick() -> String? {
        guard let a = active, !viewing(), !a.has("pausedAt"), !a.has("setAt"), isSets(a.s("type")), let last = a.a("laps").last else { return nil }
        if roomTogether { net.restAlerted = true; net.preAlerted = true; return nil }
        let rest = activeMs() / 1000 - last.d("t"), target = Double(restTarget())
        if target > 0 && rest >= target {
            if !net.restAlerted { net.restAlerted = true; net.preAlerted = true; if rest - target <= Self.ALERT_LATE { return "done" } }
        } else if target >= 20 && rest >= target - 10 && !net.preAlerted {
            net.preAlerted = true
            if settings.b("preWarn") && rest - (target - 10) <= Self.ALERT_LATE { return "pre" }
        }
        return nil
    }
    /// 记了一组 / 改了时间：提醒重新算（已经过了的不再补响）
    func resetAlerts(passed: Bool = false) {
        if passed, let a = active, let l = a.a("laps").last, !a.has("setAt") {
            let rest = activeMs() / 1000 - l.d("t"), t = Double(restTarget())
            net.restAlerted = rest >= t; net.preAlerted = rest >= t - 10
        } else { net.restAlerted = false; net.preAlerted = false }
    }
    /// 切后台时排成本机通知的提醒
    func pendingAlerts() -> [(inMs: Int, title: String, body: String)] {
        guard let a = active, !viewing(), !a.has("pausedAt"), !a.has("setAt"), let last = a.a("laps").last else { return [] }
        let rest = activeMs() / 1000 - last.d("t"), target = Double(restTarget())
        guard target > 0, rest < target else { return [] }
        let what = a.s("type") == "strength" && !curEx.isEmpty ? "\(curEx) 第 \(doneSets(curEx) + 1) 组" : "第 \(a.a("laps").count + 1) 组"
        var out: [(Int, String, String)] = []
        if settings.b("preWarn") && target >= 20 && rest < target - 10 { out.append((Int(Fmt.round((target - 10 - rest) * 1000)), "休息还剩 10 秒", "准备：\(what)")) }
        out.append((Int(Fmt.round((target - rest) * 1000)), "休息够了", "开始\(what)"))
        return out
    }
    /// 提示音（WAV 数据）
    func soundData(_ kind: String? = nil, pre: Bool = false) -> Data {
        let k = kind ?? settings.s("sound")
        let id = Sound.names.contains { $0.id == k } ? k : "beep"
        return Sound.wav(Sound.render(id, pre: pre, volume: settings["volume"].num ?? 80, repeat: Int(settings["soundRepeat"].num ?? 2)))
    }
}

/// 2.23 语音播报说什么（照网页 saySet / sayRest / sayExChange；纯逻辑，单元测试直接测）
enum VoiceText {
    private static func num(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }
    private static func reps(_ q: QueuedSet) -> String { q.r > 0 ? "\(num(q.r)) \(q.k == "s" ? "秒" : "次")" : "" }
    private static func join(_ a: [String], _ sep: String = "，") -> String { a.filter { !$0.isEmpty }.joined(separator: sep) }

    /// 「第 3 组，引体向上，8 次」；最后一组「最后一组，…」；分左右的加「先做左边」
    static func set(_ s: OfflineSession) -> String {
        guard s.strength, let q = s.head else { return "第 \(s.laps + 1) 组" }
        return join([q.setOf > 1 && q.setNo == q.setOf ? "最后一组" : "第 \(q.setNo) 组", q.ex, reps(q), q.lr ? "先做左边" : ""])
    }
    static let side = "换右边"
    static func rest(_ s: OfflineSession) -> String {
        guard s.strength, let q = s.head else { return "休息够了，下一组，第 \(s.laps + 1) 组" }
        return join(["休息够了，下一组", "第 \(q.setNo) 组", q.ex])
    }
    /// 「下一个动作：杠铃划船，3 组，52.5 公斤 10 次」
    static func ex(_ s: OfflineSession) -> String {
        guard let q = s.head else { return "" }
        return join(["下一个动作：\(q.ex)", q.setOf > 0 ? "\(q.setOf) 组" : "", join([q.w > 0 ? "\(num(q.w)) 公斤" : "", reps(q)], " ")])
    }
}
