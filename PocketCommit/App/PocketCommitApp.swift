import SwiftUI

@MainActor
final class AppState: ObservableObject {
    let auth = AuthService()
    let drafts = DraftStore()
    let downloads = DownloadManager()
}

@main
struct PocketCommitApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(state.auth)
                .environmentObject(state.drafts)
                .environmentObject(state.downloads)
                // 不强制深色：黑白主题自动跟随系统
                .tint(Theme.accent)
        }
    }
}
