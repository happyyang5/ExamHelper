import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            SearchView()
                .tabItem { Label("搜题", systemImage: "magnifyingglass") }
            BankView()
                .tabItem { Label("题库", systemImage: "books.vertical") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
            HelpView()
                .tabItem { Label("说明", systemImage: "questionmark.circle") }
        }
    }
}