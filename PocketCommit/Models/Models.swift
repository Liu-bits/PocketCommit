import Foundation

extension Error {
    /// 任务被取消（切分支/切筛选/离开页面时 .task(id:) 自动取消）不是失败，
    /// 界面 catch 到它不该刷错误提示。
    var isCancellationError: Bool {
        if self is CancellationError { return true }
        let ns = self as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }
}

struct GitHubUser: Codable, Identifiable, Hashable {
    let id: Int
    let login: String
    let name: String?
    let avatarUrl: URL?
    let htmlUrl: URL?
    let bio: String?
    let company: String?
    let location: String?
    let blog: String?
    let followers: Int?
    let following: Int?
    let publicRepos: Int?
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, login, name, bio, company, location, blog, followers, following
        case avatarUrl = "avatar_url"
        case htmlUrl = "html_url"
        case publicRepos = "public_repos"
        case createdAt = "created_at"
    }
}

struct Repository: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let fullName: String
    let owner: Owner
    let isPrivate: Bool
    let description: String?
    let language: String?
    let stargazersCount: Int
    let forksCount: Int?
    let defaultBranch: String
    let updatedAt: Date
    let htmlUrl: URL?
    let homepage: String?
    let topics: [String]?
    let archived: Bool?
    let isFork: Bool?
    let isTemplate: Bool?
    /// 仓库创建时间；Fork 列表靠它显示 Fork 时间，缺失就不显示。
    var createdAt: Date? = nil
    /// 仓库合并设置（单仓库接口才带，列表接口可能缺失，缺失不猜）。
    var allowAutoMerge: Bool? = nil
    var deleteBranchOnMerge: Bool? = nil
    /// Fork 的上游仓库（单仓库接口才带 parent/source，列表接口缺失）。
    /// parent 是直接上游，source 是网络源头；同步用 parent。
    var parent: ParentRepo? = nil
    var source: ParentRepo? = nil
    /// 仓库许可证摘要（GitHub 识别到 LICENSE 时带，缺失不猜）。
    var license: RepoLicenseSummary? = nil
    /// Watch 这个仓库的人数（单仓库接口才带 subscribers_count，
    /// 列表接口的 watchers_count 其实是星标数别名，不用它冒充）。
    var subscribersCount: Int? = nil
    /// GitHub 报告的仓库大小（KB，含历史）；缺失不猜。
    var sizeKB: Int? = nil

    struct ParentRepo: Codable, Hashable {
        let fullName: String
        let defaultBranch: String?
        let htmlUrl: URL?
        let owner: Owner?
        enum CodingKeys: String, CodingKey {
            case owner
            case fullName = "full_name"
            case defaultBranch = "default_branch"
            case htmlUrl = "html_url"
        }
        var ownerLogin: String? {
            owner?.login ?? fullName.split(separator: "/").first.map(String.init)
        }
    }

    struct Owner: Codable, Hashable {
        let login: String
        let avatarUrl: URL?
        enum CodingKeys: String, CodingKey {
            case login
            case avatarUrl = "avatar_url"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, owner, description, language
        case fullName = "full_name"
        case isPrivate = "private"
        case stargazersCount = "stargazers_count"
        case forksCount = "forks_count"
        case defaultBranch = "default_branch"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case homepage, topics, archived
        case isFork = "fork"
        case isTemplate = "is_template"
        case createdAt = "created_at"
        case allowAutoMerge = "allow_auto_merge"
        case deleteBranchOnMerge = "delete_branch_on_merge"
        case parent, source, license
        case subscribersCount = "subscribers_count"
        case sizeKB = "size"
    }

    var ownerLogin: String { owner.login }
}

struct Branch: Codable, Identifiable, Hashable {
    var id: String { name }
    let name: String
    let commit: CommitRef
    /// 分支列表接口带的保护标记；老数据/别的接口可能不带，缺失按未保护显示。
    let protected: Bool?
    struct CommitRef: Codable, Hashable { let sha: String }
    var isProtected: Bool { protected == true }
}

struct GitTreeResponse: Codable {
    let sha: String
    let tree: [TreeEntry]
    let truncated: Bool
}

struct TreeEntry: Codable, Identifiable, Hashable {
    var id: String { path }
    let path: String
    let type: String          // blob / tree / commit（子模块）
    let sha: String
    let size: Int?
    /// Git 模式：100644 普通 / 100755 可执行 / 120000 符号链接 /
    /// 040000 目录 / 160000 子模块。旧数据或本地拼的条目可能没有，
    /// 缺失如实报数不猜；带默认值，旧构造点不用改。
    /// 必须是 var：let 带默认值不进成员初始化器，
    /// 传 mode: 构造会编译失败（切片77 审计发现）。
    var mode: String? = nil
    var isDirectory: Bool { type == "tree" }
    var name: String { (path as NSString).lastPathComponent }
}

struct FileContentResponse: Codable {
    let name: String
    let path: String
    let sha: String
    let size: Int
    let content: String?      // base64，可能带换行
    let encoding: String?
    let downloadUrl: URL?

    enum CodingKeys: String, CodingKey {
        case name, path, sha, size, content, encoding
        case downloadUrl = "download_url"
    }

    var decodedData: Data? {
        guard let content else { return nil }
        let cleaned = content.replacingOccurrences(of: "\n", with: "")
        return Data(base64Encoded: cleaned)
    }
    var decodedText: String? {
        guard let data = decodedData else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

struct GitRef: Codable {
    let ref: String
    let object: Object
    struct Object: Codable { let sha: String; let type: String }
}

struct GitCommitObject: Codable {
    let sha: String
    let tree: TreeRef
    struct TreeRef: Codable { let sha: String }
}

struct CreatedBlob: Codable { let sha: String }
struct CreatedTree: Codable { let sha: String }
struct CreatedCommit: Codable { let sha: String; let htmlUrl: URL?
    enum CodingKeys: String, CodingKey { case sha; case htmlUrl = "html_url" }
}

// MARK: - Actions

struct WorkflowsResponse: Codable { let totalCount: Int; let workflows: [Workflow]
    enum CodingKeys: String, CodingKey { case workflows; case totalCount = "total_count" }
}

struct Workflow: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let path: String
    let state: String
}

struct WorkflowRunsResponse: Codable { let totalCount: Int; let workflowRuns: [WorkflowRun]
    enum CodingKeys: String, CodingKey { case totalCount = "total_count"; case workflowRuns = "workflow_runs" }
}

struct WorkflowRun: Codable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let displayTitle: String
    let runNumber: Int
    let event: String
    let status: String            // queued / in_progress / completed
    let conclusion: String?       // success / failure / cancelled / ...
    let headBranch: String?
    let headSha: String
    let workflowId: Int
    let createdAt: Date
    let updatedAt: Date
    let htmlUrl: URL?

    enum CodingKeys: String, CodingKey {
        case id, name, event, status, conclusion
        case displayTitle = "display_title"
        case runNumber = "run_number"
        case headBranch = "head_branch"
        case headSha = "head_sha"
        case workflowId = "workflow_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
    }

    var isRunning: Bool { status != "completed" }
    var statusText: String {
        switch (status, conclusion) {
        case ("completed", "success"): return NSLocalizedString("成功", comment: "")
        case ("completed", "failure"): return NSLocalizedString("失败", comment: "")
        case ("completed", "cancelled"): return NSLocalizedString("已取消", comment: "")
        case ("completed", let c?): return c
        case ("in_progress", _): return NSLocalizedString("运行中", comment: "")
        case ("queued", _): return NSLocalizedString("排队中", comment: "")
        default: return status
        }
    }
}

struct JobsResponse: Codable { let totalCount: Int; let jobs: [WorkflowJob]
    enum CodingKeys: String, CodingKey { case jobs; case totalCount = "total_count" }
}

struct WorkflowJob: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let status: String
    let conclusion: String?
    let steps: [JobStep]?
    var startedAt: Date? = nil
    var completedAt: Date? = nil
    var runnerName: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, steps
        case startedAt = "started_at"
        case completedAt = "completed_at"
        case runnerName = "runner_name"
    }
}

struct JobStep: Codable, Identifiable, Hashable {
    var id: Int { number }
    let name: String
    let status: String
    let conclusion: String?
    let number: Int
    var startedAt: Date? = nil
    var completedAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case name, status, conclusion, number
        case startedAt = "started_at"
        case completedAt = "completed_at"
    }
}

struct ArtifactsResponse: Codable { let totalCount: Int; let artifacts: [Artifact]
    enum CodingKeys: String, CodingKey { case artifacts; case totalCount = "total_count" }
}

struct Artifact: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let sizeInBytes: Int
    let expired: Bool
    let createdAt: Date
    enum CodingKeys: String, CodingKey {
        case id, name, expired
        case sizeInBytes = "size_in_bytes"
        case createdAt = "created_at"
    }
}

struct Release: Codable, Identifiable, Hashable {
    let id: Int
    let tagName: String
    let name: String?
    let draft: Bool
    let prerelease: Bool
    let publishedAt: Date?
    let body: String?
    let targetCommitish: String?
    let assets: [ReleaseAsset]
    enum CodingKeys: String, CodingKey {
        case id, name, draft, prerelease, assets
        case tagName = "tag_name"
        case publishedAt = "published_at"
        case body
        case targetCommitish = "target_commitish"
    }
}

struct ReleaseAsset: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let size: Int
    let downloadCount: Int
    let updatedAt: Date
    enum CodingKeys: String, CodingKey {
        case id, name, size
        case downloadCount = "download_count"
        case updatedAt = "updated_at"
    }
}

/// workflow_dispatch 的一个输入参数（从 workflow YAML 解析）
struct DispatchInput: Identifiable, Hashable {
    var id: String { name }
    let name: String
    var description: String = ""
    var required: Bool = false
    var defaultValue: String = ""
    var type: String = "string"       // string / boolean / choice / number
    var options: [String] = []
}

// MARK: - 提交历史

struct CommitSummary: Codable, Identifiable, Hashable {
    let sha: String
    let commit: Inner
    let author: GitHubUser?
    let htmlUrl: URL?

    struct Inner: Codable, Hashable {
        let message: String
        let author: Person?
        let committer: Person?
        let verification: Verification?
    }
    /// GitHub 提交签名验证（commit.verification）
    struct Verification: Codable, Hashable {
        let verified: Bool
        let reason: String
        let signature: String?
        let payload: String?
        let verifiedAt: Date?
        enum CodingKeys: String, CodingKey {
            case verified, reason, signature, payload
            case verifiedAt = "verified_at"
        }
        /// 徽章文案：已验证 / 未签名 / 签名无效等
        var label: String {
            if verified { return NSLocalizedString("签名已验证", comment: "") }
            switch reason {
            case "unsigned": return NSLocalizedString("未签名", comment: "")
            case "bad_email": return NSLocalizedString("签名邮箱不匹配", comment: "")
            case "unknown_key": return NSLocalizedString("签名密钥未知", comment: "")
            case "expired_key": return NSLocalizedString("签名密钥已过期", comment: "")
            case "revoked_key": return NSLocalizedString("签名密钥已吊销", comment: "")
            default: return NSLocalizedString("签名未验证", comment: "")
            }
        }
    }
    struct Person: Codable, Hashable {
        let name: String?
        let email: String?
        let date: Date?
    }

    enum CodingKeys: String, CodingKey {
        case sha, commit, author
        case htmlUrl = "html_url"
    }

