import Foundation
import SwiftUI
import SafariServices

/// GitHub 官方 OAuth 登录（Device Flow）。
///
/// 为什么用 Device Flow 而不是网页回调：公开分发的 App 里不能放 Client Secret，
/// 网页回调换 token 需要 Secret；Device Flow 只需要 Client ID，
/// 用户点「用 GitHub 登录」→ 打开 GitHub 官方页输入一次性代码 → 在官方页确认授权，
/// 密码只在 GitHub 官方页输入，App 永远看不到。scope 在授权页可见。
@MainActor
final class AuthService: ObservableObject {
    @Published private(set) var user: GitHubUser?
    @Published private(set) var isLoggingIn = false
    @Published var loginError: String?

    /// 登录进行中的一次性代码，界面展示给用户抄到官方页
    @Published private(set) var userCode: String?
    @Published private(set) var verificationURL: URL?

    var isLoggedIn: Bool { KeychainStore.loadToken() != nil }

    init() {
        if isLoggedIn {
            Task { await refreshUser() }
        }
    }

    func refreshUser() async {
        do { user = try await GitHubAPI.shared.currentUser() }
        catch { /* token 可能已失效，界面会回到登录页 */ 
            if case GitHubError.message = error { logout() }
        }
    }

    func logout() {
        KeychainStore.deleteToken()
        user = nil
        userCode = nil
        verificationURL = nil
    }

    func login() async {
        guard AppConfig.isClientIDConfigured else {
            loginError = NSLocalizedString("还没有配置 GitHub OAuth Client ID。开发者需先按 README 注册 OAuth App 并填入 AppConfig.gitHubClientID。", comment: "")
            return
        }
        isLoggingIn = true
        loginError = nil
        defer { isLoggingIn = false }

        do {
            let device = try await requestDeviceCode()
            userCode = device.userCode
            verificationURL = URL(string: device.verificationUri)
            // 授权页由界面用 App 内 Safari 打开，不跳出 App，
            // 避免切后台后轮询被系统挂起、网络断开。
            let token = try await pollForToken(deviceCode: device.deviceCode,
                                               interval: device.interval,
                                               expiresIn: device.expiresIn)
            KeychainStore.saveToken(token)
            userCode = nil
            verificationURL = nil
            await refreshUser()
        } catch {
            loginError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            userCode = nil
            verificationURL = nil
        }
    }

    // MARK: - Device Flow 请求

    private struct DeviceCodeResponse: Decodable {
        let deviceCode: String
        let userCode: String
        let verificationUri: String
        let expiresIn: Int
        let interval: Int
        enum CodingKeys: String, CodingKey {
            case deviceCode = "device_code"
            case userCode = "user_code"
            case verificationUri = "verification_uri"
            case expiresIn = "expires_in"
            case interval
        }
    }

    private struct TokenResponse: Decodable {
        let accessToken: String?
        let error: String?
        let errorDescription: String?
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case error
            case errorDescription = "error_description"
        }
    }

    private func formRequest(url: String, params: [String: String]) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = params
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        return data
    }

    private func requestDeviceCode() async throws -> DeviceCodeResponse {
        let data = try await formRequest(
            url: "https://github.com/login/device/code",
            params: ["client_id": AppConfig.gitHubClientID,
                     "scope": AppConfig.oauthScopes])
        do { return try JSONDecoder().decode(DeviceCodeResponse.self, from: data) }
        catch { throw GitHubError.message(NSLocalizedString("获取登录代码失败，请检查 Client ID 是否正确、OAuth App 是否已启用 Device Flow", comment: "")) }
    }

    private func pollForToken(deviceCode: String, interval: Int, expiresIn: Int) async throws -> String {
        var wait = max(interval, 5)
        let deadline = Date().addingTimeInterval(TimeInterval(expiresIn))
        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
            let data: Data
            do {
                data = try await formRequest(
                    url: "https://github.com/login/oauth/access_token",
                    params: ["client_id": AppConfig.gitHubClientID,
                             "device_code": deviceCode,
                             "grant_type": "urn:ietf:params:oauth:grant-type:device_code"])
            } catch {
                // 切后台/网络抖动导致的临时断开不算登录失败，继续轮询到过期为止
                continue
            }
            guard let resp = try? JSONDecoder().decode(TokenResponse.self, from: data) else { continue }
            if let token = resp.accessToken { return token }
            switch resp.error {
            case "authorization_pending":
                continue
            case "slow_down":
                wait += 5
            case "expired_token":
                throw GitHubError.message(NSLocalizedString("登录代码已过期，请重新点登录", comment: ""))
            case "access_denied":
                throw GitHubError.message(NSLocalizedString("你已取消授权", comment: ""))
            case let other?:
                throw GitHubError.message(resp.errorDescription ?? other)
            case nil:
                continue
            }
        }
        throw GitHubError.message(NSLocalizedString("登录超时，请重新点登录", comment: ""))
    }
}
