import Foundation

/// 动作库、分化方案、默认计划（照 web/strength.js；改那边要一起改，StrengthTests 对拍）
enum Strength {
    static let muscles: [(id: String, name: String)] = [("chest", "胸"), ("back", "背"), ("shoulder", "肩"), ("biceps", "二头"), ("triceps", "三头"), ("legs", "腿"), ("glutes", "臀"), ("core", "核心"), ("full", "全身")]
    static let muscleName: [String: String] = Dictionary(uniqueKeysWithValues: muscles.map { ($0.id, $0.name) })
    /// 自带动作（按肌群，顺序照网页）
    static let builtin: [(muscle: String, names: [String])] = [
        ("chest", ["杠铃卧推", "哑铃卧推", "上斜哑铃卧推", "史密斯上斜卧推", "双杠臂屈伸", "龙门架夹胸", "蝴蝶机夹胸", "俯卧撑"]),
        ("back", ["引体向上", "高位下拉", "杠铃划船", "坐姿划船", "单臂哑铃划船", "T 杠划船", "直臂下压", "硬拉"]),
        ("shoulder", ["杠铃推举", "坐姿哑铃推举", "哑铃侧平举", "绳索侧平举", "面拉", "反向飞鸟", "阿诺德推举"]),
        ("biceps", ["杠铃弯举", "哑铃弯举", "锤式弯举", "牧师凳弯举", "绳索弯举"]),
        ("triceps", ["绳索下压", "窄距卧推", "过头臂屈伸", "仰卧臂屈伸", "凳上臂屈伸"]),
        ("legs", ["杠铃深蹲", "前蹲", "腿举", "哈克深蹲", "罗马尼亚硬拉", "箭步蹲", "腿屈伸", "腿弯举", "提踵", "靠墙静蹲"]),
        ("glutes", ["臀推", "保加利亚分腿蹲", "臀桥", "绳索后踢腿", "髋外展"]),
        ("core", ["平板支撑", "侧平板支撑", "卷腹", "悬垂举腿", "健腹轮", "俄罗斯转体"]),
        ("full", []),
    ]
    static let builtinCount = builtin.reduce(0) { $0 + $1.names.count }
    static let staticBuiltin: Set<String> = ["平板支撑", "侧平板支撑", "靠墙静蹲"]
    static let bwEx: Set<String> = ["俯卧撑", "引体向上", "双杠臂屈伸", "凳上臂屈伸", "卷腹", "悬垂举腿", "健腹轮", "俄罗斯转体", "箭步蹲", "保加利亚分腿蹲", "臀桥"]

    struct Day: Equatable { let id: String, name: String, muscles: [String]; var rest = false }
    /// cycle：我的周期（1.36.0）
    struct Split { let id: String, name: String, days: [Day]; var cycle = false }
    static let splits: [Split] = [
        Split(id: "ppl", name: "三分化（推 / 拉 / 腿）", days: [Day(id: "push", name: "推", muscles: ["chest", "shoulder", "triceps"]), Day(id: "pull", name: "拉", muscles: ["back", "biceps", "shoulder"]), Day(id: "legs", name: "腿", muscles: ["legs", "glutes", "core"])]),
        Split(id: "ul", name: "二分化（上肢 / 下肢）", days: [Day(id: "upper", name: "上肢", muscles: ["chest", "back", "shoulder", "biceps", "triceps"]), Day(id: "lower", name: "下肢", muscles: ["legs", "glutes", "core"])]),
        Split(id: "bro", name: "五分化（胸 / 背 / 肩 / 腿 / 手臂）", days: [Day(id: "chest", name: "胸", muscles: ["chest", "triceps"]), Day(id: "back", name: "背", muscles: ["back", "biceps"]), Day(id: "shoulder", name: "肩", muscles: ["shoulder", "core"]), Day(id: "legday", name: "腿", muscles: ["legs", "glutes"]), Day(id: "arms", name: "手臂", muscles: ["biceps", "triceps"])]),
        Split(id: "full", name: "全身训练", days: [Day(id: "full", name: "全身", muscles: ["full", "chest", "back", "shoulder", "legs", "glutes", "core"])]),
    ]
    static func split(_ id: String) -> Split? { splits.first { $0.id == id } }
    static func splitDay(_ scheme: String, _ day: String) -> Day? { split(scheme)?.days.first { $0.id == day } }
    /// 默认计划：[动作, 组数, 次数]（计时动作次数 = 秒）
    static let defaultPlans: [String: [(String, Int, Int)]] = [
        "ppl:push": [("杠铃卧推", 4, 8), ("上斜哑铃卧推", 3, 10), ("坐姿哑铃推举", 3, 10), ("哑铃侧平举", 4, 12), ("绳索下压", 3, 12), ("过头臂屈伸", 3, 12)],
        "ppl:pull": [("引体向上", 4, 8), ("杠铃划船", 4, 8), ("高位下拉", 3, 10), ("坐姿划船", 3, 10), ("面拉", 3, 15), ("杠铃弯举", 3, 10), ("锤式弯举", 3, 12)],
        "ppl:legs": [("杠铃深蹲", 4, 6), ("罗马尼亚硬拉", 3, 8), ("腿举", 3, 10), ("保加利亚分腿蹲", 3, 10), ("腿弯举", 3, 12), ("提踵", 4, 15), ("平板支撑", 3, 60)],
        "ul:upper": [("杠铃卧推", 4, 8), ("杠铃划船", 4, 8), ("坐姿哑铃推举", 3, 10), ("高位下拉", 3, 10), ("哑铃侧平举", 3, 12), ("杠铃弯举", 3, 10), ("绳索下压", 3, 12)],
        "ul:lower": [("杠铃深蹲", 4, 6), ("罗马尼亚硬拉", 3, 8), ("腿举", 3, 10), ("箭步蹲", 3, 10), ("腿弯举", 3, 12), ("提踵", 4, 15), ("悬垂举腿", 3, 12)],
        "bro:chest": [("杠铃卧推", 4, 8), ("上斜哑铃卧推", 3, 10), ("双杠臂屈伸", 3, 10), ("龙门架夹胸", 3, 12), ("绳索下压", 3, 12)],
        "bro:back": [("硬拉", 3, 5), ("引体向上", 4, 8), ("杠铃划船", 4, 8), ("坐姿划船", 3, 10), ("直臂下压", 3, 12), ("杠铃弯举", 3, 10)],
        "bro:shoulder": [("杠铃推举", 4, 8), ("哑铃侧平举", 4, 12), ("反向飞鸟", 3, 15), ("面拉", 3, 15), ("卷腹", 3, 15), ("平板支撑", 3, 60)],
        "bro:legday": [("杠铃深蹲", 4, 6), ("腿举", 3, 10), ("罗马尼亚硬拉", 3, 8), ("腿屈伸", 3, 12), ("腿弯举", 3, 12), ("臀推", 3, 10)],
        "bro:arms": [("杠铃弯举", 3, 10), ("窄距卧推", 3, 8), ("锤式弯举", 3, 12), ("绳索下压", 3, 12), ("牧师凳弯举", 3, 10), ("过头臂屈伸", 3, 12)],
        "full:full": [("杠铃深蹲", 3, 8), ("杠铃卧推", 3, 8), ("杠铃划船", 3, 8), ("杠铃推举", 3, 8), ("罗马尼亚硬拉", 3, 8), ("平板支撑", 3, 60)],
    ]
}