    var id: String { sha }
    var shortSHA: String { String(sha.prefix(7)) }
    var title: String {
        commit.message.components(separatedBy: "\n").first ?? commit.message
    }
    var body: String {
        let parts = commit.message.components(separatedBy: "\n")
        guard parts.count > 1 else { return "" }
        return parts.dropFirst().joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var authorName: String {
        author?.login ?? commit.author?.name
            ?? NSLocalizedString("未知作者", comment: "")
    }
    var date: Date? { commit.author?.date ?? commit.committer?.date }
}

struct CommitDetail: Codable {
    let sha: String
    let commit: CommitSummary.Inner
    let author: GitHubUser?
    let stats: Stats?
    let files: [CommitFileChange]?

    struct Stats: Codable {
        let additions: Int
        let deletions: Int
        let total: Int
    }
}

struct CommitFileChange: Codable, Identifiable, Hashable {
    let filename: String
    let status: String            // added / modified / removed / renamed / copied / changed
    let additions: Int
    let deletions: Int
    let changes: Int
    let previousFilename: String?
    let patch: String?

    enum CodingKeys: String, CodingKey {
        case filename, status, additions, deletions, changes, patch
        case previousFilename = "previous_filename"
    }

    var id: String { filename }
    var statusText: String {
        switch status {
        case "added": return NSLocalizedString("新增", comment: "")
        case "removed": return NSLocalizedString("删除", comment: "")
        case "renamed": return NSLocalizedString("改名", comment: "")
        case "copied": return NSLocalizedString("复制", comment: "")
        default: return NSLocalizedString("修改", comment: "")
        }
    }
}

// MARK: - Issues / Pull Requests

struct IssueLabel: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let color: String             // 6 位十六进制，不带 #
    let description: String?
    let isDefault: Bool?
    enum CodingKeys: String, CodingKey {
        case id, name, color, description
        case isDefault = "default"
    }
}

struct Issue: Codable, Identifiable, Hashable {
    let id: Int
    let number: Int
    let title: String
    let body: String?
    let state: String             // open / closed
    let labels: [IssueLabel]
    let user: GitHubUser?
    let comments: Int
    let createdAt: Date
    let updatedAt: Date
    let htmlUrl: URL?
    let pullRequest: PullRequestRef?
    let assignees: [GitHubUser]?
    let milestone: Milestone?
    let locked: Bool?
    let activeLockReason: String?

    struct PullRequestRef: Codable, Hashable { let url: URL? }

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, labels, user, comments
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case pullRequest = "pull_request"
        case assignees, milestone, locked
        case activeLockReason = "active_lock_reason"
    }

    var isPullRequest: Bool { pullRequest != nil }
    var isOpen: Bool { state == "open" }
    /// 锁定后只有有写权限的人能评论。字段缺失（旧缓存/搜索接口）按未锁定。
    var isLocked: Bool { locked == true }
    var lockReasonText: String? {
        LockReason(rawValue: activeLockReason ?? "")?.label
    }
}

struct IssueComment: Codable, Identifiable, Hashable {
    let id: Int
    let body: String
    let user: GitHubUser?
    let createdAt: Date
    let updatedAt: Date
    let htmlUrl: URL?

    enum CodingKeys: String, CodingKey {
        case id, body, user
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
    }
}

struct PullRequest: Codable, Identifiable, Hashable {
    let id: Int
    let number: Int
    let title: String
    let body: String?
    let state: String
    let draft: Bool?
    let user: GitHubUser?
    let head: Ref
    let base: Ref
    let createdAt: Date
    let updatedAt: Date
    let htmlUrl: URL?
    let labels: [IssueLabel]?
    let assignees: [GitHubUser]?
    let milestone: Milestone?
    let locked: Bool?
    let activeLockReason: String?
    /// GraphQL 节点 id，自动合并 mutation 靠它；老构造点缺失为 nil。
    var nodeId: String? = nil

    struct Ref: Codable, Hashable {
        let ref: String
        let sha: String
        let label: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, draft, user, head, base
        case labels, assignees, milestone, locked
        case activeLockReason = "active_lock_reason"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case nodeId = "node_id"
    }

    var isOpen: Bool { state == "open" }
    var isLocked: Bool { locked == true }
    var lockReasonText: String? {
        LockReason(rawValue: activeLockReason ?? "")?.label
    }
}


// MARK: - 通知

struct GitHubNotification: Codable, Identifiable, Hashable {
    let id: String
    let unread: Bool
    let reason: String
    let updatedAt: Date
    let subject: Subject
    let repository: Repository

    struct Subject: Codable, Hashable {
        let title: String
        let type: String            // Issue / PullRequest / Release / Commit ...
        let url: URL?
    }

    enum CodingKeys: String, CodingKey {
        case id, unread, reason, subject, repository
        case updatedAt = "updated_at"
    }

    var typeText: String {
        switch subject.type {
        case "Issue": return "Issue"
        case "PullRequest": return "Pull Request"
        case "Release": return "Release"
        case "Commit": return NSLocalizedString("提交", comment: "")
        case "Discussion": return NSLocalizedString("讨论", comment: "")
        default: return subject.type
        }
    }
    var iconName: String {
        switch subject.type {
        case "Issue": return "exclamationmark.circle.fill"
        case "PullRequest": return "arrow.triangle.pull"
        case "Release": return "shippingbox.fill"
        case "Commit": return "arrow.triangle.branch"
        default: return "bell.fill"
        }
    }

    /// 通知原因的人话（GitHub reason 字段），未知原因原样返回不吞掉
    var reasonText: String {
        switch reason {
        case "mention": return NSLocalizedString("提及我", comment: "")
        case "team_mention": return NSLocalizedString("提及我的团队", comment: "")
        case "assign": return NSLocalizedString("指派给我", comment: "")
        case "review_requested": return NSLocalizedString("请求我审查", comment: "")
        case "approval_requested": return NSLocalizedString("请求我批准", comment: "")
        case "author": return NSLocalizedString("我创建的", comment: "")
        case "comment": return NSLocalizedString("我参与的讨论", comment: "")
        case "subscribed": return NSLocalizedString("我订阅的仓库", comment: "")
        case "state_change": return NSLocalizedString("状态变化", comment: "")
        case "ci_activity": return NSLocalizedString("CI 动态", comment: "")
        case "invitation": return NSLocalizedString("邀请", comment: "")
        case "security_alert": return NSLocalizedString("安全警报", comment: "")
        case "manual": return NSLocalizedString("手动订阅", comment: "")
        default: return reason
        }
    }
}

/// 通知分类筛选（纯逻辑，可测）：按 GitHub reason 分组。
/// 提及含团队提及；其余原因只在「全部」里出现，不丢通知。
enum NotificationFilter: String, CaseIterable, Identifiable {
    case all
    case mention
    case assign
    case reviewRequested

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return NSLocalizedString("全部", comment: "")
        case .mention: return NSLocalizedString("提及", comment: "")
        case .assign: return NSLocalizedString("指派", comment: "")
        case .reviewRequested: return NSLocalizedString("审查请求", comment: "")
        }
    }

    func matches(reason: String) -> Bool {
        switch self {
        case .all: return true
        case .mention: return reason == "mention" || reason == "team_mention"
        case .assign: return reason == "assign"
        case .reviewRequested:
            return reason == "review_requested" || reason == "approval_requested"
        }
    }

    func apply(to notifications: [GitHubNotification]) -> [GitHubNotification] {
        notifications.filter { matches(reason: $0.reason) }
    }

    func count(in notifications: [GitHubNotification]) -> Int {
        notifications.reduce(0) { $0 + (matches(reason: $1.reason) ? 1 : 0) }
    }
}

// MARK: - 搜索

struct SearchRepositoriesResponse: Codable {
    let totalCount: Int
    let items: [Repository]
    enum CodingKeys: String, CodingKey {
        case items
        case totalCount = "total_count"
    }
}

struct CodeSearchResponse: Codable {
    let totalCount: Int
    let items: [CodeSearchItem]
    enum CodingKeys: String, CodingKey {
        case items
        case totalCount = "total_count"
    }
}

struct CodeSearchItem: Codable, Identifiable, Hashable {
    let name: String
    let path: String
    let sha: String
    let htmlUrl: URL?
    let repository: Repository
    let textMatches: [TextMatch]?

    struct TextMatch: Codable, Hashable {
        let fragment: String?
    }

    enum CodingKeys: String, CodingKey {
        case name, path, sha, repository
        case htmlUrl = "html_url"
        case textMatches = "text_matches"
    }

    var id: String { repository.fullName + "/" + path + "@" + sha }
    var fragment: String? { textMatches?.first?.fragment }
}

// MARK: - Actions 变量

struct ActionsVariable: Codable, Identifiable, Hashable {
    let name: String
    let value: String
    let createdAt: Date?
    let updatedAt: Date?
    var id: String { name }
    enum CodingKeys: String, CodingKey {
        case name, value
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct ActionsVariablesResponse: Codable {
    let totalCount: Int
    let variables: [ActionsVariable]
    enum CodingKeys: String, CodingKey {
        case variables
        case totalCount = "total_count"
    }
}

// MARK: - PR 合并

struct MergeResult: Codable {
    let sha: String?
    let merged: Bool
    let message: String
}

// MARK: - Blame（GraphQL）

struct BlameRange: Identifiable, Hashable {
    let startingLine: Int
    let endingLine: Int
    let commitOID: String
    let headline: String
    let authorName: String
    let date: Date?
    var id: String { "\(startingLine)-\(endingLine)-\(commitOID)" }
    var shortOID: String { String(commitOID.prefix(7)) }
}

// MARK: - 输入校验（纯逻辑，可测）

enum InputValidation {
    /// GitHub 仓库名：字母数字 . - _，不能以 . 开头结尾，不能是 . 或 ..
    static func isValidRepositoryName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 100,
              trimmed != ".", trimmed != "..",
              !trimmed.hasPrefix("."), !trimmed.hasSuffix(".git") else { return false }
        return trimmed.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    /// 分支名：不能含空格 ~ ^ : ? * [ \，不能以 / 或 . 开头结尾，不能有 ..
    static func isValidBranchName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 255,
              trimmed != "@", trimmed != "HEAD",
              !trimmed.hasPrefix("/"), !trimmed.hasSuffix("/"),
              !trimmed.hasPrefix("."), !trimmed.hasSuffix("."),
              !trimmed.hasSuffix(".lock"),
              !trimmed.contains(".."), !trimmed.contains("//"),
              !trimmed.contains("@{") else { return false }
        // 每一段都不能以 . 开头或以 .lock 结尾（git check-ref-format 规则）
        for component in trimmed.split(separator: "/") {
            if component.hasPrefix(".") || component.hasSuffix(".lock") {
                return false
            }
        }
        let forbidden: Set<Character> = [" ", "~", "^", ":", "?", "*", "[", "\\"]
        return trimmed.allSatisfy {
            !forbidden.contains($0) && !$0.isNewline
                && $0.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F }
        }
    }

    /// Actions 变量名：字母/数字/下划线，不能以数字或 GITHUB_ 开头
    static func isValidVariableName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 100, trimmed != "_",
              let first = trimmed.first, first.isASCII,
              first.isLetter || first == "_",
              !trimmed.uppercased().hasPrefix("GITHUB_") else { return false }
        return trimmed.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    /// Release tag：与分支名同一套 ref 规则
    static func isValidTagName(_ name: String) -> Bool {
        isValidBranchName(name)
    }

