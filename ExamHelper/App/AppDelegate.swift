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
}
