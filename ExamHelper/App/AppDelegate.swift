import UIKit
import SwiftUI

@objc(AppDelegate)
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppPaths.prepare()
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = UIHostingController(rootView: ContentView())
        w.makeKeyAndVisible()
        self.window = w

        // 巨魔版自愈：用户之前开着悬浮球，但 HUD 进程被系统回收了 → 回来自动重启
        if AppPaths.isTrollMode && AppPaths.hudIntent && eh_is_hud_running() == 0
            && eh_is_watchdog_running() == 0 {
            eh_log_s("[app] 启动时发现上次开着悬浮球但 HUD 不在运行，自动重启")
            AppPaths.lastHudAttempt = Date()
            DispatchQueue.global(qos: .userInitiated).async {
                let rc = eh_set_hud_enabled(1)
                eh_log_s("[app] 自动重启 HUD rc=\(rc)")
            }
        }
        return true
    }

    /// 从「文件」App / 微信等外部入口「用其他应用打开」xlsx / csv 时走这里
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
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
}