    /// 仓库主题标签：小写字母/数字/连字符，≤50，不能以连字符开头
    static func isValidTopic(_ topic: String) -> Bool {
        let t = topic.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 50,
              !t.hasPrefix("-"), !t.hasSuffix("-"), !t.contains("--") else { return false }
        return t.allSatisfy { $0.isASCII && (($0.isLetter && $0.isLowercase) || $0.isNumber || $0 == "-") }
    }

    /// 标签颜色：6 位十六进制，可带 #
    static func normalizedHexColor(_ raw: String) -> String? {
        var hex = raw.trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex.lowercased()
    }

    /// Issue/PR 标题：去空白后非空，≤256
    static func isValidTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && t.count <= 256
    }

    /// PR head/base 不能相同且都非空
    static func isValidPullRequestBranches(head: String, base: String) -> Bool {
        !head.isEmpty && !base.isEmpty && head != base
    }

    /// 切换默认分支：目标必须在分支列表里、且和当前默认不同
    static func canSwitchDefaultBranch(current: String, target: String,
                                       available: [String]) -> Bool {
        !target.isEmpty && target != current && available.contains(target)
    }

    /// 仓库内文件路径：相对路径，段不能为空、不能是 . 或 ..，不能以 / 结尾。
    /// 新建/改名/复制的目标路径都走这里，避免把 ../ 或 a//b 塞进提交。
    static func isValidRepoFilePath(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 1024,
              !t.hasPrefix("/"), !t.hasSuffix("/"),
              !t.contains("\\") else { return false }
        return t.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// Actions 密钥名：与变量名同一套规则（字母/数字/下划线，
    /// 不能以数字或 GITHUB_ 开头），GitHub 文档对 secret 名的要求一致
    static func isValidSecretName(_ name: String) -> Bool {
        isValidVariableName(name)
    }

    /// Gist 文件名：非空、不含路径分隔符
    static func isValidGistFilename(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t.count <= 255 && !t.contains("/") && !t.contains("\\")
    }
}


// MARK: - Gist / 里程碑

struct Gist: Codable, Identifiable, Hashable {
    let id: String
    let description: String?
    let isPublic: Bool
    let files: [String: GistFile]
    let owner: GitHubUser?
    let htmlUrl: URL?
    let createdAt: Date
    let updatedAt: Date
    let comments: Int?

    enum CodingKeys: String, CodingKey {
        case id, description, files, owner, comments
        case isPublic = "public"
        case htmlUrl = "html_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
    var sortedFiles: [GistFile] { files.values.sorted { $0.filename < $1.filename } }
    var title: String {
        if let d = description, !d.isEmpty { return d }
        return sortedFiles.first?.filename ?? id
    }
}

struct GistFile: Codable, Identifiable, Hashable {
    var id: String { filename }
    let filename: String
    let language: String?
    let size: Int?
    let content: String?          // 列表接口不带，详情带
    let truncated: Bool?
}

struct Milestone: Codable, Identifiable, Hashable {
    let id: Int
    let number: Int
    let title: String
    let description: String?
    let state: String             // open / closed
    let openIssues: Int
    let closedIssues: Int
    let dueOn: Date?
    let htmlUrl: URL?

    enum CodingKeys: String, CodingKey {
        case id, number, title, description, state
        case openIssues = "open_issues"
        case closedIssues = "closed_issues"
        case dueOn = "due_on"
        case htmlUrl = "html_url"
    }
    var isOpen: Bool { state == "open" }
    var progress: Double {
        let total = openIssues + closedIssues
        return total == 0 ? 0 : Double(closedIssues) / Double(total)
    }
}

// MARK: - PR 审查

/// POST /pulls/{n}/reviews 的 event 取值。
enum ReviewEvent: String, CaseIterable, Identifiable {
    case approve = "APPROVE"
    case requestChanges = "REQUEST_CHANGES"
    case comment = "COMMENT"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .approve: return NSLocalizedString("批准", comment: "")
        case .requestChanges: return NSLocalizedString("请求修改", comment: "")
        case .comment: return NSLocalizedString("仅评论", comment: "")
        }
    }
    /// GitHub 要求 REQUEST_CHANGES / COMMENT 必须带正文，APPROVE 可空。
    var requiresBody: Bool { self != .approve }
}

struct PullRequestReview: Codable, Identifiable, Hashable {
    let id: Int
    let user: GitHubUser?
    let body: String?
    let state: String             // APPROVED / CHANGES_REQUESTED / COMMENTED / DISMISSED / PENDING
    let submittedAt: Date?
    let htmlUrl: URL?
    let commitId: String?

    enum CodingKeys: String, CodingKey {
        case id, user, body, state
        case submittedAt = "submitted_at"
        case htmlUrl = "html_url"
        case commitId = "commit_id"
    }

    var stateText: String {
        switch state {
        case "APPROVED": return NSLocalizedString("已批准", comment: "")
        case "CHANGES_REQUESTED": return NSLocalizedString("请求修改", comment: "")
        case "COMMENTED": return NSLocalizedString("已评论", comment: "")
        case "DISMISSED": return NSLocalizedString("已撤销", comment: "")
        case "PENDING": return NSLocalizedString("待提交", comment: "")
        default: return state
        }
    }
}

// MARK: - Actions Secrets（只列名与时间，值永不回读）

struct ActionsSecret: Codable, Identifiable, Hashable {
    let name: String
    let createdAt: Date?
    let updatedAt: Date?
    var id: String { name }
    enum CodingKeys: String, CodingKey {
        case name
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct ActionsSecretsResponse: Codable {
    let totalCount: Int
    let secrets: [ActionsSecret]
    enum CodingKeys: String, CodingKey {
        case secrets
        case totalCount = "total_count"
    }
}

/// GET /repos/{}/actions/secrets/public-key 的返回：新建/更新密钥前
/// 先取它，用 key（base64 的 32 字节 X25519 公钥）做 sealed box 加密，
/// 上传时带上 keyId 让 GitHub 知道用的是哪把公钥。
struct SecretPublicKey: Codable, Hashable {
    let keyId: String
    let key: String
    enum CodingKeys: String, CodingKey {
        case key
        case keyId = "key_id"
    }
    var keyData: Data? { Data(base64Encoded: key) }
}

// MARK: - 协作者 / 贡献者 / 流量（洞察）

struct Collaborator: Codable, Identifiable, Hashable {
    let id: Int
    let login: String
    let avatarUrl: URL?
    let htmlUrl: URL?
    let permissions: Permissions?
    let roleName: String?

    struct Permissions: Codable, Hashable {
        let pull: Bool?
        let triage: Bool?
        let push: Bool?
        let maintain: Bool?
        let admin: Bool?
    }

    enum CodingKeys: String, CodingKey {
        case id, login, permissions
        case avatarUrl = "avatar_url"
        case htmlUrl = "html_url"
        case roleName = "role_name"
    }

    /// 最高权限档位文案，优先用 role_name 兜底。
    var permissionText: String {
        if permissions?.admin == true { return NSLocalizedString("管理员", comment: "") }
        if permissions?.maintain == true { return NSLocalizedString("维护者", comment: "") }
        if permissions?.push == true { return NSLocalizedString("可推送", comment: "") }
        if permissions?.triage == true { return NSLocalizedString("可分诊", comment: "") }
        if permissions?.pull == true { return NSLocalizedString("只读", comment: "") }
        return roleName ?? NSLocalizedString("只读", comment: "")
    }
}

struct Contributor: Codable, Identifiable, Hashable {
    let login: String?
    let avatarUrl: URL?
    let htmlUrl: URL?
    let contributions: Int
    let type: String?
    let name: String?             // 匿名贡献者才有
    let email: String?

    enum CodingKeys: String, CodingKey {
        case login, contributions, type, name, email
        case avatarUrl = "avatar_url"
        case htmlUrl = "html_url"
    }

    var id: String { login ?? email ?? name.map { "anon-\($0)-\(contributions)" } ?? "anon-\(contributions)" }
    var displayName: String {
        login ?? name ?? NSLocalizedString("匿名贡献者", comment: "")
    }
}

struct TrafficDay: Codable, Identifiable, Hashable {
    let timestamp: Date
    let count: Int
    let uniques: Int
    var id: Date { timestamp }
}

struct TrafficViews: Codable, Hashable {
    let count: Int
    let uniques: Int
    let views: [TrafficDay]
}

struct TrafficClones: Codable, Hashable {
    let count: Int
    let uniques: Int
    let clones: [TrafficDay]
}

// MARK: - 最近文件（本地持久化）

struct RecentFile: Codable, Identifiable, Hashable {
    let repoFullName: String
    let branch: String
    let path: String
    var openedAt: Date = Date()

    var id: String { repoFullName + "|" + branch + "|" + path }
    var fileName: String { (path as NSString).lastPathComponent }
}

/// 纯逻辑：去重、置顶、截断，方便单测。
enum RecentFilesLogic {
    static let limit = 30

    static func recording(_ item: RecentFile, into list: [RecentFile],
                          limit: Int = limit) -> [RecentFile] {
        var result = list.filter { $0.id != item.id }
        result.insert(item, at: 0)
        return Array(result.prefix(max(limit, 0)))
    }

    static func removing(id: String, from list: [RecentFile]) -> [RecentFile] {
        list.filter { $0.id != id }
    }

    static func filtered(_ list: [RecentFile], repoFullName: String,
                         branch: String) -> [RecentFile] {
        list.filter { $0.repoFullName == repoFullName && $0.branch == branch }
    }
}

@MainActor
final class RecentFilesStore: ObservableObject {
    static let shared = RecentFilesStore()
    @Published private(set) var items: [RecentFile] = []

    private let defaults: UserDefaults
    private let key = "recentFiles.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([RecentFile].self, from: data) {
            items = decoded
        }
    }

    func record(repoFullName: String, branch: String, path: String) {
        items = RecentFilesLogic.recording(
            RecentFile(repoFullName: repoFullName, branch: branch, path: path),
            into: items)
        save()
    }

    func remove(_ item: RecentFile) {
        items = RecentFilesLogic.removing(id: item.id, from: items)
        save()
    }

    func clear(repoFullName: String, branch: String) {
        items.removeAll { $0.repoFullName == repoFullName && $0.branch == branch }
        save()
    }

    /// 清空全部最近文件（缓存清理页用）。
    func clearAll() {
        items = []
        save()
    }

