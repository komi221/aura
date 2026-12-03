import SwiftUI

@main
struct AuraApp: App {
    @StateObject private var app = AppState()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

enum Theme {
    static let accent = Color(red: 1.0, green: 0.28, blue: 0.42)
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        if app.ready {
            ZStack {
                TabView {
                    HomeView().tabItem { Label("홈", systemImage: "house.fill") }
                    SearchView().tabItem { Label("검색", systemImage: "magnifyingglass") }
                    LibraryView().tabItem { Label("보관함", systemImage: "music.note.list") }
                }
                PlayerOverlay(p: app.player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        } else {
            SetupView()
        }
    }
}
