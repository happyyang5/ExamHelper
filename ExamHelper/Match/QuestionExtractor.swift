import Foundation

/// 从抓屏/OCR 的杂乱文本里切出「题干」和「选项」。
enum QuestionExtractor {

    /// 题号前缀：1. / 1、/ (1) / 第1题 / 一、
    static let NUM_PREFIX =
        "^(第?[0-9]{1,3}\\s*[题\\.、\\)）:：](?![0-9])|[一二三四五六七八九十]+\\s*[、\\.\\)]|\\(\\s*[0-9]{1,3}\\s*\\)|[0-9]{1,3}\\s*[\\.、](?![0-9]))"

    /// 题型标记
    static let TYPE_MARK = "^\\s*[（(\\[]?\\s*(单选|多选|双选|判断|不定项|填空|问答|简答|选择)\\s*题?\\s*[）)\\]]?\\s*"

    /// 题型标记（出现在题干尾部，如「…包括？（双选）」）
    static let TYPE_MARK_TAIL = "\\s*[（(\\[]\\s*(单选|多选|双选|判断|不定项)\\s*题?\\s*[）)\\]]\\s*$"

    /// 分值标记（题干尾部，如「…的指令是QXGJDX（4分）」）
    static let SCORE_TAIL = "\\s*[（(]\\s*\\d{1,3}\\s*分\\s*[）)]\\s*$"

    static let NOISE_REGEX = [
        "剩余时间.*", ".*剩余时间.*", "已用时.*", ".*第\\s*\\d+\\s*题\\s*/\\s*共\\s*\\d+\\s*题.*",
        "共\\s*\\d+\\s*题.*", ".*\\d+\\s*题\\s*共\\s*\\d+\\s*题.*",
        "考试时间.*", "答题卡.*", "自动交卷.*", "得分.*", "倒计时.*", "字$", "^\\s*\\d+\\s*$",
        "上一题.*", "下一题.*", "确定.*", "取消.*", "提交.*", "交卷.*"
    ]

    static func extract(_ raw: String) -> Extracted {
        var res = Extracted()
        if TextUtil.isBlank(raw) { return res }

        let block = QuestionLocator.locate(raw)
        if block.valid {
            let stemLines = block.stemLines
            var parts: [String] = []
            for l in stemLines {
                let s = cleanStemLine(l)
                if !s.isEmpty { parts.append(s) }
            }
            res.stem = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            res.options = block.options
            res.hasOptions = !res.options.isEmpty
            res.type = detectType(stemLines, optLabels: block.labels, judgeOptions: block.judgeOptions)
            if res.type == 0 { res.type = standaloneType(QuestionLocator.splitLines(raw)) }
            return res
        }

        // 定位不到题目块（没有选项的题，比如纯填空/简答）
        let stemLines = QuestionLocator.locateStemOnly(QuestionLocator.splitLines(raw))
        var parts: [String] = []
        for l in stemLines {
            let s = cleanStemLine(l)
            if !s.isEmpty { parts.append(s) }
        }
        res.stem = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        res.type = detectType(stemLines, optLabels: nil, judgeOptions: false)
        if res.type == 0 { res.type = standaloneType(QuestionLocator.splitLines(raw)) }
        return res
    }

    /// 整行就是一个题型标记（OCR 把题型单独放一行，如「多选」「判断题」），
    /// 它不在题干行里，detectType 看不到，这里整篇扫一遍兜底。
    static func standaloneType(_ lines: [String]) -> Int {
        for l in lines {
            let s = TextUtil.stripSpace(l).replacingOccurrences(of: "（", with: "")
                .replacingOccurrences(of: "）", with: "")
                .replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
                .replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: "")
            if s == "多选" || s == "多选题" || s == "双选" || s == "双选题"
                || s == "不定项" || s == "不定项选择" || s == "不定项选择题" {
                return Question.TYPE_MULTI
            }
            if s == "单选" || s == "单选题" {
                return Question.TYPE_SINGLE
            }
            if s == "判断" || s == "判断题" {
                return Question.TYPE_JUDGE
            }
        }
        return 0
    }

    /// 从题干行里判定题型：0=未知 1=单选 2=多选 3=判断
    static func detectType(_ stemLines: [String], optLabels: [String]?, judgeOptions: Bool) -> Int {
        let all = TextUtil.stripSpace(stemLines.joined(separator: " "))
        if all.contains("多选") || all.contains("双选") || all.contains("不定项") {
            return Question.TYPE_MULTI
        }
        if all.contains("判断") || all.contains("对错") {
            return Question.TYPE_JUDGE
        }
        if judgeOptions {
            return Question.TYPE_JUDGE
        }
        if all.contains("单选") {
            return Question.TYPE_SINGLE
        }
        if all.contains("选择") {
            if let labels = optLabels, labels.count == 2, labels[0] == "A", labels[1] == "B" {
                return Question.TYPE_JUDGE
            }
            return Question.TYPE_SINGLE
        }
        return 0
    }

    /// 清理题干行：去题号、题型标记、尾部括号
    static func cleanStemLine(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        s = RegexUtil.replaceAll(s, NUM_PREFIX, "").trimmingCharacters(in: .whitespacesAndNewlines)
        s = RegexUtil.replaceAll(s, TYPE_MARK, "").trimmingCharacters(in: .whitespacesAndNewlines)
        s = RegexUtil.replaceAll(s, TYPE_MARK_TAIL, "").trimmingCharacters(in: .whitespacesAndNewlines)
        s = RegexUtil.replaceAll(s, SCORE_TAIL, "").trimmingCharacters(in: .whitespacesAndNewlines)
        s = RegexUtil.replaceAll(s, "[（(]\\s*[）)]\\s*[。\\.]?\\s*$", "").trimmingCharacters(in: .whitespacesAndNewlines)
        s = RegexUtil.replaceAll(s, "[（(]\\s*正确\\s*[）)]\\s*$", "").trimmingCharacters(in: .whitespacesAndNewlines)
        s = TextUtil.unifyMultiTypeMark(s)
        return s
    }

    /// 判断一行是不是噪音（按钮文案、计时器、页码等）
    static func isNoiseLine(_ line: String) -> Bool {
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return true }
        for rx in NOISE_REGEX {
            if RegexUtil.fullMatch(s, rx) { return true }
        }
        return false
    }

    /// 选项块里，下一个选项应该是什么字母
    static func expectedNextLabel(_ labels: [String]) -> String {
        let n = labels.count
        if n >= 26 { return "" }
        return Question.letter(n)
    }
}
