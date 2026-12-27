import Foundation
import UIKit

/// 全局服务入口（App 页面与快捷指令 Intents 共用）
final class AppServices {
    static let shared = AppServices()

    let prefs = Prefs.shared
    let db = QuestionDb.shared
    lazy var engine = SearchEngine(prefs: prefs, db: db)

    func solve(text: String) async -> SearchResult {
        return await engine.solve(text: text)
    }

    func solve(image: UIImage) async -> SearchResult {
        return await engine.solve(image: image)
    }

    func solve(text: String?, imageData: Data?) async -> SearchResult {
        if let d = imageData, let img = UIImage(data: d) {
            return await solve(image: img)
        }
        if let t = text, !TextUtil.isBlank(t) {
            return await solve(text: t)
        }
        var r = SearchResult()
        r.success = false
        r.message = "没有收到题目文字或图片"
        return r
    }
}
