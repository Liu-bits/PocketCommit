import SwiftUI

@MainActor
final class AppState: ObservableObject {
    let auth = AuthService()
    let drafts = DraftStore()
    let downloads = DownloadManager()
    let localCI = LocalCIStore()
    let settings = AppSettings.shared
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
                .environmentObject(state.localCI)
                .environmentObject(state.settings)
                // 主题/语言默认跟随系统，可在设置里手动固定（RootView 里生效）
                .tint(Theme.accent)
        }
    }
}
