import Foundation

extension SearchEngine {

    func doAiRefineThenLocal(_ res0: SearchResult, ex: Extracted, rawText: String) async -> SearchResult {
        var res = res0
        if !prefs.aiFallback || !ai.isConfigured {
            return fail(res, noAiReason())
        }
        let structured = buildAiInput(res, ex: ex)
        do {
            let raw = try await ai.refineText(structured: structured, rawText: clip(rawText, 8000), type: ex.type)
            guard let q = AiAnswerParser.parse(raw, requireStem: false) else {
                return fail(res, "AI 返回无法解析")
            }
            var refined = Extracted()
            refined.stem = !TextUtil.isBlank(q.stem) ? q.stem : ex.stem
            refined.options = !q.options.isEmpty ? q.options : ex.options
            refined.hasOptions = !refined.options.isEmpty
            refined.type = ex.type != 0 ? ex.type : q.type
            res.steps.append("AI 提炼题干: \(refined.stem)")

            let (r2, hit) = tryLocalMatchRefined(res, refined: refined)
            res = r2
            if hit { return finish(res) }
            res.steps.append("提炼题干后本地仍未命中")
            return showAiAnswer(res, q: q, ex: ex)
        } catch {
            res.steps.append("AI 提炼失败: \(error.localizedDescription)")
            return fail(res, error.localizedDescription)
        }
    }

    /// 用 AI 提炼出来的题干再搜一次本地题库
    func tryLocalMatchRefined(_ res0: SearchResult, refined: Extracted) -> (SearchResult, Bool) {
        var res = res0
        if !refined.isValid { return (res, false) }
        let bank = db.all()
        if bank.isEmpty {
            res.steps.append("题库为空")
            return (res, false)
        }
        guard let hit = Matcher.best(refined.stem, bank: bank, options: refined.options) else {
            return (res, false)
        }
        if hit.score < prefs.threshold {
            res.steps.append("提炼题干后最高相似度 \(Int(hit.score * 100))%，未达阈值")
            fillCandidates(&res, ex: refined, bank: bank)
            return (res, false)
        }

        let judgeWord = bankJudgeWord(hit.question)
        if !judgeWord.isEmpty {
            res.answerWord = judgeWord
            res.screenOptions = refined.options
            res.questionText = refined.stem
            res.optionMismatch = false
            res.candidates = []
            res.matched = hit.question
            res.score = hit.score
            res.source = "本地题库"
            res.success = true
            db.incHit(hit.question.id)
            return (res, true)
        }

        if refined.options.isEmpty || hit.question.options.isEmpty {
            res.steps.append("提炼题干后无法比对选项，转 AI 解题")
            return (res, false)
        }
        let align = OptionAligner.align(screenOptions: refined.options,
                                        bankOptions: hit.question.options,
                                        bankAnswer: hit.question.answer)
        if !align.answerComplete {
            res.optionMismatch = true
            res.steps.append("提炼题干后题库选项与屏幕对不上（改编版），转 AI 解题")
            return (res, false)
        }

        if let ro = OptionAligner.reorderTo(from: refined.options, to: res.screenOptions, letters: align.answer) {
            res.screenOptions = ro.options
            res.displayAnswer = ro.answer
        } else {
            res.screenOptions = refined.options
            res.displayAnswer = align.answer
        }
        res.questionText = refined.stem
        res.optionMismatch = false
        res.candidates = []
        res.matched = hit.question
        res.score = hit.score
        res.source = "本地题库"
        res.success = true
        db.incHit(hit.question.id)
        return (res, true)
    }

    /// 显示 AI 给出的答案
    func showAiAnswer(_ res0: SearchResult, q q0: Question, ex: Extracted) -> SearchResult {
        var res = res0
        var q = q0
        if q.stem.isEmpty { q.stem = res.questionText }
        if q.options.isEmpty { q.options = ex.options }
        if ex.type != 0 { q.type = ex.type }
        if !TextUtil.isBlank(q.stem) { res.questionText = q.stem }

        var judgeWord = ""
        if q.type == Question.TYPE_JUDGE {
            judgeWord = OptionAligner.judgeSemanticWord(q.options, q.answer)
        }
        if !judgeWord.isEmpty {
            res.answerWord = judgeWord
            res.screenOptions = q.options
        } else if let ro = OptionAligner.reorderTo(from: q.options, to: res.screenOptions, letters: q.answer) {
            res.screenOptions = ro.options
            res.displayAnswer = ro.answer
        } else {
            res.screenOptions = q.options
        }
        res.aiQuestion = q
        res.fromAi = true
        res.source = "AI解析"
        res.success = true
        res = maybeAutoAdd(res, q: q)
        return finish(res)
    }

    /// AI 结果自动入题库
    func maybeAutoAdd(_ res0: SearchResult, q: Question) -> SearchResult {
        var res = res0
        if !prefs.autoAddAi { return res }
        let existing = db.query(type: 0, keyword: "", limit: 0)
        let normQ = TextUtil.normalize(q.stem)
        for e in existing {
            if TextUtil.normalize(e.stem) == normQ {
                res.steps.append("题库已存在该题")
                res.matched = e
                return res
            }
        }
        var toAdd = q
        toAdd.source = toAdd.source.isEmpty ? "ai" : toAdd.source
        let id = db.insert(toAdd)
        if id > 0 {
            res.autoAdded = true
            res.steps.append("已自动加入题库")
        }
        return res
    }

    func clip(_ s: String?, _ max: Int) -> String {
        guard let s = s else { return "" }
        if s.count <= max { return s }
        return String(s.prefix(max)) + "\n…（后面的内容省略）"
    }

    func buildAiInput(_ res: SearchResult, ex: Extracted) -> String {
        var lines: [String] = []
        let typeName: String
        switch ex.type {
        case Question.TYPE_SINGLE: typeName = "单选题"
        case Question.TYPE_MULTI: typeName = "多选题"
        case Question.TYPE_JUDGE: typeName = "判断题"
        default: typeName = ""
        }
        if !typeName.isEmpty { lines.append("题型：\(typeName)") }
        var stem = ex.stem
        if TextUtil.isBlank(stem) { stem = res.questionText }
        if !TextUtil.isBlank(stem) { lines.append("题干：\(stem)") }
        if !ex.options.isEmpty {
            lines.append("选项：")
            for (i, o) in ex.options.enumerated() {
                if TextUtil.isBlank(o) { continue }
                lines.append("\(Question.letter(i)). \(o.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }
        return lines.joined(separator: "\n")
    }

    func noAiReason() -> String {
        var sb = "本地题库里没有这道题"
        if !ai.isConfigured {
            sb += "，且没配置 AI Key"
        } else if !prefs.aiFallback {
            sb += "，且「本地未命中时用 AI 解析」没打开"
        }
        sb += "。\n可在设置里填 AI Key，或换输入文本手动查已有题目"
        return sb
    }
}