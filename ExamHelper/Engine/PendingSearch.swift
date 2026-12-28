import Foundation
import UIKit

/// 外部（快捷指令 / LiveContainer）通过 `examhelper://solve?text=...` 传入的搜题请求。
/// URL 到达时 text 先存在这里，并在主线程发 `EH.SearchRequest` 通知；
/// ContentView 收到后切到「搜题」页，SearchView 取走并自动搜题（取走即清空，重复通知不会重复搜）。
final class PendingSearch {
    static let shared = PendingSearch()

    private let lock = NSLock()
    private var pendingText: String?

    var hasPending: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pendingText != nil
    }

    func submit(text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lock.lock()
        pendingText = t
        lock.unlock()
        // 连发两次：冷启动时 URL 回调早于 SwiftUI 订阅，第二次（0.8 秒后）兜底；已被取走则是空操作
        post()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self, self.hasPending else { return }
            self.post()
        }
    }

    private func post() {
        NotificationCenter.default.post(name: Notification.Name("EH.SearchRequest"), object: nil)
    }

    func take() -> String? {
        lock.lock()
        defer { lock.unlock() }
        let t = pendingText
        pendingText = nil
        return t
    }
}
