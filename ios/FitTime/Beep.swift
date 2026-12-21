import AVFoundation

/// 网页的提示音（休息到点、还剩 10 秒）由 App 放：放的时候把别的 App 的音乐调小（duckOthers），放完恢复，
/// 不会把音乐停掉（以前网页切到「媒体播放」会打断音乐，放完也不接着放）。
/// loud =「静音模式下也响」：用 playback（不受静音开关管），否则 ambient（跟着静音开关）
@MainActor
enum Beep {
    private static var player: AVAudioPlayer?
    private static var done: DispatchWorkItem?

    static func play(_ b64: String, loud: Bool) {
        guard let data = Data(base64Encoded: b64), let p = try? AVAudioPlayer(data: data) else { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(loud ? .playback : .ambient, options: [.duckOthers])
        try? s.setActive(true)
        done?.cancel()
        player = p
        p.play()
        let w = DispatchWorkItem {
            player = nil
            if LockSound.shared.on { return } // 响到一半锁了屏：LockSound 已经接手，别把它关了
            // 放完：不再压低别的声音，交还给别的 App（音乐恢复音量 / 接着放）
            try? s.setCategory(.ambient, options: [.mixWithOthers])
            try? s.setActive(false, options: .notifyOthersOnDeactivation)
        }
        done = w
        DispatchQueue.main.asyncAfter(deadline: .now() + p.duration + 0.3, execute: w)
    }
}
