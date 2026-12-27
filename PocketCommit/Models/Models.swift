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

    struct Owner: Codable, Hashable {
        let login: String
        let avatarUrl: URL?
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
    }

    var ownerLogin: String { owner.login }
}

struct Branch: Codable, Identifiable, Hashable {
    var id: String { name }
    let name: String
    let commit: CommitRef
    struct CommitRef: Codable, Hashable { let sha: String }
}

struct GitTreeResponse: Codable {
    let sha: String
    let tree: [TreeEntry]
    let truncated: Bool
}

struct TreeEntry: Codable, Identifiable, Hashable {
    var id: String { path }
    let path: String
    let type: String          // blob / tree
    let sha: String
    let size: Int?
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
}

struct JobStep: Codable, Identifiable, Hashable {
    var id: Int { number }
    let name: String
    let status: String
    let conclusion: String?
    let number: Int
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

    struct PullRequestRef: Codable, Hashable { let url: URL? }

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, labels, user, comments
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case pullRequest = "pull_request"
        case assignees, milestone
    }

    var isPullRequest: Bool { pullRequest != nil }
    var isOpen: Bool { state == "open" }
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

    struct Ref: Codable, Hashable {
        let ref: String
        let sha: String
        let label: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, draft, user, head, base
        case labels, assignees, milestone
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
    }

    var isOpen: Bool { state == "open" }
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

    func items(repoFullName: String, branch: String) -> [RecentFile] {
        RecentFilesLogic.filtered(items, repoFullName: repoFullName, branch: branch)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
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

enum GlobalSearchScope: String, CaseIterable, Identifiable {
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

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, labels, user, comments
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case pullRequest = "pull_request"
        case repositoryUrl = "repository_url"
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
              pullRequest: pullRequest, assignees: nil, milestone: nil)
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
