import Foundation

/// 带缓存的轻量正则工具（对应安卓版的 Java 正则用法）
enum RegexUtil {
    private static var cache: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()

    static func regex(_ pattern: String) -> NSRegularExpression? {
        lock.lock()
        defer { lock.unlock() }
        if let r = cache[pattern] { return r }
        guard let r = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        cache[pattern] = r
        return r
    }

    /// 等价于 Java 的 String.matches(pattern)（整串匹配，不要求 pattern 自带 ^$）
    static func fullMatch(_ s: String, _ pattern: String) -> Bool {
        let wrapped = "^(?:" + pattern + ")$"
        guard let re = regex(wrapped) else { return false }
        let ns = s as NSString
        return re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// 是否在串中任意位置匹配
    static func containsMatch(_ s: String, _ pattern: String) -> Bool {
        guard let re = regex(pattern) else { return false }
        let ns = s as NSString
        return re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// 替换所有匹配
    static func replaceAll(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let re = regex(pattern) else { return s }
        let ns = s as NSString
        return re.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }

    /// 取出第一个匹配的子串
    static func firstMatch(_ s: String, _ pattern: String) -> String? {
        guard let re = regex(pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range)
    }
}

/// 文本归一化：把题干统一成可比较的形式。全角转半角、去空白、去标点、英文小写。
enum TextUtil {

    static func toHalfWidth(_ s: String?) -> String {
        guard let s = s else { return "" }
        var out = ""
        for u in s.unicodeScalars {
            if u.value == 0x3000 {
                out.append(" ")
            } else if u.value >= 0xFF01 && u.value <= 0xFF5E {
                if let sc = UnicodeScalar(u.value - 65248) { out.append(String(sc)) }
            } else {
                out.append(String(u))
            }
        }
        return out
    }

    static func isCjk(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return v >= 0x4E00 && v <= 0x9FFF
    }

    private static let typeMarks = ["不定项", "单选题", "多选题", "双选题", "判断题",
                                    "单选", "多选", "双选", "判断", "填空", "简答", "问答", "选择"]

    private static func typeMarkEnd(_ h: [Character], _ i: Int) -> Int? {
        for m in typeMarks {
            let mc = Array(m)
            if i + mc.count > h.count { continue }
            if Array(h[i..<(i + mc.count)]) != mc { continue }
            let end = i + mc.count
            if end < h.count {
                let n = String(h[end])
                if !"()（）[]【】,，。:：;；.。?？!！ \t\n".contains(n) { continue }
            }
            return end
        }
        return nil
    }

    /// 归一化：用于题库存储与精确比较
    static func normalize(_ s: String?) -> String {
        guard let s = s else { return "" }
        let h = Array(toHalfWidth(s).lowercased())
        var out = ""
        var i = 0
        while i < h.count {
            if let end = typeMarkEnd(h, i) {
                i = end
                continue
            }
            let c = h[i]
            if isCjk(c) || c.isLetter || c.isNumber {
                out.append(c)
            }
            i += 1
        }
        return out
    }

    /// 归一化但保留单个空格分隔（用于选项解析）
    static func normalizeKeepSpace(_ s: String?) -> String {
        guard let s = s else { return "" }
        let h = Array(toHalfWidth(s).lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
        var out = ""
        var lastSpace = false
        for c in h {
            if isCjk(c) || c.isLetter || c.isNumber {
                out.append(c)
                lastSpace = false
            } else if !lastSpace {
                out.append(" ")
                lastSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isBlank(_ s: String?) -> Bool {
        guard let s = s else { return true }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func ellipsis(_ s: String?, _ max: Int) -> String {
        guard let s = s else { return "" }
        if s.count <= max { return s }
        return String(s.prefix(max)) + "…"
    }

    /// 关键词抽取：中文按 2-gram，英文数字按整词
    static func keywords(_ s: String?) -> Set<String> {
        var out = Set<String>()
        let chars = Array(normalize(s))
        if chars.isEmpty { return out }
        if chars.count == 1 {
            out.insert(String(chars[0]))
            return out
        }
        for i in 0..<(chars.count - 1) {
            out.insert(String(chars[i...i + 1]))
        }
        return out
    }

    /// 去掉所有空白
    static func stripSpace(_ s: String?) -> String {
        guard let s = s else { return "" }
        return RegexUtil.replaceAll(s, "\\s+", "")
    }

    /// 把题型标记里的「双选」统一成「多选」
    static func unifyMultiTypeMark(_ s: String?) -> String {
        guard let s = s, !s.isEmpty else { return "" }
        var out = RegexUtil.replaceAll(s, "([（(【\\[])\\s*双选\\s*题?\\s*([）)】\\]])", "$1多选$2")
        out = out.replacingOccurrences(of: "双选题", with: "多选题")
        return out
    }
}