    func items(repoFullName: String, branch: String) -> [RecentFile] {
        RecentFilesLogic.filtered(items, repoFullName: repoFullName, branch: branch)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - 最近访问仓库（置顶，纯逻辑可测）

struct RecentRepo: Codable, Identifiable, Hashable {
    let fullName: String
    var visitedAt: Date = Date()
    var id: String { fullName }
}

enum RecentReposLogic {
    static let limit = 20

    /// 记录一次访问：同名去重并置顶，超出上限截断
    static func recording(_ fullName: String, into list: [RecentRepo],
                          limit: Int = limit, now: Date = Date()) -> [RecentRepo] {
        var result = list.filter { $0.fullName != fullName }
        result.insert(RecentRepo(fullName: fullName, visitedAt: now), at: 0)
        return Array(result.prefix(max(limit, 0)))
    }

    static func removing(fullName: String, from list: [RecentRepo]) -> [RecentRepo] {
        list.filter { $0.fullName != fullName }
    }

    /// 把仓库列表拆成「最近访问（按访问序，最多 displayLimit 个）」和「其余」，
    /// 最近记录里已不在列表中的仓库（删了/没权限了）直接跳过不占位。
    static func partition(repos: [Repository], recents: [RecentRepo],
                          displayLimit: Int = 8)
        -> (recent: [Repository], rest: [Repository]) {
        let byName = Dictionary(repos.map { ($0.fullName, $0) },
                                uniquingKeysWith: { first, _ in first })
        var recent: [Repository] = []
        var seen: Set<String> = []
        for entry in recents {
            guard recent.count < displayLimit,
                  let repo = byName[entry.fullName],
                  !seen.contains(entry.fullName) else { continue }
            recent.append(repo)
            seen.insert(entry.fullName)
        }
        return (recent, repos.filter { !seen.contains($0.fullName) })
    }
}

@MainActor
final class RecentReposStore: ObservableObject {
    static let shared = RecentReposStore()
    @Published private(set) var items: [RecentRepo] = []

    private let defaults: UserDefaults
    private let key = "recentRepos.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([RecentRepo].self, from: data) {
            items = decoded
        }
    }

    func record(fullName: String) {
        // 同一个仓库重复进入只刷新时间，不重复触发列表重排以外的副作用
        items = RecentReposLogic.recording(fullName, into: items)
        save()
    }

    func remove(fullName: String) {
        items = RecentReposLogic.removing(fullName: fullName, from: items)
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - 编辑器统计（纯逻辑，可测）

enum EditorStats {
    /// 行数：空文本 0 行；"a\n" 是 1 行（末尾换行不另起一行）；
    /// "a\n\n" 是 2 行。与编辑器行号的直觉一致。
    static func lineCount(of text: String) -> Int {
        if text.isEmpty { return 0 }
        var lines = 1
        for character in text where character == "\n" { lines += 1 }
        if text.hasSuffix("\n") { lines -= 1 }
        return lines
    }

    static func characterCount(of text: String) -> Int { text.count }

    static func byteCount(of text: String) -> Int { text.utf8.count }
}

// MARK: - 编辑器多标签页（纯逻辑，可测）

struct EditorTabsState: Equatable {
    private(set) var paths: [String] = []
    private(set) var selected: String?

    init(initialPath: String) {
        paths = [initialPath]
        selected = initialPath
    }

    /// 打开：已开则只切换，不重复加标签。
    mutating func open(_ path: String) {
        if !paths.contains(path) { paths.append(path) }
        selected = path
    }

    mutating func select(_ path: String) {
        guard paths.contains(path) else { return }
        selected = path
    }

    /// 关闭：关的是当前标签时选相邻（优先右侧，其次左侧）；关完为空返回 true 表示应退出编辑器。
    @discardableResult
    mutating func close(_ path: String) -> Bool {
        guard let idx = paths.firstIndex(of: path) else { return paths.isEmpty }
        paths.remove(at: idx)
        if selected == path {
            if idx < paths.count {
                selected = paths[idx]
            } else {
                selected = paths.last
            }
        }
        return paths.isEmpty
    }
}


// MARK: - 语言占比（纯逻辑，可测）

struct LanguageSlice: Identifiable, Hashable {
    let name: String
    let bytes: Int
    let fraction: Double          // 0...1
    var id: String { name }
    var percentText: String {
        let clamped = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        let pct = clamped * 100
        return pct >= 0.1 ? String(format: "%.1f%%", pct) : "<0.1%"
    }
    /// GitHub Linguist 常用语言色，未知语言退回灰色系轮换由界面处理。
    var colorHex: String {
        switch name {
        case "Swift": return "F05138"
        case "Kotlin": return "A97BFF"
        case "Java": return "B07219"
        case "C": return "555555"
        case "C++": return "F34B7D"
        case "C#": return "178600"
        case "Python": return "3572A5"
        case "JavaScript": return "F1E05A"
        case "TypeScript": return "3178C6"
        case "Go": return "00ADD8"
        case "Rust": return "DEA584"
        case "PHP": return "4F5D95"
        case "Ruby": return "701516"
        case "HTML": return "E34C26"
        case "CSS": return "663399"
        case "Vue": return "41B883"
        case "Dart": return "00B4AB"
        case "Shell": return "89E051"
        case "Objective-C": return "438EFF"
        case "Scala": return "C22D40"
        case "Haskell": return "5E5086"
        case "Lua": return "000080"
        case "Perl": return "0298C3"
        case "R": return "198CE7"
        default: return "8B949E"
        }
    }
}

enum LanguageStats {
    /// GET /repos/{owner}/{repo}/languages 返回 {语言: 字节数}，转成按字节降序的占比切片。
    static func slices(from bytesByLanguage: [String: Int]) -> [LanguageSlice] {
        let positive = bytesByLanguage.filter { $0.value > 0 }
        let total = positive.values.reduce(0, +)
        guard total > 0 else { return [] }
        return positive
            .sorted { $0.value > $1.value }
            .map { LanguageSlice(name: $0.key, bytes: $0.value,
                                 fraction: Double($0.value) / Double(total)) }
    }

    /// 语言占比条每段宽度：扣掉段间间距再按比例分，总宽不超容器；
    /// 极小占比也至少留 2pt 可见，但不靠溢出换可见。
    static func barWidths(fractions: [Double], totalWidth: Double,
                          spacing: Double) -> [Double] {
        guard !fractions.isEmpty, totalWidth > 0 else {
            return fractions.map { _ in 0 }
        }
        let gaps = spacing * Double(max(fractions.count - 1, 0))
        let available = max(totalWidth - gaps, 0)
        let clean = fractions.map { $0.isFinite ? max($0, 0) : 0 }
        let sum = clean.reduce(0, +)
        guard sum > 0 else { return fractions.map { _ in 0 } }
        var widths = clean.map { max(2, available * $0 / sum) }
        let overflow = widths.reduce(0, +) - available
        if overflow > 0, let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[widest] = max(2, widths[widest] - overflow)
        }
        return widths
    }
}

// MARK: - Watch 订阅

/// GET/PUT /repos/{owner}/{repo}/subscription 的返回。
/// subscribed=true 表示 Watch 中；ignored=true 表示已忽略该仓库通知。
struct WatchSubscription: Codable, Hashable {
    let subscribed: Bool
    let ignored: Bool
    let reason: String?
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case subscribed, ignored, reason
        case createdAt = "created_at"
    }

    var isWatching: Bool { subscribed && !ignored }
}

// MARK: - 日志搜索（纯逻辑，可测）

enum LogSearch {
    /// 含关键词的行下标（大小写不敏感）；空关键词返回全部。
    static func matchingLineIndexes(lines: [String], query: String) -> [Int] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(lines.indices) }
        return lines.enumerated()
            .filter { $0.element.localizedCaseInsensitiveContains(q) }
            .map(\.offset)
    }

    /// 一行内所有命中区间（大小写不敏感，不重叠），供高亮渲染。
    static func highlightRanges(in line: String, query: String) -> [Range<String.Index>] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !line.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        var start = line.startIndex
        while start < line.endIndex,
              let found = line.range(of: q, options: [.caseInsensitive],
                                     range: start..<line.endIndex) {
            ranges.append(found)
            start = found.upperBound
        }
        return ranges
    }

    /// 命中总数（所有行命中区间之和）。
    static func matchCount(lines: [String], query: String) -> Int {
        lines.reduce(0) { $0 + highlightRanges(in: $1, query: query).count }
    }
}

// MARK: - 组织

/// GET /user/orgs 与 GET /orgs/{org}。列表接口只有部分字段，详情更全，全部可选。
struct Organization: Codable, Identifiable, Hashable {
    let id: Int
    let login: String
    let name: String?
    let avatarUrl: URL?
    let htmlUrl: URL?
    let description: String?
    let blog: String?
    let location: String?
    let email: String?
    let publicRepos: Int?
    let followers: Int?
    let following: Int?
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, login, name, description, blog, location, email, followers, following
        case avatarUrl = "avatar_url"
        case htmlUrl = "html_url"
        case publicRepos = "public_repos"
        case createdAt = "created_at"
    }

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return login
    }
}

// MARK: - Actions 环境（environments）

/// GET /repos/{owner}/{repo}/environments 的单项。
struct ActionsEnvironment: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let htmlUrl: URL?
    let createdAt: Date?
    let updatedAt: Date?
    let protectionRules: [ProtectionRule]?
    let deploymentBranchPolicy: DeploymentBranchPolicy?

    struct ProtectionRule: Codable, Hashable {
        let id: Int?
        let type: String?   // required_reviewers / wait_timer / branch_policy
    }

    struct DeploymentBranchPolicy: Codable, Hashable {
        let protectedBranches: Bool?
        let customBranchPolicies: Bool?
        enum CodingKeys: String, CodingKey {
            case protectedBranches = "protected_branches"
            case customBranchPolicies = "custom_branch_policies"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case htmlUrl = "html_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case protectionRules = "protection_rules"
        case deploymentBranchPolicy = "deployment_branch_policy"
    }

    /// 是否配了部署保护（审查人/等待时间/分支策略），界面徽章用。
    var hasProtection: Bool {
        if let protectionRules, !protectionRules.isEmpty { return true }
        return deploymentBranchPolicy != nil
    }
}

struct ActionsEnvironmentsResponse: Codable {
    let totalCount: Int
    let environments: [ActionsEnvironment]
    enum CodingKeys: String, CodingKey {
        case environments
        case totalCount = "total_count"
    }
}

// MARK: - 全局搜索增强（用户 / Issue·PR / 跨仓库代码）

enum GlobalSearchScope: String, CaseIterable, Identifiable, Codable {
    case repositories, users, issues, code
    var id: String { rawValue }
}

/// GET /search/users
struct SearchUsersResponse: Codable {
    let totalCount: Int
    let items: [GitHubUser]
    enum CodingKeys: String, CodingKey {
        case items
        case totalCount = "total_count"
    }
}

/// GET /search/issues 的单项：没有 repository 对象，只有 repository_url，
/// 仓库全名要从 URL 里解析（见 RepositoryURLParser）。
struct GlobalIssueSearchItem: Codable, Identifiable, Hashable {
    let id: Int
    let number: Int
    let title: String
    let body: String?
    let state: String
    let labels: [IssueLabel]
    let user: GitHubUser?
    let comments: Int
    let createdAt: Date
    let updatedAt: Date
    let htmlUrl: URL?
    let pullRequest: Issue.PullRequestRef?
    let repositoryUrl: String
    let locked: Bool?
    let activeLockReason: String?

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, labels, user, comments, locked
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case pullRequest = "pull_request"
        case repositoryUrl = "repository_url"
        case activeLockReason = "active_lock_reason"
    }

    var isPullRequest: Bool { pullRequest != nil }
    var isOpen: Bool { state == "open" }
    var repoFullName: String? {
        RepositoryURLParser.fullName(fromRepositoryURL: repositoryUrl)
    }

    /// 转成 Issue 详情页要的模型（指派/里程碑搜索接口不回，置 nil）。
    var asIssue: Issue {
        Issue(id: id, number: number, title: title, body: body, state: state,
              labels: labels, user: user, comments: comments,
              createdAt: createdAt, updatedAt: updatedAt, htmlUrl: htmlUrl,
              pullRequest: pullRequest, assignees: nil, milestone: nil,
              locked: locked, activeLockReason: activeLockReason)
    }
}

