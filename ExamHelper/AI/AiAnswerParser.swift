import Foundation

/// 解析 AI 返回的题目 JSON -> Question
enum AiAnswerParser {

    static func parse(_ raw: String?, requireStem: Bool = true) -> Question? {
        guard let raw = raw, !TextUtil.isBlank(raw) else { return nil }
        guard let json = extractJson(raw) else { return nil }
        guard let data = json.data(using: .utf8) else { return nil }
        guard let obj = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any] else {
            return nil
        }

        let stem = firstNonEmpty([
            obj["stem"] as? String, obj["question"] as? String, obj["title"] as? String,
            obj["题干"] as? String, obj["题目"] as? String
        ]) ?? ""
        if requireStem && TextUtil.isBlank(stem) { return nil }

        var q = Question()
        q.stem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        q.type = parseType(firstNonEmpty([
            obj["type"] as? String, obj["题型"] as? String, obj["question_type"] as? String
        ]))

        var opts: [String] = []
        var letters: [String] = []
        if let om = obj["options"] as? [String: Any] {
            for i in 0..<8 {
                let l = Question.letter(i)
                if let v = om[l] {
                    opts.append(stringify(v).trimmingCharacters(in: .whitespacesAndNewlines))
                    letters.append(l)
                }
            }
            if opts.isEmpty {
                for (k, v) in om {
                    if v is [String: Any] || v is [Any] { continue }
                    opts.append(stringify(v).trimmingCharacters(in: .whitespacesAndNewlines))
                    letters.append(k)
                }
            }
        } else if let arr = obj["options"] as? [Any] {
            for (i, v) in arr.enumerated() {
                let s = stripLabel(stringify(v))
                opts.append(s.trimmingCharacters(in: .whitespacesAndNewlines))
                letters.append(Question.letter(i))
            }
        }
        q.options = opts

        let ans = firstNonEmpty([
            obj["answer"] as? String, obj["correct"] as? String, obj["correctAnswer"] as? String,
            obj["答案"] as? String, obj["正确答案"] as? String
        ])
        q.answer = normalizeAnswer(ans ?? "", letters, opts)
        q.analysis = firstNonEmpty([
            obj["analysis"] as? String, obj["explain"] as? String,
            obj["解析"] as? String, obj["explanation"] as? String
        ]) ?? ""
        q.source = "ai"
        return q
    }

    /// 从可能夹杂散文/代码块的文本里抠出 JSON 对象
    static func extractJson(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let i = s.firstIndex(of: "\n"), let j = s.range(of: "```", options: .backwards)?.lowerBound, j > i {
                s = String(s[s.index(after: i)..<j])
            } else {
                s = s.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
            }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s)
        guard let start = chars.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inStr = false
        var quoteChar: Character = "\""
        var i = start
        while i < chars.count {
            let c = chars[i]
            if inStr {
                if c == "\\" { i += 1; i += 1; continue }
                if c == quoteChar { inStr = false }
                i += 1
                continue
            }
            if c == "\"" || c == "'" { inStr = true; quoteChar = c; i += 1; continue }
            if c == "{" { depth += 1 }
            else if c == "}" {
                depth -= 1
                if depth == 0 { return String(chars[start...i]) }
            }
            i += 1
        }
        if depth > 0 { return String(chars[start...]) + "}" }
        return nil
    }

    static func parseType(_ t: String?) -> Int {
        guard let t = t, !TextUtil.isBlank(t) else { return Question.TYPE_SINGLE }
        let s = t.lowercased()
        if s.contains("multi") || s.contains("多选") || s.contains("不定项") || s.contains("双选") {
            return Question.TYPE_MULTI
        }
        if s.contains("judge") || s.contains("true") || s.contains("false")
            || s.contains("判断") || s.contains("对错") {
            return Question.TYPE_JUDGE
        }
        return Question.TYPE_SINGLE
    }

    static func normalizeAnswer(_ ans: String, _ letters: [String], _ options: [String]) -> String {
        if TextUtil.isBlank(ans) { return "" }
        let s = ans.trimmingCharacters(in: .whitespacesAndNewlines)
        let lettersOnly = RegexUtil.replaceAll(s, "[^A-Za-z]", "").uppercased()
        if !lettersOnly.isEmpty && lettersOnly.count <= 8 { return lettersOnly }

        let normAns = TextUtil.normalize(s)
        for (i, o) in options.enumerated() {
            if TextUtil.normalize(o) == normAns {
                let l = i < letters.count ? letters[i] : Question.letter(i)
                return l.uppercased()
            }
        }
        return lettersOnly
    }

    static func stripLabel(_ v: String) -> String {
        let s = v.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s)
        if chars.count >= 2 {
            let c0 = chars[0]
            if c0 >= "A" && c0 <= "Z" {
                let c1 = chars[1]
                if c1 == "." || c1 == "、" || c1 == ")" || c1 == "：" || c1 == ":" || c1 == " " {
                    return String(chars.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return s
    }

    private static func stringify(_ v: Any) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return "\(v)"
    }

    private static func firstNonEmpty(_ vals: [String?]) -> String? {
        for v in vals {
            if let v = v, !TextUtil.isBlank(v) { return v }
        }
        return nil
    }
}
