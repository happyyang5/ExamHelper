import Foundation

extension QuestionImporter {

    private static func cell(_ row: [String], _ col: Int) -> String {
        if col < 0 || col >= row.count { return "" }
        return row[col]
    }

    static func findStemCol(_ row: [String]) -> Int {
        for (c, raw) in row.enumerated() {
            let k = normHeader(raw)
            if k.isEmpty { continue }
            for key in STEM_KEYS where k == key { return c }
        }
        for (c, raw) in row.enumerated() {
            let k = normHeader(raw)
            if k.isEmpty { continue }
            if !k.contains("题干") && !k.contains("题目") && !k.contains("问题") { continue }
            if k.contains("类型") || k.contains("题型") || k.contains("答案")
                || k.contains("解析") || k.contains("分值") || k.contains("难度") { continue }
            return c
        }
        return -1
    }

    static func findCol(_ row: [String], _ keys: [String], exclude: [Int] = []) -> Int {
        for (c, raw) in row.enumerated() {
            let k = normHeader(raw)
            if k.isEmpty { continue }
            for key in keys where k == key { return c }
        }
        for (c, raw) in row.enumerated() {
            let k = normHeader(raw)
            if k.isEmpty { continue }
            if exclude.contains(c) { continue }
            for key in keys where key.count >= 2 && k.contains(key) { return c }
        }
        return -1
    }

    static func build(_ rows: [[String]]) -> Result {
        var res = Result()
        if rows.isEmpty {
            res.note = "文件为空"
            return res
        }
        res.totalRows = rows.count

        var startIdx = 0
        var stemCol = -1
        var answerCol = -1
        var typeCol = -1
        var analysisCol = -1
        var optCols = [Int](repeating: -1, count: 8)

        var headerIdx = -1
        for i in 0..<min(5, rows.count) {
            let s = findStemCol(rows[i])
            if s >= 0 {
                headerIdx = i
                stemCol = s
                break
            }
        }

        if headerIdx >= 0 {
            res.headerDetected = true
            startIdx = headerIdx + 1
            let h = rows[headerIdx]
            res.headers = h
            answerCol = findCol(h, ANSWER_KEYS, exclude: [stemCol])
            typeCol = findCol(h, TYPE_KEYS, exclude: [stemCol, answerCol])
            analysisCol = findCol(h, ANALYSIS_KEYS, exclude: [stemCol, answerCol, typeCol])
            var letterIdx = 0
            for c in 0..<h.count {
                if letterIdx >= 8 { break }
                if c == stemCol || c == answerCol || c == typeCol || c == analysisCol { continue }
                let key = normHeader(h[c])
                if key.isEmpty { continue }
                let li = letterIndex(key)
                if li >= 0 && li < 8 {
                    optCols[li] = c
                    letterIdx = max(letterIdx, li + 1)
                }
            }
        } else {
            res.note = "未识别到表头，按位置推断（题干/选项A-D/答案/类型）"
            stemCol = 0
            for i in 1...6 { optCols[i - 1] = i }
            answerCol = 5
            typeCol = 6
        }

        for i in startIdx..<rows.count {
            let row = rows[i]
            let stem = cell(row, stemCol)
            if TextUtil.isBlank(stem) {
                res.skipped += 1
                continue
            }
            let ns = norm(stem)
            if ns == "题干" || ns == "题目" { continue }

            var q = Question()
            q.stem = TextUtil.unifyMultiTypeMark(stem.trimmingCharacters(in: .whitespacesAndNewlines))
            for li in 0..<8 {
                let c = optCols[li]
                if c < 0 { continue }
                let v = cell(row, c)
                if !TextUtil.isBlank(v) {
                    q.options.append(v.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    q.options.append("")
                }
            }
            while let last = q.options.last, TextUtil.isBlank(last) {
                q.options.removeLast()
            }

            let ans = cell(row, answerCol)
            q.answer = normAnswer(ans)
            q.type = detectType(cell(row, typeCol), q.answer, q.options)
            q.analysis = cell(row, analysisCol).trimmingCharacters(in: .whitespacesAndNewlines)
            q.source = "excel"

            if TextUtil.isBlank(q.answer) {
                res.skipped += 1
                continue
            }
            res.questions.append(q)
        }
        return res
    }
}