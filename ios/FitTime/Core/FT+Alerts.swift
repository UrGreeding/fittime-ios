import Foundation

/// 休息提醒和提示音（照 web/app.js soundTones / renderSound / wavBase64 / pushAlerts / 每秒的提醒检查）
enum Sound {
    static let names: [(id: String, name: String)] = [("beep", "嘀嘀"), ("digital", "电子表"), ("alarm", "闹铃"), ("whistle", "哨声"),
                                                      ("boxing", "拳击铃"), ("bell", "铃声"), ("chime", "叮咚"), ("rise", "上行音阶")]
    /// [开始秒, 频率, 时长, 波形, 音量, 滑到的频率]
    typealias Tone = (t: Double, f: Double, d: Double, w: String, v: Double, to: Double)
    private static func bell(_ t: Double, _ f: Double, _ d: Double) -> [Tone] {
        [(t, f, d, "sine", 0.6, 0), (t, f * 2.5, d * 0.6, "sine", 0.25, 0), (t, f * 4.1, d * 0.35, "sine", 0.12, 0)]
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