struct SearchIssuesResponse: Codable {
    let totalCount: Int
    let items: [GlobalIssueSearchItem]
    enum CodingKeys: String, CodingKey {
        case items
        case totalCount = "total_count"
    }
}

enum RepositoryURLParser {
    /// "https://api.github.com/repos/owner/repo" -> "owner/repo"；解析不了返回 nil。
    static func fullName(fromRepositoryURL url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        guard let range = trimmed.range(of: "/repos/") else { return nil }
        let tail = trimmed[range.upperBound...]
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = tail.split(separator: "/")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return "\(parts[0])/\(parts[1])"
    }
}

// MARK: - 危险操作确认（纯逻辑，可测）

enum DangerZoneLogic {
    /// 删除仓库必须手输完整 owner/repo 且大小写一致（首尾空白忽略）。
    static func isDeleteConfirmed(input: String, fullName: String) -> Bool {
        input.trimmingCharacters(in: .whitespaces) == fullName
    }

    /// 转让目标：GitHub 用户名/组织名规则（字母数字连字符，不以连字符开头结尾，≤39）。
    static func isValidTransferOwner(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 39,
              !t.hasPrefix("-"), !t.hasSuffix("-"),
              !t.contains("--") else { return false }
        return t.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// 环境名：非空、≤255、不含斜杠（接口路径段，斜杠会被当分隔符）。
    static func isValidEnvironmentName(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t.count <= 255 && !t.contains("/") && !t.contains("\\")
    }
}

// MARK: - 仓库管理（协作者邀请 / 分支保护 / Webhook / 部署）

extension InputValidation {
    /// GitHub 用户名：字母数字连字符，不以连字符开头结尾、无连续连字符，≤39。
    /// 与转让目标同一套规则。
    static func isValidGitHubUsername(_ raw: String) -> Bool {
        DangerZoneLogic.isValidTransferOwner(raw)
    }
}

/// 邀请协作者时可选的权限档位（PUT collaborators 的 permission 取值）。
/// 注意：档位只对组织仓库生效；个人仓库邀请对方接受后默认可推送。
enum CollaboratorPermission: String, CaseIterable, Identifiable {
    case pull, triage, push, maintain, admin

    var id: String { rawValue }
    var label: String {
        switch self {
        case .pull: return NSLocalizedString("只读", comment: "")
        case .triage: return NSLocalizedString("可分诊", comment: "")
        case .push: return NSLocalizedString("可推送", comment: "")
        case .maintain: return NSLocalizedString("维护者", comment: "")
        case .admin: return NSLocalizedString("管理员", comment: "")
        }
    }
}

/// GET /repos/{owner}/{repo}/invitations 的一条待接受邀请。
struct RepoInvitation: Codable, Identifiable, Hashable {
    let id: Int
    let invitee: GitHubUser?
    let inviter: GitHubUser?
    let permissions: String?     // read / write / admin / triage / maintain
    let createdAt: Date?
    let expired: Bool?
    /// 邀请的网页地址（接口带才有）；分享提醒对方接受时用，
    /// 没有就不拼假链接。
    var htmlUrl: URL? = nil
    /// 我收到的邀请（/user/repository_invitations）才带仓库信息。
    var repository: Repository? = nil

    enum CodingKeys: String, CodingKey {
        case id, invitee, inviter, permissions, expired, repository
        case createdAt = "created_at"
        case htmlUrl = "html_url"
    }

    var permissionText: String {
        switch permissions {
        case "admin": return NSLocalizedString("管理员", comment: "")
        case "maintain": return NSLocalizedString("维护者", comment: "")
        case "write": return NSLocalizedString("可推送", comment: "")
        case "triage": return NSLocalizedString("可分诊", comment: "")
        default: return NSLocalizedString("只读", comment: "")
        }
    }
}

/// GET /repos/{owner}/{repo}/branches/{branch}/protection
/// 没设保护时接口返回 404，界面按「没有保护规则」显示，不是错误。
struct BranchProtection: Codable, Hashable {
    struct EnabledBox: Codable, Hashable { let enabled: Bool? }
    struct StatusChecks: Codable, Hashable {
        let strict: Bool?
        let contexts: [String]?
        struct Check: Codable, Hashable { let context: String }
        let checks: [Check]?
        /// 必须通过的检查名：优先 checks（新格式），退回 contexts（旧格式）。
        var requiredContexts: [String] {
            if let checks, !checks.isEmpty { return checks.map(\.context) }
            return contexts ?? []
        }
    }
    struct PullRequestReviews: Codable, Hashable {
        let dismissStaleReviews: Bool?
        let requireCodeOwnerReviews: Bool?
        let requiredApprovingReviewCount: Int?
        let requireLastPushApproval: Bool?
        enum CodingKeys: String, CodingKey {
            case dismissStaleReviews = "dismiss_stale_reviews"
            case requireCodeOwnerReviews = "require_code_owner_reviews"
            case requiredApprovingReviewCount = "required_approving_review_count"
            case requireLastPushApproval = "require_last_push_approval"
        }
    }
    struct Restrictions: Codable, Hashable {
        struct Actor: Codable, Hashable {
            let login: String?
            let slug: String?
            let name: String?
            var displayName: String { login ?? slug ?? name ?? "" }
        }
        let users: [Actor]?
        let teams: [Actor]?
        let apps: [Actor]?
        var actorNames: [String] {
            ((users ?? []) + (teams ?? []) + (apps ?? []))
                .map(\.displayName).filter { !$0.isEmpty }
        }
    }

    let requiredStatusChecks: StatusChecks?
    let enforceAdmins: EnabledBox?
    let requiredPullRequestReviews: PullRequestReviews?
    let restrictions: Restrictions?
    let requiredLinearHistory: EnabledBox?
    let allowForcePushes: EnabledBox?
    let allowDeletions: EnabledBox?
    let blockCreations: EnabledBox?
    let requiredConversationResolution: EnabledBox?
    let lockBranch: EnabledBox?
    let allowForkSyncing: EnabledBox?

    enum CodingKeys: String, CodingKey {
        case restrictions
        case requiredStatusChecks = "required_status_checks"
        case enforceAdmins = "enforce_admins"
        case requiredPullRequestReviews = "required_pull_request_reviews"
        case requiredLinearHistory = "required_linear_history"
        case allowForcePushes = "allow_force_pushes"
        case allowDeletions = "allow_deletions"
        case blockCreations = "block_creations"
        case requiredConversationResolution = "required_conversation_resolution"
        case lockBranch = "lock_branch"
        case allowForkSyncing = "allow_fork_syncing"
    }

    /// 已启用的保护项代码（界面映射成文案，纯逻辑可测）。
    /// allow_* 类是「允许」语义：为 false 才算保护生效，代码用 forbid_* 表示。
    var enabledFeatures: [String] {
        var features: [String] = []
        if requiredPullRequestReviews != nil { features.append("pr_reviews") }
        if requiredStatusChecks != nil { features.append("status_checks") }
        if enforceAdmins?.enabled == true { features.append("enforce_admins") }
        if restrictions != nil { features.append("restrictions") }
        if requiredLinearHistory?.enabled == true { features.append("linear_history") }
        if requiredConversationResolution?.enabled == true {
            features.append("conversation_resolution")
        }
        if allowForcePushes?.enabled == false { features.append("forbid_force_push") }
        if allowDeletions?.enabled == false { features.append("forbid_deletion") }
        if blockCreations?.enabled == true { features.append("block_creations") }
        if lockBranch?.enabled == true { features.append("lock_branch") }
        if allowForkSyncing?.enabled == true { features.append("fork_syncing") }
        return features
    }
}

/// GET /repos/{owner}/{repo}/hooks 的一条 Webhook（需要仓库 admin 权限）。
struct RepoHook: Codable, Identifiable, Hashable {
    struct Config: Codable, Hashable {
        let url: String?
        let contentType: String?
        let insecureSsl: String?
        enum CodingKeys: String, CodingKey {
            case url
            case contentType = "content_type"
            case insecureSsl = "insecure_ssl"
        }
    }
    struct LastResponse: Codable, Hashable {
        let code: Int?
        let status: String?
        let message: String?
        /// code 为 nil/0 表示还没投递过；2xx 算成功，其余算失败。
        var hasDelivered: Bool { (code ?? 0) > 0 }
        var isSuccess: Bool { hasDelivered && (200..<300).contains(code ?? 0) }
    }

    let id: Int
    let name: String?
    let active: Bool?
    let events: [String]?
    let config: Config?
    let createdAt: Date?
    let updatedAt: Date?
    let lastResponse: LastResponse?

    enum CodingKeys: String, CodingKey {
        case id, name, active, events, config
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastResponse = "last_response"
    }

    var isActive: Bool { active == true }
    /// 回调地址只显示主机名部分做标题，完整地址在详情行显示。
    var displayHost: String {
        guard let raw = config?.url, let url = URL(string: raw),
              let host = url.host, !host.isEmpty else {
            return config?.url ?? NSLocalizedString("未设置地址", comment: "")
        }
        return host
    }
}

/// GET /repos/{owner}/{repo}/deployments 的一条部署。
struct Deployment: Codable, Identifiable, Hashable {
    let id: Int
    let sha: String?
    let ref: String?
    let task: String?
    let environment: String?
    let description: String?
    let creator: GitHubUser?
    let createdAt: Date?
    let updatedAt: Date?
    let transientEnvironment: Bool?
    let productionEnvironment: Bool?

    enum CodingKeys: String, CodingKey {
        case id, sha, ref, task, environment, description, creator
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case transientEnvironment = "transient_environment"
        case productionEnvironment = "production_environment"
    }

    var shortSHA: String { String((sha ?? "").prefix(7)) }
    var environmentName: String {
        let env = environment?.trimmingCharacters(in: .whitespaces) ?? ""
        return env.isEmpty ? NSLocalizedString("未命名环境", comment: "") : env
    }
}

/// GET /repos/{owner}/{repo}/deployments/{id}/statuses 的一条状态。
struct DeploymentStatus: Codable, Identifiable, Hashable {
    let id: Int
    let state: String          // success/failure/error/inactive/in_progress/queued/pending
    let description: String?
    let environment: String?
    let environmentUrl: URL?
    let logUrl: URL?
    let createdAt: Date?
    let creator: GitHubUser?

    enum CodingKeys: String, CodingKey {
        case id, state, description, environment, creator
        case environmentUrl = "environment_url"
        case logUrl = "log_url"
        case createdAt = "created_at"
    }

    var stateText: String {
        switch state {
        case "success": return NSLocalizedString("成功", comment: "")
        case "failure": return NSLocalizedString("失败", comment: "")
        case "error": return NSLocalizedString("出错", comment: "")
        case "inactive": return NSLocalizedString("已失效", comment: "")
        case "in_progress": return NSLocalizedString("部署中", comment: "")
        case "queued": return NSLocalizedString("排队中", comment: "")
        case "pending": return NSLocalizedString("等待中", comment: "")
        default: return state
        }
    }

    var stateIcon: String {
        switch state {
        case "success": return "checkmark.circle.fill"
        case "failure", "error": return "xmark.circle.fill"
        case "inactive": return "minus.circle.fill"
        case "in_progress": return "arrow.triangle.2.circlepath.circle.fill"
        case "queued", "pending": return "clock.fill"
        default: return "questionmark.circle.fill"
        }
    }

