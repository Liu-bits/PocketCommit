import Foundation

enum AppConfig {
    /// 在 GitHub 注册 OAuth App 后，把 Client ID 填到这里。
    /// 注册步骤见 README「OAuth 注册」。Device Flow 只需要 Client ID，
    /// 不需要也不应该把 Client Secret 打进公开分发的 App。
    static let gitHubClientID = "YOUR_GITHUB_OAUTH_CLIENT_ID"

    /// 授权范围：repo（读写仓库、提交、下载产物）+ workflow（触发 Actions）。
    /// 授权页上用户能看到这两项。
    static let oauthScopes = "repo workflow"

    /// 预留回调 scheme（已在 Info.plist 注册）。Device Flow 不依赖回调，
    /// 以后若切换到带 PKCE 的授权方式可直接复用。
    static let oauthCallbackScheme = "pocketcommit"
    static let oauthCallbackURL = "pocketcommit://oauth"

    static var isClientIDConfigured: Bool {
        gitHubClientID != "YOUR_GITHUB_OAUTH_CLIENT_ID" && !gitHubClientID.isEmpty
    }
}
