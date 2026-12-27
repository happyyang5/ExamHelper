import SwiftUI

struct ResultCard: View {
    let result: SearchResult
    @State private var showSteps = false

    private var displayOptions: [String] { result.displayOptions }

    private var answerLine: String {
        if !result.answerWord.isEmpty {
            return "答案：\(result.answerWord)"
        }
        let letters = result.finalLetters
        let spaced = letters.map { String($0) }.joined(separator: " ")
        var s = "答案：\(spaced.isEmpty ? "—" : spaced)"
        let opts = displayOptions
        var parts: [String] = []
        for ch in letters {
            if let a = ch.asciiValue {
                let idx = Int(a) - 65
                if idx >= 0 && idx < opts.count {
                    parts.append("\(ch). \(TextUtil.ellipsis(opts[idx], 20))")
                }
            }
        }
        if !parts.isEmpty { s += "  " + parts.joined(separator: " / ") }
        return s
    }

    private var answerBanner: some View {
        Text(answerLine)
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(result.fromAi ? Color(red: 0.56, green: 0.30, blue: 0.0) : Color(red: 0.08, green: 0.40, blue: 0.14))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(result.fromAi ? Color.orange.opacity(0.22) : Color.green.opacity(0.18))
            )
    }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                header
                if result.success {
                    answerBanner
                    if !result.questionText.isEmpty {
                        Text(result.questionText)
                            .font(.system(size: 15, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    optionsView
                    analysisView
                    candidatesView
                } else {
                    Text(result.message.isEmpty ? "未找到答案" : result.message)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                stepsView
            }
        }
    }

    private var header: some View {
        HStack {
            Label(result.source.isEmpty ? "搜题结果" : result.source, systemImage: result.fromAi ? "sparkles" : "checkmark.seal")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(result.fromAi ? .orange : .green)
            Spacer()
            if result.score > 0 {
                Text("相似度 \(Int(result.score * 100))%")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if result.autoAdded {
                Text("已入库")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.blue.opacity(0.15)))
                    .foregroundColor(.blue)
            }
        }
    }

    private var optionsView: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(displayOptions.enumerated()), id: \.offset) { pair in
                self.optionRow(index: pair.offset, text: pair.element)
            }
        }
    }

    private func isCorrect(index: Int, letter: String, text: String) -> Bool {
        if !result.answerWord.isEmpty {
            return OptionAligner.sameJudgeMeaning(text, result.answerWord)
        }
        if let ch = letter.first {
            return result.finalLetters.contains(ch)
        }
        return false
    }

    private func optionRow(index: Int, text: String) -> some View {
        let letter = Question.letter(index)
        let on = isCorrect(index: index, letter: letter, text: text)
        return HStack(alignment: .top, spacing: 10) {
            Text(letter + ".")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(on ? .green : .secondary)
                .frame(width: 26, alignment: .leading)
            Text(text)
                .font(.system(size: 14, weight: on ? .semibold : .regular))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if on {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(on ? Color.green.opacity(0.15) : Color.gray.opacity(0.08))
        )
    }

    private var analysisView: some View {
        Group {
            if let q = result.best, !q.analysis.isEmpty {
                Text("解析：\(q.analysis)")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var candidatesView: some View {
        Group {
            if !result.candidates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("题库里相似的题（供参考）")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    ForEach(result.candidates) { q in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(TextUtil.ellipsis(q.stem, 80))
                                .font(.footnote)
                            Text("答案：\(q.answer)")
                                .font(.footnote.bold())
                                .foregroundColor(.blue)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.06)))
                    }
                }
            }
        }
    }

    private var stepsView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !result.steps.isEmpty {
                Button(showSteps ? "收起步骤" : "查看步骤（\(result.steps.count)）") {
                    showSteps.toggle()
                }
                .font(.caption)
                .foregroundColor(.secondary)
                if showSteps {
                    ForEach(Array(result.steps.enumerated()), id: \.offset) { pair in
                        Text("· \(pair.element)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}