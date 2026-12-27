import Foundation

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

    struct PullRequestRef: Codable, Hashable { let url: URL? }

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, labels, user, comments
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlUrl = "html_url"
        case pullRequest = "pull_request"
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

    struct Ref: Codable, Hashable {
        let ref: String
        let sha: String
        let label: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, draft, user, head, base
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
              !trimmed.hasPrefix("/"), !trimmed.hasSuffix("/"),
              !trimmed.hasPrefix("."), !trimmed.hasSuffix("."),
              !trimmed.hasSuffix(".lock"),
              !trimmed.contains(".."), !trimmed.contains("//"),
              !trimmed.contains("@{") else { return false }
        let forbidden: Set<Character> = [" ", "~", "^", ":", "?", "*", "[", "\\"]
        return trimmed.allSatisfy { !forbidden.contains($0) && !$0.isNewline }
    }

    /// Actions 变量名：字母/数字/下划线，不能以数字或 GITHUB_ 开头
    static func isValidVariableName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let first = trimmed.first, first.isASCII,
              first.isLetter || first == "_",
              !trimmed.uppercased().hasPrefix("GITHUB_") else { return false }
        return trimmed.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    /// Release tag：与分支名同一套 ref 规则
    static func isValidTagName(_ name: String) -> Bool {
        isValidBranchName(name)
    }
}
