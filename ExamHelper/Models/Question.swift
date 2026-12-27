import Foundation

/// 题目模型。type: 1=单选 2=多选 3=判断
struct Question: Identifiable, Equatable {
    static let TYPE_SINGLE = 1
    static let TYPE_MULTI = 2
    static let TYPE_JUDGE = 3

    var id: Int64 = 0
    var type: Int = TYPE_SINGLE
    var stem: String = ""
    var options: [String] = []
    var answer: String = ""
    var analysis: String = ""
    var source: String = ""
    var createdAt: String = ""
    var hitCount: Int = 0
    /// 归一化题干缓存（数据库里存了 norm，读出后直接用）
    var normStem: String = ""

    init() {}

    init(id: Int64 = 0, type: Int = TYPE_SINGLE, stem: String, options: [String],
         answer: String, analysis: String = "", source: String = "",
         createdAt: String = "", hitCount: Int = 0, normStem: String = "") {
        self.id = id
        self.type = type
        self.stem = stem
        self.options = options
        self.answer = answer
        self.analysis = analysis
        self.source = source
        self.createdAt = createdAt
        self.hitCount = hitCount
        self.normStem = normStem
    }

    var isMulti: Bool { type == Question.TYPE_MULTI }

    var typeName: String {
        switch type {
        case Question.TYPE_SINGLE: return "单选"
        case Question.TYPE_MULTI: return "多选"
        case Question.TYPE_JUDGE: return "判断"
        default: return "未知"
        }
    }

    /// 选项字母表 A,B,C,D...
    static func letter(_ index: Int) -> String {
        guard index >= 0, index < 26 else { return "" }
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return String(alphabet[index])
    }

    var optionLetters: [String] {
        (0..<options.count).map { Question.letter($0) }
    }

    /// 答案拆成字母列表
    var answerLetters: [String] {
        var ls: [String] = []
        for c in answer.uppercased() where c.isLetter {
            let s = String(c)
            if !ls.contains(s) { ls.append(s) }
        }
        return ls
    }

    /// 展示用：题干 + 选项
    var fullText: String {
        var s = stem
        for (i, o) in options.enumerated() {
            s += "\n\(Question.letter(i)). \(o)"
        }
        return s
    }
}

/// 从屏幕文本/OCR 中提取出来的题目
struct Extracted {
    var stem: String = ""
    var options: [String] = []
    var hasOptions: Bool = false
    /// 0=未知 1=单选 2=多选 3=判断
    var type: Int = 0

    var isValid: Bool {
        TextUtil.stripSpace(stem).count >= 4
    }
}

/// 搜题结果
struct SearchResult {
    var success: Bool = false
    var questionText: String = ""
    var matched: Question? = nil
    var score: Double = 0
    var fromAi: Bool = false
    var aiQuestion: Question? = nil
    var source: String = ""
    var message: String = ""
    var autoAdded: Bool = false
    var steps: [String] = []
    var screenOptions: [String] = []
    var screenType: Int = 0
    /// 按屏幕选项顺序换算后的答案字母（如 "AC"）
    var displayAnswer: String = ""
    /// 判断题语义词（正确/错误）
    var answerWord: String = ""
    var optionMismatch: Bool = false
    var candidates: [Question] = []

    var best: Question? { matched ?? aiQuestion }

    /// 最终用于高亮/展示的字母
    var finalLetters: String {
        if !displayAnswer.isEmpty { return displayAnswer }
        if let q = best, !q.answer.isEmpty { return q.answer.uppercased() }
        return ""
    }

    /// 选项（优先屏幕原文）
    var displayOptions: [String] {
        if !screenOptions.isEmpty { return screenOptions }
        return best?.options ?? []
    }

    /// 给快捷指令/通知用的纯文本
    var summaryText: String {
        if !success {
            return message.isEmpty ? "未找到答案" : message
        }
        var lines: [String] = []
        if !answerWord.isEmpty {
            lines.append("答案：\(answerWord)")
        } else {
            let letters = finalLetters.map { String($0) }.joined(separator: " ")
            var ans = "答案：\(letters.isEmpty ? "—" : letters)"
            let opts = displayOptions
            let selected = Array(finalLetters)
            if !opts.isEmpty && !selected.isEmpty {
                var parts: [String] = []
                for l in selected {
                    if let idx = l.asciiValue.map({ Int($0) - 65 }), idx >= 0, idx < opts.count {
                        parts.append("\(l). \(opts[idx])")
                    }
                }
                if !parts.isEmpty { ans += "（\(parts.joined(separator: "；"))）" }
            }
            lines.append(ans)
        }
        if !questionText.isEmpty {
            lines.append("题目：\(TextUtil.ellipsis(questionText, 60))")
        }
        lines.append("来源：\(source)")
        return lines.joined(separator: "\n")
    }
}
