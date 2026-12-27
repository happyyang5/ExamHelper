import Foundation

/// 模型名目录：内置 + 用户自定义
enum AiModelCatalog {

    struct Model: Identifiable, Hashable {
        let id: String
        let label: String
        let vision: Bool
    }

    static let CUSTOM = "自定义（手填）"

    static let builtin: [Model] = [
        Model(id: "deepseek-flash", label: "deepseek-flash（DeepSeek V4.1-Flash，支持图片）", vision: true),
        Model(id: "deepseek-reasoner", label: "deepseek-reasoner（DeepSeek 推理模型，不支持图片）", vision: false),
        Model(id: "qwen-vl-max", label: "qwen-vl-max（千问视觉 MAX，支持图片）", vision: true),
        Model(id: "qwen3-vl-plus", label: "qwen3-vl-plus（千问3 视觉 Plus，支持图片）", vision: true),
        Model(id: "qwen-plus", label: "qwen-plus（千问 Plus，纯文本）", vision: false),
        Model(id: "qwen-turbo", label: "qwen-turbo（千问 Turbo，纯文本，便宜）", vision: false),
        Model(id: "glm-4.6v", label: "glm-4.6v（GLM 视觉，支持图片）", vision: true),
        Model(id: "glm-4.7", label: "glm-4.7（GLM 文本）", vision: false),
        Model(id: "glm-4.6", label: "glm-4.6（GLM 文本）", vision: false),
        Model(id: "kimi-k3.1-pro", label: "kimi-k3.1-pro（Kimi，支持图片）", vision: true),
        Model(id: "kimi-k2.5", label: "kimi-k2.5（Kimi 文本）", vision: false),
        Model(id: "Qwen/Qwen2.5-VL-72B-Instruct", label: "Qwen2.5-VL-72B（硅基流动，支持图片）", vision: true),
        Model(id: "Qwen/Qwen2.5-72B-Instruct", label: "Qwen2.5-72B（硅基流动，纯文本）", vision: false),
        Model(id: "gpt-4o", label: "gpt-4o（OpenAI，支持图片）", vision: true),
        Model(id: "gpt-4o-mini", label: "gpt-4o-mini（OpenAI，支持图片，便宜）", vision: true),
        Model(id: "doubao-vision-pro", label: "doubao-vision-pro（豆包视觉，支持图片）", vision: true)
    ]

    static func listFor(custom: [String], vision: Bool) -> [Model] {
        var out: [Model] = []
        var seen = Set<String>()
        for m in builtin {
            if vision && !m.vision { continue }
            out.append(m)
            seen.insert(m.id)
        }
        for c in custom {
            let t = c.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || seen.contains(t) { continue }
            seen.insert(t)
            out.append(Model(id: t, label: "\(t)（自定义）", vision: vision))
        }
        return out
    }

    static func addCustom(current: [String], name: String) -> [String] {
        var out: [String] = []
        for c in current {
            let t = c.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
        }
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty && !out.contains(t) {
            out.insert(t, at: 0)
        }
        return out
    }
}
