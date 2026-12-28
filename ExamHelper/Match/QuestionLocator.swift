import Foundation

/// 题目区域定位：从一坨混杂的界面文本里，圈出「这一道题」的部分。
/// 结构优先：选项块取最长连续字母块，题干从选项块紧邻上方收集。
final class QuestionBlock {
    var stemLines: [String] = []
    var labels: [String] = []
    var options: [String] = []
    var valid: Bool = false
    var judgeOptions: Bool = false
}

enum QuestionLocator {

    // 题型标记（整行就是标记，如「单选题」「判断题」）
    static let TYPE_MARK_ALONE =
        "^[\\s\\(\\[（【]*\\s*(单选|多选|双选|判断|不定项|填空|问答|简答|选择)\\s*题?\\s*[\\s\\)\\]）】]*$"

    // 题型标记在行首（后面还带题干，如「判断题 1+1=3」「（多选题）下列…」）
    static let TYPE_MARK_HEAD =
        "^\\s*[（(\\[【]?\\s*(单选|多选|双选|判断|不定项|填空|问答|简答|选择)\\s*题?\\s*[）)\\]】]?\\s*"

    // 题号前缀（1. / 第1题 / (1) / 一、）
    static let NUM_PREFIX_LINE =
        "^(第\\s*[0-9]{1,3}\\s*题|[0-9]{1,3}\\s*[\\.、\\)）:：]|\\(\\s*[0-9]{1,3}\\s*\\)|[一二三四五六七八九十]+\\s*[、\\.\\)）])"

    static let STEM_HINTS = [
        "下列", "以下", "属于", "关于", "说法", "正确", "错误", "通常", "是指",
        "指的是", "不包括", "哪些", "哪个", "如何", "为什么", "简述", "说明", "描述",
        "判断"
    ]

    static let UI_CHROME_WORDS = [
        "答题", "背题", "语音", "分享", "收藏", "纠错", "反馈", "标记", "斩题",
        "字体大小", "只看错题", "全部题目", "确认", "交卷", "上一题", "下一题",
        "开始考试", "继续考试", "模拟考试", "章节练习", "错题本", "收藏夹",
        "搜索", "登录", "注册", "更多", "展开", "收起", "通知", "消息", "我的",
        "首页", "课程", "题库", "设置", "帮助", "举报", "客服", "返回", "关闭",
        "确定", "取消", "保存", "复制", "翻译", "朗读", "跟读", "纠音", "播放",
        "暂停", "查看答案", "显示答案", "已做题", "立即开通", "开通会员", "开通",
        "考试答题", "字体", "会员", "权益", "全选", "编辑", "AI深度", "AI 深度",
        "斩题", "背题", "答题", "提交答案"
    ]

    static let NOISE_EXACT = [
        "答案", "我的答案", "正确答案", "参考答案", "标准答案", "得分", "题解",
        "解析", "上一题", "下一题", "交卷", "提交", "确定", "取消", "收藏",
        "纠错", "反馈", "已做题", "答题卡", "倒计时", "考试开始", "考试结束",
        "字体大小", "只看错题", "全部题目", "分享", "语音", "背题", "标记",
        "清除标记", "未作答", "已作答", "开始考试", "继续考试", "模拟考试"
    ]

    static let NOISE_HEAD = [
        "我的答案", "正确答案", "参考答案", "标准答案", "得分", "题解", "解析",
        "已做题", "剩余时间", "已用时", "答题卡", "自动交卷", "考试时间"
    ]

    static let JUDGE_TRUE = ["正确", "对", "是", "√", "✓", "✔", "TRUE", "True", "true"]
    static let JUDGE_FALSE = ["错误", "错", "否", "×", "✗", "✘", "FALSE", "False", "false"]

    static let SHORT_LINE_MAX = 12

    // MARK: - 入口

    static func locate(_ rawText: String) -> QuestionBlock {
        let b = QuestionBlock()
        if TextUtil.isBlank(rawText) { return b }
        return locate(lines: splitLines(rawText))
    }

