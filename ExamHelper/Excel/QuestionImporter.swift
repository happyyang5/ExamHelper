import Foundation
import CoreFoundation

/// 题库导入器：支持 .xlsx 与 .csv
enum QuestionImporter {

    struct Result {
        var questions: [Question] = []
        var totalRows: Int = 0
        var skipped: Int = 0
        var note: String = ""
        var headerDetected: Bool = false
        var headers: [String] = []
    }

    static let STEM_KEYS = ["题干", "题目", "问题", "试题", "考试题", "题目内容", "题干内容",
                            "question", "title", "stem", "content"]
    static let TYPE_KEYS = ["类型", "题型", "题型分类", "单选多选", "type", "qtype", "category"]
    static let ANSWER_KEYS = ["答案", "正确答案", "标准答案", "参考答案", "answer", "correct", "key"]
    static let ANALYSIS_KEYS = ["解析", "题目解析", "答案解析", "试题解析", "说明", "analysis", "explain", "explanation"]
    static let EXAM_KEYS = ["选项", "选项a", "选项b", "选项c", "选项d", "选项e", "选项f",
                            "a", "b", "c", "d", "e", "f",
                            "optiona", "optionb", "optionc", "optiond", "optione", "optionf",
                            "opta", "optb", "optc", "optd", "opte", "optf", "choices"]

    /// 读取文件（自动识别 xlsx / csv）
    static func importFile(_ url: URL) throws -> Result {
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()
        var rows: [[String]]
        if ext == "xlsx" || (data.count > 4 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B) {
            rows = try readXlsxRows(data)
        } else if ext == "xls" {
            throw NSError(domain: "QuestionImporter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "暂不支持旧版 .xls，请用 WPS/Excel 另存为 .xlsx 或 .csv 再导入"])
        } else {
            let text = decodeText(data)
            rows = parseCsv(text)
        }
        return build(rows)
    }

    static func decodeText(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        // kCFStringEncodingGB_18030_2000 = 0x0632
        let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0632))
        if let s = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    static func readXlsxRows(_ data: Data) throws -> [[String]] {
        let r = try XlsxReader.parse(data: data)
        var rows: [[String]] = []
        for i in 0..<r.rowCount {
            rows.append(r.getRow(i))
        }
        return rows
    }

    static func parseCsv(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            rows.append(splitCsvLine(String(line)))
        }
        return rows
    }

    static func splitCsvLine(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuote {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        cur.append("\"")
                        i += 1
                    } else {
                        inQuote = false
                    }
                } else {
                    cur.append(c)
                }
            } else {
                if c == "\"" {
                    inQuote = true
                } else if c == "," || c == "\t" {
                    out.append(cur.trimmingCharacters(in: .whitespacesAndNewlines))
                    cur = ""
                } else {
                    cur.append(c)
                }
            }
            i += 1
        }
        out.append(cur.trimmingCharacters(in: .whitespacesAndNewlines))
        return out
    }

    // MARK: - 表头/答案辅助

    static func norm(_ s: String?) -> String {
        guard let s = s else { return "" }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
    }

    static func normHeader(_ s: String?) -> String {
        guard let s = s else { return "" }
        var k = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        k = RegexUtil.replaceAll(k, "[（(][^）)]*[）)]", "")
        k = RegexUtil.replaceAll(k, "\\s+", "")
        k = k.replacingOccurrences(of: "：", with: "").replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "＊", with: "")
        return k
    }

    static func letterIndex(_ normKey: String) -> Int {
        var k = normKey
        for p in ["选项", "option", "opt"] {
            if k.hasPrefix(p) {
                k = String(k.dropFirst(p.count))
                break
            }
        }
        for ch in ["(", ")", "（", "）", ":", "：", ".", "、", "_", "-"] {
            k = k.replacingOccurrences(of: ch, with: "")
        }
        k = k.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.count == 1 {
            let c = Character(k.uppercased())
            if c >= "A" && c <= "H", let a = c.asciiValue {
                return Int(a) - 65
            }
        }
        return -1
    }

    static func normAnswer(_ ans: String?) -> String {
        guard let ans = ans, !TextUtil.isBlank(ans) else { return "" }
        let s = ans.trimmingCharacters(in: .whitespacesAndNewlines)
        if RegexUtil.fullMatch(s, "[A-Za-z,，、\\s;；]+") {
            let letters = RegexUtil.replaceAll(s, "[^A-Za-z]", "").uppercased()
            if !letters.isEmpty && letters.count <= 8 {
                var out = ""
                for c in letters where !out.contains(c) { out.append(c) }
                return out
            }
        }
        if s.contains("正确") || s == "对" || s == "T" || s == "true" || s == "√" { return "A" }
        if s.contains("错误") || s.contains("不正确") || s == "错" || s == "F" || s == "false" || s == "×" { return "B" }
        let letters = RegexUtil.replaceAll(s, "[^A-Za-z]", "").uppercased()
        return letters
    }

    static func looksLikeJudgeOptions(_ options: [String]) -> Bool {
        if options.count < 2 { return false }
        let a = TextUtil.normalize(options[0])
        let b = TextUtil.normalize(options[1])
        let aOk = a.contains("正确") || a.contains("对") || a == "true" || a == "t"
            || a == "√" || a == "是" || a == "y"
        let bOk = b.contains("错误") || b.contains("错") || b.contains("不正确") || b == "false"
            || b == "f" || b == "×" || b == "否" || b == "n"
        return aOk && bOk
    }

    static func detectType(_ typeCell: String, _ answer: String, _ options: [String]) -> Int {
        let t = typeCell.trimmingCharacters(in: .whitespacesAndNewlines)
        let tLower = t.lowercased()
        if tLower.contains("multi") || t.contains("多选") || t.contains("不定项") || t.contains("双选") {
            return Question.TYPE_MULTI
        }
        if tLower.contains("judge") || t.contains("判断") || t.contains("对错")
            || t == "true" || t == "t" {
            return Question.TYPE_JUDGE
        }
        if tLower.contains("single") || t.contains("单选") { return Question.TYPE_SINGLE }
        if t.contains("填空") { return Question.TYPE_SINGLE }
        if t.contains("简答") || t.contains("问答") { return Question.TYPE_SINGLE }

        let genericChoice = t.contains("选择") || t.isEmpty
        if genericChoice {
            if looksLikeJudgeOptions(options) { return Question.TYPE_JUDGE }
            if answer.count > 1 { return Question.TYPE_MULTI }
            return Question.TYPE_SINGLE
        }
        if looksLikeJudgeOptions(options) { return Question.TYPE_JUDGE }
        if answer.count > 1 { return Question.TYPE_MULTI }
        return Question.TYPE_SINGLE
    }
}