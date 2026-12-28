import UIKit
import SwiftUI

@objc(AppDelegate)
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    /// 冷启动时 URL 会同时出现在 launchOptions 和随后的 open url 回调里，按 URL 串去重（3 秒内只处理一次）
    private var lastSolveURLString = ""
    private var lastSolveURLTime = Date.distantPast

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppPaths.prepare()
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = UIHostingController(rootView: ContentView())
        w.makeKeyAndVisible()
        self.window = w

        // 巨魔版自愈：用户之前开着悬浮球，但 HUD 进程被系统回收了 → 回来自动重启
        if AppPaths.isTrollMode && AppPaths.hudIntent && eh_is_hud_running() == 0 {
            eh_log_s("[app] 启动时发现上次开着悬浮球但 HUD 不在运行，强制复位拉起")
            AppPaths.lastHudAttempt = Date()
            DispatchQueue.global(qos: .userInitiated).async {
                let rc = eh_set_hud_enabled(1)
                eh_log_s("[app] 自动重启 HUD rc=\(rc)")
            }
        }
        // 冷启动由 examhelper:// URL 拉起时，先接住（随后 open url 回调里的同一 URL 会被去重）
        if let url = launchOptions?[.url] as? URL, url.scheme?.lowercased() == "examhelper" {
            _ = handleSolveURL(url)
        }
        return true
    }

    /// 处理 examhelper://solve?text=...（快捷指令 / LiveContainer 传题）
    private func handleSolveURL(_ url: URL) -> Bool {
        let key = url.absoluteString
        if key == lastSolveURLString && Date().timeIntervalSince(lastSolveURLTime) < 3.0 {
            eh_log_s("[app] URL 搜题请求重复，忽略")
            return true
        }
        lastSolveURLString = key
        lastSolveURLTime = Date()
        let text = AppDelegate.extractSolveText(from: url)
        eh_log_s("[app] URL 搜题请求：\(text.count) 字")
        guard !text.isEmpty else {
            eh_log_s("[app] URL 搜题请求没有 text 参数：\(key.prefix(120))")
            return false
        }
        PendingSearch.shared.submit(text: text)
        return true
    }

    /// 从「文件」App / 微信等外部入口「用其他应用打开」xlsx / csv 时走这里；
    /// 也处理 `examhelper://solve?text=...`（快捷指令 / LiveContainer 传题）
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        if url.scheme?.lowercased() == "examhelper" {
            return handleSolveURL(url)
        }
        let ext = url.pathExtension.lowercased()
        guard ["xlsx", "xls", "csv", "tsv", "txt"].contains(ext) else {
            AppPaths.prepare()
            eh_log_s("[app] open url 不是题库文件：\(url.lastPathComponent)")
            return false
        }
        let name = url.lastPathComponent
        eh_log_s("[app] 外部打开题库文件：\(name)")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            var msg = ""
            do {
                let r = try QuestionImporter.importFile(url)
                let n = QuestionDb.shared.insertAll(r.questions)
                msg = "读取「\(name)」：识别到 \(r.questions.count) 题，新增 \(n) 题"
                if !r.note.isEmpty { msg += "（\(r.note)）" }
            } catch {
                msg = "导入失败（\(name)）：\(error.localizedDescription)"
            }
            let finalMsg = msg
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Notification.Name("EH.BankImported"), object: nil, userInfo: ["msg": finalMsg])
            }
        }
        return true
    }

    /// 取 `examhelper://solve?text=...` 里的 text；URLComponents 解不出来时按原始串兜底解一次
    static func extractSolveText(from url: URL) -> String {
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = comps.queryItems?.first(where: { $0.name == "text" })?.value {
            return v
        }
        let s = url.absoluteString
        guard let r = s.range(of: "text=") else { return "" }
        let raw = String(s[r.upperBound...]).components(separatedBy: "&").first ?? ""
        return raw.removingPercentEncoding ?? raw
    }
}