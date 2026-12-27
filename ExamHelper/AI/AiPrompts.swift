import Foundation

/// AI 提示词
enum AiPrompts {

    static func buildRefinePrompt(structured: String, rawText: String, type: Int) -> String {
        var sb = ""
        sb += "你是考试答题助手。下面是从考试屏幕上抓下来的原始文字，"
        sb += "里面可能混着广告、按钮、倒计时等无关内容，也可能被识别错了字。\n\n"
        sb += "请做两件事：\n"
        sb += "1) 还原题目：把题干和选项纠正成**正确、干净、能与题库原文对得上**的文本。\n"
        sb += "2) 给出这道题的正确答案。\n\n"
        sb += "严格只输出一个 JSON 对象，不要 markdown 代码块，不要任何解释文字。格式：\n"
        sb += "{\"stem\":\"题干原文\",\"type\":\"single或multi或judge\","
        sb += "\"options\":{\"A\":\"选项A内容\",\"B\":\"选项B内容\"},"
        sb += "\"answer\":\"A\",\"analysis\":\"答案依据，一到两句\"}\n\n"
        sb += "字段要求：\n"
        sb += "1. stem：题干的**正确原文**。识别错的字要改正（按上下文判断）；"
        sb += "要去掉广告、按钮文案、进度、倒计时等干扰；去掉题号和「（单选题）」这类题型标记。"
        sb += "**除了改错字，其他一个字都不要动** —— 不要改写措辞、不要换同义词、不要增删字，"
        sb += "要的就是题库里那道题的原文。\n"
        sb += "2. type：single / multi / judge。"
        if type == Question.TYPE_MULTI {
            sb += "已知这是多选题，固定填 multi。\n"
        } else if type == Question.TYPE_JUDGE {
            sb += "已知这是判断题，固定填 judge。\n"
        } else if type == Question.TYPE_SINGLE {
            sb += "已知这是单选题，固定填 single。\n"
        } else {
            sb += "按抓到的题型标记判断；没有标记就按选项数量猜（4 个选项一般是 single）。\n"
        }
        sb += "3. options：**照抄屏幕上的选项文字**，键是字母 A/B/C/D…，顺序也照屏幕的来。"
        sb += "只改认错的字（形近字、缺笔画），**不要改写、不要精简、不要补充、不要换词** —— "
        sb += "选项文字要和题库里的原文一致，否则对不上答案。\n"
        sb += "4. answer：正确答案的字母。single 只能一个字母；multi 是多个字母连写（如 ABD）；"
        sb += "judge 填 A 或 B。多选漏掉一个字母就算错。\n"
        sb += "5. analysis：为什么选它，一两句，别抄题上的原话。\n\n"
        sb += "=== 屏幕原文 ===\n"
        sb += rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        sb += "\n\n=== 本地初步提取的题目（可能不准，仅供你定位是哪一道题，以屏幕原文为准） ===\n"
        sb += structured.trimmingCharacters(in: .whitespacesAndNewlines)
        return sb
    }
}