    /// 是否已结束（不再变化），界面据此决定要不要提示刷新。
    var isTerminal: Bool {
        ["success", "failure", "error", "inactive"].contains(state)
    }
}

// MARK: - Issue / PR 锁定

/// GitHub 锁定原因的固定取值（PUT /issues/{n}/lock 的 lock_reason）。
/// 置顶（pin）只有 GraphQL 的 pinIssue mutation，REST 没有对应接口，
/// 本 App 只走 REST，所以置顶只能去网页，界面如实说明不假装能置顶。
enum LockReason: String, CaseIterable, Identifiable {
    case offTopic = "off-topic"
    case tooHeated = "too heated"
    case resolved = "resolved"
    case spam = "spam"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .offTopic: return NSLocalizedString("偏离主题", comment: "")
        case .tooHeated: return NSLocalizedString("讨论过激", comment: "")
        case .resolved: return NSLocalizedString("已解决", comment: "")
        case .spam: return NSLocalizedString("垃圾信息", comment: "")
        }
    }
}

// MARK: - PR 行内评论（review comments，挂在 diff 某一行上）

struct ReviewComment: Codable, Identifiable, Hashable {
    let id: Int
    let body: String
    let user: GitHubUser?
    let path: String?
    let diffHunk: String?
    /// 当前 diff 里的行号；代码改过之后评论过期（outdated）时 GitHub 回 null。
    let line: Int?
    let originalLine: Int?
    let startLine: Int?
    let side: String?             // LEFT / RIGHT
    let inReplyToId: Int?
    let pullRequestReviewId: Int?
    let createdAt: Date
    let updatedAt: Date
    let htmlUrl: URL?

    enum CodingKeys: String, CodingKey {
        case id, body, user, path, line, side
        case diffHunk = "diff_hunk"
        case originalLine = "original_line"
        case startLine = "start_line"
        case inReplyToId = "in_reply_to_id"
        case pullRequestReviewId = "pull_request_review_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
    }

    var isReply: Bool { inReplyToId != nil }
    /// 展示用行号：优先当前行号，过期评论退回原始行号。
    var displayLine: Int? { line ?? originalLine }
    /// 评论指向的代码已被后续提交改掉，GitHub 网页上标 outdated。
    var isOutdated: Bool { line == nil && originalLine != nil }
    /// diff_hunk 最后一行就是被评论的那行代码，列表里摘出来显示。
    var hunkLastLine: String? {
        guard let diffHunk, !diffHunk.isEmpty else { return nil }
        return diffHunk.split(separator: "\n", omittingEmptySubsequences: false)
            .last.map(String.init)
    }
}

/// 一条行内评论线程：根评论 + 按时间排的回复。
struct ReviewThread: Identifiable, Hashable {
    let root: ReviewComment
    let replies: [ReviewComment]
    var id: Int { root.id }
    var allComments: [ReviewComment] { [root] + replies }
}

enum ReviewThreadLogic {
    /// 把扁平的行内评论按 in_reply_to_id 分组成线程。
    /// 父评论不在列表里（被删/分页没拉全）的回复按根评论展示，
    /// 不能因为找不到父级就把评论吞掉。
    static func group(_ comments: [ReviewComment]) -> [ReviewThread] {
        let ids = Set(comments.map(\.id))
        var roots: [ReviewComment] = []
        var repliesByRoot: [Int: [ReviewComment]] = [:]
        for comment in comments {
            if let parent = comment.inReplyToId, ids.contains(parent) {
                repliesByRoot[parent, default: []].append(comment)
            } else {
                roots.append(comment)
            }
        }
        return roots
            .sorted { $0.createdAt < $1.createdAt }
            .map { root in
                ReviewThread(root: root,
                             replies: (repliesByRoot[root.id] ?? [])
                                .sorted { $0.createdAt < $1.createdAt })
            }
    }

    /// 回复时 in_reply_to 必须指向线程根评论：
    /// 对回复再回复，GitHub 也是把新评论挂到同一根下（线程不嵌套）。
    static func replyTargetId(thread: ReviewThread) -> Int { thread.root.id }
}

// MARK: - PR 检查状态（check runs + commit statuses）

struct CheckRun: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let status: String            // queued / in_progress / completed / waiting / requested / pending
    let conclusion: String?       // success / failure / neutral / cancelled / skipped / timed_out / action_required / stale / startup_failure
    let htmlUrl: URL?
    let detailsUrl: URL?
    let startedAt: Date?
    let completedAt: Date?
    let app: App?

    struct App: Codable, Hashable {
        let name: String?
        let slug: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, app
        case htmlUrl = "html_url"
        case detailsUrl = "details_url"
        case startedAt = "started_at"
        case completedAt = "completed_at"
    }

    var isCompleted: Bool { status == "completed" }
    var isPending: Bool { !isCompleted }
    var isSuccess: Bool { conclusion == "success" }
    var isSkipped: Bool { conclusion == "skipped" || conclusion == "neutral" }
    var isFailure: Bool {
        ["failure", "timed_out", "startup_failure", "action_required"]
            .contains(conclusion ?? "")
    }
    var isCancelled: Bool { conclusion == "cancelled" || conclusion == "stale" }

    var stateText: String {
        if isPending {
            switch status {
            case "queued", "requested", "waiting":
                return NSLocalizedString("排队中", comment: "")
            default:
                return NSLocalizedString("运行中", comment: "")
            }
        }
        switch conclusion {
        case "success": return NSLocalizedString("成功", comment: "")
        case "failure": return NSLocalizedString("失败", comment: "")
        case "neutral": return NSLocalizedString("中立", comment: "")
        case "cancelled": return NSLocalizedString("已取消", comment: "")
        case "skipped": return NSLocalizedString("已跳过", comment: "")
        case "timed_out": return NSLocalizedString("超时", comment: "")
        case "action_required": return NSLocalizedString("需要处理", comment: "")
        case "stale": return NSLocalizedString("已过期", comment: "")
        case "startup_failure": return NSLocalizedString("启动失败", comment: "")
        default: return conclusion ?? status
        }
    }

    /// 排序权重：失败最前，其次运行中，再成功，跳过/取消最后。
    var sortRank: Int {
        if isFailure { return 0 }
        if isPending { return 1 }
        if isSuccess { return 2 }
        return 3
    }
}

struct CheckRunsResponse: Codable {
    let totalCount: Int
    let checkRuns: [CheckRun]
    enum CodingKeys: String, CodingKey {
        case totalCount = "total_count"
        case checkRuns = "check_runs"
    }
}

/// 旧式 commit status（第三方 CI 常用），和 check runs 是两套，要合并展示。
struct CommitStatus: Codable, Identifiable, Hashable {
    let id: Int
    let context: String
    let state: String             // error / failure / pending / success
    let description: String?
    let targetUrl: URL?
    let createdAt: Date?
    let updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, context, state, description
        case targetUrl = "target_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    var isSuccess: Bool { state == "success" }
    var isPending: Bool { state == "pending" }
    var isFailure: Bool { state == "failure" || state == "error" }

    var stateText: String {
        switch state {
        case "success": return NSLocalizedString("成功", comment: "")
        case "failure": return NSLocalizedString("失败", comment: "")
        case "error": return NSLocalizedString("出错", comment: "")
        case "pending": return NSLocalizedString("等待中", comment: "")
        default: return state
        }
    }

    var sortRank: Int {
        if isFailure { return 0 }
        if isPending { return 1 }
        if isSuccess { return 2 }
        return 3
    }
}

struct CombinedStatusResponse: Codable {
    let state: String
    let totalCount: Int
    let statuses: [CommitStatus]
    enum CodingKeys: String, CodingKey {
        case state, statuses
        case totalCount = "total_count"
    }
}

/// 检查汇总纯逻辑：去重、排序、计数、整体结论。界面只负责显示。
enum ChecksSummary {
    enum Overall: Equatable {
        case none       // 没有任何检查
        case failure    // 有失败
        case pending    // 还没跑完
        case success    // 全部通过（跳过/取消不算失败）
    }

    struct Counts: Equatable {
        var passed = 0
        var failed = 0
        var pending = 0
        var skipped = 0
        var total: Int { passed + failed + pending + skipped }
    }

    /// 同一个检查重跑会产生多条 run，只留最新一条（按开始时间，缺失按 id）。
    /// key 带上 app 名：不同 App 的同名检查是两条，不能互相吞掉。
    static func latestCheckRuns(_ runs: [CheckRun]) -> [CheckRun] {
        var latest: [String: CheckRun] = [:]
        for run in runs {
            let key = "\(run.app?.slug ?? run.app?.name ?? "")\u{1}\(run.name)"
            if let existing = latest[key] {
                let newTime = run.startedAt ?? .distantPast
                let oldTime = existing.startedAt ?? .distantPast
                if newTime > oldTime || (newTime == oldTime && run.id > existing.id) {
                    latest[key] = run
                }
            } else {
                latest[key] = run
            }
        }
        return Array(latest.values)
    }

