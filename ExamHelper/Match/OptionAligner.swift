import Foundation

/// 选项对齐器：把「题库命中题的答案字母」映射到「屏幕上选项的字母」
enum OptionAligner {

    static let MIN_SIM = 0.6
    static let MIN_MATCH_RATE = 0.75

    struct AlignResult {
        var sameQuestion = false
        var answer = ""
        var answerComplete = false
        var matched = 0
        var avgSim = 0.0
    }

    struct Reorder {
        var options: [String] = []
        var answer: String = ""
    }

    static func align(screenOptions: [String], bankOptions: [String], bankAnswer: String) -> AlignResult {
        var r = AlignResult()
        if screenOptions.isEmpty || bankOptions.isEmpty { return r }
        let n = screenOptions.count
        let m = bankOptions.count

        let screenToBank = matchOneToOne(screenOptions, bankOptions)
        for s in 0..<n where screenToBank[s] >= 0 { r.matched += 1 }
        if r.matched > 0 {
            var sum = 0.0
            for s in 0..<n where screenToBank[s] >= 0 {
                sum += similarity(TextUtil.normalize(screenOptions[s]),
                                  TextUtil.normalize(bankOptions[screenToBank[s]]))
            }
            r.avgSim = sum / Double(r.matched)
        }

        let rate = Double(r.matched) / Double(n)
        r.sameQuestion = (r.matched == n) || (rate >= MIN_MATCH_RATE && r.avgSim >= 0.9)

        let bankAnswerIdx = answerIndexes(bankAnswer, m)
        if bankAnswerIdx.isEmpty {
            r.answer = ""
            r.answerComplete = false
            return r
        }
        var sb = ""
        var complete = true
        var screenUsed = [Bool](repeating: false, count: n)
        for b in bankAnswerIdx.sorted() {
            var screenIdx = -1
            var bestSim = 0.0
            for s in 0..<n where !screenUsed[s] {
                let sim = similarity(TextUtil.normalize(screenOptions[s]),
                                     TextUtil.normalize(bankOptions[b]))
                if sim > bestSim {
                    bestSim = sim
                    screenIdx = s
                }
            }
            if screenIdx < 0 || bestSim < MIN_SIM {
                complete = false
                continue
            }
            screenUsed[screenIdx] = true
            sb += letter(screenIdx)
        }
        r.answer = sb
        r.answerComplete = complete && !r.answer.isEmpty
        return r
    }

    /// 屏幕选项 -> 题库选项的一一对位（两轮：先完全相等，再相似度）
    static func matchOneToOne(_ screenOptions: [String], _ bankOptions: [String]) -> [Int] {
        let n = screenOptions.count
        let m = bankOptions.count
        var screenToBank = [Int](repeating: -1, count: n)
        var bankUsed = [Bool](repeating: false, count: m)

        for s in 0..<n {
            let ns = TextUtil.normalize(screenOptions[s])
            if ns.isEmpty { continue }
            for b in 0..<m where !bankUsed[b] {
                if ns == TextUtil.normalize(bankOptions[b]) {
                    screenToBank[s] = b
                    bankUsed[b] = true
                    break
                }
            }
        }
        for s in 0..<n where screenToBank[s] < 0 {
            let ns = TextUtil.normalize(screenOptions[s])
            if ns.isEmpty { continue }
            var best = -1
            var bestSim = 0.0
            for b in 0..<m where !bankUsed[b] {
                let sim = similarity(ns, TextUtil.normalize(bankOptions[b]))
                if sim > bestSim {
                    bestSim = sim
                    best = b
                }
            }
            if best >= 0 && bestSim >= MIN_SIM {
                screenToBank[s] = best
                bankUsed[best] = true
            }
        }
        return screenToBank
    }

    static func answerIndexes(_ answer: String?, _ optionCount: Int) -> Set<Int> {
        var out = Set<Int>()
        guard let answer = answer else { return out }
        for c in answer.uppercased() where c >= "A" && c <= "Z" {
            if let ascii = c.asciiValue {
                let idx = Int(ascii) - 65
                if idx >= 0 && idx < optionCount { out.insert(idx) }
            }
        }
        return out
    }

