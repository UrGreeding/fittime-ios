import Foundation

/// 日期和文字格式（照 web/app.js 的 fmtClock / fmtMin / dayKey / weekStart…；按手机所在时区算）
enum Fmt {
    /// 时区：手机所在的（对拍测试里换成 UTC）
    /// 2.55 跟着手机时区变（以前是启动时那个：出差换了时区，App 没被关掉就一直按原来的算日期，写进日常记的日期错一天）
    static var tz: TimeZone = .autoupdatingCurrent
    static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; c.firstWeekday = 2; return c }
    static let DAY = 86_400_000.0
    static func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }
    static func ms(_ d: Date) -> Double { (d.timeIntervalSince1970 * 1000).rounded() }
    static func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

    static func clock(_ sec: Double) -> String {
        let s = max(0, Int(sec.rounded(.down))), h = s / 3600, m = (s % 3600) / 60, ss = s % 60
        return h > 0 ? "\(h):\(pad(m)):\(pad(ss))" : "\(pad(m)):\(pad(ss))"
    }
    static func min(_ sec: Double) -> String {
        if sec < 60 { return "\(Int(sec.rounded())) 秒" }
        let m = Int((sec / 60).rounded())
        if m < 60 { return "\(m) 分钟" }
        return "\(m / 60) 小时" + (m % 60 > 0 ? " \(m % 60) 分" : "")
    }
    static func dayStart(_ ms: Double) -> Double { Self.ms(cal.startOfDay(for: date(ms))) }
    static func dayKey(_ ms: Double) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: date(ms))
        return "\(c.year!)-\(pad(c.month!))-\(pad(c.day!))"
    }
    /// 「2026-12-21」那天中午
    static func keyNoon(_ k: String) -> Double {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) else { return 0 }
        return Self.ms(d)
    }
    static func monthKey(_ ms: Double) -> String {
        let c = cal.dateComponents([.year, .month], from: date(ms))
        return "\(c.year!)-\(pad(c.month!))"
    }
    static func weekStart(_ ms: Double) -> Double {
        let d = date(dayStart(ms)), wd = (cal.component(.weekday, from: d) + 5) % 7 // 周一 = 0
        return Self.ms(cal.date(byAdding: .day, value: -wd, to: d)!)
    }
    static func addDays(_ ms: Double, _ n: Int) -> Double { Self.ms(cal.date(byAdding: .day, value: n, to: date(ms))!) }
    static func hms(_ ms: Double) -> String { let c = cal.dateComponents([.hour, .minute, .second], from: date(ms)); return "\(pad(c.hour!)):\(pad(c.minute!)):\(pad(c.second!))" }
    /// 2.44「12:28:11」→ 离 ref 最近的那一刻（跨半夜也对）；格式不对 nil
    static func nearClock(_ v: String, _ ref: Double) -> Double? {
        let p = v.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "：", with: ":").split(separator: ":").map { Int($0) }
        guard p.count >= 2, p.count <= 3, p.allSatisfy({ $0 != nil }), p[0]! < 24, p[1]! < 60, (p.count < 3 || p[2]! < 60) else { return nil }
        var c = cal.dateComponents([.year, .month, .day], from: date(ref)); c.hour = p[0]; c.minute = p[1]; c.second = p.count == 3 ? p[2] : 0
        guard let d = cal.date(from: c) else { return nil }
        var t = ms(d); let day = 86_400_000.0
        if t - ref > day / 2 { t -= day } else if ref - t > day / 2 { t += day }
        return t
    }
    static func hm(_ ms: Double) -> String { let c = cal.dateComponents([.hour, .minute], from: date(ms)); return "\(pad(c.hour!)):\(pad(c.minute!))" }
    static func md(_ ms: Double) -> String { let c = cal.dateComponents([.month, .day], from: date(ms)); return "\(c.month!)/\(c.day!)" }
    static let WD = ["日", "一", "二", "三", "四", "五", "六"]
    static func weekday(_ ms: Double) -> Int { cal.component(.weekday, from: date(ms)) - 1 } // 0 = 周日（和 JS getDay 一样）
    /// 一组的用时 / 休息：不到 1 分钟写「42秒」，否则「1:05」
    static func dur(_ s: Int) -> String { s < 60 ? "\(s)秒" : "\(s / 60):\(pad(s % 60))" }
    static func rest(_ s: Int) -> String { s < 60 ? "\(s) 秒" : s % 60 > 0 ? "\(s / 60) 分 \(s % 60) 秒" : "\(s / 60) 分钟" }
    static func est(_ sec: Double) -> String {
        let m = Swift.max(1, Int((sec / 60).rounded()))
        return m >= 60 ? "\(m / 60) 小时" + (m % 60 > 0 ? " \(m % 60) 分" : "") : "\(m) 分钟"
    }
    /// 数字照 JS 打印：62.5 → "62.5"，60 → "60"
    static func n(_ v: Double) -> String { JSON.fmt(v) }
    /// 容量：一万以上写「1.2万」，以下千分位（和 JS toLocaleString 一样）
    /// 2.51 记录里的容量写全（12,345，同网页 toLocaleString）；「1.2万」只在统计页的格子上用
    static func volAll(_ v: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 3
        return f.string(from: NSNumber(value: v)) ?? n(v)
    }
    static func vol(_ v: Double) -> String {
        if v >= 10000 { let x = v / 10000; return (v >= 100000 ? String(format: "%.0f", x) : String(format: "%.1f", x)) + "万" }
        let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 3
        return f.string(from: NSNumber(value: v)) ?? n(v)
    }
    static func relDay(_ ts: Double, now: Double) -> String {
        let d = Int(((dayStart(now) - dayStart(ts)) / DAY).rounded())
        return d == 0 ? "今天" : d == 1 ? "昨天" : "\(d) 天前"
    }
    /// JS 的 Math.round（.5 往正方向）
    static func round(_ v: Double) -> Double { (v + 0.5).rounded(.down) }
}
