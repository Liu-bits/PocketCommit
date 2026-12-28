import Foundation

// MARK: - 代码扫描警报

/// GET /repos/{}/code-scanning/alerts 的一条警报（CodeQL 等工具报的）。
/// 需要仓库管理员或安全权限，且仓库要开启 code scanning；
/// 没权限/没开启 GitHub 回 403/404，界面如实说明。
struct CodeScanningAlert: Codable, Identifiable, Hashable {
    let number: Int
    let createdAt: Date?
    let updatedAt: Date?
    let htmlUrl: URL?
    let state: String                 // open / dismissed / fixed
    let fixedAt: Date?
    let dismissedAt: Date?
    let dismissedReason: String?      // false positive / won't fix / used in tests
    let dismissedComment: String?
    let rule: Rule?
    let tool: Tool?
    let mostRecentInstance: Instance?

    var id: Int { number }
    var isOpen: Bool { state == "open" }

    /// 展示用严重度：优先 security_severity_level（critical/high/medium/low），
    /// 没有就退回 rule.severity（error/warning/note/none），再没有是 unknown。
    var displaySeverity: String {
        if let level = rule?.securitySeverityLevel, !level.isEmpty {
            return level
        }
        switch rule?.severity?.lowercased() {
        case "error": return "high"
        case "warning": return "medium"
        case "note": return "low"
        default: return "unknown"
        }
    }

    struct Rule: Codable, Hashable {
        let id: String?
        let name: String?
        let severity: String?
        let securitySeverityLevel: String?
        let description: String?
        let fullDescription: String?
        let tags: [String]?
        let help: String?
        let helpUri: URL?

        enum CodingKeys: String, CodingKey {
            case id, name, severity, description, tags, help
            case securitySeverityLevel = "security_severity_level"
            case fullDescription = "full_description"
            case helpUri = "help_uri"
        }
    }

    struct Tool: Codable, Hashable {
        let name: String?
        let version: String?
    }

    struct Instance: Codable, Hashable {
        let ref: String?
        let category: String?
        let state: String?
        let commitSha: String?
        let message: Message?
        let location: Location?

        enum CodingKeys: String, CodingKey {
            case ref, category, state, message, location
            case commitSha = "commit_sha"
        }

        struct Message: Codable, Hashable {
            let text: String?
        }

        struct Location: Codable, Hashable {
            let path: String?
            let startLine: Int?
            let endLine: Int?
            let startColumn: Int?
            let endColumn: Int?

            enum CodingKeys: String, CodingKey {
                case path
                case startLine = "start_line"
                case endLine = "end_line"
                case startColumn = "start_column"
                case endColumn = "end_column"
            }

            /// "Sources/Auth.swift:42" / 跨行 "Sources/Auth.swift:42-45"，
            /// 没路径返回 nil 不编造。
            var displayText: String? {
                guard let path, !path.isEmpty else { return nil }
                guard let startLine else { return path }
                if let endLine, endLine > startLine {
                    return "\(path):\(startLine)-\(endLine)"
                }
                return "\(path):\(startLine)"
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case number, state, rule, tool
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case fixedAt = "fixed_at"
        case dismissedAt = "dismissed_at"
        case dismissedReason = "dismissed_reason"
        case dismissedComment = "dismissed_comment"
        case mostRecentInstance = "most_recent_instance"
    }
}

// MARK: - 秘密扫描警报

/// GET /repos/{}/secret-scanning/alerts 的一条警报（泄露的密钥/令牌）。
/// 重要：接口会返回 secret 明文，本模型故意不解码这个字段，
/// 密钥值永远不进 App 内存展示、不落盘。界面只显示类型与位置。
struct SecretScanningAlert: Codable, Identifiable, Hashable {
    let number: Int
    let createdAt: Date?
    let updatedAt: Date?
    let htmlUrl: URL?
    let state: String                 // open / resolved
    let resolution: String?           // false_positive / wont_fix / revoked / used_in_tests
    let resolvedAt: Date?
    let resolutionComment: String?
    let secretType: String?
    let secretTypeDisplayName: String?
    let validity: String?             // active / inactive / unknown
    let publiclyLeaked: Bool?
    let multiRepo: Bool?
    let pushProtectionBypassed: Bool?
    let pushProtectionBypassedAt: Date?

