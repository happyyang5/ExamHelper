import SwiftUI
import UIKit

struct SettingsView: View {
    @State private var providerName = ""
    @State private var base = ""
    @State private var key = ""
    @State private var visionModel = ""
    @State private var threshold = 0.55
    @State private var aiFallback = true
    @State private var aiVisionFallback = true
    @State private var autoAddAi = true
    @State private var ocrEnabled = true
    @State private var panelAutoClose = true
    @State private var panelCloseSec = 6
    @State private var message = ""
    @State private var testing = false
    @State private var loaded = false
    @State private var providerInit = false
    @State private var hudEnabled = false
    @State private var hudMessage = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("厂商", selection: $providerName) {
                        ForEach(AiProvider.all) { p in
                            Text(p.displayName).tag(p.name)
                        }
                    }
                    TextField("接口地址 Base URL", text: $base)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API Key（sk-...）", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    modelRow(title: "模型（识图/文本通用）", text: $visionModel, vision: true)
                } header: {
                    Text("AI 接口（默认 DeepSeek 官网）")
                } footer: {
                    if !message.isEmpty {
                        Text(message).foregroundColor(.secondary)
                    } else {
                        Text("DeepSeek 官网：https://api.deepseek.com/v1，模型 deepseek-flash（识图/文本共用这一个）。Key 请到 platform.deepseek.com 创建后当场复制。")
                    }
                }

                Section("匹配与兜底") {
                    HStack {
                        Text("命中阈值")
                        Slider(value: $threshold, in: 0.2...0.95, step: 0.05)
                        Text("\(Int(threshold * 100))%").font(.caption).frame(width: 44, alignment: .trailing)
                    }
                    Toggle("本地未命中时用 AI 解析", isOn: $aiFallback)
                    Toggle("AI 识图兜底", isOn: $aiVisionFallback)
                    Toggle("AI 结果自动加入题库", isOn: $autoAddAi)
                    Toggle("启用本地 OCR（Vision）", isOn: $ocrEnabled)
                }

                Section("答案框") {
                    Toggle("自动关闭", isOn: $panelAutoClose)
                    if panelAutoClose {
                        Stepper("自动关闭：\(panelCloseSec) 秒", value: $panelCloseSec, in: 1...300)
                    }
                }

                Section {
                    if AppPaths.isTrollMode {
                        Toggle("开启全局悬浮球（巨魔）", isOn: Binding(
                            get: { hudEnabled },
                            set: { v in setHUD(v) }
                        ))
                        if !hudMessage.isEmpty {
                            Text(hudMessage).font(.caption).foregroundColor(.secondary)
                        }
                    } else {
                        Text("全局悬浮球需要巨魔（TrollStore）安装 tipa 版本；当前是普通安装，使用快捷指令/应用内搜题。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text("巨魔全局悬浮球")
                } footer: {
                    Text("开启后：点悬浮球自动识别当前屏幕并弹出答案（不挡考试页面点击）；若私有截屏失败，回退为按电源+音量上截屏自动识别。")
                }

                Section {
                    Button {
                        testConnection()
                    } label: {
                        HStack {
                            if testing { ProgressView() }
                            Text(testing ? "测试中…" : "测试连接")
                        }
                    }
                    .disabled(testing)

                    Button {
                        saveSettings()
                        message = "已保存"
                    } label: {
                        Label("保存设置", systemImage: "checkmark.circle.fill")
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .background(DismissKeyboardOnTapBackground())
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { dismissKeyboard() }
                }
            }
            .navigationTitle("设置")
            .onAppear { loadIfNeeded(); refreshHUD() }
            .onChange(of: providerName) { name in
                if !providerInit {
                    providerInit = true
                    return
                }
                applyProvider(name)
            }
        }
    }

    private func modelRow(title: String, text: Binding<String>, vision: Bool) -> some View {
        HStack {
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Menu("选择") {
                ForEach(AiModelCatalog.listFor(custom: vision ? Prefs.shared.customVisionModels : Prefs.shared.customTextModels, vision: vision)) { m in
                    Button(m.label) { text.wrappedValue = m.id }
                }
            }
            .font(.subheadline)
        }
    }

    private func loadIfNeeded() {
        if loaded { return }
        let p = Prefs.shared
        providerName = p.aiProvider.isEmpty ? "DeepSeek 官网" : p.aiProvider
        base = p.aiBase
        key = p.aiKey
        visionModel = p.aiModel
        threshold = p.threshold
        aiFallback = p.aiFallback
        aiVisionFallback = p.aiVisionFallback
        autoAddAi = p.autoAddAi
        ocrEnabled = p.ocrEnabled
        panelAutoClose = p.panelAutoClose
        panelCloseSec = p.panelAutoCloseSec
        loaded = true
        providerInit = false
    }

    private func applyProvider(_ name: String) {
        guard let p = AiProvider.byName(name) else { return }
        if p.name == "自定义" {
            message = p.note
            return
        }
        if !p.base.isEmpty { base = p.base }
        if let v = p.visionModel { visionModel = v }
        else if let t = p.textModel { visionModel = t }
        message = p.note
    }

    private func saveSettings() {
        let p = Prefs.shared
        p.aiProvider = providerName
        p.aiBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        p.aiKey = key
        let modelValue = visionModel.trimmingCharacters(in: .whitespacesAndNewlines)
        p.aiModel = modelValue
        p.aiTextModel = modelValue
        p.threshold = threshold
        p.aiFallback = aiFallback
        p.aiVisionFallback = aiVisionFallback
        p.autoAddAi = autoAddAi
        p.ocrEnabled = ocrEnabled
        p.panelAutoClose = panelAutoClose
        p.panelAutoCloseSec = panelCloseSec
        p.customVisionModels = AiModelCatalog.addCustom(current: p.customVisionModels, name: visionModel)
        p.customTextModels = AiModelCatalog.addCustom(current: p.customTextModels, name: visionModel)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func refreshHUD() {
        hudEnabled = eh_is_hud_running() != 0
        if AppPaths.isTrollMode {
            hudMessage = hudEnabled ? "悬浮球运行中（root HUD）" : "未开启"
        } else {
            hudMessage = ""
        }
    }

    private func setHUD(_ on: Bool) {
        hudEnabled = on
        if on {
            let rc = eh_set_hud_enabled(1)
            if rc != 0 {
                hudMessage = "启动失败（code \(rc)），请确认用巨魔 .tipa 安装"
                hudEnabled = false
            } else {
                hudMessage = "正在启动悬浮球…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { refreshHUD() }
            }
        } else {
            _ = eh_set_hud_enabled(0)
            hudEnabled = false
            hudMessage = "已关闭"
        }
    }

    private func testConnection() {
        if testing { return }
        saveSettings()
        testing = true
        message = "正在测试连接…"
        Task {
            do {
                let out = try await AiClient().testConnection()
                await MainActor.run {
                    self.message = "连接成功：" + TextUtil.ellipsis(out, 140)
                    self.testing = false
                }
            } catch {
                await MainActor.run {
                    self.message = "连接失败：\(error.localizedDescription)"
                    self.testing = false
                }
            }
        }
    }
}