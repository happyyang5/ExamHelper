import Foundation
import UIKit

/// 搜题引擎：取题 → 本地题库匹配 → AI 提炼题干回搜 → AI 兜底
final class SearchEngine {
    let prefs: Prefs
    let db: QuestionDb
    let ai: AiClient

    init(prefs: Prefs = .shared, db: QuestionDb = .shared) {
        self.prefs = prefs
        self.db = db
        self.ai = AiClient(prefs: prefs)
    }

    static let CANDIDATE_COUNT = 5
    static let CANDIDATE_MIN_SCORE = 0.25

    // MARK: - 入口

    /// 文本搜题（手动输入 / 快捷指令 OCR 文本）
    func solve(text: String) async -> SearchResult {
        var res = SearchResult()
        let ex = QuestionExtractor.extract(text)
        res.questionText = ex.stem.isEmpty ? text : ex.stem
        res.screenOptions = ex.options
        res.screenType = ex.type

        let (r, hit) = tryLocalMatch(res, ex: ex)
        res = r
        if hit { return finish(res) }
        res.steps.append("本地题库未命中")
        return await doAiRefineThenLocal(res, ex: ex, rawText: text)
    }

    /// 图片搜题（相册截图 / 快捷指令截图）
    func solve(image: UIImage) async -> SearchResult {
        var res = SearchResult()
        if prefs.ocrEnabled {
            let text = (try? await VisionOCR.recognize(image: image)) ?? ""
            if !TextUtil.isBlank(text) {
                res.steps.append("本地OCR识别(\(text.count)字)")
                let ex = QuestionExtractor.extract(text)
                if ex.isValid {
                    res.questionText = ex.stem
                    res.screenOptions = ex.options
                    res.screenType = ex.type
                    let (r, hit) = tryLocalMatch(res, ex: ex)
                    res = r
                    if hit { return finish(res) }
                    res.steps.append("本地题库未命中")
                    return await doAiRefineThenLocal(res, ex: ex, rawText: text)
                } else {
                    res.steps.append("OCR文本无法解析出题目")
                }
            } else {
                res.steps.append("本地OCR未识别出文字")
            }
        } else {
            res.steps.append("本地OCR已关闭")
        }

        if prefs.aiVisionFallback && ai.isConfigured {
            return await doAiVisionDirect(res, image: image)
        }
        return fail(res, "未能识别题目。请换一张清晰截图，或在设置中配置 AI。")
    }

    // MARK: - 本地匹配

    func tryLocalMatch(_ res0: SearchResult, ex: Extracted) -> (SearchResult, Bool) {
        var res = res0
        if !ex.isValid { return (res, false) }
        let bank = db.all()
        if bank.isEmpty {
            res.steps.append("题库为空")
            return (res, false)
        }
        guard let hit = Matcher.best(ex.stem, bank: bank, options: ex.options) else {
            return (res, false)
        }
        if hit.score < prefs.threshold {
            res.steps.append("最高相似度 \(Int(hit.score * 100))%，未达阈值")
            fillCandidates(&res, ex: ex, bank: bank)
            return (res, false)
        }

        if isJudgeQuestion(ex, hit.question) {
            var word = OptionAligner.judgeAnswerWord(hit.question.options, hit.question.answer)
            if word.isEmpty { word = OptionAligner.judgeWordFromLetter(hit.question.answer) }
            res.answerWord = word
        } else if !ex.options.isEmpty && !hit.question.options.isEmpty {
            let align = OptionAligner.align(screenOptions: ex.options,
                                            bankOptions: hit.question.options,
                                            bankAnswer: hit.question.answer)
            if !align.answerComplete {
                res.optionMismatch = true
                res.steps.append(align.matched == 0
                    ? "题库此题的选项与屏幕不同（改编版），转 AI 解题"
                    : "题库答案无法对位到屏幕选项，转 AI 解题")
                return (res, false)
            }
            res.displayAnswer = align.answer
        }

        res.matched = hit.question
        res.score = hit.score
        res.source = "本地题库"
        res.success = true
        db.incHit(hit.question.id)
        return (res, true)
    }

    func fillCandidates(_ res: inout SearchResult, ex: Extracted, bank: [Question]) {
        if TextUtil.isBlank(ex.stem) { return }
        let hits = Matcher.topSimilar(ex.stem, bank: bank,
                                      limit: SearchEngine.CANDIDATE_COUNT,
                                      minScore: SearchEngine.CANDIDATE_MIN_SCORE)
        if hits.isEmpty { return }
        res.candidates = hits.map { $0.question }
        res.steps.append("题库里有 \(hits.count) 道相似的题（见下方候选）")
    }

    func isJudgeQuestion(_ ex: Extracted?, _ bankQuestion: Question?) -> Bool {
        if let ex = ex, ex.type == Question.TYPE_JUDGE { return true }
        if let ex = ex, ex.options.count == 2,
           OptionAligner.isJudgeOption(ex.options[0]),
           OptionAligner.isJudgeOption(ex.options[1]) {
            return true
        }
        if let b = bankQuestion, b.type == Question.TYPE_JUDGE { return true }
        return false
    }

    func bankJudgeWord(_ bankQuestion: Question?) -> String {
        guard let b = bankQuestion else { return "" }
        return OptionAligner.judgeSemanticWord(b.options, b.answer)
    }

    func finish(_ res0: SearchResult) -> SearchResult {
        var res = res0
        if res.success && !res.source.isEmpty {
            res.steps.append("\(res.source) 命中")
        }
        return res
    }

    func fail(_ res0: SearchResult, _ msg: String) -> SearchResult {
        var res = res0
        res.success = false
        res.message = msg
        return res
    }
}