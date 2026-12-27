import Foundation

extension AiClient {

    static func buildImagePrompt() -> String {
        var s = ""
        s += "你是考试答题助手。看这张考试截图，找出题目并直接给出正确答案。\n\n"
        s += "严格只输出一个 JSON 对象，不要 markdown 代码块，不要任何解释文字。格式：\n"
        s += "{\"stem\":\"题干原文\",\"type\":\"single或multi或judge\","
        s += "\"options\":{\"A\":\"选项A内容\",\"B\":\"选项B内容\",\"C\":\"选项C内容\"},"
        s += "\"answer\":\"A\",\"analysis\":\"答案依据，一到两句\"}\n\n"
        s += "字段要求：\n"
        s += "1. stem：题干原文。去掉题号和「（单选题）」这类题型标记，只留题目本身。\n"
        s += "2. type：按你在图里看到的题型标记填 —— 「单选题」填 single，"
        s += "「多选题」「多选」「不定项」填 multi，「判断题」填 judge。"
        s += "图里看不到题型标记就按选项数量猜：4个选项一般是 single，"
        s += "题干问「正确的有哪些」「包括」这类多选意思的填 multi。\n"
        s += "3. options：选项内容，键是字母。**照抄图上的文字**，不要改写、不要补充。"
        s += "图上没有字母标记就按出现顺序自己标 A/B/C/D。\n"
        s += "4. answer：正确答案的字母。**single 只能有一个字母；multi 是多个字母连写（如 ABD）；"
        s += "judge 填 A 或 B**。多选题漏掉一个字母就等于错。\n"
        s += "5. analysis：为什么选它，一两句，别抄题上的原话。\n\n"
        s += "注意：\n"
        s += "- 图里如果有好几道题，只输出当前最醒目、最完整的那一道。\n"
        s += "- 题目被遮挡看不清时，answer 填你最有把握的那个，不要留空。"
        return s
    }

    static func buildOcrPrompt() -> String {
        var s = ""
        s += "把这段截图里的文字原样转录出来。只输出识别到的文字，"
        s += "不要解题、不要解释、不要加任何说明。\n"
        s += "按屏幕上的阅读顺序输出，**每行一项**。\n"
        s += "题型标记（如「（单选题）」）单独占一行放在最前面。\n"
        s += "选项保留 A. B. C. D. 这样的字母标记，每行一个选项。\n"
        s += "如果画面里有按钮文字（如 下一题、提交、剩余时间），也一并输出。\n"
        s += "如果画面里有多个题目，只转录最醒目、最完整的那一道。"
        return s
    }

    static func buildTextPrompt(_ text: String, type: Int) -> String {
        var sb = ""
        sb += "你是考试答题助手。下面是从考试屏幕上抓下来的题目内容，请直接给出正确答案。\n\n"
        sb += "严格只输出一个 JSON 对象，不要 markdown 代码块，不要任何解释文字。格式：\n"
        sb += "{\"stem\":\"题干\",\"type\":\"single或multi或judge\","
        sb += "\"options\":{\"A\":\"选项A内容\",\"B\":\"选项B内容\"},"
        sb += "\"answer\":\"A\",\"analysis\":\"答案依据，一到两句\"}\n\n"
        sb += "字段要求：\n"
        sb += "1. stem：题干原文。去掉题号和题型标记（「（多选题）」这类），只留题目本身。\n"

        if type == Question.TYPE_MULTI {
            sb += "2. type：固定填 multi。这是多选题，**答案可能有多个选项**。\n"
            sb += "3. options：照抄下面的选项文字，不要改写、不要补充、不要调整顺序。\n"
            sb += "4. answer：**所有**正确选项的字母连写（如 ABD）。"
            sb += "少写一个字母就算错，务必逐个选项判断，不要只选一个。\n"
        } else if type == Question.TYPE_SINGLE {
            sb += "2. type：固定填 single。这是单选题，**答案只有一个字母**。\n"
            sb += "3. options：照抄下面的选项文字，不要改写、不要补充、不要调整顺序。\n"
            sb += "4. answer：那一个正确选项的字母（如 A）。\n"
        } else if type == Question.TYPE_JUDGE {
            sb += "2. type：固定填 judge。这是判断题。\n"
            sb += "3. options：如果有「正确/错误」两个选项就照抄，没有就给 {\"A\":\"正确\",\"B\":\"错误\"}。\n"
            sb += "4. answer：A 或 B。\n"
        } else {
            sb += "2. type：按题目内容判断填 single / multi / judge。"
            sb += "题干预算是多选（问「正确的有哪些」「包括哪些」）就填 multi。\n"
            sb += "3. options：照抄下面的选项文字，不要改写、不要补充、不要调整顺序。\n"
            sb += "4. answer：正确选项的字母。single 只有一个字母；multi 是多个字母连写（如 ABD）。\n"
        }
        sb += "5. analysis：为什么选它，一两句。\n\n"
        sb += "=== 题目内容 ===\n"
        sb += text
        return sb
    }
}