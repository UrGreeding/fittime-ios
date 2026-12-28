import Foundation

/// 原生数据层（2.19 起，App 不再用网页）：记录、计划这些和服务器来回传的东西照原样存成 JSON，
/// 不认识的字段也原样留着（服务器 / 网页 / 安卓以后加的字段不会被 App 弄丢）
enum JSON: Equatable {
    case null
    case bool(Bool)
    case num(Double)
    case str(String)
    case arr([JSON])
    case obj([String: JSON])

    // MARK: 读
    var str: String? { if case .str(let s) = self { return s }; if case .num(let n) = self { return JSON.fmt(n) }; return nil }
    var num: Double? { if case .num(let n) = self { return n }; return nil }
    var int: Int? { num.map { Int($0) } }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var arr: [JSON]? { if case .arr(let a) = self { return a }; return nil }
    var obj: [String: JSON]? { if case .obj(let o) = self { return o }; return nil }
    var isNull: Bool { if case .null = self { return true }; return false }
    /// JS 的「真」：null / false / 0 / "" 以外
    var truthy: Bool {
        switch self {
        case .null: return false
        case .bool(let b): return b
        case .num(let n): return n != 0 && !n.isNaN
        case .str(let s): return !s.isEmpty
        default: return true
        }
    }

    subscript(_ k: String) -> JSON {
        get { obj?[k] ?? .null }
        set {
            var o = obj ?? [:]
            if newValue.isNull { o.removeValue(forKey: k) } else { o[k] = newValue }
            self = .obj(o)
        }
    }
    subscript(_ i: Int) -> JSON { guard let a = arr, i >= 0, i < a.count else { return .null }; return a[i] }

    // MARK: 和 Foundation 互转
    init(any v: Any?) {
        switch v {
        case nil, is NSNull: self = .null
        case let n as NSNumber:
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .num(n.doubleValue)
        case let s as String: self = .str(s)
        case let a as [Any]: self = .arr(a.map { JSON(any: $0) })
        case let o as [String: Any]: self = .obj(o.mapValues { JSON(any: $0) })
        default: self = .null
        }
    }
    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .num(let n): return n == n.rounded() && abs(n) < 9e15 ? NSNumber(value: Int64(n)) : NSNumber(value: n)
        case .str(let s): return s
        case .arr(let a): return a.map { $0.any }
        case .obj(let o): return o.mapValues { $0.any }
        }
    }
    static func parse(_ d: Data?) -> JSON? {
        guard let d = d, let v = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) else { return nil }
        return JSON(any: v)
    }
    static func parse(_ s: String?) -> JSON? { parse(s?.data(using: .utf8)) }
    var data: Data { (try? JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed, .sortedKeys])) ?? Data("null".utf8) }
    var text: String { String(data: data, encoding: .utf8) ?? "null" }
    /// 缩进好的（导出文件用）
    var pretty: String {
        guard let d = try? JSONSerialization.data(withJSONObject: any, options: [.prettyPrinted, .fragmentsAllowed, .withoutEscapingSlashes]) else { return text }
        return String(data: d, encoding: .utf8) ?? text
    }

    /// 数字转字符串：整数不带 .0（和 JS 一样）
    static func fmt(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
        var s = String(n)
        if s.hasSuffix(".0") { s.removeLast(2) }
        return s
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    init(stringLiteral v: String) { self = .str(v) }
    init(integerLiteral v: Int) { self = .num(Double(v)) }
    init(floatLiteral v: Double) { self = .num(v) }
    init(booleanLiteral v: Bool) { self = .bool(v) }
    init(arrayLiteral v: JSON...) { self = .arr(v) }
    init(dictionaryLiteral v: (String, JSON)...) { self = .obj(Dictionary(v, uniquingKeysWith: { _, b in b })) }
    init(nilLiteral: ()) { self = .null }
}

extension JSON {
    init(_ s: String?) { self = s.map { .str($0) } ?? .null }
    init(_ n: Double?) { self = n.map { .num($0) } ?? .null }
    init(_ n: Int?) { self = n.map { .num(Double($0)) } ?? .null }
    init(_ b: Bool?) { self = b.map { .bool($0) } ?? .null }
    init(_ a: [JSON]) { self = .arr(a) }
}

// MARK: 照 JS 的写法取字段（取不到给空值）
extension JSON {
    func s(_ k: String) -> String { self[k].str ?? "" }
    func n(_ k: String) -> Double? { self[k].num }
    func d(_ k: String) -> Double { self[k].num ?? 0 }
    func b(_ k: String) -> Bool { self[k].truthy }
    func a(_ k: String) -> [JSON] { self[k].arr ?? [] }
    func has(_ k: String) -> Bool { !self[k].isNull }
}
