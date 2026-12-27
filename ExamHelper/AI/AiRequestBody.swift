import Foundation

/// 拼装 chat/completions 请求体（与安卓版逻辑一致）
enum AiRequestBody {

    static func build(model: String, content: String, base: String) -> String {
        let tempField = isMoonshot(base) ? "" : ",\"temperature\":0.1"
        let maxField = isMoonshot(base) ? "\"max_completion_tokens\":8000" : "\"max_tokens\":4000"
        var body = "{\"model\":" + quote(model)
            + ",\"messages\":[{\"role\":\"user\",\"content\":" + content + "}]"
            + tempField + "," + maxField + ",\"stream\":false"
        body += thinkingParam(base: base, model: model)
        body += "}"
        return body
    }

    static func isMoonshot(_ base: String?) -> Bool {
        guard let base = base else { return false }
        return base.contains("moonshot.cn")
    }

    static func isDeepSeekOfficial(_ base: String?) -> Bool {
        guard let base = base else { return false }
        return base.contains("api.deepseek.com")
    }

    static func isAliyun(_ base: String?) -> Bool {
        guard let base = base else { return false }
        return base.contains("dashscope.aliyuncs.com") || base.contains("maas.aliyuncs.com")
    }

    static func isZhipu(_ base: String?) -> Bool {
        guard let base = base else { return false }
        return base.contains("open.bigmodel.cn")
    }

    static func thinkingParam(base: String, model: String) -> String {
        let m = model.lowercased()
        if isDeepSeekOfficial(base) {
            return ",\"thinking\":{\"type\":\"disabled\"}"
        }
        if isAliyun(base) && (m.hasPrefix("qwen3") || m.hasPrefix("qwen4")
            || m.contains("omni") || m.contains("deepseek")) {
            return ",\"enable_thinking\":false"
        }
        if isZhipu(base) && (m.hasPrefix("glm-5") || m.hasPrefix("glm-4.6v")) {
            return ",\"thinking\":{\"type\":\"disabled\"}"
        }
        return ""
    }

    static func quote(_ s: String?) -> String {
        guard let s = s else { return "\"\"" }
        var out = "\""
        for c in s.unicodeScalars {
            switch c.value {
            case 0x22: out += "\\\""
            case 0x5C: out += "\\\\"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x08: out += "\\b"
            case 0x0C: out += "\\f"
            default:
                if c.value < 0x20 {
                    out += String(format: "\\u%04x", c.value)
                } else {
                    out += String(c)
                }
            }
        }
        out += "\""
        return out
    }
}
