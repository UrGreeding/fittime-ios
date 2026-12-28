import AVFoundation
import AudioToolbox
import UIKit
import UserNotifications

/// 2.39 锁屏或切到别的 App 时，提示音由 App 自己放。以前全靠系统通知出声：静音、专注模式、系统放不出自选的声音时，只弹通知、一点声音都没有。
/// 做法：训练中离开 App 就循环放一段没有声音的音频（和音乐混着放，不影响音乐），系统就让 App 一直运行；到点前 1.5 秒把那条通知换成不出声的，到点自己放。
/// 没放成（来电话打断、App 被系统关了）：通知没换过，还是系统响
@MainActor
final class LockSound {
    static let shared = LockSound()
    private var quiet: AVAudioPlayer?, beep: AVAudioPlayer?
    private var job: Task<Void, Never>?
    var on: Bool { quiet?.isPlaying == true }

    static let lead = 1.5, idle = 1200.0

    /// 要不要在后台开着（纯逻辑，单元测试直接测）
    nonisolated static func wants(_ s: OfflineSession?, lock: Bool, sound: Bool, active: Bool) -> Bool {
        guard lock, sound, !active, let s = s else { return false }
        return s.started && !s.paused && s.ro != true && !s.isCont
    }
    /// 接下来该响的那条
    nonisolated static func next(_ items: [AlertPlan.Item], now: Date) -> AlertPlan.Item? {
        items.filter { $0.at > now }.min { $0.at < $1.at }
    }

    /// 训练状态变了、离开 / 回到 App 时调；active = App 正在前台用
    func sync(active: Bool) {
        let app = AppState.shared, set = FT.shared.settings
        job?.cancel(); job = nil
        guard Self.wants(app.session, lock: set.b("lockSound"), sound: set.b("soundOn"), active: active), start() else { stop(); return }
        let items = app.planned ?? []
        job = Task { @MainActor [weak self] in
            while let i = Self.next(items, now: Date()) {
                guard await Self.wait(until: i.at.addingTimeInterval(-Self.lead)) else { return }
                // 还在放（没被电话打断）才把通知换成不出声的，不然让系统响
                let mine = self?.on == true || self?.start() == true // 被电话打断过：再开一次
                if mine { AppState.post(i, silent: true) }
                guard await Self.wait(until: i.at) else { return }
                if mine { self?.ring(done: i.key == .done) }
            }
            // 都响过了还没动静：再等 20 分钟就不开着了，省电
            guard await Self.wait(until: Date().addingTimeInterval(Self.idle)) else { return }
            self?.stop()
        }
    }

    private static func wait(until t: Date) async -> Bool {
        let s = t.timeIntervalSinceNow
        if s > 0 { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        return !Task.isCancelled
    }

    private func start() -> Bool {
        if on { return true }
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, options: [.mixWithOthers])
            try s.setActive(true)
            let p = try AVAudioPlayer(data: Sound.wav([Float](repeating: 0, count: 44100)))
            p.numberOfLoops = -1
            quiet = p
            return p.play()
        } catch { return false }
    }

    private func ring(done: Bool) {
        guard let p = try? AVAudioPlayer(data: FT.shared.soundData()) else { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, options: [.duckOthers]) // 响的时候把音乐调小
        try? s.setActive(true)
        beep = p; p.play()
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        if done { FT.shared.net.restAlerted = true; FT.shared.net.preAlerted = true } // 马上打开 App 不再响第二遍
        DispatchQueue.main.asyncAfter(deadline: .now() + p.duration + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self, self.beep === p else { return }
                self.beep = nil
                guard self.quiet != nil else { return }
                // 放完：音乐恢复音量，再接着悄悄开着
                self.quiet?.pause()
                try? s.setActive(false, options: .notifyOthersOnDeactivation)
                self.quiet = nil
                _ = self.start()
            }
        }
    }

    private func stop() {
        job?.cancel(); job = nil
        guard quiet != nil || beep != nil else { return }
        quiet?.stop(); beep?.stop(); quiet = nil; beep = nil
        let s = AVAudioSession.sharedInstance()
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
        try? s.setCategory(.ambient, options: [.mixWithOthers])
    }
}
