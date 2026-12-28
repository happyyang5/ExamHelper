import Foundation

/// 全局设置：存 plist 文件（主 App 与巨魔 HUD root 进程共用同一份）
final class Prefs {
    static let shared = Prefs()

    private let lock = NSLock()
    private var dict: [String: Any] = [:]
    private var loadedMTime: TimeInterval = -1

    private let K_AI_BASE = "ai_base_url"
    private let K_AI_KEY = "ai_api_key"
    private let K_AI_MODEL = "ai_model"
    private let K_AI_TEXT_MODEL = "ai_text_model"
    private let K_AI_PROVIDER = "ai_provider"
    private let K_CUSTOM_VISION_MODELS = "custom_vision_models"
    private let K_CUSTOM_TEXT_MODELS = "custom_text_models"
    private let K_THRESHOLD = "match_threshold"
    private let K_AI_FALLBACK = "ai_fallback"
    private let K_AI_VISION_FALLBACK = "ai_vision_fallback"
    private let K_AUTO_ADD_AI = "auto_add_ai"
    private let K_OCR_ENABLED = "ocr_enabled"
    private let K_PANEL_AUTO_CLOSE = "panel_auto_close"
    private let K_PANEL_AUTO_CLOSE_SEC = "panel_auto_close_sec"
    private let K_AUTO_DELETE_SHOT = "auto_delete_shot"

    static let DEFAULT_AI_BASE = "https://api.deepseek.com/v1"
    static let DEFAULT_AI_MODEL = "deepseek-flash"
    static let DEFAULT_AI_TEXT_MODEL = "deepseek-flash"
    static let DEFAULT_PANEL_CLOSE_SEC = 3
    private let LEGACY_AI_MODEL = "cn:deepseek-v4.1-flash"

    init() {
        reload()
        if getString(K_AI_MODEL) == LEGACY_AI_MODEL { set(K_AI_MODEL, Prefs.DEFAULT_AI_MODEL) }
        if getString(K_AI_TEXT_MODEL) == LEGACY_AI_MODEL { set(K_AI_TEXT_MODEL, Prefs.DEFAULT_AI_TEXT_MODEL) }
    }

    private func mtime() -> TimeInterval {
        let attrs = try? FileManager.default.attributesOfItem(atPath: AppPaths.prefsPath)
        return (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    }

    func reload() {
        lock.lock()
        defer { lock.unlock() }
        let m = mtime()
        if m == loadedMTime { return }
        if let d = NSDictionary(contentsOfFile: AppPaths.prefsPath) as? [String: Any] { dict = d }
        else { dict = [:] }
        loadedMTime = m
    }

    private func syncLocked() {
        let m = mtime()
        if m != loadedMTime {
            if let d = NSDictionary(contentsOfFile: AppPaths.prefsPath) as? [String: Any] { dict = d }
            else { dict = [:] }
            loadedMTime = m
        }
    }

    private func saveLocked() {
        let ns = NSMutableDictionary()
        for (k, v) in dict { ns[k] = v }
        ns.write(toFile: AppPaths.prefsPath, atomically: true)
        AppPaths.fixOwnershipIfRoot(AppPaths.prefsPath)
        loadedMTime = mtime()
    }

    private func set(_ key: String, _ value: Any) {
        lock.lock()
        syncLocked()
        dict[key] = value
        saveLocked()
        lock.unlock()
    }

    private func getString(_ key: String) -> String {
        lock.lock()
        syncLocked()
        let v = dict[key] as? String ?? ""
        lock.unlock()
        return v
    }

    private func doubleVal(_ key: String, _ def: Double) -> Double {
        lock.lock()
        syncLocked()
        let v: Double
        if let d = dict[key] as? Double { v = d }
        else if let n = dict[key] as? NSNumber { v = n.doubleValue }
        else { v = def }
        lock.unlock()
        return v
    }

    private func boolVal(_ key: String, _ def: Bool) -> Bool {
        lock.lock()
        syncLocked()
        let v = (dict[key] as? Bool) ?? def
        lock.unlock()
        return v
    }

    var aiBase: String {
        get {
            let v = getString(K_AI_BASE)
            return TextUtil.isBlank(v) ? Prefs.DEFAULT_AI_BASE : v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { set(K_AI_BASE, newValue) }
    }
    var aiKey: String {
        get {
            let v = getString(K_AI_KEY)
            return TextUtil.isBlank(v) ? "" : v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { set(K_AI_KEY, Prefs.sanitizeKey(newValue)) }
    }
    var aiModel: String {
        get {
            let v = getString(K_AI_MODEL)
            return TextUtil.isBlank(v) ? Prefs.DEFAULT_AI_MODEL : v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { set(K_AI_MODEL, newValue) }
    }
    var aiTextModel: String {
        get {
            let v = getString(K_AI_TEXT_MODEL)
            return TextUtil.isBlank(v) ? Prefs.DEFAULT_AI_TEXT_MODEL : v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { set(K_AI_TEXT_MODEL, newValue) }
    }
    var aiProvider: String {
        get { getString(K_AI_PROVIDER) }
        set { set(K_AI_PROVIDER, newValue) }
    }
    var customVisionModels: [String] {
        get { getString(K_CUSTOM_VISION_MODELS).split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        set { set(K_CUSTOM_VISION_MODELS, newValue.joined(separator: ",")) }
    }
    var customTextModels: [String] {
        get { getString(K_CUSTOM_TEXT_MODELS).split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        set { set(K_CUSTOM_TEXT_MODELS, newValue.joined(separator: ",")) }
    }
    var threshold: Double {
        get { min(0.95, max(0.2, doubleVal(K_THRESHOLD, 0.55))) }
        set { set(K_THRESHOLD, min(0.95, max(0.2, newValue))) }
    }
    var aiFallback: Bool {
        get { boolVal(K_AI_FALLBACK, true) }
        set { set(K_AI_FALLBACK, newValue) }
    }
    var aiVisionFallback: Bool {
        get { boolVal(K_AI_VISION_FALLBACK, true) }
        set { set(K_AI_VISION_FALLBACK, newValue) }
    }
    var autoAddAi: Bool {
        get { boolVal(K_AUTO_ADD_AI, true) }
        set { set(K_AUTO_ADD_AI, newValue) }
    }
    var ocrEnabled: Bool {
        get { boolVal(K_OCR_ENABLED, true) }
        set { set(K_OCR_ENABLED, newValue) }
    }
    var panelAutoClose: Bool {
        get { boolVal(K_PANEL_AUTO_CLOSE, true) }
        set { set(K_PANEL_AUTO_CLOSE, newValue) }
    }
    var panelAutoCloseSec: Int {
        get {
            let v = Int(doubleVal(K_PANEL_AUTO_CLOSE_SEC, Double(Prefs.DEFAULT_PANEL_CLOSE_SEC)))
            if v < 1 { return Prefs.DEFAULT_PANEL_CLOSE_SEC }
            return min(300, v)
        }
        set { set(K_PANEL_AUTO_CLOSE_SEC, min(300, max(1, newValue))) }
    }

    /// 搜题用到的相册截图识别完即删除（默认开；正常走静默截屏不会产生文件，只在回退系统截屏/手动截屏时生效）
    var autoDeleteShot: Bool {
        get { boolVal(K_AUTO_DELETE_SHOT, true) }
        set { set(K_AUTO_DELETE_SHOT, newValue) }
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
