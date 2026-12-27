import SwiftUI

struct QuestionEditView: View {
    let original: Question?
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var type: Int = Question.TYPE_SINGLE
    @State private var stem: String = ""
    @State private var options: [String] = ["", "", "", "", "", ""]
    @State private var answer: String = ""
    @State private var analysis: String = ""
    @State private var source: String = "manual"
    @State private var errorMsg: String = ""

    init(question: Question?, onSaved: @escaping () -> Void) {
        self.original = question
        self.onSaved = onSaved
        _type = State(initialValue: question?.type ?? Question.TYPE_SINGLE)
        _stem = State(initialValue: question?.stem ?? "")
        var opts = question?.options ?? []
        while opts.count < 6 { opts.append("") }
        _options = State(initialValue: Array(opts.prefix(6)))
        _answer = State(initialValue: question?.answer ?? "")
        _analysis = State(initialValue: question?.analysis ?? "")
        _source = State(initialValue: question?.source ?? "manual")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("题型") {
                    Picker("题型", selection: $type) {
                        Text("单选题").tag(Question.TYPE_SINGLE)
                        Text("多选题").tag(Question.TYPE_MULTI)
                        Text("判断题").tag(Question.TYPE_JUDGE)
                    }
                    .pickerStyle(.segmented)
                }

                Section("题干") {
                    TextEditor(text: $stem)
                        .frame(minHeight: 90)
                }

                Section("选项（可留空）") {
                    ForEach(0..<6, id: \.self) { i in
                        HStack {
                            Text(Question.letter(i) + ".")
                                .font(.subheadline.bold())
                                .foregroundColor(.secondary)
                                .frame(width: 24, alignment: .leading)
                            TextField("选项 \(Question.letter(i))", text: $options[i])
                        }
                    }
                }

                Section("答案与解析") {
                    TextField("答案（如 A 或 ABD）", text: $answer)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    TextEditor(text: $analysis)
                        .frame(minHeight: 70)
                }

                if !errorMsg.isEmpty {
                    Section {
                        Text(errorMsg).foregroundColor(.red).font(.footnote)
                    }
                }
            }
            .navigationTitle(original == nil ? "新增题目" : "编辑题目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                }
            }
        }
    }

    private func save() {
        let stemT = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        if stemT.isEmpty {
            errorMsg = "题干不能为空"
            return
        }
        let ans = answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if ans.isEmpty {
            errorMsg = "答案不能为空"
            return
        }
        var opts = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        while let last = opts.last, last.isEmpty { opts.removeLast() }

        var q = original ?? Question()
        q.type = type
        q.stem = stemT
        q.options = opts
        q.answer = ans
        q.analysis = analysis.trimmingCharacters(in: .whitespacesAndNewlines)

        if original == nil {
            q.source = "manual"
            q.createdAt = QuestionDb.now()
            _ = QuestionDb.shared.insert(q)
        } else {
            _ = QuestionDb.shared.update(q)
        }
        onSaved()
        dismiss()
    }
}