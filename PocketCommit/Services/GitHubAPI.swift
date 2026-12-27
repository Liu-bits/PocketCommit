import Foundation

enum GitHubError: LocalizedError {
    case notLoggedIn
    case http(Int, String)
    case conflict(String)
    case invalidResponse
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return NSLocalizedString("还没有登录 GitHub", comment: "")
        case .http(let code, let msg): return String(format: NSLocalizedString("GitHub 返回 %lld：%@", comment: ""), code, msg)
        case .conflict(let msg): return msg
        case .invalidResponse: return NSLocalizedString("GitHub 返回了无法识别的数据", comment: "")
        case .message(let msg): return msg
        }
    }
}

final class GitHubAPI {
    static let shared = GitHubAPI()
    private let base = URL(string: "https://api.github.com")!
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    var token: String? { KeychainStore.loadToken() }

    // MARK: - 基础请求

    private func makeRequest(_ path: String, method: String = "GET",
                             query: [URLQueryItem] = [],
                             body: Data? = nil,
                             accept: String = "application/vnd.github+json") throws -> URLRequest {
        guard let token else { throw GitHubError.notLoggedIn }
        // path 已逐段编码，用字符串拼接避免 appendingPathComponent 二次编码 %
        var components = URLComponents(string: base.absoluteString + "/" + path)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        try check(response: response, data: data)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(T.self, from: data) }
        catch { throw GitHubError.invalidResponse }
    }

    private func sendNoContent(_ request: URLRequest) async throws {
        let (data, response) = try await session.data(for: request)
        try check(response: response, data: data)
    }

    private func check(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            struct APIError: Decodable { let message: String? }
            let msg = (try? JSONDecoder().decode(APIError.self, from: data))?.message ?? NSLocalizedString("请求失败", comment: "")
            if http.statusCode == 401 { throw GitHubError.message(NSLocalizedString("登录已失效，请重新登录", comment: "")) }
            if http.statusCode == 403, msg.lowercased().contains("rate limit") {
                throw GitHubError.message(NSLocalizedString("GitHub API 限流了，稍等一会儿再试", comment: ""))
            }
            throw GitHubError.http(http.statusCode, msg)
        }
    }

    private func jsonBody(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }

    /// 路径逐段编码，保留斜杠
    private func encPath(_ path: String) -> String {
        path.split(separator: "/").map { enc(String($0)) }.joined(separator: "/")
    }

    // MARK: - 用户与仓库

    func currentUser() async throws -> GitHubUser {
        try await send(makeRequest("user"))
    }

    func repositories() async throws -> [Repository] {
        var all: [Repository] = []
        for page in 1...3 {
            let items: [Repository] = try await send(makeRequest("user/repos", query: [
                URLQueryItem(name: "per_page", value: "100"),
                URLQueryItem(name: "page", value: "\(page)"),
                URLQueryItem(name: "sort", value: "updated"),
                URLQueryItem(name: "affiliation", value: "owner,collaborator,organization_member")
            ]))
            all.append(contentsOf: items)
            if items.count < 100 { break }
        }
        return all.sorted { $0.updatedAt > $1.updatedAt }
    }

    func branches(repo: Repository) async throws -> [Branch] {
        try await send(makeRequest("repos/\(repo.fullName)/branches",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    func branchHeadSHA(repo: Repository, branch: String) async throws -> String {
        let ref: GitRef = try await send(makeRequest("repos/\(repo.fullName)/git/ref/heads/\(encPath(branch))"))
        return ref.object.sha
    }

    /// 递归文件树。仓库过大时 GitHub 会 truncated，界面需提示。
    func tree(repo: Repository, branch: String) async throws -> GitTreeResponse {
        let sha = try await branchHeadSHA(repo: repo, branch: branch)
        return try await send(makeRequest("repos/\(repo.fullName)/git/trees/\(sha)",
                                          query: [URLQueryItem(name: "recursive", value: "1")]))
    }

    func fileContent(repo: Repository, path: String, branch: String) async throws -> FileContentResponse {
        try await send(makeRequest("repos/\(repo.fullName)/contents/\(encPath(path))",
                                   query: [URLQueryItem(name: "ref", value: branch)]))
    }

    // MARK: - 多文件一次提交（Git Data API）

    /// blob → tree → commit → 更新 ref。远程已前进时 ref 更新会被 GitHub 拒绝，
    /// 不会硬覆盖；调用前还会先比对 baseHeadSHA 做冲突提醒。
    func commit(repo: Repository, branch: String, message: String,
                changes: [DraftChange]) async throws -> CreatedCommit {
        let currentHead = try await branchHeadSHA(repo: repo, branch: branch)
        if let base = changes.first?.baseHeadSHA, !base.isEmpty, base != currentHead {
            throw GitHubError.conflict(NSLocalizedString("远程分支已经有新提交了，你的草稿基于旧版本。为避免覆盖别人的改动，已停止提交：请先刷新仓库、对照最新内容再重新编辑。", comment: ""))
        }

        let headCommit: GitCommitObject = try await send(
            makeRequest("repos/\(repo.fullName)/git/commits/\(currentHead)"))

        var treeEntries: [[String: Any]] = []
        for change in changes {
            switch change.kind {
            case .delete:
                treeEntries.append(["path": change.path, "mode": "100644",
                                    "type": "blob", "sha": NSNull()])
            case .rename:
                if let original = change.originalPath {
                    treeEntries.append(["path": original, "mode": "100644",
                                        "type": "blob", "sha": NSNull()])
                }
                let sha = try await createBlob(repo: repo, content: change.content ?? "")
                treeEntries.append(["path": change.path, "mode": "100644",
                                    "type": "blob", "sha": sha])
            case .create, .modify, .copy:
                let sha = try await createBlob(repo: repo, content: change.content ?? "")
                treeEntries.append(["path": change.path, "mode": "100644",
                                    "type": "blob", "sha": sha])
            }
        }

        let treeBody = try jsonBody(["base_tree": headCommit.tree.sha, "tree": treeEntries])
        let newTree: CreatedTree = try await send(
            makeRequest("repos/\(repo.fullName)/git/trees", method: "POST", body: treeBody))

        let commitBody = try jsonBody([
            "message": message,
            "tree": newTree.sha,
            "parents": [currentHead]
        ])
        let newCommit: CreatedCommit = try await send(
            makeRequest("repos/\(repo.fullName)/git/commits", method: "POST", body: commitBody))

        let refBody = try jsonBody(["sha": newCommit.sha, "force": false])
        do {
            try await sendNoContent(makeRequest(
                "repos/\(repo.fullName)/git/refs/heads/\(encPath(branch))",
                method: "PATCH", body: refBody))
        } catch {
            throw GitHubError.conflict(NSLocalizedString("提交已创建但分支更新被拒绝，远程可能刚有新提交。你的草稿还在，请刷新后重试。", comment: ""))
        }
        return newCommit
    }

    private func createBlob(repo: Repository, content: String) async throws -> String {
        let body = try jsonBody([
            "content": Data(content.utf8).base64EncodedString(),
            "encoding": "base64"
        ])
        let blob: CreatedBlob = try await send(
            makeRequest("repos/\(repo.fullName)/git/blobs", method: "POST", body: body))
        return blob.sha
    }

    // MARK: - Actions

    func workflows(repo: Repository) async throws -> [Workflow] {
        let resp: WorkflowsResponse = try await send(
            makeRequest("repos/\(repo.fullName)/actions/workflows",
                        query: [URLQueryItem(name: "per_page", value: "100")]))
        return resp.workflows
    }

    func runs(repo: Repository, workflowID: Int? = nil) async throws -> [WorkflowRun] {
        let path = workflowID.map { "repos/\(repo.fullName)/actions/workflows/\($0)/runs" }
            ?? "repos/\(repo.fullName)/actions/runs"
        let resp: WorkflowRunsResponse = try await send(makeRequest(path, query: [
            URLQueryItem(name: "per_page", value: "30")
        ]))
        return resp.workflowRuns
    }

    func jobs(repo: Repository, runID: Int) async throws -> [WorkflowJob] {
        let resp: JobsResponse = try await send(
            makeRequest("repos/\(repo.fullName)/actions/runs/\(runID)/jobs",
                        query: [URLQueryItem(name: "per_page", value: "100")]))
        return resp.jobs
    }

    /// 运行日志是一个 zip，解出全部文本拼接。
    func runLogs(repo: Repository, runID: Int) async throws -> String {
        let request = try makeRequest("repos/\(repo.fullName)/actions/runs/\(runID)/logs")
        let (data, response) = try await session.data(for: request)
        try check(response: response, data: data)
        let entries = try ZipExtractor.extractTextEntries(from: data)
        if entries.isEmpty { return NSLocalizedString("（没有日志内容）", comment: "") }
        return entries.sorted { $0.name < $1.name }
            .map { "===== \($0.name) =====\n\($0.text)" }
            .joined(separator: "\n\n")
    }

    func dispatchWorkflow(repo: Repository, workflowID: Int, ref: String,
                          inputs: [String: String]) async throws {
        var payload: [String: Any] = ["ref": ref]
        if !inputs.isEmpty { payload["inputs"] = inputs }
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/workflows/\(workflowID)/dispatches",
            method: "POST", body: jsonBody(payload)))
    }

    func rerun(repo: Repository, runID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/runs/\(runID)/rerun", method: "POST"))
    }

    func rerunFailedJobs(repo: Repository, runID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/runs/\(runID)/rerun-failed-jobs", method: "POST"))
    }

    func cancelRun(repo: Repository, runID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/runs/\(runID)/cancel", method: "POST"))
    }

    func artifacts(repo: Repository, runID: Int) async throws -> [Artifact] {
        let resp: ArtifactsResponse = try await send(
            makeRequest("repos/\(repo.fullName)/actions/runs/\(runID)/artifacts",
                        query: [URLQueryItem(name: "per_page", value: "100")]))
        return resp.artifacts
    }

    /// 给 DownloadManager 用的带鉴权下载请求（产物 zip / Release 资产）。
    func artifactDownloadRequest(repo: Repository, artifactID: Int) throws -> URLRequest {
        try makeRequest("repos/\(repo.fullName)/actions/artifacts/\(artifactID)/zip")
    }

    func releases(repo: Repository) async throws -> [Release] {
        try await send(makeRequest("repos/\(repo.fullName)/releases",
                                   query: [URLQueryItem(name: "per_page", value: "30")]))
    }

    func releaseAssetDownloadRequest(repo: Repository, assetID: Int) throws -> URLRequest {
        try makeRequest("repos/\(repo.fullName)/releases/assets/\(assetID)",
                        accept: "application/octet-stream")
    }

    // MARK: - 提交历史

    func listCommits(repo: Repository, branch: String, page: Int = 1) async throws -> [CommitSummary] {
        try await send(makeRequest("repos/\(repo.fullName)/commits", query: [
            URLQueryItem(name: "sha", value: branch),
            URLQueryItem(name: "per_page", value: "30"),
            URLQueryItem(name: "page", value: "\(page)")
        ]))
    }

    /// 单个提交详情，含每个文件的增删行数与 patch。
    func commitDetail(repo: Repository, sha: String) async throws -> CommitDetail {
        try await send(makeRequest("repos/\(repo.fullName)/commits/\(sha)"))
    }

    // MARK: - Issues / Pull Requests

    /// GitHub 的 issues 接口会混入 PR，界面层用 isPullRequest 过滤。
    func issues(repo: Repository, state: String = "open") async throws -> [Issue] {
        try await send(makeRequest("repos/\(repo.fullName)/issues", query: [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "per_page", value: "50"),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "direction", value: "desc")
        ]))
    }

    func pullRequests(repo: Repository, state: String = "open") async throws -> [PullRequest] {
        try await send(makeRequest("repos/\(repo.fullName)/pulls", query: [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "per_page", value: "50"),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "direction", value: "desc")
        ]))
    }

    func issueComments(repo: Repository, number: Int) async throws -> [IssueComment] {
        try await send(makeRequest("repos/\(repo.fullName)/issues/\(number)/comments", query: [
            URLQueryItem(name: "per_page", value: "100")
        ]))
    }

    @discardableResult
    func addIssueComment(repo: Repository, number: Int, body: String) async throws -> IssueComment {
        try await send(makeRequest("repos/\(repo.fullName)/issues/\(number)/comments",
                                   method: "POST", body: jsonBody(["body": body])))
    }

    /// 关闭 / 重开 issue，返回更新后的 issue。
    @discardableResult
    func setIssueState(repo: Repository, number: Int, state: String) async throws -> Issue {
        try await send(makeRequest("repos/\(repo.fullName)/issues/\(number)",
                                   method: "PATCH", body: jsonBody(["state": state])))
    }

    // MARK: - Star

    /// GET /user/starred/{owner}/{repo}：204 已星标，404 未星标。
    func isStarred(repo: Repository) async throws -> Bool {
        let request = try makeRequest("user/starred/\(repo.fullName)")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubError.invalidResponse
        }
        if http.statusCode == 204 { return true }
        if http.statusCode == 404 { return false }
        try check(response: response, data: data)
        return false
    }

    func star(repo: Repository) async throws {
        try await sendNoContent(makeRequest("user/starred/\(repo.fullName)", method: "PUT"))
    }

    func unstar(repo: Repository) async throws {
        try await sendNoContent(makeRequest("user/starred/\(repo.fullName)", method: "DELETE"))
    }

    func starredRepositories() async throws -> [Repository] {
        try await send(makeRequest("user/starred", query: [
            URLQueryItem(name: "per_page", value: "100"),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "direction", value: "desc")
        ]))
    }

    // MARK: - 通知

    func notifications(all: Bool = false) async throws -> [GitHubNotification] {
        try await send(makeRequest("notifications", query: [
            URLQueryItem(name: "all", value: all ? "true" : "false"),
            URLQueryItem(name: "participating", value: "false"),
            URLQueryItem(name: "per_page", value: "50")
        ]))
    }

    /// PATCH /notifications/threads/{thread_id}
    func markNotificationRead(id: String) async throws {
        try await sendNoContent(makeRequest("notifications/threads/\(id)", method: "PATCH"))
    }

    /// PUT /notifications，last_read_at 为 ISO8601 时间。
    func markAllNotificationsRead() async throws {
        let formatter = ISO8601DateFormatter()
        let body = try jsonBody([
            "last_read_at": formatter.string(from: Date()),
            "read": true
        ])
        try await sendNoContent(makeRequest("notifications", method: "PUT", body: body))
    }

    // MARK: - 全局搜索与新建仓库

    func searchRepositories(query: String) async throws -> [Repository] {
        let resp: SearchRepositoriesResponse = try await send(
            makeRequest("search/repositories", query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "per_page", value: "30"),
                URLQueryItem(name: "sort", value: "stars"),
                URLQueryItem(name: "order", value: "desc")
            ]))
        return resp.items
    }

    /// POST /user/repos
    func createRepository(name: String, description: String,
                          isPrivate: Bool, autoInit: Bool) async throws -> Repository {
        var payload: [String: Any] = [
            "name": name,
            "private": isPrivate,
            "auto_init": autoInit
        ]
        if !description.isEmpty { payload["description"] = description }
        return try await send(makeRequest("user/repos", method: "POST",
                                          body: jsonBody(payload)))
    }

    // MARK: - 分支新建 / 删除

    /// POST /repos/{owner}/{repo}/git/refs，ref 形如 refs/heads/<name>
    func createBranch(repo: Repository, name: String, from source: String) async throws {
        let sha = try await branchHeadSHA(repo: repo, branch: source)
        let body = try jsonBody(["ref": "refs/heads/\(name)", "sha": sha])
        try await sendNoContent(makeRequest("repos/\(repo.fullName)/git/refs",
                                            method: "POST", body: body))
    }

    /// DELETE /repos/{owner}/{repo}/git/refs/heads/{branch}
    func deleteBranch(repo: Repository, name: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/git/refs/heads/\(encPath(name))", method: "DELETE"))
    }

    // MARK: - 文件历史与 Blame

    /// GET /repos/{owner}/{repo}/commits?sha=&path=
    func fileHistory(repo: Repository, path: String, branch: String) async throws -> [CommitSummary] {
        try await send(makeRequest("repos/\(repo.fullName)/commits", query: [
            URLQueryItem(name: "sha", value: branch),
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "per_page", value: "30")
        ]))
    }

    /// Blame 没有 REST 接口，走 GraphQL Blob.blame。
    func blame(repo: Repository, path: String, branch: String) async throws -> [BlameRange] {
        let query = """
        query($owner: String!, $name: String!, $expr: String!) {
          repository(owner: $owner, name: $name) {
            object(expression: $expr) {
              ... on Blob {
                blame {
                  ranges {
                    startingLine
                    endingLine
                    commit {
                      oid
                      messageHeadline
                      author { name date user { login } }
                    }
                  }
                }
              }
            }
          }
        }
        """
        let payload: [String: Any] = [
            "query": query,
            "variables": [
                "owner": repo.ownerLogin,
                "name": repo.name,
                "expr": "\(branch):\(path)"
            ]
        ]
        struct Response: Decodable {
            struct DataBox: Decodable { let repository: RepoBox? }
            struct RepoBox: Decodable { let object: ObjectBox? }
            struct ObjectBox: Decodable { let blame: BlameBox? }
            struct BlameBox: Decodable { let ranges: [RangeBox] }
            struct RangeBox: Decodable {
                let startingLine: Int
                let endingLine: Int
                let commit: CommitBox
            }
            struct CommitBox: Decodable {
                let oid: String
                let messageHeadline: String
                let author: AuthorBox?
            }
            struct AuthorBox: Decodable {
                let name: String?
                let date: Date?
                let user: UserBox?
            }
            struct UserBox: Decodable { let login: String }
            struct GraphQLError: Decodable { let message: String }
            let data: DataBox?
            let errors: [GraphQLError]?
        }
        let resp: Response = try await send(
            makeRequest("graphql", method: "POST", body: jsonBody(payload)))
        if let message = resp.errors?.first?.message {
            throw GitHubError.message(message)
        }
        guard let ranges = resp.data?.repository?.object?.blame?.ranges else {
            throw GitHubError.message(
                NSLocalizedString("这个文件没有 Blame 数据，可能是二进制文件或文件不存在", comment: ""))
        }
        return ranges.map {
            BlameRange(startingLine: $0.startingLine,
                       endingLine: $0.endingLine,
                       commitOID: $0.commit.oid,
                       headline: $0.commit.messageHeadline,
                       authorName: $0.commit.author?.user?.login
                           ?? $0.commit.author?.name
                           ?? NSLocalizedString("未知作者", comment: ""),
                       date: $0.commit.author?.date)
        }
    }

    // MARK: - 仓库内代码搜索

    /// GET /search/code?q=<关键词> repo:{owner}/{repo}，带 text-match 片段。
    func searchCode(repo: Repository, query: String) async throws -> [CodeSearchItem] {
        let resp: CodeSearchResponse = try await send(
            makeRequest("search/code", query: [
                URLQueryItem(name: "q", value: "\(query) repo:\(repo.fullName)"),
                URLQueryItem(name: "per_page", value: "30")
            ], accept: "application/vnd.github.text-match+json"))
        return resp.items
    }

    // MARK: - PR 文件改动与合并

    /// GET /repos/{owner}/{repo}/pulls/{pull_number}/files
    func pullRequestFiles(repo: Repository, number: Int) async throws -> [CommitFileChange] {
        try await send(makeRequest("repos/\(repo.fullName)/pulls/\(number)/files",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// PUT /repos/{owner}/{repo}/pulls/{pull_number}/merge
    /// merge_method: merge / squash / rebase。不可合并时 GitHub 返回 405/409。
    func mergePullRequest(repo: Repository, number: Int, method: String) async throws -> MergeResult {
        try await send(makeRequest("repos/\(repo.fullName)/pulls/\(number)/merge",
                                   method: "PUT",
                                   body: jsonBody(["merge_method": method])))
    }

    // MARK: - Release 新建 / 编辑 / 删除

    /// POST /repos/{owner}/{repo}/releases
    func createRelease(repo: Repository, tag: String, name: String, body: String,
                       targetBranch: String, draft: Bool,
                       prerelease: Bool) async throws -> Release {
        var payload: [String: Any] = [
            "tag_name": tag,
            "draft": draft,
            "prerelease": prerelease
        ]
        if !name.isEmpty { payload["name"] = name }
        if !body.isEmpty { payload["body"] = body }
        if !targetBranch.isEmpty { payload["target_commitish"] = targetBranch }
        return try await send(makeRequest("repos/\(repo.fullName)/releases",
                                          method: "POST", body: jsonBody(payload)))
    }

    /// PATCH /repos/{owner}/{repo}/releases/{release_id}
    func updateRelease(repo: Repository, releaseID: Int, tag: String, name: String,
                       body: String, draft: Bool,
                       prerelease: Bool) async throws -> Release {
        let payload: [String: Any] = [
            "tag_name": tag,
            "name": name,
            "body": body,
            "draft": draft,
            "prerelease": prerelease
        ]
        return try await send(makeRequest("repos/\(repo.fullName)/releases/\(releaseID)",
                                          method: "PATCH", body: jsonBody(payload)))
    }

    /// DELETE /repos/{owner}/{repo}/releases/{release_id}（只删 Release，不删 tag）
    func deleteRelease(repo: Repository, releaseID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/releases/\(releaseID)", method: "DELETE"))
    }

    // MARK: - Workflow 启用 / 禁用与 Actions 变量

    /// PUT /repos/{owner}/{repo}/actions/workflows/{workflow_id}/enable|disable
    func setWorkflowEnabled(repo: Repository, workflowID: Int, enabled: Bool) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/workflows/\(workflowID)/\(enabled ? "enable" : "disable")",
            method: "PUT"))
    }

    /// GET /repos/{owner}/{repo}/actions/variables
    func variables(repo: Repository) async throws -> [ActionsVariable] {
        let resp: ActionsVariablesResponse = try await send(
            makeRequest("repos/\(repo.fullName)/actions/variables",
                        query: [URLQueryItem(name: "per_page", value: "100")]))
        return resp.variables
    }

    /// POST /repos/{owner}/{repo}/actions/variables
    func createVariable(repo: Repository, name: String, value: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/variables", method: "POST",
            body: jsonBody(["name": name, "value": value])))
    }

    /// PATCH /repos/{owner}/{repo}/actions/variables/{name}
    func updateVariable(repo: Repository, name: String, value: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/variables/\(enc(name))", method: "PATCH",
            body: jsonBody(["name": name, "value": value])))
    }

    /// DELETE /repos/{owner}/{repo}/actions/variables/{name}
    func deleteVariable(repo: Repository, name: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/variables/\(enc(name))", method: "DELETE"))
    }

    // MARK: - 个人主页与关注

    func userProfile(login: String) async throws -> GitHubUser {
        try await send(makeRequest("users/\(enc(login))"))
    }

    func followers(login: String) async throws -> [GitHubUser] {
        try await send(makeRequest("users/\(enc(login))/followers",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    func following(login: String) async throws -> [GitHubUser] {
        try await send(makeRequest("users/\(enc(login))/following",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    func userRepositories(login: String) async throws -> [Repository] {
        try await send(makeRequest("users/\(enc(login))/repos", query: [
            URLQueryItem(name: "per_page", value: "100"),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "direction", value: "desc")
        ]))
    }

    /// GET /user/following/{username}：204 已关注，404 未关注。
    func isFollowing(login: String) async throws -> Bool {
        let request = try makeRequest("user/following/\(enc(login))")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubError.invalidResponse
        }
        if http.statusCode == 204 { return true }
        if http.statusCode == 404 { return false }
        try check(response: response, data: data)
        return false
    }

    func follow(login: String) async throws {
        try await sendNoContent(makeRequest("user/following/\(enc(login))", method: "PUT"))
    }

    func unfollow(login: String) async throws {
        try await sendNoContent(makeRequest("user/following/\(enc(login))", method: "DELETE"))
    }

    /// 解析 workflow YAML 里的 workflow_dispatch inputs，生成动态表单。
    /// 这是轻量解析，只处理常见写法；解析不到就按无参数触发。
    func dispatchInputs(repo: Repository, workflow: Workflow, branch: String) async -> [DispatchInput] {
        guard let file = try? await fileContent(repo: repo, path: workflow.path, branch: branch),
              let yaml = file.decodedText else { return [] }
        return WorkflowYAMLParser.parseDispatchInputs(yaml)
    }

    // MARK: - Gist

    func gists() async throws -> [Gist] {
        try await send(makeRequest("gists", query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    func gist(id: String) async throws -> Gist {
        try await send(makeRequest("gists/\(enc(id))"))
    }

    func createGist(description: String, isPublic: Bool,
                    files: [(name: String, content: String)]) async throws -> Gist {
        var fileMap: [String: Any] = [:]
        for f in files { fileMap[f.name] = ["content": f.content] }
        let body: [String: Any] = ["description": description, "public": isPublic, "files": fileMap]
        return try await send(makeRequest("gists", method: "POST", body: try jsonBody(body)))
    }

    /// 编辑 Gist：files 里 content 为 nil 表示删除该文件；改名用 newName。
    func updateGist(id: String, description: String,
                    files: [(name: String, newName: String?, content: String?)]) async throws -> Gist {
        var fileMap: [String: Any] = [:]
        for f in files {
            if let content = f.content {
                var entry: [String: Any] = ["content": content]
                if let newName = f.newName, newName != f.name { entry["filename"] = newName }
                fileMap[f.name] = entry
            } else {
                fileMap[f.name] = NSNull()
            }
        }
        let body: [String: Any] = ["description": description, "files": fileMap]
        return try await send(makeRequest("gists/\(enc(id))", method: "PATCH", body: try jsonBody(body)))
    }

    func deleteGist(id: String) async throws {
        try await sendNoContent(makeRequest("gists/\(enc(id))", method: "DELETE"))
    }

    // MARK: - 仓库设置

    func updateRepository(repo: Repository, description: String?, homepage: String?,
                          isPrivate: Bool?, archived: Bool?) async throws -> Repository {
        var body: [String: Any] = [:]
        if let description { body["description"] = description }
        if let homepage { body["homepage"] = homepage }
        if let isPrivate { body["private"] = isPrivate }
        if let archived { body["archived"] = archived }
        return try await send(makeRequest("repos/\(repo.fullName)", method: "PATCH",
                                          body: try jsonBody(body)))
    }

    func repositoryTopics(repo: Repository) async throws -> [String] {
        struct Topics: Decodable { let names: [String] }
        let result: Topics = try await send(makeRequest("repos/\(repo.fullName)/topics"))
        return result.names
    }

    func setRepositoryTopics(repo: Repository, topics: [String]) async throws -> [String] {
        struct Topics: Decodable { let names: [String] }
        let result: Topics = try await send(makeRequest(
            "repos/\(repo.fullName)/topics", method: "PUT",
            body: try jsonBody(["names": topics])))
        return result.names
    }

    // MARK: - 标签管理

    func labels(repo: Repository) async throws -> [IssueLabel] {
        try await send(makeRequest("repos/\(repo.fullName)/labels",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    func createLabel(repo: Repository, name: String, color: String,
                     description: String) async throws -> IssueLabel {
        try await send(makeRequest("repos/\(repo.fullName)/labels", method: "POST",
                                   body: try jsonBody(["name": name, "color": color,
                                                       "description": description])))
    }

    func updateLabel(repo: Repository, currentName: String, newName: String,
                     color: String, description: String) async throws -> IssueLabel {
        try await send(makeRequest("repos/\(repo.fullName)/labels/\(enc(currentName))",
                                   method: "PATCH",
                                   body: try jsonBody(["new_name": newName, "color": color,
                                                       "description": description])))
    }

    func deleteLabel(repo: Repository, name: String) async throws {
        try await sendNoContent(makeRequest("repos/\(repo.fullName)/labels/\(enc(name))",
                                            method: "DELETE"))
    }

    // MARK: - 里程碑

    func milestones(repo: Repository, state: String = "all") async throws -> [Milestone] {
        try await send(makeRequest("repos/\(repo.fullName)/milestones", query: [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "per_page", value: "100")]))
    }

    func createMilestone(repo: Repository, title: String,
                         description: String) async throws -> Milestone {
        try await send(makeRequest("repos/\(repo.fullName)/milestones", method: "POST",
                                   body: try jsonBody(["title": title,
                                                       "description": description])))
    }

    func setMilestoneState(repo: Repository, number: Int, state: String) async throws -> Milestone {
        try await send(makeRequest("repos/\(repo.fullName)/milestones/\(number)",
                                   method: "PATCH", body: try jsonBody(["state": state])))
    }

    // MARK: - PR 审查

    /// GET /repos/{owner}/{repo}/pulls/{pull_number}/reviews
    func pullRequestReviews(repo: Repository, number: Int) async throws -> [PullRequestReview] {
        try await send(makeRequest("repos/\(repo.fullName)/pulls/\(number)/reviews",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// POST /repos/{owner}/{repo}/pulls/{pull_number}/reviews
    /// event: APPROVE / REQUEST_CHANGES / COMMENT。后两者 GitHub 要求 body 非空；
    /// 不能批准/请求修改自己的 PR，GitHub 返回 422，错误原样抛给界面。
    @discardableResult
    func submitReview(repo: Repository, number: Int, event: ReviewEvent,
                      body: String) async throws -> PullRequestReview {
        var payload: [String: Any] = ["event": event.rawValue]
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { payload["body"] = trimmed }
        return try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)/reviews",
            method: "POST", body: try jsonBody(payload)))
    }

    // MARK: - Actions Secrets（列表/删除真接通；新建需 sealed box 加密，见 SecretsView 说明）

    /// GET /repos/{owner}/{repo}/actions/secrets（只回名字与时间，值永不回读）
    func secrets(repo: Repository) async throws -> [ActionsSecret] {
        let resp: ActionsSecretsResponse = try await send(
            makeRequest("repos/\(repo.fullName)/actions/secrets",
                        query: [URLQueryItem(name: "per_page", value: "100")]))
        return resp.secrets
    }

    /// DELETE /repos/{owner}/{repo}/actions/secrets/{name}
    func deleteSecret(repo: Repository, name: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/secrets/\(enc(name))", method: "DELETE"))
    }

    // MARK: - 洞察：协作者 / 贡献者 / 流量

    /// GET /repos/{owner}/{repo}/collaborators
    func collaborators(repo: Repository) async throws -> [Collaborator] {
        try await send(makeRequest("repos/\(repo.fullName)/collaborators",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// GET /repos/{owner}/{repo}/contributors（按贡献数降序，GitHub 默认序）
    /// 空仓库 GitHub 返回 204 无内容，按空列表处理而不是解码失败。
    func contributors(repo: Repository) async throws -> [Contributor] {
        let request = try makeRequest("repos/\(repo.fullName)/contributors",
                                      query: [URLQueryItem(name: "per_page", value: "100")])
        let (data, response) = try await session.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 204 { return [] }
        try check(response: response, data: data)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode([Contributor].self, from: data) }
        catch { throw GitHubError.invalidResponse }
    }

    /// GET /repos/{owner}/{repo}/traffic/views（近 14 天，需 push 权限，否则 403）
    func trafficViews(repo: Repository) async throws -> TrafficViews {
        try await send(makeRequest("repos/\(repo.fullName)/traffic/views"))
    }

    /// GET /repos/{owner}/{repo}/traffic/clones（近 14 天，需 push 权限，否则 403）
    func trafficClones(repo: Repository) async throws -> TrafficClones {
        try await send(makeRequest("repos/\(repo.fullName)/traffic/clones"))
    }

}

enum WorkflowYAMLParser {
    static func parseDispatchInputs(_ yaml: String) -> [DispatchInput] {
        let lines = yaml.components(separatedBy: "\n")
        var inputs: [DispatchInput] = []
        var inDispatch = false
        var inInputs = false
        var inputsIndent = 0
        var current: DispatchInput?
        var inOptions = false

        func indent(of line: String) -> Int {
            line.prefix(while: { $0 == " " }).count
        }
        func flush() {
            if let c = current { inputs.append(c); current = nil }
        }

        for raw in lines {
            let line = raw.replacingOccurrences(of: "\t", with: "  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let ind = indent(of: line)

            if trimmed.hasPrefix("workflow_dispatch") { inDispatch = true; continue }
            guard inDispatch else { continue }

            if !inInputs {
                if trimmed == "inputs:" { inInputs = true; inputsIndent = ind }
                else if ind == 0 { break }
                continue
            }
            // inputs 结束：缩进回到 inputs 同级或更浅且不是选项列表
            if ind <= inputsIndent && !trimmed.hasPrefix("-") { break }

            if inOptions && trimmed.hasPrefix("-") {
                let opt = trimmed.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                current?.options.append(opt)
                continue
            }
            inOptions = false

            // 输入名：inputs 下一层、冒号结尾、无空格
            if ind == inputsIndent + 2, trimmed.hasSuffix(":"),
               !trimmed.contains(" ") {
                flush()
                current = DispatchInput(name: String(trimmed.dropLast()))
                continue
            }
            guard current != nil, let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon])
            let value = trimmed[trimmed.index(after: colon)...]
                .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            switch key {
            case "description": current?.description = value
            case "required": current?.required = (value == "true")
            case "default": current?.defaultValue = value
            case "type": current?.type = value
            case "options": inOptions = true
            default: break
            }
        }
        flush()
        return inputs
    }
}
