import Foundation

/// 全局设置（UserDefaults）。默认使用 DeepSeek 官网，不用内网 MyMin 网关。
final class Prefs {

    static let shared = Prefs()

    private let d = UserDefaults.standard

    // AI
    private let K_AI_BASE = "ai_base_url"
    private let K_AI_KEY = "ai_api_key"
    private let K_AI_MODEL = "ai_model"
    private let K_AI_TEXT_MODEL = "ai_text_model"
    private let K_AI_PROVIDER = "ai_provider"
    private let K_CUSTOM_VISION_MODELS = "custom_vision_models"
    private let K_CUSTOM_TEXT_MODELS = "custom_text_models"

    // 匹配 / 兜底
    private let K_THRESHOLD = "match_threshold"
    private let K_AI_FALLBACK = "ai_fallback"
    private let K_AI_VISION_FALLBACK = "ai_vision_fallback"
    private let K_AUTO_ADD_AI = "auto_add_ai"
    private let K_OCR_ENABLED = "ocr_enabled"

    // 答案框
    private let K_PANEL_AUTO_CLOSE = "panel_auto_close"
    private let K_PANEL_AUTO_CLOSE_SEC = "panel_auto_close_sec"

    static let DEFAULT_AI_BASE = "https://api.deepseek.com/v1"
    static let DEFAULT_AI_MODEL = "deepseek-flash"
    static let DEFAULT_AI_TEXT_MODEL = "deepseek-flash"
    static let DEFAULT_PANEL_CLOSE_SEC = 6
    private let LEGACY_AI_MODEL = "cn:deepseek-v4.1-flash"

    init() {
        migrateLegacy()
    }

    private func migrateLegacy() {
        if d.string(forKey: K_AI_MODEL) == LEGACY_AI_MODEL {
            d.set(Prefs.DEFAULT_AI_MODEL, forKey: K_AI_MODEL)
        }
        if d.string(forKey: K_AI_TEXT_MODEL) == LEGACY_AI_MODEL {
            d.set(Prefs.DEFAULT_AI_TEXT_MODEL, forKey: K_AI_TEXT_MODEL)
        }
    }

    var aiBase: String {
        get {
            let v = d.string(forKey: K_AI_BASE) ?? ""
            return TextUtil.isBlank(v) ? Prefs.DEFAULT_AI_BASE : v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { d.set(newValue, forKey: K_AI_BASE) }
    }

    var aiKey: String {
        get {
            let v = d.string(forKey: K_AI_KEY) ?? ""
            return TextUtil.isBlank(v) ? "" : v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { d.set(Prefs.sanitizeKey(newValue), forKey: K_AI_KEY) }
    }

    var aiModel: String {
        get {
            let v = d.string(forKey: K_AI_MODEL) ?? ""
            return TextUtil.isBlank(v) ? Prefs.DEFAULT_AI_MODEL : v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { d.set(newValue, forKey: K_AI_MODEL) }
    }

    var aiTextModel: String {
        get {
            let v = d.string(forKey: K_AI_TEXT_MODEL) ?? ""
            return TextUtil.isBlank(v) ? Prefs.DEFAULT_AI_TEXT_MODEL : v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { d.set(newValue, forKey: K_AI_TEXT_MODEL) }
    }

    var aiProvider: String {
        get { d.string(forKey: K_AI_PROVIDER) ?? "" }
        set { d.set(newValue, forKey: K_AI_PROVIDER) }
    }

    var customVisionModels: [String] {
        get { Prefs.splitModels(d.string(forKey: K_CUSTOM_VISION_MODELS) ?? "") }
        set { d.set(Prefs.joinModels(newValue), forKey: K_CUSTOM_VISION_MODELS) }
    }

    var customTextModels: [String] {
        get { Prefs.splitModels(d.string(forKey: K_CUSTOM_TEXT_MODELS) ?? "") }
        set { d.set(Prefs.joinModels(newValue), forKey: K_CUSTOM_TEXT_MODELS) }
    }

    var threshold: Double {
        get {
            if d.object(forKey: K_THRESHOLD) == nil { return 0.55 }
            let v = d.double(forKey: K_THRESHOLD)
            return min(0.95, max(0.2, v))
        }
        set { d.set(min(0.95, max(0.2, newValue)), forKey: K_THRESHOLD) }
    }

    var aiFallback: Bool {
        get { d.object(forKey: K_AI_FALLBACK) == nil ? true : d.bool(forKey: K_AI_FALLBACK) }
        set { d.set(newValue, forKey: K_AI_FALLBACK) }
    }

    var aiVisionFallback: Bool {
        get { d.object(forKey: K_AI_VISION_FALLBACK) == nil ? true : d.bool(forKey: K_AI_VISION_FALLBACK) }
        set { d.set(newValue, forKey: K_AI_VISION_FALLBACK) }
    }

    var autoAddAi: Bool {
        get { d.object(forKey: K_AUTO_ADD_AI) == nil ? true : d.bool(forKey: K_AUTO_ADD_AI) }
        set { d.set(newValue, forKey: K_AUTO_ADD_AI) }
    }

    var ocrEnabled: Bool {
        get { d.object(forKey: K_OCR_ENABLED) == nil ? true : d.bool(forKey: K_OCR_ENABLED) }
        set { d.set(newValue, forKey: K_OCR_ENABLED) }
    }

    var panelAutoClose: Bool {
        get { d.object(forKey: K_PANEL_AUTO_CLOSE) == nil ? true : d.bool(forKey: K_PANEL_AUTO_CLOSE) }
        set { d.set(newValue, forKey: K_PANEL_AUTO_CLOSE) }
    }

    var panelAutoCloseSec: Int {
        get {
            let v = d.object(forKey: K_PANEL_AUTO_CLOSE_SEC) == nil ? Prefs.DEFAULT_PANEL_CLOSE_SEC : d.integer(forKey: K_PANEL_AUTO_CLOSE_SEC)
            if v < 1 { return Prefs.DEFAULT_PANEL_CLOSE_SEC }
            return min(300, v)
        }
        set { d.set(min(300, max(1, newValue)), forKey: K_PANEL_AUTO_CLOSE_SEC) }
    }

    private static func splitModels(_ v: String) -> [String] {
        return v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func joinModels(_ list: [String]) -> String {
        return list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: ",")
    }

    static func sanitizeKey(_ raw: String?) -> String {
        guard let raw = raw else { return "" }
        var out = ""
        for c in raw {
            if c.isWhitespace { continue }
            if c == "\u{00A0}" || c == "\u{3000}" || c == "\u{200B}" || c == "\u{FEFF}" { continue }
            out.append(c)
        }
        out = out.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "")
        if out.lowercased().hasPrefix("bearer ") {
            out = String(out.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return out
    }

    static func isMaskedKey(_ key: String?) -> Bool {
        guard let key = key else { return false }
        return key.contains("****")
    }
}
