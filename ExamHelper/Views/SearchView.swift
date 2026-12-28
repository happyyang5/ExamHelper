import SwiftUI
import PhotosUI
import UIKit
import Combine

struct SearchView: View {
    @State private var inputText = ""
    @State private var result: SearchResult?
    @State private var busy = false
    @State private var status = ""
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("题目文字", systemImage: "text.alignleft")
                                    .font(.headline)
                                Spacer()
                                Button("粘贴") {
                                    if let s = UIPasteboard.general.string { inputText = s }
                                }
                                .buttonStyle(SoftButtonStyle())
                                Button("清空") { inputText = "" }
                                    .buttonStyle(SoftButtonStyle())
                            }
                            TextEditor(text: $inputText)
                                .frame(minHeight: 110)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemBackground)))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
                            Button {
                                runText(inputText)
                            } label: {
                                Label("搜题", systemImage: "magnifyingglass")
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(busy || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("截图搜题", systemImage: "photo.on.rectangle")
                                .font(.headline)
                            Text("iOS 不允许跨应用悬浮窗：可在此选相册截图，或用快捷指令「截屏 → 从图像中提取文本 → 考试助手：文本搜题 → 显示通知」")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 10) {
                                PhotosPicker(selection: $pickerItem, matching: .images) {
                                    Label("选择截图", systemImage: "photo")
                                }
                                .buttonStyle(SoftButtonStyle())
                                Button {
                                    if let img = UIPasteboard.general.image { runImage(img) }
                                } label: {
                                    Label("粘贴截图", systemImage: "doc.on.clipboard")
                                }
                                .buttonStyle(SoftButtonStyle())
                            }
                        }
                    }

                    if busy {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(status.isEmpty ? "搜题中…" : status)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 4)
                    }

                    if let r = result {
                        ResultCard(result: r)
                    }

                    if result == nil && !busy {
                        Text("提示：本地题库命中不消耗 AI；未命中时可配置 AI API Key 兜底。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("悬浮搜题助手")
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("EH.SearchRequest"))) { _ in
                consumePending()
            }
            .onAppear { consumePending() }
            .onChange(of: pickerItem) { item in
                guard let item = item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        await MainActor.run { self.runImage(img) }
                    }
                    await MainActor.run { self.pickerItem = nil }
                }
            }
        }
    }

    /// 取走外部 URL 传进来的题目文字：填进输入框并自动搜题（正在搜上一条时只填不搜，避免丢请求）
    private func consumePending() {
        guard let t = PendingSearch.shared.take() else { return }
        inputText = t
        if busy { return }
        runText(t)
    }

    private func runText(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || busy { return }
        busy = true
        status = "本地题库 / AI 解析中…"
        result = nil
        Task {
            let r = await AppServices.shared.solve(text: t)
            await MainActor.run {
                self.result = r
                self.busy = false
                self.status = ""
            }
        }
    }

    private func runImage(_ img: UIImage) {
        if busy { return }
        busy = true
        status = "OCR 识别中…"
        result = nil
        Task {
            let r = await AppServices.shared.solve(image: img)
            await MainActor.run {
                self.result = r
                self.busy = false
                self.status = ""
            }
        }
    }
}