    static func splitLines(_ rawText: String) -> [String] {
        let text = rawText.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        for l in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = String(l).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { lines.append(t) }
        }
        return lines
    }

    static func locate(lines: [String]) -> QuestionBlock {
        let b = QuestionBlock()
        if lines.isEmpty { return b }

        // 1) 找选项块：优先字母块，其次「正确/错误」判断块，最后是无字母选项（OCR 丢了 A/B/C/D）
        let start = findLetterBlock(lines, b)
        if start >= 0 {
            if b.labels.count < 2 { return b }
            b.stemLines = collectStem(lines, start)
            b.valid = !b.stemLines.isEmpty && !b.options.isEmpty
            return b
        }

        let expanded = splitJudgeLine(lines)
        let jStart = findJudgeBlock(expanded, b)
        if jStart >= 0 {
            if b.labels.count < 2 { return b }
            b.stemLines = collectStem(expanded, jStart)
            b.valid = !b.stemLines.isEmpty && !b.options.isEmpty
            return b
        }

        // 3) 兜底：题干后面跟 2~8 行短选项（题目 App 的选项用单选圈，OCR 常把字母丢掉）
        return locatePlain(lines, b)
    }

    /// 无字母选项块：题干行 + 紧跟的若干短行。
    /// 例：OCR 出来是「中国移动“三全”服务架构指的是（）。/ 全时 / 全域 / 全心 / 全能」，
    /// 字母 A/B/C/D 被单选圈吃掉了，就按顺序补成 A~D。
    static func locatePlain(_ lines: [String], _ b: QuestionBlock) -> QuestionBlock {
        var bestStemIdx = -1
        var bestOptions: [String] = []

        for i in 0..<lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if isJunk(t) || !looksLikeStem(t) { continue }
            if QuestionExtractor.optionLabel(t) != nil || bareLetter(t) != nil { continue }

            var opts: [String] = []
            var j = i + 1
            while j < lines.count && opts.count < 8 {
                let c = lines[j].trimmingCharacters(in: .whitespacesAndNewlines)
                if c.isEmpty { break }
                if isJunk(c) { break }
                if QuestionExtractor.optionLabel(c) != nil || bareLetter(c) != nil { break }
                if looksLikeStem(c) { break }
                guard looksLikePlainOption(c) else { break }
                opts.append(c)
                j += 1
            }
            if opts.count >= 2 && opts.count > bestOptions.count {
                bestOptions = opts
                bestStemIdx = i
            }
        }

        guard bestStemIdx >= 0 else { return b }
        b.stemLines = collectStem(lines, bestStemIdx + 1)
        b.options = bestOptions
        b.labels = (0..<bestOptions.count).map { Question.letter($0) }
        b.valid = !b.stemLines.isEmpty && !b.options.isEmpty
        return b
    }

    /// 一行能不能当「无字母选项」：短、不是问句/句子、不是 UI 文案或数字进度
    static func looksLikePlainOption(_ line: String) -> Bool {
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.count > 30 { return false }
        if s.contains("？") || s.contains("?") || s.contains("。") { return false }
        if s.hasSuffix("：") || s.hasSuffix(":") { return false }
        if s.hasSuffix("，") || s.hasSuffix(",") { return false }
        if RegexUtil.fullMatch(s, "[0-9\\s./%:+-]+") { return false }
        if isJunk(s) { return false }
        return true
    }

    // MARK: - 判断题「正确 错误」并排在同一行时拆行

    private static func splitJudgeLine(_ lines: [String]) -> [String] {
        var out: [String] = []
        var changed = false
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = t.components(separatedBy: CharacterSet.whitespacesAndNewlines)
                .filter { !$0.isEmpty }
            var trueIdx = -1
            var falseIdx = -1
            if parts.count > 1 {
                for (i, p) in parts.enumerated() {
                    let tk = judgeToken(p)
                    if tk == JUDGE_TRUE_TOKEN && trueIdx < 0 { trueIdx = i }
                    else if tk == JUDGE_FALSE_TOKEN && falseIdx < 0 { falseIdx = i }
                }
            }
            if trueIdx >= 0 && falseIdx >= 0 {
                changed = true
                let lo = min(trueIdx, falseIdx)
                let hi = max(trueIdx, falseIdx)
                if lo > 0 { out.append(parts[0..<lo].joined(separator: " ")) }
                out.append(parts[lo])
                out.append(parts[hi])
                if hi < parts.count - 1 { out.append(parts[(hi + 1)...].joined(separator: " ")) }
            } else {
                out.append(t)
            }
        }
        return changed ? out : lines
    }

    // MARK: - 选项块

    /// 找最长的连续字母选项块（A,B,C...）
    private static func findLetterBlock(_ lines: [String], _ b: QuestionBlock) -> Int {
        var bestStart = -1
        var bestLen = 0
        var bestLabels: [String] = []
        var bestOptions: [String] = []

        for i in 0..<lines.count {
            var labels: [String] = []
            var options: [String] = []
            var start = -1
            var j = i
            var skipped = 0

            while j < lines.count {
                let line = lines[j]
                var label = QuestionExtractor.optionLabel(line)
                var content = ""
                var adv = 1

                if let lab = label {
                    content = QuestionExtractor.stripLabel(line)
                    _ = lab
                } else {
                    guard let bare = bareLetter(line) else {
                        skipped += 1
                        if skipped > 3 { break }
                        j += 1
                        continue
                    }
                    label = bare
                    content = ""
                    if j + 1 < lines.count {
                        let nxt = lines[j + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                        if !nxt.isEmpty && QuestionExtractor.optionLabel(nxt) == nil && bareLetter(nxt) == nil {
                            content = nxt
                            adv = 2
                        }
                    }
                }

                guard let lab = label else { break }
                if labels.isEmpty {
                    start = j
                } else {
                    let expect = QuestionExtractor.expectedNextLabel(labels)
                    if lab != expect { break }
                }
                labels.append(lab)
                options.append(content)
                j += adv
                skipped = 0
            }

            if labels.count > bestLen {
                bestLen = labels.count
                bestStart = start
                bestLabels = labels
                bestOptions = options
            }
        }

        if bestStart < 0 || bestLen < 2 { return -1 }
        b.labels.append(contentsOf: bestLabels)
        b.options.append(contentsOf: bestOptions)
        return bestStart
    }

    private static func bareLetter(_ line: String) -> String? {
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s)
        if chars.count == 1 {
            let c = chars[0]
            if c >= "A" && c <= "Z" { return String(c) }
            return nil
        }
        if chars.count == 3 && (chars[0] == "(" || chars[0] == "（") && (chars[2] == ")" || chars[2] == "）") {
            let c = chars[1]
            if c >= "A" && c <= "Z" { return String(c) }
        }
        return nil
    }

    private static let JUDGE_NONE = 0
    private static let JUDGE_TRUE_TOKEN = 1
    private static let JUDGE_FALSE_TOKEN = 2

    private static func findJudgeBlock(_ lines: [String], _ b: QuestionBlock) -> Int {
        for i in 0..<lines.count {
            let t = judgeToken(lines[i])
            if t == JUDGE_NONE { continue }
            var j = i + 1
            while j < lines.count {
                let f = judgeToken(lines[j])
                if f == JUDGE_NONE {
                    if j > i + 1 { break }
                    j += 1
                    continue
                }
                b.labels.append("A")
                b.labels.append("B")
                b.options.append(cleanJudgeText(lines[i]))
                b.options.append(cleanJudgeText(lines[j]))
                b.judgeOptions = true
                return i
            }
        }
        return -1
    }

    private static func judgeToken(_ line: String) -> Int {
        let s = cleanJudgeText(line)
        if s.isEmpty { return JUDGE_NONE }
        for k in JUDGE_TRUE where s == k { return JUDGE_TRUE_TOKEN }
        for k in JUDGE_FALSE where s == k { return JUDGE_FALSE_TOKEN }
        return JUDGE_NONE
    }

    private static func cleanJudgeText(_ line: String?) -> String {
        guard let line = line else { return "" }
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        s = RegexUtil.replaceAll(s, "[\\u221A\\u00D7\\u2713\\u2714\\u2717\\u2718\\u25CF\\u25CB\\u25C6\\u25A0\\u25B2\\u25BC\\u00B7\\u2022\\u200B-\\u200D\\uFEFF]", "")
        s = RegexUtil.replaceAll(s, "[\\s:：()（）\\[\\]【】]", "")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 题干收集

    private static func collectStem(_ lines: [String], _ optionStart: Int) -> [String] {
        var out: [String] = []
        var pending: String? = nil
        let limit = min(8, optionStart)
        var i = optionStart - 1
        while i >= optionStart - limit && i >= 0 {
            let raw = lines[i]
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty {
                if isJunk(t) {
                    i -= 1
                    continue
                }
                if looksLikeStem(t) {
                    out.insert(t, at: 0)
                } else {
                    if !out.isEmpty { break }
                    if pending != nil { break }
                    pending = t
                }
            }
            i -= 1
        }
        if out.isEmpty, let p = pending {
            out.append(p)
        }
        return out
    }

    /// 没有选项块时的兜底：找最长的连续题干段
    static func locateStemOnly(_ lines: [String]) -> [String] {
        var best: [String] = []
        var run: [String] = []
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            if isJunk(t) {
                run.removeAll()
                continue
            }
            if looksLikeStem(t) {
                run.append(t)
                if run.count > best.count { best = run }
                continue
            }
            run.removeAll()
        }
        return best
    }

    // MARK: - 判据

    static func isJunk(_ line: String?) -> Bool {
        guard let line = line else { return true }
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return true }
        if QuestionExtractor.isNoiseLine(s) { return true }
        if isNoiseExact(s) { return true }
        if looksLikeAd(s) { return true }
        if looksLikePageTitle(s) { return true }
        if isUiChrome(s) { return true }
        if hasMaskedPhone(s) { return true }
        if isProgressLine(s) { return true }
        return false
    }

    static func isNoiseExact(_ s: String) -> Bool {
        for k in NOISE_EXACT where s == k { return true }
        for k in NOISE_HEAD where s.hasPrefix(k) { return true }
        return false
    }

    static func isUiChrome(_ line: String) -> Bool {
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return false }
        if s.contains("？") || s.contains("?") || s.count > 24 { return false }
        var set = CharacterSet.whitespacesAndNewlines
        set.insert(charactersIn: "、，,|/")
        let parts = s.components(separatedBy: set).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if parts.isEmpty { return false }
        for p in parts {
            if !UI_CHROME_WORDS.contains(p) { return false }
        }
        return true
    }

    static func hasMaskedPhone(_ s: String) -> Bool {
        return s.contains("**") && s.count <= 40
    }

    static func isProgressLine(_ s: String) -> Bool {
        if s.count > 24 { return false }
        if !RegexUtil.containsMatch(s, ".*[0-9]\\s*/\\s*[0-9].*") { return false }
        return !looksLikeStem(s)
    }

    static func looksLikeStem(_ line: String?) -> Bool {
        guard let line = line else { return false }
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return false }
        if s.count > 120 { return false }
        if RegexUtil.fullMatch(s, TYPE_MARK_ALONE) { return true }
        if RegexUtil.fullMatch(s, TYPE_MARK_HEAD) { return true }
        if RegexUtil.fullMatch(s, NUM_PREFIX_LINE) { return true }
        if s.contains("？") || s.contains("?") { return true }
        if s.contains("。") { return true }
        // 「……是（）/（ ）」这种填空式题干，哪怕很短、没有提示词也算题干
        if RegexUtil.containsMatch(s, "[（(]\\s*[）)]\\s*[。\\.?？]?\\s*$") { return true }
        for k in STEM_HINTS where s.contains(k) { return true }
        return s.count >= 15
    }

    static func looksLikePageTitle(_ line: String?) -> Bool {
        guard let line = line else { return false }
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return false }
        if RegexUtil.fullMatch(s, NUM_PREFIX_LINE) { return false }
        if RegexUtil.fullMatch(s, TYPE_MARK_ALONE) { return false }
        if RegexUtil.fullMatch(s, TYPE_MARK_HEAD) { return false }
        if s.contains("？") || s.contains("?") || s.contains("下列") || s.contains("以下")
            || s.contains("属于") || s.contains("正确") || s.contains("错误") {
            return false
        }
        if s.contains("考试系统") || s.contains("在线考试") || s.contains("答题系统")
            || s.contains("练习系统") || s.contains("模拟考试") || s.contains("题库")
            || s.contains("专项测试") || s.contains("考试答题")
            || (s.contains("第") && s.contains("页")) || (s.contains("共") && s.contains("页")) {
            return true
        }
        if s.count <= 30 && s.contains(" - ") { return true }
        return false
    }

    static func looksLikeAd(_ line: String?) -> Bool {
        guard let line = line else { return false }
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return false }
        if s.count > 40 { return false }
        if s.contains("？") || s.contains("?") { return false }

        let hardAd = [
            "大促", "促销", "秒杀", "特价", "限时", "抢购", "优惠券", "红包",
            "广告", "推广", "赞助", "投放", "素材", "开屏", "弹窗",
            "立即领取", "立即下载", "立即抢购", "马上抢", "免费领", "扫码",
            "关注公众号", "加微信", "客服微信", "点击咨询", "领取福利",
            "新人专享", "首单", "折扣", "折后", "低至", "起售",
            "会员权益", "开通会员", "会员中心", "一键激活", "立即开通",
            "请凭本人", "请先登录", "精编题库", "超值权益",
            "斩题", "背题", "笞题", "AI深度", "AI 深度", "全选"
        ]
        for k in hardAd where s.contains(k) { return true }
        if RegexUtil.fullMatch(s, ".*[￥¥$]\\s*\\d+(\\.\\d+)?.*") { return true }
        if RegexUtil.fullMatch(s, ".*\\d+折.*") { return true }
        if RegexUtil.fullMatch(s, "(?i).*\\d+% off.*") { return true }
        return false
    }
}