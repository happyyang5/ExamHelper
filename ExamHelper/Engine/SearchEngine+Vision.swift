import Foundation
import UIKit

extension SearchEngine {

    /// AI 识图兜底：先让 AI 转录文字搜本地，未命中再让 AI 完整解题
    func doAiVisionDirect(_ res0: SearchResult, image: UIImage) async -> SearchResult {
        var res = res0
        if !ai.isConfigured {
            return fail(res, "未配置 AI API Key，请在设置中填写")
        }
        res.steps.append("AI 识图中…")
        do {
            let raw = try await ai.ocrImage(image)
            let text = extractPlainText(raw)
            res.steps.append("AI转录(\(text.count)字)")
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8 {
                let ex = QuestionExtractor.extract(text)
                if ex.isValid {
                    res.questionText = ex.stem
                    res.screenOptions = ex.options
                    res.screenType = ex.type
                    let (r2, hit) = tryLocalMatch(res, ex: ex)
                    res = r2
                    if hit { return finish(res) }
                    res.steps.append("本地题库未命中")
                }
            }
        } catch {
            res.steps.append("AI转录失败: \(error.localizedDescription)")
        }

        do {
            let raw = try await ai.recognizeImage(image)
            guard var q = AiAnswerParser.parse(raw) else {
                return fail(res, "AI 识图结果无法解析")
            }
            if res.screenType != 0 { q.type = res.screenType }
            res.aiQuestion = q
            res.fromAi = true
            res.source = "AI识图"
            res.success = true
            res.questionText = q.stem
            if q.type == Question.TYPE_JUDGE {
                var word = OptionAligner.judgeAnswerWord(q.options, q.answer)
                if word.isEmpty { word = OptionAligner.judgeWordFromLetter(q.answer) }
                res.answerWord = word
            }
            res = maybeAutoAdd(res, q: q)
            return finish(res)
        } catch {
            res.steps.append("AI识图失败: \(error.localizedDescription)")
            return fail(res, error.localizedDescription)
        }
    }

    func extractPlainText(_ raw: String?) -> String {
        guard var s = raw else { return "" }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let i = s.firstIndex(of: "\n"), let j = s.range(of: "```", options: .backwards)?.lowerBound, j > i {
                s = String(s[s.index(after: i)..<j])
            } else {
                s = s.replacingOccurrences(of: "```", with: "")
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}