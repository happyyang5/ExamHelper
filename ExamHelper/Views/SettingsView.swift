import SwiftUI
import UIKit
import Combine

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
    @State private var panelCloseSec = 3
    @State private var autoDeleteShot = true
    @State private var message = ""
    @State private var testing = false
    @State private var loaded = false
    @State private var providerInit = false
    @State private var hudEnabled = false
    @State private var hudMessage = ""
    @State private var hudLog = ""
    @State private var didAutoRestart = false
    @State private var hudHealTries = 0
    @State private var hudNotRunningSince: Date? = nil
    @State private var copied = false
    @State private var hudTickN = 0
    private let hudTick = Timer.publish(every: 1.2, on: .main, in: .common).autoconnect()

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
                    HStack(spacing: 8) {
                        SecureField("API Key（sk-...）", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("粘贴") {
                            if let s = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !s.isEmpty {
                                key = s
                            }
                        }
                        .font(.subheadline)
                        .buttonStyle(.bordered)
                    }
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
                    Toggle("自动删除搜题截图", isOn: $autoDeleteShot)
                } header: {
                    Text("截屏")
                } footer: {
                    Text("默认开启：搜题用到的相册截图（静默截屏失败回退系统截屏，或手动按 电源+音量上 触发）识别完立即删除，不在相册里堆积。正常走内置静默截屏时不会生成截图文件。")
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
                        if !hudLog.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("诊断日志（最新 16 行，自动刷新）").font(.caption2).foregroundColor(.secondary)
                                    Spacer()
                                    Button(copied ? "已复制 ✓" : "复制日志") {
                                        let full = AppPaths.hudLogTail(80)
                                        UIPasteboard.general.string = full.isEmpty ? hudLog : full
                                        AppPaths.exportHudLog()
                                        copied = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                                    }
                                    .font(.caption)
                                    .buttonStyle(.bordered)
                                }
                                Text(hudLog)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.secondary)
                                Text("点「复制日志」会复制最近 80 行，并导出到「文件」App → 我的 iPhone → 悬浮搜题助手 → hud.log")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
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
            .onReceive(hudTick) { _ in tickHUD() }
            .onChange(of: panelAutoClose) { _ in savePanelPrefsNow() }
            .onChange(of: panelCloseSec) { _ in savePanelPrefsNow() }
            .onChange(of: autoDeleteShot) { _ in savePanelPrefsNow() }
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

    /// 「答案框」的开关/秒数改动立即落盘，不用等点「保存设置」——之前只点 Stepper 不点保存，
    /// 设置页自己的 @State 变了但 prefs.plist 没写，HUD 读到的还是旧值（重启后也回到旧值）
    private func savePanelPrefsNow() {
        guard loaded else { return }
        let p = Prefs.shared
        p.panelAutoClose = panelAutoClose
        p.panelAutoCloseSec = panelCloseSec
        p.autoDeleteShot = autoDeleteShot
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
        autoDeleteShot = p.autoDeleteShot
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
        p.autoDeleteShot = autoDeleteShot
        p.customVisionModels = AiModelCatalog.addCustom(current: p.customVisionModels, name: visionModel)
        p.customTextModels = AiModelCatalog.addCustom(current: p.customTextModels, name: visionModel)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func tickHUD() {
        guard AppPaths.isTrollMode else { return }
        hudTickN += 1
        hudLog = AppPaths.hudLogTail(16)
        if hudTickN % 4 == 0 {
            // 定期把日志导出到 Documents，万一日志界面来不及看也能从「文件」App 拿到
            AppPaths.exportHudLog()
            AppPaths.exportCapture()
        }
        let running = eh_is_hud_running() != 0
        if running != hudEnabled {
            refreshHUD()
        }
    }

    /// 悬浮球状态刷新 + 自愈：
    /// 旧逻辑只要「守护进程还活着」就永远显示“正在由守护进程拉起…”，守护进程卡死/僵住时界面就永久卡在这句话，
    /// 开关也按不动（tickHUD 每 1.2 秒把开关状态改回 false）。现在改成：HUD 5 秒没起来就强制复位守护进程，最多 3 次。
    private func refreshHUD() {
        let running = eh_is_hud_running() != 0
        hudLog = AppPaths.hudLogTail(16)
        guard AppPaths.isTrollMode else {
            hudEnabled = false
            hudMessage = ""
            return
        }
        if running {
            hudEnabled = true
            didAutoRestart = false
            hudHealTries = 0
            hudNotRunningSince = nil
            hudMessage = "悬浮球运行中（root HUD），iOS \(UIDevice.current.systemVersion)"
            return
        }
        hudEnabled = false
        guard AppPaths.hudIntent else {
            hudNotRunningSince = nil
            hudHealTries = 0
            hudMessage = "未开启"
            return
        }
        let now = Date()
        if hudNotRunningSince == nil { hudNotRunningSince = now }
        let waited = now.timeIntervalSince(hudNotRunningSince ?? now)
        if waited < 5.0 {
            hudMessage = "悬浮球未在运行，正在拉起…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { refreshHUD() }
            return
        }
        if hudHealTries < 3 {
            hudHealTries += 1
            hudNotRunningSince = now
            let who = eh_is_watchdog_running() != 0 ? "守护进程在但 HUD 没起来" : "守护进程也不在"
            eh_log_s("[app] 悬浮球 \(Int(waited))s 未恢复（\(who)），强制复位拉起（第 \(hudHealTries)/3 次）")
            hudMessage = "悬浮球未恢复（\(who)），正在强制重启（第 \(hudHealTries)/3 次）…"
            AppPaths.lastHudAttempt = Date()
            DispatchQueue.global(qos: .userInitiated).async {
                let rc = eh_set_hud_enabled(1)
                eh_log_s("[app] 强制复位 rc=\(rc)")
                DispatchQueue.main.async {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { refreshHUD() }
                }
            }
            return
        }
        hudMessage = "悬浮球没起来（已重试 3 次）。把开关关掉再打开，或看下方日志 / hud.log"
    }

    private func setHUD(_ on: Bool) {
        if on {
            AppPaths.hudIntent = true
            AppPaths.lastHudAttempt = Date()
            hudHealTries = 0
            hudNotRunningSince = nil
            hudEnabled = true
            hudMessage = "正在启动悬浮球…"
            if eh_is_hud_running() != 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { refreshHUD() }
                return
            }
            // 直接走一次完整复位：-exit 清掉可能卡死的旧守护/HUD → 重新 spawn -watch
            DispatchQueue.global(qos: .userInitiated).async {
                let rc = eh_set_hud_enabled(1)
                DispatchQueue.main.async {
                    if rc != 0 {
                        hudMessage = "启动失败（code \(rc)），请确认用巨魔 .tipa 安装"
                        hudEnabled = false
                        AppPaths.hudIntent = false
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { refreshHUD() }
                    }
                }
            }
        } else {
            AppPaths.hudIntent = false
            hudEnabled = false
            hudNotRunningSince = nil
            hudHealTries = 0
            hudMessage = "正在关闭…"
            DispatchQueue.global(qos: .userInitiated).async {
                _ = eh_set_hud_enabled(0)
                DispatchQueue.main.async {
                    hudMessage = "已关闭"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { refreshHUD() }
                }
            }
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