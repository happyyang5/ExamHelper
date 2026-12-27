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

    /// 用户是否希望开启全局悬浮球（持久化意图：设置页开关写入，App 启动时据此自愈重启 HUD）
    static var hudIntentPath: String { return dataDir + "/hud.intent" }
    static var hudLogPath: String { return dataDir + "/hud.log" }

    static var hudIntent: Bool {
        get { return FileManager.default.fileExists(atPath: hudIntentPath) }
        set {
            let fm = FileManager.default
            if newValue {
                if !fm.fileExists(atPath: hudIntentPath) {
                    fm.createFile(atPath: hudIntentPath, contents: Data(), attributes: nil)
                }
                try? fm.setAttributes([.posixPermissions: 0o666], ofItemAtPath: hudIntentPath)
            } else {
                try? fm.removeItem(atPath: hudIntentPath)
            }
        }
    }

    /// 最近一次尝试拉起 HUD 的时间（进程内），避免启动流程与设置页同时重复拉起
    static var lastHudAttempt: Date = .distantPast

    /// 把 hud.log 复制到 App 的 Documents 目录（Info.plist 开了 UIFileSharingEnabled，
    /// 可在「文件」App → 我的 iPhone → 悬浮搜题助手 里直接看到 hud.log）
    static func exportHudLog() {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let dst = docs.appendingPathComponent("hud.log")
        try? fm.removeItem(at: dst)
        try? fm.copyItem(atPath: hudLogPath, toPath: dst.path)
    }

    static var captureLastPath: String { return dataDir + "/capture_last.jpg" }

    /// 把最近一次抓屏图复制到 Documents，便于在「文件」App 里核对抓到的画面是否正确
    static func exportCapture() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: captureLastPath),
              let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let dst = docs.appendingPathComponent("capture_last.jpg")
        try? fm.removeItem(at: dst)
        try? fm.copyItem(atPath: captureLastPath, toPath: dst.path)
    }

    /// 读取 hud.log 最后若干行（设置页诊断展示用）
    static func hudLogTail(_ maxLines: Int = 10) -> String {
        guard let s = try? String(contentsOfFile: hudLogPath, encoding: .utf8) else { return "" }
        let lines = s.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        return lines.suffix(maxLines).joined(separator: "\n")
    }

    /// 巨魔 HUD 是 root 进程；它创建/写入的文件要还给 mobile(501)，主 App 才能读写
    static func fixOwnershipIfRoot(_ path: String) {
        if getuid() == 0 {
            chown(path, 501, 501)
            chmod(path, 0o644)
        }
    }
}
