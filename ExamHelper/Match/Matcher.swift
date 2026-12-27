import Foundation

struct MatcherHit {
    let question: Question
    let score: Double
    var strong: Bool { score >= Matcher.THRESHOLD_STRONG }
}

/// 本地题库匹配（归一化完全相等 / 包含 / 2-gram Dice + 关键词 Jaccard / 选项加成）
enum Matcher {

    static let THRESHOLD_HIT = 0.55
    static let THRESHOLD_STRONG = 0.80

    static func best(_ stem: String, bank: [Question], options: [String]? = nil) -> MatcherHit? {
        if TextUtil.isBlank(stem) || bank.isEmpty { return nil }
        let q = TextUtil.normalize(stem)
        if q.isEmpty { return nil }
        let qGrams = grams(q)
        var bestHit: MatcherHit? = nil

        for item in bank {
            let n = item.normStem.isEmpty ? TextUtil.normalize(item.stem) : item.normStem
            if n.isEmpty { continue }
            var score = 0.0
            if n == q {
                score = 1.0
            } else if n.contains(q) || q.contains(n) {
                let shorter = n.count <= q.count ? n : q
                let longer = n.count <= q.count ? q : n
                score = 0.80 + 0.15 * (Double(shorter.count) / Double(max(1, longer.count)))
            } else {
                let dice = diceCoefficient(qGrams, grams(n))
                let jacc = jaccard(qGrams, grams(n))
                score = dice * 0.75 + jacc * 0.25
                score = adjustForPrefix(q, n, score)
            }
            if let opts = options, !opts.isEmpty, !item.options.isEmpty {
                let optSim = optionSimilarity(opts, item.options)
                score = score * 0.88 + optSim * 0.12
            }
            if bestHit == nil || score > bestHit!.score {
                bestHit = MatcherHit(question: item, score: score)
            }
        }
        return bestHit
    }

    static func topSimilar(_ stem: String, bank: [Question], limit: Int, minScore: Double) -> [MatcherHit] {
        var out: [MatcherHit] = []
        if TextUtil.isBlank(stem) || bank.isEmpty || limit <= 0 { return out }
        let q = TextUtil.normalize(stem)
        if q.isEmpty { return out }
        let qGrams = grams(q)
        var all: [MatcherHit] = []
        for item in bank {
            let n = item.normStem.isEmpty ? TextUtil.normalize(item.stem) : item.normStem
            if n.isEmpty { continue }
            var score = 0.0
            if n == q {
                score = 1.0
            } else if n.contains(q) || q.contains(n) {
                let shorter = n.count <= q.count ? n : q
                let longer = n.count <= q.count ? q : n
                score = 0.80 + 0.15 * (Double(shorter.count) / Double(max(1, longer.count)))
            } else {
                let dice = diceCoefficient(qGrams, grams(n))
                let jacc = jaccard(qGrams, grams(n))
                score = dice * 0.75 + jacc * 0.25
                score = adjustForPrefix(q, n, score)
            }
            if score >= minScore { all.append(MatcherHit(question: item, score: score)) }
        }
        all.sort { $0.score > $1.score }
        for i in 0..<min(limit, all.count) { out.append(all[i]) }
        return out
    }

    static func grams(_ norm: String) -> Set<String> {
        var s = Set<String>()
        if norm.isEmpty { return s }
        let chars = Array(norm)
        if chars.count == 1 {
            s.insert(norm)
            return s
        }
        for i in 0..<(chars.count - 1) {
            s.insert(String(chars[i...i + 1]))
        }
        return s
    }

    static func diceCoefficient(_ a: Set<String>, _ b: Set<String>) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        var inter = 0
        for x in a where b.contains(x) { inter += 1 }
        return 2.0 * Double(inter) / Double(a.count + b.count)
    }

    static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        var inter = 0
        for x in a where b.contains(x) { inter += 1 }
        let union = a.count + b.count - inter
        return union == 0 ? 0 : Double(inter) / Double(union)
    }

    private static func adjustForPrefix(_ a: String, _ b: String, _ score: Double) -> Double {
        let sa = stripLeadingIndex(a)
        let sb = stripLeadingIndex(b)
        if sa == a && sb == b { return score }
        let s2 = diceCoefficient(grams(sa), grams(sb))
        return max(score, s2 * 0.97)
    }

    /// 剥掉开头题号与括号标记
    static func stripLeadingIndex(_ norm: String) -> String {
        var s = norm
        let chars = Array(s)
        var i = 0
        while i < chars.count && chars[i].isNumber { i += 1 }
        if i > 0 && i < chars.count && i <= 4 {
            s = String(chars[i...])
        }
        s = RegexUtil.replaceAll(s, "^\\((单选|多选|双选|判断|不定项)[)）]?", "")
        s = RegexUtil.replaceAll(s, "^(单选题|多选题|双选题|判断题)", "")
        return s
    }

    /// 选项集合相似度
    static func optionSimilarity(_ a: [String], _ b: [String]) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        var sa = Set<String>()
        var sb = Set<String>()
        for x in a where !TextUtil.isBlank(x) { sa.insert(TextUtil.normalize(x)) }
        for x in b where !TextUtil.isBlank(x) { sb.insert(TextUtil.normalize(x)) }
        sa.remove("")
        sb.remove("")
        if sa.isEmpty || sb.isEmpty { return 0 }
        return jaccard(sa, sb)
    }
}
