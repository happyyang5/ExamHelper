import SwiftUI
import Combine

struct ContentView: View {
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            SearchView()
                .tabItem { Label("搜题", systemImage: "magnifyingglass") }
                .tag(0)
            BankView()
                .tabItem { Label("题库", systemImage: "books.vertical") }
                .tag(1)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(2)
            HelpView()
                .tabItem { Label("说明", systemImage: "questionmark.circle") }
                .tag(3)
        }
        // 快捷指令 / LiveContainer 通过 examhelper:// 传题进来时，不管当前在哪个标签页都切回「搜题」
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("EH.SearchRequest"))) { _ in
            tab = 0
        }
    }
}