    static func sortedCheckRuns(_ runs: [CheckRun]) -> [CheckRun] {
        latestCheckRuns(runs).sorted {
            if $0.sortRank != $1.sortRank { return $0.sortRank < $1.sortRank }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// 同 context 的 status 只留最新一条（combined 接口一般已去重，这里兜底）。
    static func sortedStatuses(_ statuses: [CommitStatus]) -> [CommitStatus] {
        var latest: [String: CommitStatus] = [:]
        for status in statuses {
            if let existing = latest[status.context] {
                let newTime = status.updatedAt ?? status.createdAt ?? .distantPast
                let oldTime = existing.updatedAt ?? existing.createdAt ?? .distantPast
                if newTime > oldTime || (newTime == oldTime && status.id > existing.id) {
                    latest[status.context] = status
                }
            } else {
                latest[status.context] = status
            }
        }
        return Array(latest.values).sorted {
            if $0.sortRank != $1.sortRank { return $0.sortRank < $1.sortRank }
            return $0.context.localizedCaseInsensitiveCompare($1.context) == .orderedAscending
        }
    }

    static func counts(checkRuns: [CheckRun],
                       statuses: [CommitStatus]) -> Counts {
        var result = Counts()
        for run in latestCheckRuns(checkRuns) {
            if run.isFailure {
                result.failed += 1
            } else if run.isCancelled {
                // 取消/过期不算失败，归到跳过侧，但列表里仍单独显示状态
                result.skipped += 1
            } else if run.isPending {
                result.pending += 1
            } else if run.isSuccess {
                result.passed += 1
            } else {
                result.skipped += 1
            }
        }
        for status in sortedStatuses(statuses) {
            if status.isFailure { result.failed += 1 }
            else if status.isPending { result.pending += 1 }
            else if status.isSuccess { result.passed += 1 }
            else { result.skipped += 1 }
        }
        return result
    }

    static func overall(checkRuns: [CheckRun],
                        statuses: [CommitStatus]) -> Overall {
        let c = counts(checkRuns: checkRuns, statuses: statuses)
        if c.total == 0 { return .none }
        if c.failed > 0 { return .failure }
        if c.pending > 0 { return .pending }
        return .success
    }
}

// MARK: - 切片17：讨论区 / 仓库活动 / 贡献图
//
// 讨论区与贡献图没有 REST 接口，只能走 GraphQL（POST /graphql，
// 同一个 OAuth token）。活动动态走 REST /repos/{owner}/{repo}/events。

struct DiscussionAuthor: Codable, Hashable {
    let login: String
    let avatarUrl: URL?
    enum CodingKeys: String, CodingKey {
        case login
        case avatarUrl = "avatarUrl"
    }
}

struct DiscussionCategory: Codable, Identifiable, Hashable {
    let id: String          // GraphQL node id，新建讨论要用
    let name: String
    let emoji: String?
    let isAnswerable: Bool?
}

struct DiscussionSummary: Codable, Identifiable, Hashable {
    let id: String          // GraphQL node id，发评论要用
    let number: Int
    let title: String
    let url: URL?
    let createdAt: Date
    let updatedAt: Date
    let locked: Bool?
    let closed: Bool?
    let answerChosenAt: Date?
    let upvoteCount: Int?
    let author: DiscussionAuthor?
    let category: DiscussionCategory?
    let comments: CountBox?

    struct CountBox: Codable, Hashable { let totalCount: Int }

    var isLocked: Bool { locked == true }
    var isClosed: Bool { closed == true }
    var hasAnswer: Bool { answerChosenAt != nil }
    var commentCount: Int { comments?.totalCount ?? 0 }
}

struct DiscussionReply: Codable, Identifiable, Hashable {
    let id: String
    let body: String
    let createdAt: Date
    let author: DiscussionAuthor?
    let isAnswer: Bool?
}

struct DiscussionCommentItem: Codable, Identifiable, Hashable {
    let id: String
    let body: String
    let createdAt: Date
    let author: DiscussionAuthor?
    let isAnswer: Bool?
    let upvoteCount: Int?
    let replies: RepliesBox?

    struct RepliesBox: Codable, Hashable {
        let totalCount: Int
        let nodes: [DiscussionReply]?
    }

    var replyList: [DiscussionReply] { replies?.nodes ?? [] }
    var replyTotal: Int { replies?.totalCount ?? replyList.count }
    /// 回复比拉到的多（只拉前 20 条）时界面要如实说明
    var hasMoreReplies: Bool { replyTotal > replyList.count }
}

struct DiscussionDetail: Codable, Identifiable, Hashable {
    let id: String
    let number: Int
    let title: String
    let body: String
    let url: URL?
    let createdAt: Date
    let locked: Bool?
    let closed: Bool?
    let answerChosenAt: Date?
    let upvoteCount: Int?
    let author: DiscussionAuthor?
    let category: DiscussionCategory?

    var isLocked: Bool { locked == true }
    var isClosed: Bool { closed == true }
    var hasAnswer: Bool { answerChosenAt != nil }
}

/// 讨论列表一页（GraphQL cursor 分页）
struct DiscussionPage: Hashable {
    var discussions: [DiscussionSummary]
    var totalCount: Int
    var hasNextPage: Bool
    var endCursor: String?
}

/// 讨论评论一页
struct DiscussionCommentsPage: Hashable {
    var comments: [DiscussionCommentItem]
    var totalCount: Int
    var hasNextPage: Bool
    var endCursor: String?
}

// MARK: 贡献图

struct ContributionDay: Codable, Hashable, Identifiable {
    var id: String { date }
    let date: String            // yyyy-MM-dd
    let weekday: Int            // 0=周日
    let contributionCount: Int
    let contributionLevel: String?   // NONE/FIRST_QUARTILE/.../FOURTH_QUARTILE
    let color: String?

    /// 0-4 档，决定格子深浅；level 缺失时按次数粗分兜底
    var level: Int { ContributionLogic.level(
        levelName: contributionLevel, count: contributionCount) }
}

struct ContributionWeek: Codable, Hashable {
    let firstDay: String?
    let contributionDays: [ContributionDay]
}

struct ContributionCalendar: Codable, Hashable {
    let totalContributions: Int
    let weeks: [ContributionWeek]

    var allDays: [ContributionDay] { weeks.flatMap(\.contributionDays) }
}

enum ContributionLogic {
    static func level(levelName: String?, count: Int) -> Int {
        switch levelName {
        case "NONE": return 0
        case "FIRST_QUARTILE": return 1
        case "SECOND_QUARTILE": return 2
        case "THIRD_QUARTILE": return 3
        case "FOURTH_QUARTILE": return 4
        default:
            // 老数据/字段缺失时按次数粗分，不假装精确
            if count <= 0 { return 0 }
            if count <= 2 { return 1 }
            if count <= 5 { return 2 }
            if count <= 9 { return 3 }
            return 4
        }
    }

    struct Stats: Equatable {
        var total: Int
        var activeDays: Int
        var maxDayCount: Int
        var currentStreak: Int
        var longestStreak: Int
    }

    static func stats(calendar: ContributionCalendar) -> Stats {
        let days = calendar.allDays
        var longest = 0
        var running = 0
        for day in days {
            if day.contributionCount > 0 {
                running += 1
                longest = max(longest, running)
            } else {
                running = 0
            }
        }
        // 当前连续：从最后一天往回数；今天还没贡献不算断，
        // 跳过末尾的 0 再数（和 GitHub 主页口径接近）
        var current = 0
        var index = days.count - 1
        if index >= 0, days[index].contributionCount == 0 { index -= 1 }
        while index >= 0, days[index].contributionCount > 0 {
            current += 1
            index -= 1
        }
        return Stats(
            total: calendar.totalContributions,
            activeDays: days.filter { $0.contributionCount > 0 }.count,
            maxDayCount: days.map(\.contributionCount).max() ?? 0,
            currentStreak: current,
            longestStreak: longest)
    }
}

// MARK: 仓库活动动态（events）

struct RepoEvent: Codable, Identifiable, Hashable {
    let id: String
    let type: String
    let actor: Actor?
    /// 事件发生的仓库；仓库自己的动态里也有，关注动态流靠它标明是哪个仓库。
    var repo: RepoMini? = nil
    let payload: Payload?
    let createdAt: Date
    let isPublic: Bool?

    struct RepoMini: Codable, Hashable {
        let id: Int?
        /// owner/repo 全名
        let name: String?
        /// API 地址（不是网页地址），网页地址由 name 拼
        let url: URL?
    }

    struct Actor: Codable, Hashable {
        let login: String
        let avatarUrl: URL?
        enum CodingKeys: String, CodingKey {
            case login
            case avatarUrl = "avatar_url"
        }
    }

    struct Payload: Codable, Hashable {
        let action: String?
        let ref: String?
        let refType: String?
        let size: Int?
        let distinctSize: Int?
        let issue: IssueMini?
        let pullRequest: IssueMini?
        let comment: CommentMini?
        let release: ReleaseMini?
        let forkee: ForkeeMini?
        let member: MemberMini?
        let review: ReviewMini?
        let discussion: DiscussionMini?
        let pages: [PageMini]?
        let description: String?

        enum CodingKeys: String, CodingKey {
            case action, ref, size, issue, comment, release, forkee
            case member, review, discussion, pages, description
            case refType = "ref_type"
            case distinctSize = "distinct_size"
            case pullRequest = "pull_request"
        }
    }

    struct IssueMini: Codable, Hashable {
        let number: Int?
        let title: String?
        let htmlUrl: URL?
        let merged: Bool?
        enum CodingKeys: String, CodingKey {
            case number, title, merged
            case htmlUrl = "html_url"
        }
    }

    struct CommentMini: Codable, Hashable {
        let htmlUrl: URL?
        enum CodingKeys: String, CodingKey { case htmlUrl = "html_url" }
    }

    struct ReleaseMini: Codable, Hashable {
        let tagName: String?
        let name: String?
        let htmlUrl: URL?
        enum CodingKeys: String, CodingKey {
            case name
            case tagName = "tag_name"
            case htmlUrl = "html_url"
        }
    }

    struct ForkeeMini: Codable, Hashable {
        let fullName: String?
        let htmlUrl: URL?
        enum CodingKeys: String, CodingKey {
            case fullName = "full_name"
            case htmlUrl = "html_url"
        }
    }

    struct MemberMini: Codable, Hashable { let login: String? }

    struct ReviewMini: Codable, Hashable {
        let state: String?
        let htmlUrl: URL?
        enum CodingKeys: String, CodingKey {
            case state
            case htmlUrl = "html_url"
        }
    }

    struct DiscussionMini: Codable, Hashable {
        let number: Int?
        let title: String?
        let htmlUrl: URL?
        enum CodingKeys: String, CodingKey {
            case number, title
            case htmlUrl = "html_url"
        }
    }

    struct PageMini: Codable, Hashable {
        let pageName: String?
        let action: String?
        enum CodingKeys: String, CodingKey { case pageName = "page_name"; case action }
    }

    enum CodingKeys: String, CodingKey {
        case id, type, actor, repo, payload
        case createdAt = "created_at"
        case isPublic = "public"
    }

    var actorLogin: String { actor?.login ?? "ghost" }

    /// 事件所在仓库全名（owner/repo），没有就 nil
    var repoName: String? {
        guard let name = repo?.name, !name.isEmpty else { return nil }
        return name
    }

    /// 仓库网页地址；payload 里没有具体页面链接时点动态退到仓库主页，
    /// 不给假入口（repo 名不合法时 nil）。
    var repoWebURL: URL? {
        guard let repoName, repoName.contains("/") else { return nil }
        return URL(string: "https://github.com/\(repoName)")
    }

    /// 点开能去的网页地址；没有就 nil，界面不给假入口
    var webURL: URL? {
        payload?.comment?.htmlUrl
            ?? payload?.issue?.htmlUrl
            ?? payload?.pullRequest?.htmlUrl
            ?? payload?.release?.htmlUrl
            ?? payload?.discussion?.htmlUrl
            ?? payload?.forkee?.htmlUrl
            ?? payload?.review?.htmlUrl
    }
}

/// 把 events 的 type+payload 翻成一行人话。纯逻辑可单测；
/// 未知类型原样报类型名，不吞不编。
enum RepoEventLogic {
    static func icon(for event: RepoEvent) -> String {
        switch event.type {
        case "PushEvent": return "arrow.up.circle"
        case "PullRequestEvent": return "arrow.triangle.pull"
        case "IssuesEvent": return "smallcircle.filled.circle"
        case "IssueCommentEvent", "CommitCommentEvent",
             "PullRequestReviewCommentEvent": return "text.bubble"
        case "PullRequestReviewEvent": return "checkmark.seal"
        case "CreateEvent": return "plus.circle"
        case "DeleteEvent": return "trash"
        case "ForkEvent": return "arrow.triangle.branch"
        case "WatchEvent": return "star"
        case "ReleaseEvent": return "tag"
        case "PublicEvent": return "globe"
        case "MemberEvent": return "person.badge.plus"
        case "GollumEvent": return "book"
        case "DiscussionEvent": return "bubble.left.and.bubble.right"
        default: return "bolt"
        }
    }

    private static func shortRef(_ ref: String?) -> String {
        guard let ref else { return "" }
        return ref.replacingOccurrences(of: "refs/heads/", with: "")
            .replacingOccurrences(of: "refs/tags/", with: "")
    }

    static func summary(for event: RepoEvent) -> String {
        let who = event.actorLogin
        let p = event.payload
        func fmt(_ key: String, _ args: CVarArg...) -> String {
            String(format: NSLocalizedString(key, comment: ""), arguments: args)
        }
        switch event.type {
        case "PushEvent":
            let count = p?.distinctSize ?? p?.size ?? 0
            let branch = shortRef(p?.ref)
            if count > 0, !branch.isEmpty {
                return fmt("%@ 向 %@ 推送了 %lld 个提交", who, branch, count)
            }
            return fmt("%@ 推送了提交", who)
        case "PullRequestEvent":
            let number = p?.pullRequest?.number ?? 0
            switch p?.action {
            case "opened": return fmt("%@ 打开了 PR #%lld", who, number)
            case "closed":
                return p?.pullRequest?.merged == true
                    ? fmt("%@ 合并了 PR #%lld", who, number)
                    : fmt("%@ 关闭了 PR #%lld", who, number)
            case "reopened": return fmt("%@ 重新打开了 PR #%lld", who, number)
            case "synchronize": return fmt("%@ 更新了 PR #%lld", who, number)
            default: return fmt("%@ 更新了 PR #%lld", who, number)
            }
        case "IssuesEvent":
            let number = p?.issue?.number ?? 0
            switch p?.action {
            case "opened": return fmt("%@ 打开了 Issue #%lld", who, number)
            case "closed": return fmt("%@ 关闭了 Issue #%lld", who, number)
            case "reopened": return fmt("%@ 重新打开了 Issue #%lld", who, number)
            case "assigned": return fmt("%@ 指派了 Issue #%lld", who, number)
            case "labeled": return fmt("%@ 给 Issue #%lld 加了标签", who, number)
            default: return fmt("%@ 更新了 Issue #%lld", who, number)
            }
        case "IssueCommentEvent":
            if let number = p?.issue?.number {
                return fmt("%@ 评论了 Issue #%lld", who, number)
            }
            return fmt("%@ 发表了评论", who)
        case "PullRequestReviewEvent":
            let number = p?.pullRequest?.number ?? 0
            switch p?.review?.state {
            case "approved": return fmt("%@ 批准了 PR #%lld", who, number)
            case "changes_requested":
                return fmt("%@ 对 PR #%lld 请求修改", who, number)
            default: return fmt("%@ 审查了 PR #%lld", who, number)
            }
        case "PullRequestReviewCommentEvent":
            let number = p?.pullRequest?.number ?? 0
            return fmt("%@ 在 PR #%lld 留了行内评论", who, number)
        case "CommitCommentEvent":
            return fmt("%@ 评论了提交", who)
        case "CreateEvent":
            switch p?.refType {
            case "branch": return fmt("%@ 创建了分支 %@", who, p?.ref ?? "")
            case "tag": return fmt("%@ 创建了标签 %@", who, p?.ref ?? "")
            case "repository": return fmt("%@ 创建了仓库", who)
            default: return fmt("%@ 创建了 %@", who, p?.ref ?? "")
            }
        case "DeleteEvent":
            switch p?.refType {
            case "branch": return fmt("%@ 删除了分支 %@", who, p?.ref ?? "")
            case "tag": return fmt("%@ 删除了标签 %@", who, p?.ref ?? "")
            default: return fmt("%@ 删除了 %@", who, p?.ref ?? "")
            }
        case "ForkEvent":
            if let name = p?.forkee?.fullName {
                return fmt("%@ Fork 了仓库到 %@", who, name)
            }
            return fmt("%@ Fork 了仓库", who)
        case "WatchEvent":
            return fmt("%@ 星标了仓库", who)
        case "ReleaseEvent":
            let tag = p?.release?.tagName ?? p?.release?.name ?? ""
            return tag.isEmpty
                ? fmt("%@ 发布了 Release", who)
                : fmt("%@ 发布了 Release %@", who, tag)
        case "PublicEvent":
            return fmt("%@ 把仓库设为公开", who)
        case "MemberEvent":
            if let member = p?.member?.login {
                return p?.action == "removed"
                    ? fmt("%@ 移除了协作者 %@", who, member)
                    : fmt("%@ 添加了协作者 %@", who, member)
            }
            return fmt("%@ 变更了协作者", who)
        case "GollumEvent":
            if let page = p?.pages?.first?.pageName {
                return fmt("%@ 更新了 Wiki 页 %@", who, page)
            }
            return fmt("%@ 更新了 Wiki", who)
        case "DiscussionEvent":
            if let number = p?.discussion?.number {
                return fmt("%@ 更新了讨论 #%lld", who, number)
            }
            return fmt("%@ 更新了讨论", who)
        default:
            return fmt("%@ 触发了 %@ 事件", who, event.type)
        }
    }

    /// 副标题：Issue/PR/讨论标题，没有就空
    static func detail(for event: RepoEvent) -> String? {
        let title = event.payload?.issue?.title
            ?? event.payload?.pullRequest?.title
            ?? event.payload?.discussion?.title
        guard let title, !title.isEmpty else { return nil }
        return title
    }
}

// MARK: - 分支比较 / Tags / Actions 缓存

/// GET /repos/{owner}/{repo}/compare/{base}...{head}
struct CompareResult: Codable {
    let status: String            // identical / ahead / behind / diverged
    let aheadBy: Int
    let behindBy: Int
    let totalCommits: Int?
    let commits: [CommitSummary]
    let files: [CommitFileChange]?

    enum CodingKeys: String, CodingKey {
        case status, commits, files
        case aheadBy = "ahead_by"
        case behindBy = "behind_by"
        case totalCommits = "total_commits"
    }

    /// GitHub 最多返回 250 个提交，total_commits 才是真实总数
    var commitTotal: Int { totalCommits ?? commits.count }
    var commitsTruncated: Bool { commitTotal > commits.count }
}

/// 分支比较的纯逻辑：关系判定与一句话总结，可单测。
enum CompareLogic {
    enum Relation: Equatable {
        case identical, ahead, behind, diverged
    }

    /// 以 ahead/behind 数字为准（status 字符串偶尔与数字不一致时信数字）
    static func relation(aheadBy: Int, behindBy: Int) -> Relation {
        switch (aheadBy > 0, behindBy > 0) {
        case (false, false): return .identical
        case (true, false): return .ahead
        case (false, true): return .behind
        case (true, true): return .diverged
        }
    }

    static func canCompare(base: String, head: String) -> Bool {
        !base.isEmpty && !head.isEmpty && base != head
    }

    /// 「head 比 base 领先 N 个提交」式的一句话总结
    static func summary(base: String, head: String, result: CompareResult) -> String {
        switch relation(aheadBy: result.aheadBy, behindBy: result.behindBy) {
        case .identical:
            return String(format: NSLocalizedString("%@ 与 %@ 没有差异", comment: ""),
                          head, base)
        case .ahead:
            return String(format: NSLocalizedString("%@ 比 %@ 领先 %lld 个提交", comment: ""),
                          head, base, result.aheadBy)
        case .behind:
            return String(format: NSLocalizedString("%@ 比 %@ 落后 %lld 个提交", comment: ""),
                          head, base, result.behindBy)
        case .diverged:
            return String(format: NSLocalizedString(
                "%@ 与 %@ 已分叉：领先 %lld 个、落后 %lld 个提交", comment: ""),
                head, base, result.aheadBy, result.behindBy)
        }
    }

    /// 变更文件总增删行数
    static func totals(files: [CommitFileChange]) -> (additions: Int, deletions: Int) {
        (files.reduce(0) { $0 + $1.additions },
         files.reduce(0) { $0 + $1.deletions })
    }
}

/// GET /repos/{owner}/{repo}/tags 的一条
struct RepoTag: Codable, Identifiable, Hashable {
    let name: String
    let commit: CommitRef
    struct CommitRef: Codable, Hashable {
        let sha: String
        let url: URL?
    }
    var id: String { name }
    var shortSHA: String { String(commit.sha.prefix(7)) }
}

/// GET /repos/{owner}/{repo}/actions/caches
struct ActionsCachesResponse: Codable {
    let totalCount: Int
    let actionsCaches: [ActionsCache]
    enum CodingKeys: String, CodingKey {
        case totalCount = "total_count"
        case actionsCaches = "actions_caches"
    }
}

struct ActionsCache: Codable, Identifiable, Hashable {
    let id: Int
    let key: String
    let ref: String?
    let sizeInBytes: Int64
    let createdAt: Date?
    let lastAccessedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, key, ref
        case sizeInBytes = "size_in_bytes"
        case createdAt = "created_at"
        case lastAccessedAt = "last_accessed_at"
    }

    /// ref 形如 refs/heads/main，界面只显示分支名
    var branchDisplay: String? { CacheLogic.branchDisplay(ref: ref) }
}

/// Actions 缓存的纯逻辑：汇总、排序、ref 展示，可单测。
enum CacheLogic {
    static func totalSize(_ caches: [ActionsCache]) -> Int64 {
        caches.reduce(0) { $0 + max($1.sizeInBytes, 0) }
    }

