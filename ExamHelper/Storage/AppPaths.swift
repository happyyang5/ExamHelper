import Foundation
import Darwin

/// 路径管理：
/// - 巨魔（TrollStore）安装：主 App 与 root HUD 进程共用 /var/mobile/Library/Caches/com.amcc.examhelper.ios
/// - 普通签名安装（沙盒）：退回应用自己的 Application Support 目录
enum AppPaths {

    static let sharedDirPath = "/var/mobile/Library/Caches/com.amcc.examhelper.ios"
    static let pidPath = "/var/mobile/Library/Caches/com.amcc.examhelper.ios/hud.pid"

    /// 能写共享目录 = 巨魔安装（或 root HUD 进程）
    static let dataDir: String = {
        let fm = FileManager.default
        let sharedURL = URL(fileURLWithPath: sharedDirPath, isDirectory: true)
        do {
            try fm.createDirectory(at: sharedURL, withIntermediateDirectories: true)
            let probe = sharedURL.appendingPathComponent(".probe")
            try Data("ok".utf8).write(to: probe)
            try? fm.removeItem(at: probe)
            if getuid() == 0 {
                chown(sharedDirPath, 501, 501)
                chmod(sharedDirPath, 0o755)
            }
            return sharedDirPath
        } catch {
            let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.path
        }
    }()

    static var isTrollMode: Bool {
        return dataDir == sharedDirPath
    }

    static var dbPath: String {
        return dataDir + "/examhelper.db"
    }

    static var prefsPath: String {
        return dataDir + "/prefs.plist"
    }

    static func prepare() {
        _ = dataDir
    }

    /// 巨魔 HUD 是 root 进程；它创建/写入的文件要还给 mobile(501)，主 App 才能读写
    static func fixOwnershipIfRoot(_ path: String) {
        if getuid() == 0 {
            chown(path, 501, 501)
            chmod(path, 0o644)
        }
    }
}
