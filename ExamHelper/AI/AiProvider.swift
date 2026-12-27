import Foundation

/// 预置的 AI 接口厂商（都是 OpenAI 兼容格式）
struct AiProvider: Identifiable {
    let name: String
    let base: String
    let visionModel: String?
    let textModel: String?
    let note: String

    var id: String { name }
    var hasVision: Bool {
        guard let v = visionModel else { return false }
        return !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var displayName: String {
        hasVision ? "\(name)　[多模态]" : "\(name)　[纯文本]"
    }

    static let all: [AiProvider] = [
        AiProvider(name: "DeepSeek 官网",
                   base: "https://api.deepseek.com/v1",
                   visionModel: "deepseek-flash",
                   textModel: "deepseek-flash",
                   note: "便宜、上下文长、支持图片。Key 在 platform.deepseek.com 申请"),
        AiProvider(name: "阿里云百炼",
                   base: "https://dashscope.aliyuncs.com/compatible-mode/v1",
                   visionModel: "qwen-vl-max",
                   textModel: "qwen-plus",
                   note: "模型多、可选 Qwen3-VL / Qwen4 等更新款。Key 在 bailian.console.aliyun.com 申请"),
        AiProvider(name: "智谱 GLM",
                   base: "https://open.bigmodel.cn/api/paas/v4",
                   visionModel: "glm-4.6v",
                   textModel: "glm-4.7",
                   note: "GLM-4.6V 是当前推荐的视觉模型，128K 上下文。Key 在 bigmodel.cn 申请"),
        AiProvider(name: "月之暗面 Kimi",
                   base: "https://api.moonshot.cn/v1",
                   visionModel: "kimi-k3.1-pro",
                   textModel: "kimi-k3.1-pro",
                   note: "长文本强、思考模式默认开（慢但准）。Key 在 platform.kimi.com 申请"),
        AiProvider(name: "硅基流动 SiliconFlow",
                   base: "https://api.siliconflow.cn/v1",
                   visionModel: "Qwen/Qwen2.5-VL-72B-Instruct",
                   textModel: "Qwen/Qwen2.5-72B-Instruct",
                   note: "开源模型全家桶，模型名带厂商前缀。Key 在 cloud.siliconflow.cn 申请"),
        AiProvider(name: "自定义",
                   base: "",
                   visionModel: nil,
                   textModel: nil,
                   note: "自己填 Base URL 和模型名（任何 OpenAI 兼容接口都行）")
    ]

    static func byName(_ name: String?) -> AiProvider? {
        guard let name = name else { return nil }
        return all.first { $0.name == name }
    }

    static func byBase(_ base: String?) -> AiProvider? {
        guard let base = base else { return nil }
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if b.isEmpty { return nil }
        for p in all where !p.base.isEmpty {
            if b.hasPrefix(p.base.lowercased()) || b.contains(p.base.lowercased()) { return p }
        }
        if b.contains("api.deepseek.com") { return byName("DeepSeek 官网") }
        if b.contains("dashscope.aliyuncs.com") || b.contains("maas.aliyuncs.com") { return byName("阿里云百炼") }
        if b.contains("open.bigmodel.cn") { return byName("智谱 GLM") }
        if b.contains("moonshot.cn") { return byName("月之暗面 Kimi") }
        if b.contains("siliconflow.cn") { return byName("硅基流动 SiliconFlow") }
        return nil
    }
}