    /// 最近使用的排前面；没有时间记录的排最后
    static func sortedByLastUsed(_ caches: [ActionsCache]) -> [ActionsCache] {
        caches.sorted {
            ($0.lastAccessedAt ?? .distantPast) > ($1.lastAccessedAt ?? .distantPast)
        }
    }

    /// refs/heads/feature/x → feature/x；refs/tags/v1 → v1；其它原样
    static func branchDisplay(ref: String?) -> String? {
        guard let ref, !ref.isEmpty else { return nil }
        for prefix in ["refs/heads/", "refs/tags/"] where ref.hasPrefix(prefix) {
            return String(ref.dropFirst(prefix.count))
        }
        return ref
    }

    static func formatSize(_ bytes: Int64) -> String {
        formatBytes(bytes)
    }
}

/// contents 接口列目录时的一项（文件或子目录）。
struct RepoContentEntry: Codable, Identifiable, Hashable {
    let name: String
    let path: String
    let type: String          // file / dir / symlink / submodule
    let size: Int?

    var id: String { path }
}

/// Gist 评论：GET /gists/{id}/comments。user 可能为 null（账号已注销）。
struct GistComment: Codable, Identifiable, Hashable {
    let id: Int
    let body: String
    let user: GitHubUser?
    let createdAt: Date
    let updatedAt: Date
    let htmlUrl: URL?

    enum CodingKeys: String, CodingKey {
        case id, body, user
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
    }

    var isEdited: Bool { updatedAt > createdAt }
}

/// Gist 评论/星标的纯逻辑：可单测，不碰网络。
enum GistLogic {
    /// 评论正文去掉首尾空白后非空才可发；GitHub 对空 body 直接 422。
    static func isValidCommentBody(_ body: String) -> Bool {
        !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func trimmedBody(_ body: String) -> String {
        body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 只有自己的评论能编辑/删除；登录名大小写不敏感，
    /// 评论者已注销（user 为 nil）或不知道自己是谁时一律不给入口。
    static func canModify(comment: GistComment, myLogin: String?) -> Bool {
        guard let myLogin, !myLogin.isEmpty,
              let author = comment.user?.login else { return false }
        return author.caseInsensitiveCompare(myLogin) == .orderedSame
    }

    /// 自己的 Gist 不用 Fork（GitHub 对自己 Gist 的 fork 会报错），
    /// 也不在「已星标」里对自己展示 Fork 入口。
    static func isOwnGist(ownerLogin: String?, myLogin: String?) -> Bool {
        guard let ownerLogin, let myLogin, !myLogin.isEmpty else { return false }
        return ownerLogin.caseInsensitiveCompare(myLogin) == .orderedSame
    }

    /// 评论按创建时间升序（对话顺序）；时间相同按 id 保序。
    static func sortedComments(_ comments: [GistComment]) -> [GistComment] {
        comments.sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id
                                         : $0.createdAt < $1.createdAt
        }
    }
}
