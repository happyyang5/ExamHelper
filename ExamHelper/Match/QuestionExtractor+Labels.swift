import Foundation

extension QuestionExtractor {

    /// 判断一行是否是选项行，返回字母；不是返回 nil
    static func optionLabel(_ line: String?) -> String? {
        guard let line = line else { return nil }
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s)
        if chars.count < 2 { return nil }

        if chars[0] == "(" || chars[0] == "（" {
            if chars.count >= 3 {
                let c1 = chars[1]
                let c2 = chars[2]
                if c1 >= "A" && c1 <= "Z" && (c2 == ")" || c2 == "）") {
                    if chars.count > 3 {
                        let rest = String(chars.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !rest.isEmpty { return String(c1) }
                    }
                }
            }
            return nil
        }

        let c0 = chars[0]
        if c0 < "A" || c0 > "Z" { return nil }
        if !isOptionSeparator(chars[1]) { return nil }

        let rest = String(chars.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.isEmpty { return nil }
        return String(c0)
    }

    static func isOptionSeparator(_ c: Character) -> Bool {
        return c == "." || c == "、" || c == ")" || c == "）" || c == "．"
            || c == ":" || c == "：" || c == " " || c == "\t"
    }

    /// 去掉行首的 "A." / "A、" / "(A)"
    static func stripLabel(_ line: String) -> String {
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s)
        if chars.count >= 3 && (chars[0] == "(" || chars[0] == "（") {
            let c1 = chars[1]
            if c1 >= "A" && c1 <= "Z" && (chars[2] == ")" || chars[2] == "）") {
                return String(chars.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if chars.count >= 2 {
            let c0 = chars[0]
            if c0 >= "A" && c0 <= "Z" && isOptionSeparator(chars[1]) {
                return String(chars.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return s
    }

    /// 判断某行是否像页面标题而非题干
    static func looksLikeTitle(_ line: String) -> Bool {
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return false }
        if RegexUtil.fullMatch(s, NUM_PREFIX) || RegexUtil.fullMatch(s, TYPE_MARK) { return false }
        if s.contains("？") || s.contains("?") { return false }
        if s.contains("下列") || s.contains("以下") || s.contains("属于")
            || s.contains("正确") || s.contains("错误") || s.contains("是") {
            return false
        }
        if s.count > 30 { return false }
        if s.contains("考试") || s.contains("答题") || s.contains("系统")
            || s.contains("测试") || s.contains("练习") || s.contains("第")
            || s.contains("共") || s.contains("页") {
            return true
        }
        return s.count <= 20
    }

    /// 判断一个文本块是否像一个题目
    static func looksLikeQuestion(_ text: String) -> Bool {
        if TextUtil.isBlank(text) { return false }
        let n = TextUtil.stripSpace(text)
        if n.count < 8 { return false }
        let hasMark = RegexUtil.containsMatch(text, "[（(\\[]?\\s*(单选|多选|判断)\\s*题?")
        let hasOption = optionLabel(firstOptionLine(text)) != nil
        let hasQ = n.contains("？") || n.contains("?") || text.contains("下列") || text.contains("以下")
            || text.contains("属于") || text.contains("是") || text.contains("正确")
        return hasMark || hasOption || hasQ
    }

    private static func firstOptionLine(_ text: String) -> String? {
        for l in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = String(l).trimmingCharacters(in: .whitespacesAndNewlines)
            if optionLabel(t) != nil { return t }
        }
        return nil
    }
}