    var id: Int { number }
    var isOpen: Bool { state == "open" }

    /// 类型展示名：优先 GitHub 给的 display name，没有就用原始类型名，
    /// 都没有返回空串由界面显示「未知类型」。
    var displayType: String {
        if let name = secretTypeDisplayName, !name.isEmpty { return name }
        return secretType ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case number, state, resolution, validity
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case resolvedAt = "resolved_at"
        case resolutionComment = "resolution_comment"
        case secretType = "secret_type"
        case secretTypeDisplayName = "secret_type_display_name"
        case publiclyLeaked = "publicly_leaked"
        case multiRepo = "multi_repo"
        case pushProtectionBypassed = "push_protection_bypassed"
        case pushProtectionBypassedAt = "push_protection_bypassed_at"
        // 注意：不声明 secret 字段，明文不解码
    }
}

/// GET /repos/{}/secret-scanning/alerts/{n}/locations 的一条出现位置。
/// details 字段随 type 不同（commit/issue_title/issue_body 等），全可选兜底。
struct SecretScanningLocation: Codable, Identifiable, Hashable {
    let type: String?
    let details: Details?

    var id: String {
        (type ?? "") + "|" + (details?.path ?? "")
            + "|" + String(details?.startLine ?? 0)
            + "|" + (details?.commitSha ?? "")
    }

    struct Details: Codable, Hashable {
        let path: String?
        let startLine: Int?
        let endLine: Int?
        let commitSha: String?
        let issueTitleUrl: URL?
        let issueBodyUrl: URL?
        let issueCommentUrl: URL?
        let discussionTitleUrl: URL?
        let discussionBodyUrl: URL?
        let discussionCommentUrl: URL?
        let pullRequestTitleUrl: URL?
        let pullRequestBodyUrl: URL?
        let pullRequestCommentUrl: URL?
        let pullRequestReviewUrl: URL?
        let pullRequestReviewCommentUrl: URL?

        enum CodingKeys: String, CodingKey {
            case path
            case startLine = "start_line"
            case endLine = "end_line"
            case commitSha = "commit_sha"
            case issueTitleUrl = "issue_title_url"
            case issueBodyUrl = "issue_body_url"
            case issueCommentUrl = "issue_comment_url"
            case discussionTitleUrl = "discussion_title_url"
            case discussionBodyUrl = "discussion_body_url"
            case discussionCommentUrl = "discussion_comment_url"
            case pullRequestTitleUrl = "pull_request_title_url"
            case pullRequestBodyUrl = "pull_request_body_url"
            case pullRequestCommentUrl = "pull_request_comment_url"
            case pullRequestReviewUrl = "pull_request_review_url"
            case pullRequestReviewCommentUrl = "pull_request_review_comment_url"
        }

        /// 这个位置能点开的网页链接（按类型取第一个有的），没有返回 nil。
        var webURL: URL? {
            let candidates: [URL?] = [
                issueTitleUrl, issueBodyUrl, issueCommentUrl,
                discussionTitleUrl, discussionBodyUrl, discussionCommentUrl,
                pullRequestTitleUrl, pullRequestBodyUrl, pullRequestCommentUrl,
                pullRequestReviewUrl, pullRequestReviewCommentUrl,
            ]
            for candidate in candidates {
                if let candidate { return candidate }
            }
            return nil
        }

