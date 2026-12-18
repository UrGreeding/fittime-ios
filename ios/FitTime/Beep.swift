import AVFoundation

/// 网页的提示音（休息到点、还剩 10 秒）由 App 放：放的时候把别的 App 的音乐调小（duckOthers），放完恢复，
/// 不会把音乐停掉（以前网页切到「媒体播放」会打断音乐，放完也不接着放）。
/// loud =「静音模式下也响」：用 playback（不受静音开关管），否则 ambient（跟着静音开关）
@MainActor
enum Beep {
    private static var player: AVAudioPlayer?
    private static var done: DispatchWorkItem?
    static var busy: Bool { player != nil }

    /// 返回响多久（秒）：语音播报等它响完再说
    @discardableResult
    static func play(_ b64: String, loud: Bool) -> Double {
        guard let data = Data(base64Encoded: b64), let p = try? AVAudioPlayer(data: data) else { return 0 }
        Speech.stop()
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(loud ? .playback : .ambient, options: [.duckOthers])
        try? s.setActive(true)
        done?.cancel()
        player = p
        p.play()
        let w = DispatchWorkItem {
            player = nil
            // 放完：不再压低别的声音，交还给别的 App（音乐恢复音量 / 接着放）
            try? s.setCategory(.ambient, options: [.mixWithOthers])
            try? s.setActive(false, options: .notifyOthersOnDeactivation)
        }
        done = w
        DispatchQueue.main.asyncAfter(deadline: .now() + p.duration + 0.3, execute: w)
        return p.duration
    }
}

/// 2.23 语音播报：系统自带的中文嗓音，说的时候把别的 App 的音乐调小，说完恢复；手机静音时不说（除非开了「静音模式下也响」）
@MainActor
enum Speech {
    private final class Done: NSObject, AVSpeechSynthesizerDelegate {
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
            Task { @MainActor in Speech.release() }
        }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
            Task { @MainActor in Speech.release() }
        }
    }
    private static let done = Done()
    private static let synth: AVSpeechSynthesizer = { let s = AVSpeechSynthesizer(); s.delegate = done; return s }()
    private static var later: DispatchWorkItem?

    /// 新的一句顶掉没说完的
    static func say(_ text: String, volume: Double, loud: Bool, after: Double = 0) {
        stop()
        guard !text.isEmpty else { return }
        let w = DispatchWorkItem {
            later = nil
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(loud ? .playback : .ambient, options: [.duckOthers])
            try? s.setActive(true)
            let u = AVSpeechUtterance(string: text)
            u.voice = AVSpeechSynthesisVoice(language: "zh-CN")
            u.volume = Float(max(0.1, min(1, volume / 100)))
            synth.speak(u)
        }
        later = w
        DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: w)
    }
    static func stop() {
        later?.cancel(); later = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }
    private static func release() {
        guard later == nil, !synth.isSpeaking, !Beep.busy else { return } // 还有要说的、提示音正在响：由它们放完再恢复
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.ambient, options: [.mixWithOthers])
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
    }
}
