import Foundation

struct GitHubUser: Codable, Identifiable, Hashable {
    let id: Int
    let login: String
    let name: String?
    let avatarUrl: URL?
    let htmlUrl: URL?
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
    let assets: [ReleaseAsset]
    enum CodingKeys: String, CodingKey {
        case id, name, draft, prerelease, assets
        case tagName = "tag_name"
        case publishedAt = "published_at"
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
