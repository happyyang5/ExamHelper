import Foundation
import AppIntents

/// 快捷指令动作：考试助手：文本搜题
/// 推荐快捷指令流程：截屏 → 从图像中提取文本 → 考试助手：文本搜题 → 显示通知
struct SolveQuestionIntent: AppIntent {
    static var title: LocalizedStringResource = "考试助手：文本搜题"
    static var description = IntentDescription("把题目文字交给悬浮搜题助手，本地题库命中或调用 AI 返回答案")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "题目文字", description: "从截屏提取的题目文本，或手动粘贴的题干/选项")
    var text: String

    init() {}

    init(text: String) {
        self.text = text
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let result = await AppServices.shared.solve(text: text)
        return .result(value: result.summaryText)
    }
}