    /// from 的选项顺序/字母换算到 to 的选项顺序
    static func reorderTo(from: [String], to: [String], letters: String?) -> Reorder? {
        if from.isEmpty || to.isEmpty || from.count != to.count { return nil }
        let n = from.count
        var map = [Int](repeating: -1, count: n)
        var usedTo = [Bool](repeating: false, count: n)

        for i in 0..<n {
            let nf = TextUtil.normalize(from[i])
            if nf.isEmpty { continue }
            for j in 0..<n where !usedTo[j] {
                if nf == TextUtil.normalize(to[j]) {
                    map[i] = j
                    usedTo[j] = true
                    break
                }
            }
        }
        for i in 0..<n where map[i] < 0 {
            let nf = TextUtil.normalize(from[i])
            if nf.isEmpty { continue }
            var best = -1
            var bestSim = 0.0
            for j in 0..<n where !usedTo[j] {
                let s = similarity(nf, TextUtil.normalize(to[j]))
                if s > bestSim {
                    bestSim = s
                    best = j
                }
            }
            if best >= 0 && bestSim >= MIN_SIM {
                map[i] = best
                usedTo[best] = true
            }
        }
        for i in 0..<n where map[i] < 0 { return nil }

        var r = Reorder()
        for j in 0..<n {
            for i in 0..<n where map[i] == j {
                r.options.append(from[i])
                break
            }
        }
        var sb = ""
        let src = (letters ?? "").uppercased()
        for c in src where c >= "A" && c <= "Z" {
            if let ascii = c.asciiValue {
                let idx = Int(ascii) - 65
                if idx >= n { return nil }
                sb += letter(map[idx])
            }
        }
        r.answer = sb
        return r
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        if a == b { return 1.0 }
        if a.contains(b) || b.contains(a) {
            let shorter = min(a.count, b.count)
            let longer = max(a.count, b.count)
            return 0.75 + 0.2 * (Double(shorter) / Double(max(1, longer)))
        }
        return Matcher.diceCoefficient(Matcher.grams(a), Matcher.grams(b))
    }

    private static func letter(_ index: Int) -> String {
        return Question.letter(index)
    }

    // MARK: - 判断题

    static func sameQuestion(_ screenOptions: [String], _ bankOptions: [String]) -> Bool {
        return align(screenOptions: screenOptions, bankOptions: bankOptions, bankAnswer: "").sameQuestion
    }

    static func mapAnswer(_ screenOptions: [String], _ bankOptions: [String], _ bankAnswer: String) -> String {
        return align(screenOptions: screenOptions, bankOptions: bankOptions, bankAnswer: bankAnswer).answer
    }

    /// 判断题：按选项文字取语义词（正确 / 错误）
    static func judgeAnswerWord(_ options: [String], _ answerLetters: String) -> String {
        if options.isEmpty { return "" }
        let idx = answerIndexes(answerLetters, options.count)
        for i in idx {
            let t = TextUtil.normalize(options[i])
            if t.isEmpty { continue }
            if t.contains("正确") || t.contains("不对") || t == "对"
                || t == "是" || t == "t" || t == "true" || t == "√" {
                return options[i]
            }
            if t.contains("错误") || t.contains("不正确") || t == "错"
                || t == "否" || t == "f" || t == "false" || t == "×" {
                return options[i]
            }
        }
        return ""
    }

    /// 判断题语义词（带形态检查：只有两个选项都是判断词才返回）
    static func judgeSemanticWord(_ options: [String], _ answerLetters: String) -> String {
        if options.count != 2 { return "" }
        if !isJudgeOption(options[0]) || !isJudgeOption(options[1]) { return "" }
        let w = judgeAnswerWord(options, answerLetters)
        if !w.isEmpty { return w }
        return judgeWordFromLetter(answerLetters)
    }

    static func isJudgeOption(_ opt: String?) -> Bool {
        guard let opt = opt else { return false }
        let t = TextUtil.normalize(opt)
        if t.isEmpty { return false }
        return isTrueWord(t) || isFalseWord(t)
    }

    static func isTrueWord(_ norm: String?) -> Bool {
        guard let norm = norm else { return false }
        return norm.contains("正确") || norm.contains("不对") || norm == "对"
            || norm == "是" || norm == "t" || norm == "true" || norm == "√"
    }

    static func isFalseWord(_ norm: String?) -> Bool {
        guard let norm = norm else { return false }
        return norm.contains("错误") || norm.contains("不正确") || norm == "错"
            || norm == "否" || norm == "f" || norm == "false" || norm == "×"
    }

    static func sameJudgeMeaning(_ a: String, _ b: String) -> Bool {
        let na = TextUtil.normalize(a)
        let nb = TextUtil.normalize(b)
        if na.isEmpty || nb.isEmpty { return false }
        let at = isTrueWord(na)
        let af = isFalseWord(na)
        let bt = isTrueWord(nb)
        let bf = isFalseWord(nb)
        if at && bt { return true }
        if af && bf { return true }
        return na == nb
    }

    static func judgeWordFromLetter(_ letter: String?) -> String {
        guard let letter = letter else { return "" }
        let s = letter.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s == "A" { return "正确" }
        if s == "B" { return "错误" }
        return ""
    }
}