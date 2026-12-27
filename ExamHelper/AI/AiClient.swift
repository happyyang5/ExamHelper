import Foundation
import UIKit

enum AiError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// AI 客户端（OpenAI 兼容接口）
final class AiClient {
    let prefs: Prefs

    init(prefs: Prefs = .shared) {
        self.prefs = prefs
    }

    var isConfigured: Bool {
        !TextUtil.isBlank(prefs.aiKey)
    }

    // MARK: - 能力

    func recognizeImage(_ image: UIImage) async throws -> String {
        return try await recognizeImage(image, prompt: AiClient.buildImagePrompt())
    }

    /// 图片转文字（只转录，不解题）
    func ocrImage(_ image: UIImage) async throws -> String {
        return try await recognizeImage(image, prompt: AiClient.buildOcrPrompt())
    }

    private func recognizeImage(_ image: UIImage, prompt: String) async throws -> String {
        guard isConfigured else { throw AiError.message("未配置 AI API Key") }
        guard let data = jpegData(image) else { throw AiError.message("图片无效") }
        let b64 = data.base64EncodedString()
        let content = "[{\"type\":\"text\",\"text\":" + AiRequestBody.quote(prompt) + "},"
            + "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/jpeg;base64," + b64 + "\"}}]"
        return try await request(model: prefs.aiModel, content: content)
    }

    /// 纯文本解析题目
    func analyzeText(_ text: String, type: Int = 0) async throws -> String {
        guard isConfigured else { throw AiError.message("未配置 AI API Key") }
        let content = "[{\"type\":\"text\",\"text\":"
            + AiRequestBody.quote(AiClient.buildTextPrompt(text, type: type)) + "}]"
        return try await request(model: prefs.aiTextModel, content: content)
    }

    /// AI 提炼题干 + 同时给出答案
    func refineText(structured: String, rawText: String, type: Int = 0) async throws -> String {
        guard isConfigured else { throw AiError.message("未配置 AI API Key") }
        let prompt = AiPrompts.buildRefinePrompt(structured: structured, rawText: rawText, type: type)
        let content = "[{\"type\":\"text\",\"text\":" + AiRequestBody.quote(prompt) + "}]"
        return try await request(model: prefs.aiTextModel, content: content)
    }

    /// 设置页「测试连接」
    func testConnection() async throws -> String {
        return try await analyzeText("1+1等于几？", type: Question.TYPE_SINGLE)
    }

    // MARK: - HTTP

    private func request(model: String, content: String) async throws -> String {
        guard isConfigured else { throw AiError.message("未配置 AI API Key") }
        var base = prefs.aiBase
        if !base.hasSuffix("/") { base += "/" }
        guard let url = URL(string: base + "chat/completions") else {
            throw AiError.message("接口地址无效：\(base)")
        }
        let body = AiRequestBody.build(model: model, content: content, base: base)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(prefs.aiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = body.data(using: .utf8)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw AiError.message("网络响应异常")
            }
            let respStr = String(data: data, encoding: .utf8) ?? ""
            if !(200...299).contains(http.statusCode) {
                throw AiError.message(friendlyError(http.statusCode, respStr, base))
            }
            let out = AiClient.extractContent(respStr)
            if TextUtil.isBlank(out) {
                throw AiError.message("AI 返回为空: " + TextUtil.ellipsis(respStr, 300))
            }
            return out
        } catch let e as AiError {
            throw e
        } catch {
            throw AiError.message("请求失败: \(error.localizedDescription)")
        }
    }

    private func jpegData(_ image: UIImage) -> Data? {
        let maxSide: CGFloat = 1600
        let w = image.size.width
        let h = image.size.height
        let m = max(w, h)
        if m <= maxSide || m <= 0 {
            return image.jpegData(compressionQuality: 0.85)
        }
        let scale = maxSide / m
        let newSize = CGSize(width: w * scale, height: h * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        let scaled = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
        return scaled.jpegData(compressionQuality: 0.85)
    }

    private func friendlyError(_ code: Int, _ resp: String, _ base: String) -> String {
        let raw = "HTTP \(code): " + TextUtil.ellipsis(resp, 300)
        if code == 400 && resp.contains("parse the request body") {
            return "HTTP 400：请求体格式有误（App 发出去的 JSON 不合法）。\n原始报错：" + raw
        }
        if code != 401 && code != 403 { return raw }
        let key = prefs.aiKey
        var sb = ""
        if Prefs.isMaskedKey(key) {
            sb += "你填的是被隐藏的 Key（带 ****），不是真 Key。\n"
            sb += "API Keys 列表里那行 sk-****后4位是显示用的，复制它没用。\n"
            sb += "请新建一个 Key，在「创建成功」的弹窗里复制完整那串（只显示一次）。\n"
        } else if !key.isEmpty && !key.hasPrefix("sk-") {
            sb += "你填的这条不像 API Key（官网的 Key 一律 sk- 开头）。\n"
        } else if key.count < 30 {
            sb += "Key 长度只有 \(key.count) 个字符，太短了（官网的 Key 是 35 位）。\n"
        }
        sb += "当前接口：\(base)\n"
        sb += "当前 Key：长度 \(key.count)，末 4 位 \(AiClient.tail4(key))\n"
        sb += "原始报错：\(raw)"
        return sb
    }

    private static func tail4(_ key: String) -> String {
        if key.isEmpty { return "（空）" }
        return key.count <= 4 ? key : String(key.suffix(4))
    }

    private static func extractContent(_ resp: String) -> String {
        guard let data = resp.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ""
        }
        if let choices = obj["choices"] as? [[String: Any]], let first = choices.first {
            if let msg = first["message"] as? [String: Any], let s = msg["content"] as? String {
                return s
            }
            if let rc = first["reasoning_content"] as? String, !rc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let i = rc.firstIndex(of: "{") { return String(rc[i...]) }
            }
        }
        return obj["content"] as? String ?? ""
    }
}