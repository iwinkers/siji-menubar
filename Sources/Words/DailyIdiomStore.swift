import Foundation

// MARK: - 每日成语

/// 成语按"打乱后的固定顺序"逐日推进：一轮之内绝不重复，走完一轮重新洗牌再继续。
/// 同日重启/刷新返回同一条，不会换。
enum DailyIdiomStore {
    private static let orderKey = "idiomOrder"      // [Int] 本轮顺序
    private static let posKey = "idiomPos"          // 本轮走到第几格
    private static let dateKey = "idiomDay"         // 已生成到哪一天
    private static let todayKey = "idiomToday"      // 当天成语
    private static let lastKey = "idiomLast"        // 上一条，用于换轮时避免撞车

    private static var defaults: UserDefaults { .standard }

    static var total: Int { IdiomBook.all.count }

    /// 简单的可复现伪随机（LCG），保证每次洗牌结果不同但过程确定
    private struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 16
        }
        mutating func shuffle<T>(_ arr: inout [T]) {
            guard arr.count > 1 else { return }
            var i = arr.count - 1
            while i > 0 {
                let j = Int(next() % UInt64(i + 1))
                arr.swapAt(i, j)
                i -= 1
            }
        }
    }

    private static func newOrder(avoidFirst: String?) -> [Int] {
        var arr = Array(0..<total)
        var rng = Rng(state: UInt64(Date().timeIntervalSince1970 * 1000) ^ 0x5DEECE66D)
        for _ in 0..<3 { rng.shuffle(&arr) }
        if let avoid = avoidFirst, total > 1, IdiomBook.all[arr[0]].w == avoid {
            arr.swapAt(0, 1)
        }
        return arr
    }

    private static func order() -> [Int] {
        if let saved = defaults.array(forKey: orderKey) as? [Int], saved.count == total, total > 0 {
            return saved
        }
        let fresh = newOrder(avoidFirst: defaults.string(forKey: lastKey))
        defaults.set(fresh, forKey: orderKey)
        defaults.set(0, forKey: posKey)
        return fresh
    }

    /// 当天成语；首次调用会把游标向前推一格（每天都换一条）
    static func today() -> ChineseIdiom? {
        guard total > 0 else { return nil }
        let day = dayKey()
        if defaults.string(forKey: dateKey) == day,
           let raw = defaults.string(forKey: todayKey),
           let hit = IdiomBook.all.first(where: { $0.w == raw }) {
            return hit
        }

        var list = order()
        var pos = defaults.integer(forKey: posKey)
        if defaults.string(forKey: dateKey) != nil {
            // 跨天：前进一格；走完一轮就重新洗牌，从新顺序的开头继续
            pos += 1
            if pos >= list.count {
                list = newOrder(avoidFirst: defaults.string(forKey: lastKey))
                defaults.set(list, forKey: orderKey)
                pos = 0
            }
        } else {
            pos = max(0, min(pos, list.count - 1))
        }

        let idiom = IdiomBook.all[list[pos]]
        defaults.set(pos, forKey: posKey)
        defaults.set(day, forKey: dateKey)
        defaults.set(idiom.w, forKey: todayKey)
        defaults.set(idiom.w, forKey: lastKey)
        return idiom
    }
}