        var displayText: String? {
            guard let path, !path.isEmpty else { return nil }
            guard let startLine else { return path }
            if let endLine, endLine > startLine {
                return "\(path):\(startLine)-\(endLine)"
            }
            return "\(path):\(startLine)"
        }
    }
}

// MARK: - 纯逻辑

enum ScanAlertLogic {
    /// 未关闭排前，同组严重度高在前，再按创建时间倒序
    static func sortedCodeAlerts(
        _ alerts: [CodeScanningAlert]) -> [CodeScanningAlert] {
        alerts.sorted {
            if $0.isOpen != $1.isOpen { return $0.isOpen }
            let rankA = SecurityLogic.severityRank($0.displaySeverity)
            let rankB = SecurityLogic.severityRank($1.displaySeverity)
            if rankA != rankB { return rankA > rankB }
            return ($0.createdAt ?? .distantPast)
                > ($1.createdAt ?? .distantPast)
        }
    }

    static func openCodeCount(_ alerts: [CodeScanningAlert]) -> Int {
        alerts.filter(\.isOpen).count
    }

    /// 未关闭里 critical+high 的数量
    static func urgentCodeCount(_ alerts: [CodeScanningAlert]) -> Int {
        alerts.filter {
            $0.isOpen
                && SecurityLogic.severityRank($0.displaySeverity) >= 3
        }.count
    }

    /// 未关闭排前；未关闭里「仍有效/已公开泄露」的最靠前，再按时间倒序
    static func sortedSecretAlerts(
        _ alerts: [SecretScanningAlert]) -> [SecretScanningAlert] {
        func urgency(_ alert: SecretScanningAlert) -> Int {
            guard alert.isOpen else { return 0 }
            var score = 0
            if alert.validity == "active" { score += 2 }
            if alert.publiclyLeaked == true { score += 1 }
            return score
        }
        return alerts.sorted {
            if $0.isOpen != $1.isOpen { return $0.isOpen }
            let a = urgency($0), b = urgency($1)
            if a != b { return a > b }
            return ($0.createdAt ?? .distantPast)
                > ($1.createdAt ?? .distantPast)
        }
    }

    static func openSecretCount(_ alerts: [SecretScanningAlert]) -> Int {
        alerts.filter(\.isOpen).count
    }

    /// 未关闭且 GitHub 验证仍有效的数量（最该立刻轮换的）
    static func activeSecretCount(
        _ alerts: [SecretScanningAlert]) -> Int {
        alerts.filter { $0.isOpen && $0.validity == "active" }.count
    }

    /// 代码扫描忽略原因的人话 key，未知返回 nil 界面原样显示
    static func dismissedReasonKey(_ reason: String?) -> String? {
        switch reason?.lowercased() {
        case "false positive": return "误报"
        case "won't fix": return "不打算修复"
        case "used in tests": return "测试中使用"
        default: return nil
        }
    }

    /// 秘密扫描处置方式的人话 key，未知返回 nil 界面原样显示
    static func resolutionKey(_ resolution: String?) -> String? {
        switch resolution?.lowercased() {
        case "false_positive": return "误报"
        case "wont_fix": return "不打算修复"
        case "revoked": return "已吊销"
        case "used_in_tests": return "测试中使用"
        default: return nil
        }
    }

    /// 秘密有效性的人话 key，未知/缺失返回 nil
    static func validityKey(_ validity: String?) -> String? {
        switch validity?.lowercased() {
        case "active": return "仍有效"
        case "inactive": return "已失效"
        case "unknown": return "有效性未知"
        default: return nil
        }
    }

    /// 秘密出现位置类型的人话 key，未知返回 nil 界面原样显示
    static func locationTypeKey(_ type: String?) -> String? {
        switch type?.lowercased() {
        case "commit": return "提交"
        case "issue_title": return "Issue 标题"
        case "issue_body": return "Issue 正文"
        case "issue_comment": return "Issue 评论"
        case "discussion_title": return "讨论标题"
        case "discussion_body": return "讨论正文"
        case "discussion_comment": return "讨论评论"
        case "pull_request_title": return "PR 标题"
        case "pull_request_body": return "PR 正文"
        case "pull_request_comment": return "PR 评论"
        case "pull_request_review": return "PR 审查"
        case "pull_request_review_comment": return "PR 行内评论"
        default: return nil
        }
    }
}
