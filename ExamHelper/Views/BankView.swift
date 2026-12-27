import SwiftUI
import Combine
import UniformTypeIdentifiers

struct BankView: View {
    @State private var questions: [Question] = []
    @State private var keyword = ""
    @State private var filterType = 0
    @State private var showImporter = false
    @State private var editing: Question? = nil
    @State private var adding = false
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State private var counts = [0, 0, 0]

    /// 文件选择器放行所有文件：xlsx 来自微信/QQ/iCloud 等不同来源时 UTI 常是动态类型，
    /// 按具体类型过滤会出现「文件灰掉选不了」；选完后在 importFile 里按扩展名校验并明确提示。
    private var allowedTypes: [UTType] {
        return [.item]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("题型", selection: $filterType) {
                    Text("全部").tag(0)
                    Text("单选").tag(1)
                    Text("多选").tag(2)
                    Text("判断").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 8)

                List {
                    Section {
                        Button {
                            showImporter = true
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "square.and.arrow.down.on.square")
                                    .foregroundColor(.blue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("导入表格题库").font(.subheadline.bold()).foregroundColor(.primary)
                                    Text("支持 .xlsx / .csv（可放「文件」App 里选择）").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                            }
                        }
                        Button {
                            adding = true
                        } label: {
                            Label("手动新增题目", systemImage: "plus.circle")
                                .font(.subheadline)
                        }
                    }
                    Section {
                        if questions.isEmpty {
                            Text("暂无题目，点上面「导入表格题库」或「手动新增题目」")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        ForEach(questions) { q in
                            Button {
                                editing = q
                            } label: {
                                row(q)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    QuestionDb.shared.delete(q.id)
                                    reload()
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        Text("共 \(counts[0] + counts[1] + counts[2]) 题（单选 \(counts[0]) / 多选 \(counts[1]) / 判断 \(counts[2])）")
                    }
                }
                .listStyle(.insetGrouped)
            }
            .searchable(text: $keyword, prompt: "搜索题干 / 答案 / 解析")
            .navigationTitle("题库")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    Button {
                        adding = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .onAppear { reload() }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("EH.BankImported"))) { note in
                alertMessage = (note.userInfo?["msg"] as? String) ?? "导入完成"
                showAlert = true
                reload()
            }
            .onChange(of: keyword) { _ in reload() }
            .onChange(of: filterType) { _ in reload() }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: allowedTypes,
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { importFile(url) }
                case .failure(let error):
                    alertMessage = "选择文件失败：\(error.localizedDescription)"
                    showAlert = true
                }
            }
            .sheet(item: $editing) { q in
                QuestionEditView(question: q) { reload() }
            }
            .sheet(isPresented: $adding) {
                QuestionEditView(question: nil) { reload() }
            }
            .alert("题库", isPresented: $showAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
        }
    }

    private func row(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(TextUtil.ellipsis(q.stem, 80))
                .font(.subheadline)
                .foregroundColor(.primary)
                .multilineTextAlignment(.leading)
            HStack(spacing: 8) {
                Text(q.typeName)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.blue.opacity(0.12)))
                    .foregroundColor(.blue)
                Text("答案：\(q.answer)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if q.hitCount > 0 {
                    Text("命中 \(q.hitCount) 次")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func reload() {
        counts = QuestionDb.shared.countByType()
        questions = QuestionDb.shared.query(type: filterType, keyword: keyword, limit: 500)
    }

    private func importFile(_ url: URL) {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty {
            alertMessage = "「\(name)」不是文件或没有扩展名。请选择 .xlsx 或 .csv 题库文件（不要选文件夹）。"
            showAlert = true
            return
        }
        if !["xlsx", "xls", "csv", "tsv", "txt"].contains(ext) {
            alertMessage = "不支持的文件类型：.\(ext)（\(name)）。请选择 .xlsx 或 .csv 题库文件。"
            showAlert = true
            return
        }
        let fileName = name
        Task.detached(priority: .userInitiated) {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            do {
                let result = try QuestionImporter.importFile(url)
                let n = QuestionDb.shared.insertAll(result.questions)
                await MainActor.run {
                    var msg = "读取「\(fileName)」：识别到 \(result.questions.count) 题，新增 \(n) 题"
                    if !result.note.isEmpty { msg += "（\(result.note)）" }
                    self.alertMessage = msg
                    self.showAlert = true
                    self.reload()
                }
            } catch {
                await MainActor.run {
                    self.alertMessage = "导入失败（\(fileName)）：\(error.localizedDescription)"
                    self.showAlert = true
                }
            }
        }
    }
}