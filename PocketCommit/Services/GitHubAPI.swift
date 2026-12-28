import Foundation

enum GitHubError: LocalizedError {
    case notLoggedIn
    case http(Int, String)
    case conflict(String)
    case rateLimited(reset: Date?)
    case invalidResponse
    case message(String)

    var isNotFound: Bool {
        if case .http(let code, _) = self { return code == 404 }
        return false
    }

    var statusCode: Int? {
        if case .http(let code, _) = self { return code }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return NSLocalizedString("还没有登录 GitHub", comment: "")
        case .http(let code, let msg): return String(format: NSLocalizedString("GitHub 返回 %lld：%@", comment: ""), code, msg)
        case .conflict(let msg): return msg
        case .rateLimited(let reset):
            if let reset {
                return String(format: NSLocalizedString(
                    "GitHub API 限流了，%@ 后恢复，到时再试", comment: ""),
                    reset.formatted(date: .omitted, time: .shortened))
            }
            return NSLocalizedString("GitHub API 限流了，稍等一会儿再试", comment: "")
        case .invalidResponse: return NSLocalizedString("GitHub 返回了无法识别的数据", comment: "")
        case .message(let msg): return msg
        }
    }
}

/// GraphQL 响应信封：data 与 errors 可同时存在（部分成功），
/// 不能只看 HTTP 状态码。
private struct GraphQLEnvelope<U: Decodable>: Decodable {
    let data: U?
    let errors: [GraphQLErrorItem]?
}

private struct GraphQLErrorItem: Decodable {
    let message: String?
    let type: String?
}

final class GitHubAPI {
    static let shared = GitHubAPI()
    private let base = "https://api.github.com"
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        // HTTP 层缓存：ETag/Last-Modified 命中时少传数据；
        // 显式离线缓存（OfflineCacheStore）是另一层，两者不冲突
        config.urlCache = URLCache(memoryCapacity: 20 * 1024 * 1024,
                                   diskCapacity: 100 * 1024 * 1024)
        config.requestCachePolicy = .useProtocolCachePolicy
        session = URLSession(configuration: config)
    }

    var token: String? { KeychainStore.loadToken() }

    /// HTTP 层缓存占用（内存+磁盘字节），缓存清理页展示用。
    var httpCacheBytes: Int64 {
        guard let cache = session.configuration.urlCache else { return 0 }
        return Int64(cache.currentMemoryUsage + cache.currentDiskUsage)
    }

    /// 清空 HTTP 层缓存；离线缓存与草稿是另外两层，不受影响。
    func clearHTTPCache() {
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    // MARK: - 基础请求

    private func makeRequest(_ path: String, method: String = "GET",
                             query: [URLQueryItem] = [],
                             body: Data? = nil,
                             accept: String = "application/vnd.github+json") throws -> URLRequest {
        guard let token else { throw GitHubError.notLoggedIn }
        // path 已逐段编码，用字符串拼接避免 appendingPathComponent 二次编码 %
        guard var components = URLComponents(string: base + "/" + path) else {
            throw GitHubError.invalidResponse
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw GitHubError.invalidResponse }
        var request = URLRequest(url: url)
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

    /// 真正发请求：GET/HEAD 的瞬时失败（网关 5xx、超时、连接中断）
    /// 与等得起的限流自动重试（最多 3 次含首次）；写请求不重发，
    /// 防重复提交。限流等待太久直接抛 rateLimited 带恢复时间。
    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var attempt = 1
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse,
                   RetryPolicy.shouldRetryHTTP(method: request.httpMethod,
                                               statusCode: http.statusCode,
                                               attempt: attempt) {
                    let retryAfter = RetryPolicy.parseRetryAfter(
                        http.value(forHTTPHeaderField: "Retry-After"))
                    if let wait = RetryPolicy.delay(attempt: attempt,
                                                    retryAfter: retryAfter) {
                        try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                        attempt += 1
                        continue
                    }
                }
                return (data, response)
            } catch let error as URLError {
                guard RetryPolicy.shouldRetryURLError(
                    method: request.httpMethod, code: error.code, attempt: attempt),
                      let wait = RetryPolicy.delay(attempt: attempt, retryAfter: nil)
                else { throw error }
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                attempt += 1
            }
        }
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await perform(request)
        try check(response: response, data: data)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(T.self, from: data) }
        catch { throw GitHubError.invalidResponse }
    }

    private func sendNoContent(_ request: URLRequest) async throws {
        let (data, response) = try await perform(request)
        try check(response: response, data: data)
    }

    private func check(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            struct APIError: Decodable { let message: String? }
            let msg = (try? JSONDecoder().decode(APIError.self, from: data))?.message ?? NSLocalizedString("请求失败", comment: "")
            if http.statusCode == 401 { throw GitHubError.message(NSLocalizedString("登录已失效，请重新登录", comment: "")) }
            let remaining = http.value(forHTTPHeaderField: "x-ratelimit-remaining")
                .flatMap { Int($0) }
            if RetryPolicy.isRateLimited(statusCode: http.statusCode,
                                         remaining: remaining, message: msg) {
                let reset = RetryPolicy.parseRateLimitReset(
                    http.value(forHTTPHeaderField: "x-ratelimit-reset"))
                    ?? RetryPolicy.parseRetryAfter(
                        http.value(forHTTPHeaderField: "Retry-After"))
                        .map { Date().addingTimeInterval($0) }
                throw GitHubError.rateLimited(reset: reset)
            }
            throw GitHubError.http(http.statusCode, msg)
        }
    }

    private func jsonBody(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    /// 单个路径段编码：urlPathAllowed 含 /，标签名里的斜杠不编码会把路径拆成两段。
    private func enc(_ s: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// 路径逐段编码，保留斜杠
    private func encPath(_ path: String) -> String {
        path.split(separator: "/").map { enc(String($0)) }.joined(separator: "/")
    }

    // MARK: - 用户与仓库

    func currentUser() async throws -> GitHubUser {
        try await send(makeRequest("user"))
    }

    /// 仓库列表分页：一页一拉，列表滚到底再拉下一页，
    /// 不再一次拉 300 个堵首屏。perPage 上限 GitHub 是 100。
    func repositories(page: Int = 1, perPage: Int = 50) async throws -> [Repository] {
        try await send(makeRequest("user/repos", query: [
            URLQueryItem(name: "per_page", value: "\(min(max(perPage, 1), 100))"),
            URLQueryItem(name: "page", value: "\(max(page, 1))"),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "affiliation", value: "owner,collaborator,organization_member")
        ]))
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
        guard !changes.isEmpty else {
            throw GitHubError.message(NSLocalizedString("没有要提交的改动", comment: ""))
        }
        let currentHead = try await branchHeadSHA(repo: repo, branch: branch)
        // 每条草稿的基准都要查：不同时间存的草稿基准可能不一样，只查第一条会漏
        let staleBase = changes.contains {
            !$0.baseHeadSHA.isEmpty && $0.baseHeadSHA != currentHead
        }
        if staleBase {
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
                if let original = change.originalPath, original != change.path {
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

    /// GET /repos/{owner}/{repo}/actions/runs/{run_id}（刷新单个运行状态）
    func run(repo: Repository, runID: Int) async throws -> WorkflowRun {
        try await send(makeRequest("repos/\(repo.fullName)/actions/runs/\(runID)"))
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
        let (data, response) = try await perform(request)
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

    /// 仓库源码 ZIP（当前分支）：GET /repos/{owner}/{repo}/zipball/{ref}，302 到 codeload
    func repoZipDownloadRequest(repo: Repository, branch: String) throws -> URLRequest {
        try makeRequest("repos/\(repo.fullName)/zipball/\(encPath(branch))",
                        accept: "application/vnd.github+json")
    }

    func releaseAssetDownloadRequest(repo: Repository, assetID: Int) throws -> URLRequest {
        try makeRequest("repos/\(repo.fullName)/releases/assets/\(assetID)",
                        accept: "application/octet-stream")
    }

    // MARK: - 提交历史

    func listCommits(repo: Repository, branch: String, page: Int = 1,
                     perPage: Int = 30) async throws -> [CommitSummary] {
        try await send(makeRequest("repos/\(repo.fullName)/commits", query: [
            URLQueryItem(name: "sha", value: branch),
            URLQueryItem(name: "per_page", value: "\(min(max(perPage, 1), 100))"),
            URLQueryItem(name: "page", value: "\(page)")
        ]))
    }

    /// 单个提交详情，含每个文件的增删行数与 patch。
    func commitDetail(repo: Repository, sha: String) async throws -> CommitDetail {
        try await send(makeRequest("repos/\(repo.fullName)/commits/\(sha)"))
    }

    // MARK: - Issues / Pull Requests

    /// GitHub 的 issues 接口会混入 PR，界面层用 isPullRequest 过滤。
    func issues(repo: Repository, state: String = "open",
                page: Int = 1, perPage: Int = 50) async throws -> [Issue] {
        try await send(makeRequest("repos/\(repo.fullName)/issues", query: [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "per_page", value: "\(min(max(perPage, 1), 100))"),
            URLQueryItem(name: "page", value: "\(max(page, 1))"),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "direction", value: "desc")
        ]))
    }

    func pullRequests(repo: Repository, state: String = "open",
                      page: Int = 1, perPage: Int = 50) async throws -> [PullRequest] {
        try await send(makeRequest("repos/\(repo.fullName)/pulls", query: [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "per_page", value: "\(min(max(perPage, 1), 100))"),
            URLQueryItem(name: "page", value: "\(max(page, 1))"),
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

    /// 关闭 / 重开 PR：PATCH /repos/{owner}/{repo}/pulls/{number} {state}。
    /// 已合并的 PR 不能重开，GitHub 会拒绝，错误原样抛给界面（批量时逐条报）。
    func setPullRequestState(repo: Repository, number: Int, state: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)",
            method: "PATCH", body: jsonBody(["state": state])))
    }

    /// 给 Issue/PR 加标签：POST /repos/{owner}/{repo}/issues/{number}/labels
    /// 只追加不覆盖已有标签（与 updateIssueMeta 传完整集合不同），批量加标签用。
    func addLabels(repo: Repository, number: Int, labels: [String]) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/issues/\(number)/labels",
            method: "POST", body: jsonBody(["labels": labels])))
    }

    /// 移除 Issue/PR 的一个标签：
    /// DELETE /repos/{owner}/{repo}/issues/{number}/labels/{name}
    /// 没有该标签时 GitHub 回 404，批量前先用 BatchIssueLogic 过滤掉。
    func removeLabel(repo: Repository, number: Int, label: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/issues/\(number)/labels/\(enc(label))",
            method: "DELETE"))
    }

    // MARK: - Star

    /// GET /user/starred/{owner}/{repo}：204 已星标，404 未星标。
    func isStarred(repo: Repository) async throws -> Bool {
        let request = try makeRequest("user/starred/\(repo.fullName)")
        let (data, response) = try await perform(request)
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

    func starredRepositories(page: Int = 1, perPage: Int = 100) async throws -> [Repository] {
        try await send(makeRequest("user/starred", query: [
            URLQueryItem(name: "per_page", value: "\(min(max(perPage, 1), 100))"),
            URLQueryItem(name: "page", value: "\(max(page, 1))"),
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
        try await sendNoContent(makeRequest("notifications/threads/\(enc(id))", method: "PATCH"))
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

    /// 趋势仓库（搜索接口近似，无官方 Trending 接口）：
    /// 近 N 天新建、按总星标排序，分页 30/页。
    func trendingRepositories(period: TrendingPeriod, language: String?,
                              page: Int = 1) async throws -> [Repository] {
        let resp: SearchRepositoriesResponse = try await send(
            makeRequest("search/repositories", query: [
                URLQueryItem(name: "q",
                             value: TrendingLogic.query(period: period,
                                                        language: language)),
                URLQueryItem(name: "per_page", value: "30"),
                URLQueryItem(name: "page", value: "\(max(1, page))"),
                URLQueryItem(name: "sort", value: "stars"),
                URLQueryItem(name: "order", value: "desc")
            ]))
        return resp.items
    }

    /// 按话题找仓库：search/repositories 的 topic: 限定符，
    /// 按星标排序，分页 30/页。话题名先规范化再拼查询。
    func topicRepositories(topic: String, language: String? = nil,
                           page: Int = 1) async throws -> [Repository] {
        let resp: SearchRepositoriesResponse = try await send(
            makeRequest("search/repositories", query: [
                URLQueryItem(name: "q",
                             value: TopicsLogic.query(topic: topic,
                                                      language: language)),
                URLQueryItem(name: "per_page", value: "30"),
                URLQueryItem(name: "page", value: "\(max(1, page))"),
                URLQueryItem(name: "sort", value: "stars"),
                URLQueryItem(name: "order", value: "desc")
            ]))
        return resp.items
    }

    /// 按语言找仓库：search/repositories 的 language: 限定符，
    /// 按星标排序，分页 30/页。语言名先规范化再拼查询。
    func languageRepositories(language: String, minStars: Int = 0,
                              page: Int = 1) async throws -> [Repository] {
        let resp: SearchRepositoriesResponse = try await send(
            makeRequest("search/repositories", query: [
                URLQueryItem(name: "q",
                             value: LanguagesLogic.query(
                                language: language, minStars: minStars)),
                URLQueryItem(name: "per_page", value: "30"),
                URLQueryItem(name: "page", value: "\(max(1, page))"),
                URLQueryItem(name: "sort", value: "stars"),
                URLQueryItem(name: "order", value: "desc")
            ]))
        return resp.items
    }

    /// GET /repos/{owner}/{repo}/license：仓库没有可识别的许可证文件时
    /// GitHub 返回 404，这里返回 nil 表示没许可证，不是错误。
    func repoLicense(repo: Repository) async throws -> RepoLicenseFile? {
        do {
            return try await send(
                makeRequest("repos/\(repo.fullName)/license"))
        } catch let error as GitHubError where error.isNotFound {
            return nil
        }
    }

    /// GET /licenses/{key}：许可证目录详情（权限/条件/限制/正文）。
    /// 自定义许可证不在目录里时 404，返回 nil。
    func licenseCatalog(key: String) async throws -> LicenseCatalogEntry? {
        let safe = key.addingPercentEncoding(
            withAllowedCharacters: .alphanumerics
                .union(CharacterSet(charactersIn: "-."))) ?? key
        do {
            return try await send(makeRequest("licenses/\(safe)"))
        } catch let error as GitHubError where error.isNotFound {
            return nil
        }
    }

    /// POST /user/repos。gitignoreTemplate / licenseTemplate 是 GitHub
    /// 官方模板名，选了模板 GitHub 会生成对应文件并产生初始提交。
    func createRepository(name: String, description: String,
                          isPrivate: Bool, autoInit: Bool,
                          gitignoreTemplate: String = "",
                          licenseTemplate: String = "") async throws -> Repository {
        var payload: [String: Any] = [
            "name": name,
            "private": isPrivate,
            "auto_init": autoInit
        ]
        if !description.isEmpty { payload["description"] = description }
        if !gitignoreTemplate.isEmpty {
            payload["gitignore_template"] = gitignoreTemplate
        }
        if !licenseTemplate.isEmpty {
            payload["license_template"] = licenseTemplate
        }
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
        let (data, response) = try await perform(request)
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
    /// 读不到 workflow 文件时抛错让界面提示，而不是假装没有参数直接触发。
    func dispatchInputs(repo: Repository, workflow: Workflow, branch: String) async throws -> [DispatchInput] {
        let file = try await fileContent(repo: repo, path: workflow.path, branch: branch)
        guard let yaml = file.decodedText else {
            throw GitHubError.message(NSLocalizedString(
                "读不到这个工作流的参数定义，文件可能太大了", comment: ""))
        }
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

    /// GET /gists/starred：我星标过的 Gist。
    func starredGists() async throws -> [Gist] {
        try await send(makeRequest("gists/starred",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// GET /gists/{id}/star：204 已星标，404 未星标（同仓库星标的判定方式）。
    func isGistStarred(id: String) async throws -> Bool {
        let request = try makeRequest("gists/\(enc(id))/star")
        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubError.invalidResponse
        }
        if http.statusCode == 204 { return true }
        if http.statusCode == 404 { return false }
        try check(response: response, data: data)
        return false
    }

    func starGist(id: String) async throws {
        try await sendNoContent(makeRequest("gists/\(enc(id))/star", method: "PUT"))
    }

    func unstarGist(id: String) async throws {
        try await sendNoContent(makeRequest("gists/\(enc(id))/star", method: "DELETE"))
    }

    /// POST /gists/{id}/forks：把别人的 Gist 复制一份到自己名下，返回新 Gist。
    func forkGist(id: String) async throws -> Gist {
        try await send(makeRequest("gists/\(enc(id))/forks", method: "POST"))
    }

    func gistComments(id: String) async throws -> [GistComment] {
        try await send(makeRequest("gists/\(enc(id))/comments",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    func createGistComment(id: String, body: String) async throws -> GistComment {
        try await send(makeRequest("gists/\(enc(id))/comments", method: "POST",
                                   body: try jsonBody(["body": body])))
    }

    func updateGistComment(id: String, commentID: Int,
                           body: String) async throws -> GistComment {
        try await send(makeRequest("gists/\(enc(id))/comments/\(commentID)",
                                   method: "PATCH",
                                   body: try jsonBody(["body": body])))
    }

    func deleteGistComment(id: String, commentID: Int) async throws {
        try await sendNoContent(makeRequest(
            "gists/\(enc(id))/comments/\(commentID)", method: "DELETE"))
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

    /// PATCH /repos/{owner}/{repo} {default_branch}：切换默认分支
    func setDefaultBranch(repo: Repository, branch: String) async throws -> Repository {
        try await send(makeRequest("repos/\(repo.fullName)", method: "PATCH",
                                   body: try jsonBody(["default_branch": branch])))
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

    /// DELETE /repos/{owner}/{repo}/milestones/{number}
    /// 删掉后挂着它的 Issue/PR 只是失去里程碑，本身不受影响。
    func deleteMilestone(repo: Repository, number: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/milestones/\(number)", method: "DELETE"))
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

    /// GET /repos/{owner}/{repo}/pulls/{pull_number}/requested_reviewers
    func requestedReviewers(repo: Repository, number: Int) async throws -> RequestedReviewers {
        try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)/requested_reviewers"))
    }

    /// POST /repos/{owner}/{repo}/pulls/{pull_number}/requested_reviewers
    /// reviewers 是用户名、teamReviewers 是团队 slug；只能请求有仓库
    /// 访问权限的人/团队，请求作者本人 GitHub 返回 422，原样抛给界面。
    @discardableResult
    func requestReviewers(repo: Repository, number: Int,
                          reviewers: [String], teams: [String]) async throws -> RequestedReviewers {
        var payload: [String: Any] = [:]
        if !reviewers.isEmpty { payload["reviewers"] = reviewers }
        if !teams.isEmpty { payload["team_reviewers"] = teams }
        return try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)/requested_reviewers",
            method: "POST", body: try jsonBody(payload)))
    }

    /// DELETE /repos/{owner}/{repo}/pulls/{pull_number}/requested_reviewers
    /// 撤销待审查请求；已提交过审查的人不在待审查名单里，撤不了其审查。
    @discardableResult
    func removeRequestedReviewers(repo: Repository, number: Int,
                                  reviewers: [String], teams: [String]) async throws -> RequestedReviewers {
        var payload: [String: Any] = [:]
        if !reviewers.isEmpty { payload["reviewers"] = reviewers }
        if !teams.isEmpty { payload["team_reviewers"] = teams }
        return try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)/requested_reviewers",
            method: "DELETE", body: try jsonBody(payload)))
    }

    // MARK: - Actions Secrets（列表/新建/更新/删除全接通）

    /// GET /repos/{owner}/{repo}/actions/secrets（只回名字与时间，值永不回读）
    func secrets(repo: Repository) async throws -> [ActionsSecret] {
        let resp: ActionsSecretsResponse = try await send(
            makeRequest("repos/\(repo.fullName)/actions/secrets",
                        query: [URLQueryItem(name: "per_page", value: "100")]))
        return resp.secrets
    }

    /// GET /repos/{owner}/{repo}/actions/secrets/public-key
    /// 新建/更新密钥前先取仓库公钥做 sealed box 加密。
    func secretPublicKey(repo: Repository) async throws -> SecretPublicKey {
        try await send(makeRequest(
            "repos/\(repo.fullName)/actions/secrets/public-key"))
    }

    /// PUT /repos/{owner}/{repo}/actions/secrets/{name}
    /// 值在本机用仓库公钥 sealed box 加密后才上传，明文不出设备。
    /// 返回 true = 新建（201），false = 更新已有（204）。
    @discardableResult
    func putSecret(repo: Repository, name: String, value: String) async throws -> Bool {
        let publicKey = try await secretPublicKey(repo: repo)
        guard let keyData = publicKey.keyData else {
            throw GitHubError.message(
                NSLocalizedString("仓库公钥无法识别，无法加密密钥", comment: ""))
        }
        let encrypted = try SealedBox.seal(message: Data(value.utf8),
                                           recipientPublicKey: keyData)
        let request = try makeRequest(
            "repos/\(repo.fullName)/actions/secrets/\(enc(name))",
            method: "PUT",
            body: try jsonBody([
                "encrypted_value": encrypted.base64EncodedString(),
                "key_id": publicKey.keyId
            ]))
        let (data, response) = try await perform(request)
        try check(response: response, data: data)
        return (response as? HTTPURLResponse)?.statusCode == 201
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
        let (data, response) = try await perform(request)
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

    /// GET /repos/{owner}/{repo}/traffic/popular/referrers
    /// 近 14 天访客来源 Top 10，需 push 权限，否则 403。
    func trafficReferrers(repo: Repository) async throws -> [TrafficReferrer] {
        try await send(makeRequest("repos/\(repo.fullName)/traffic/popular/referrers"))
    }

    /// GET /repos/{owner}/{repo}/traffic/popular/paths
    /// 近 14 天热门页面 Top 10，需 push 权限，否则 403。
    func trafficPaths(repo: Repository) async throws -> [TrafficPath] {
        try await send(makeRequest("repos/\(repo.fullName)/traffic/popular/paths"))
    }

    // MARK: - Pages / 统计

    /// GET /repos/{owner}/{repo}/pages，没启用时 404 → nil（不是错误）。
    func pages(repo: Repository) async throws -> RepoPages? {
        do {
            return try await send(makeRequest("repos/\(repo.fullName)/pages"))
        } catch let error as GitHubError where error.isNotFound {
            return nil
        }
    }

    /// POST /repos/{owner}/{repo}/pages，从分支目录启用（legacy 构建）。
    /// 私有仓库 Pages 需要付费计划等限制时 GitHub 会拒绝，原因原样抛出。
    func enablePages(repo: Repository, branch: String, path: String) async throws -> RepoPages {
        try await send(makeRequest(
            "repos/\(repo.fullName)/pages", method: "POST",
            body: jsonBody(["source": ["branch": branch, "path": path]])))
    }

    /// PUT /repos/{owner}/{repo}/pages，改发布分支/目录。
    func updatePagesSource(repo: Repository, branch: String, path: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/pages", method: "PUT",
            body: jsonBody(["source": ["branch": branch, "path": path]])))
    }

    /// DELETE /repos/{owner}/{repo}/pages，停用 Pages（站点下线，仓库文件不动）。
    func disablePages(repo: Repository) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/pages", method: "DELETE"))
    }

    /// GET /repos/{owner}/{repo}/pages/builds/latest，从没构建过时 404 → nil。
    func latestPagesBuild(repo: Repository) async throws -> PagesBuild? {
        do {
            return try await send(makeRequest(
                "repos/\(repo.fullName)/pages/builds/latest"))
        } catch let error as GitHubError where error.isNotFound {
            return nil
        }
    }

    /// 最近 100 次运行 + 总数，给 Actions 用量统计用（样本口径界面明说）。
    func runsSample(repo: Repository) async throws -> (runs: [WorkflowRun], total: Int) {
        let resp: WorkflowRunsResponse = try await send(makeRequest(
            "repos/\(repo.fullName)/actions/runs",
            query: [URLQueryItem(name: "per_page", value: "100")]))
        return (resp.workflowRuns, resp.totalCount)
    }

    // MARK: - Fork / 模板生成

    /// POST /repos/{owner}/{repo}/forks {name?, default_branch_only}
    /// 返回新仓库（GitHub 异步复制，可能稍后才完整）。
    func forkRepository(repo: Repository, name: String,
                        defaultBranchOnly: Bool) async throws -> Repository {
        var payload: [String: Any] = ["default_branch_only": defaultBranchOnly]
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { payload["name"] = trimmed }
        return try await send(makeRequest("repos/\(repo.fullName)/forks",
                                          method: "POST", body: jsonBody(payload)))
    }

    /// POST /repos/{template_owner}/{template_repo}/generate
    /// {name, description?, private, include_all_branches}
    func generateFromTemplate(template: Repository, name: String,
                              description: String, isPrivate: Bool,
                              includeAllBranches: Bool) async throws -> Repository {
        var payload: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespaces),
            "private": isPrivate,
            "include_all_branches": includeAllBranches
        ]
        if !description.isEmpty { payload["description"] = description }
        return try await send(makeRequest("repos/\(template.fullName)/generate",
                                          method: "POST", body: jsonBody(payload)))
    }

    // MARK: - Issue / PR 新建

    /// GET /repos/{owner}/{repo}/assignees，可被指派的用户
    func assignees(repo: Repository) async throws -> [GitHubUser] {
        try await send(makeRequest("repos/\(repo.fullName)/assignees", query: [
            URLQueryItem(name: "per_page", value: "100")
        ]))
    }

    /// POST /repos/{owner}/{repo}/issues {title, body?, labels?, assignees?}
    func createIssue(repo: Repository, title: String, body: String,
                     labels: [String], assignees: [String]) async throws -> Issue {
        var payload: [String: Any] = ["title": title]
        if !body.isEmpty { payload["body"] = body }
        if !labels.isEmpty { payload["labels"] = labels }
        if !assignees.isEmpty { payload["assignees"] = assignees }
        return try await send(makeRequest("repos/\(repo.fullName)/issues",
                                          method: "POST", body: jsonBody(payload)))
    }

    /// POST /repos/{owner}/{repo}/pulls {title, body?, head, base, draft}
    /// head 为同仓库分支名；跨 fork 需 "owner:branch" 形式，本界面只选同仓库分支。
    func createPullRequest(repo: Repository, title: String, body: String,
                           head: String, base: String,
                           draft: Bool) async throws -> PullRequest {
        var payload: [String: Any] = [
            "title": title, "head": head, "base": base, "draft": draft
        ]
        if !body.isEmpty { payload["body"] = body }
        return try await send(makeRequest("repos/\(repo.fullName)/pulls",
                                          method: "POST", body: jsonBody(payload)))
    }

    // MARK: - 仓库概览

    /// GET /repos/{owner}/{repo}/languages → {语言: 字节数}
    func languages(repo: Repository) async throws -> [String: Int] {
        try await send(makeRequest("repos/\(repo.fullName)/languages"))
    }

    /// GET /repos/{owner}/{repo}/readme?ref=<branch>，无 README 时抛 404 错误
    func readme(repo: Repository, branch: String) async throws -> FileContentResponse {
        try await send(makeRequest("repos/\(repo.fullName)/readme", query: [
            URLQueryItem(name: "ref", value: branch)
        ]))
    }

    // MARK: - Watch 订阅

    /// GET /repos/{owner}/{repo}/subscription：404 表示未订阅，返回 nil。
    func subscription(repo: Repository) async throws -> WatchSubscription? {
        let request = try makeRequest("repos/\(repo.fullName)/subscription")
        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubError.invalidResponse
        }
        if http.statusCode == 404 { return nil }
        try check(response: response, data: data)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(WatchSubscription.self, from: data) }
        catch { throw GitHubError.invalidResponse }
    }

    /// PUT /repos/{owner}/{repo}/subscription {subscribed, ignored}
    /// Watch: subscribed=true, ignored=false；忽略: subscribed=false, ignored=true。
    @discardableResult
    func setSubscription(repo: Repository, subscribed: Bool,
                         ignored: Bool) async throws -> WatchSubscription {
        try await send(makeRequest(
            "repos/\(repo.fullName)/subscription", method: "PUT",
            body: jsonBody(["subscribed": subscribed, "ignored": ignored])))
    }

    /// DELETE /repos/{owner}/{repo}/subscription：取消 Watch（回到默认）。
    func deleteSubscription(repo: Repository) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/subscription", method: "DELETE"))
    }

    /// GET /user/subscriptions：我 Watch（全部动态）的仓库，分页。
    /// 设为忽略/默认的仓库不在这个列表里，这是 GitHub 的口径。
    func watchedRepositories(page: Int = 1,
                             perPage: Int = 50) async throws -> [Repository] {
        try await send(makeRequest("user/subscriptions", query: [
            URLQueryItem(name: "per_page",
                         value: "\(min(max(perPage, 1), 100))"),
            URLQueryItem(name: "page", value: "\(max(page, 1))")
        ]))
    }

    /// PUT /notifications/threads/{thread_id}/subscription {ignored}
    /// ignored=true 忽略此话题（不再通知）；false 订阅此话题。
    @discardableResult
    func setThreadSubscription(id: String,
                               ignored: Bool) async throws -> ThreadSubscription {
        try await send(makeRequest(
            "notifications/threads/\(enc(id))/subscription", method: "PUT",
            body: jsonBody(["ignored": ignored])))
    }

    /// DELETE /notifications/threads/{thread_id}/subscription：
    /// 取消话题订阅，回到仓库级设置决定。
    func deleteThreadSubscription(id: String) async throws {
        try await sendNoContent(makeRequest(
            "notifications/threads/\(enc(id))/subscription",
            method: "DELETE"))
    }

    // MARK: - Issue/PR 指派、标签、里程碑编辑

    /// PATCH /repos/{owner}/{repo}/issues/{number}
    /// labels/assignees 传完整新集合（空数组=清空）；milestone 传编号，
    /// clearMilestone=true 时传 null 清除。PR 同样走 issues 接口改这三项。
    @discardableResult
    func updateIssueMeta(repo: Repository, number: Int,
                         labels: [String]?, assignees: [String]?,
                         milestone: Int?, clearMilestone: Bool) async throws -> Issue {
        var payload: [String: Any] = [:]
        if let labels { payload["labels"] = labels }
        if let assignees { payload["assignees"] = assignees }
        if clearMilestone {
            payload["milestone"] = NSNull()
        } else if let milestone {
            payload["milestone"] = milestone
        }
        return try await send(makeRequest(
            "repos/\(repo.fullName)/issues/\(number)", method: "PATCH",
            body: jsonBody(payload)))
    }

    // MARK: - 评论编辑 / 删除

    /// PATCH /repos/{owner}/{repo}/issues/comments/{comment_id} {body}
    /// 只能改自己的评论（仓库管理员除外），否则 GitHub 返回 403/404。
    @discardableResult
    func updateIssueComment(repo: Repository, commentID: Int,
                            body: String) async throws -> IssueComment {
        try await send(makeRequest(
            "repos/\(repo.fullName)/issues/comments/\(commentID)",
            method: "PATCH", body: jsonBody(["body": body])))
    }

    /// DELETE /repos/{owner}/{repo}/issues/comments/{comment_id}
    func deleteIssueComment(repo: Repository, commentID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/issues/comments/\(commentID)",
            method: "DELETE"))
    }

    // MARK: - 组织

    /// GET /user/orgs：当前用户所属组织。
    func organizations() async throws -> [Organization] {
        try await send(makeRequest("user/orgs", query: [
            URLQueryItem(name: "per_page", value: "100")
        ]))
    }

    /// GET /orgs/{org}：组织详情（描述/地点/公开仓库数等）。
    func organization(login: String) async throws -> Organization {
        try await send(makeRequest("orgs/\(enc(login))"))
    }

    /// GET /orgs/{org}/repos：组织仓库（私有仓库需成员权限，接口按 token 权限过滤）。
    func organizationRepositories(login: String) async throws -> [Repository] {
        var all: [Repository] = []
        for page in 1...3 {
            let items: [Repository] = try await send(makeRequest(
                "orgs/\(enc(login))/repos", query: [
                    URLQueryItem(name: "per_page", value: "100"),
                    URLQueryItem(name: "page", value: "\(page)"),
                    URLQueryItem(name: "sort", value: "updated")
                ]))
            all.append(contentsOf: items)
            if items.count < 100 { break }
        }
        return all.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// GET /orgs/{org}/teams：组织团队列表（分页，上限 3 页 300 个）。
    /// 不是组织成员时 GitHub 返回 403/404，错误原样抛给界面如实说明。
    func organizationTeams(login: String) async throws -> [OrgTeam] {
        var all: [OrgTeam] = []
        for page in 1...3 {
            let items: [OrgTeam] = try await send(makeRequest(
                "orgs/\(enc(login))/teams", query: [
                    URLQueryItem(name: "per_page", value: "100"),
                    URLQueryItem(name: "page", value: "\(page)")
                ]))
            all = TeamLogic.merged(all, items)
            if items.count < 100 { break }
        }
        return TeamLogic.sorted(all)
    }

    /// GET /orgs/{org}/members：组织成员一页（role 可筛 admin/member）。
    /// 非成员只能看到公开成员，私有成员按 token 权限过滤。
    func organizationMembers(login: String, page: Int,
                             role: String? = nil) async throws -> [GitHubUser] {
        var query = [URLQueryItem(name: "per_page", value: "100"),
                     URLQueryItem(name: "page", value: "\(max(1, page))")]
        if let role { query.append(URLQueryItem(name: "role", value: role)) }
        return try await send(makeRequest(
            "orgs/\(enc(login))/members", query: query))
    }

    /// 组织管理员登录名集合（role=admin 分页，上限 3 页），给成员列表标徽章。
    func organizationAdminLogins(login: String) async throws -> Set<String> {
        var logins: Set<String> = []
        for page in 1...3 {
            let items = try await organizationMembers(
                login: login, page: page, role: "admin")
            logins.formUnion(items.map { $0.login.lowercased() })
            if items.count < 100 { break }
        }
        return logins
    }

    /// GET /user/memberships/orgs/{org}：我在组织里的角色与状态。
    /// 不是成员时 GitHub 回 404，界面按无记录处理不刷错误。
    func myOrganizationMembership(login: String) async throws -> OrgMembership {
        try await send(makeRequest("user/memberships/orgs/\(enc(login))"))
    }

    /// GET /orgs/{org}/teams/{team_slug}/members：团队成员（分页上限 300 人）。
    func teamMembers(org: String, slug: String) async throws -> [GitHubUser] {
        var all: [GitHubUser] = []
        for page in 1...3 {
            let items: [GitHubUser] = try await send(makeRequest(
                "orgs/\(enc(org))/teams/\(enc(slug))/members",
                query: [URLQueryItem(name: "per_page", value: "100"),
                        URLQueryItem(name: "page", value: "\(page)")]))
            all = OrgMemberLogic.merged(all, items)
            if items.count < 100 { break }
        }
        return all
    }

    /// GET /orgs/{org}/teams/{team_slug}/repos：团队仓库（分页上限 300 个）。
    func teamRepositories(org: String, slug: String) async throws -> [Repository] {
        var all: [Repository] = []
        var seen: Set<Int> = []
        for page in 1...3 {
            let items: [Repository] = try await send(makeRequest(
                "orgs/\(enc(org))/teams/\(enc(slug))/repos",
                query: [URLQueryItem(name: "per_page", value: "100"),
                        URLQueryItem(name: "page", value: "\(page)")]))
            for repo in items where seen.insert(repo.id).inserted {
                all.append(repo)
            }
            if items.count < 100 { break }
        }
        return all
    }

    /// GET /repos/{owner}/{repo}：按全名取仓库（全局搜索点开 Issue/PR 时用）。
    func repository(fullName: String) async throws -> Repository {
        try await send(makeRequest("repos/\(encPath(fullName))"))
    }

    /// GET /repos/{owner}/{repo}/issues/{issue_number}
    /// 深链接打开 Issue 用；返回的 Issue 若 pullRequest 非空说明其实是 PR，
    /// 界面再拉 pullRequest 对象进 PR 详情。
    func issue(repo: Repository, number: Int) async throws -> Issue {
        try await send(makeRequest("repos/\(repo.fullName)/issues/\(number)"))
    }

    /// GET /repos/{owner}/{repo}/pulls/{pull_number}
    func pullRequest(repo: Repository, number: Int) async throws -> PullRequest {
        try await send(makeRequest("repos/\(repo.fullName)/pulls/\(number)"))
    }

    // MARK: - 仓库删除 / 转让（危险操作）

    /// DELETE /repos/{owner}/{repo}。注意：OAuth token 还需 delete_repo scope，
    /// 本 App 登录 scope 是 repo+workflow，没有 delete_repo 时 GitHub 会拒绝，
    /// 错误原样抛给界面显示，不假装成功。
    func deleteRepository(repo: Repository) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)", method: "DELETE"))
    }

    /// POST /repos/{owner}/{repo}/transfer {new_owner}
    /// 需要对仓库有 admin 权限；转给个人时对方要接受邀请才完成，
    /// 转给组织时操作者需在该组织有建仓权限。返回转让后的仓库。
    @discardableResult
    func transferRepository(repo: Repository, newOwner: String) async throws -> Repository {
        try await send(makeRequest(
            "repos/\(repo.fullName)/transfer", method: "POST",
            body: jsonBody(["new_owner": newOwner])))
    }

    /// POST /repos/{owner}/{repo}/merge-upstream {branch}：
    /// 把 Fork 的分支同步到上游同名分支。200 回 merge_type；
    /// 409=有冲突同步不了，422=其他原因，错误原样抛给界面。
    func mergeUpstream(repo: Repository, branch: String)
        async throws -> MergeUpstreamResult {
        try await send(makeRequest(
            "repos/\(repo.fullName)/merge-upstream", method: "POST",
            body: jsonBody(["branch": branch])))
    }

    // MARK: - Actions 环境与环境变量

    /// 环境名进路径段时严格编码（空格/特殊字符），斜杠已在校验层拒绝。
    private func encSegment(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// GET /repos/{owner}/{repo}/environments
    func environments(repo: Repository) async throws -> [ActionsEnvironment] {
        let resp: ActionsEnvironmentsResponse = try await send(makeRequest(
            "repos/\(repo.fullName)/environments",
            query: [URLQueryItem(name: "per_page", value: "100")]))
        return resp.environments
    }

    /// PUT /repos/{owner}/{repo}/environments/{environment_name}
    /// 新建或更新环境；空 body = 无保护规则的普通环境。
    @discardableResult
    func createEnvironment(repo: Repository, name: String) async throws -> ActionsEnvironment {
        try await send(makeRequest(
            "repos/\(repo.fullName)/environments/\(encSegment(name))",
            method: "PUT", body: jsonBody([:])))
    }

    /// DELETE /repos/{owner}/{repo}/environments/{environment_name}
    func deleteEnvironment(repo: Repository, name: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/environments/\(encSegment(name))",
            method: "DELETE"))
    }

    /// GET /repos/{owner}/{repo}/environments/{environment_name}/variables
    func environmentVariables(repo: Repository,
                              environment: String) async throws -> [ActionsVariable] {
        let resp: ActionsVariablesResponse = try await send(makeRequest(
            "repos/\(repo.fullName)/environments/\(encSegment(environment))/variables",
            query: [URLQueryItem(name: "per_page", value: "100")]))
        return resp.variables
    }

    /// POST /repos/{owner}/{repo}/environments/{environment_name}/variables
    func createEnvironmentVariable(repo: Repository, environment: String,
                                   name: String, value: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/environments/\(encSegment(environment))/variables",
            method: "POST", body: jsonBody(["name": name, "value": value])))
    }

    /// PATCH /repos/{owner}/{repo}/environments/{environment_name}/variables/{name}
    func updateEnvironmentVariable(repo: Repository, environment: String,
                                   name: String, value: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/environments/\(encSegment(environment))/variables/\(enc(name))",
            method: "PATCH", body: jsonBody(["name": name, "value": value])))
    }

    /// DELETE /repos/{owner}/{repo}/environments/{environment_name}/variables/{name}
    func deleteEnvironmentVariable(repo: Repository, environment: String,
                                   name: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/environments/\(encSegment(environment))/variables/\(enc(name))",
            method: "DELETE"))
    }

    // MARK: - 全局搜索增强

    /// GET /search/users?q=
    func searchUsers(query: String) async throws -> [GitHubUser] {
        let resp: SearchUsersResponse = try await send(makeRequest(
            "search/users", query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "per_page", value: "30")
            ]))
        return resp.items
    }

    /// GET /search/issues?q=（Issue 和 PR 都在里面，pull_request 字段区分）
    func searchIssues(query: String) async throws -> [GlobalIssueSearchItem] {
        let resp: SearchIssuesResponse = try await send(makeRequest(
            "search/issues", query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "per_page", value: "30"),
                URLQueryItem(name: "sort", value: "updated"),
                URLQueryItem(name: "order", value: "desc")
            ]))
        return resp.items
    }

    /// GET /search/code?q=（跨仓库，带 text-match 片段；只搜默认分支）
    func searchCodeGlobal(query: String) async throws -> [CodeSearchItem] {
        let resp: CodeSearchResponse = try await send(makeRequest(
            "search/code", query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "per_page", value: "30")
            ], accept: "application/vnd.github.text-match+json"))
        return resp.items
    }

    // MARK: - 协作者邀请 / 移除

    /// PUT /repos/{owner}/{repo}/collaborators/{username} {permission}
    /// 返回 true = 新建邀请（201，对方接受后才成为协作者）；
    /// false = 对方已是协作者（204，权限已更新）。
    /// permission 档位只对组织仓库生效，个人仓库邀请默认可推送。
    /// 需要仓库 admin 权限，否则 GitHub 返回 403，错误原样抛给界面。
    func inviteCollaborator(repo: Repository, username: String,
                            permission: CollaboratorPermission) async throws -> Bool {
        let request = try makeRequest(
            "repos/\(repo.fullName)/collaborators/\(enc(username))",
            method: "PUT", body: jsonBody(["permission": permission.rawValue]))
        let (data, response) = try await perform(request)
        try check(response: response, data: data)
        return (response as? HTTPURLResponse)?.statusCode == 201
    }

    /// DELETE /repos/{owner}/{repo}/collaborators/{username}
    /// 移除协作者（对方立刻失去访问权）；不能移除仓库所有者本人。
    func removeCollaborator(repo: Repository, username: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/collaborators/\(enc(username))",
            method: "DELETE"))
    }

    /// GET /repos/{owner}/{repo}/collaborators/{username}/permission
    /// 查某人在这个仓库的权限档位（查自己也走这个接口）。
    /// 对方不是协作者时 GitHub 返回 permission=none（公开仓库也可能给 read），
    /// 不是错误；用户名不存在返回 404，错误原样抛给界面。
    func collaboratorPermission(repo: Repository,
                                username: String) async throws -> CollaboratorPermissionResult {
        try await send(makeRequest(
            "repos/\(repo.fullName)/collaborators/\(enc(username))/permission"))
    }

    /// GET /repos/{owner}/{repo}/invitations：还没被接受的邀请。
    func repoInvitations(repo: Repository) async throws -> [RepoInvitation] {
        try await send(makeRequest("repos/\(repo.fullName)/invitations",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// DELETE /repos/{owner}/{repo}/invitations/{invitation_id}：撤销邀请。
    func cancelRepoInvitation(repo: Repository, invitationID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/invitations/\(invitationID)",
            method: "DELETE"))
    }

    /// GET /user/repository_invitations：别人邀请我当协作者、
    /// 我还没处理的邀请（带 repository 信息）。
    func myRepoInvitations() async throws -> [RepoInvitation] {
        try await send(makeRequest("user/repository_invitations",
                                   query: [URLQueryItem(name: "per_page",
                                                         value: "100")]))
    }

    /// PATCH /user/repository_invitations/{invitation_id}：接受邀请。
    func acceptRepoInvitation(invitationID: Int) async throws {
        try await sendNoContent(makeRequest(
            "user/repository_invitations/\(invitationID)",
            method: "PATCH"))
    }

    /// DELETE /user/repository_invitations/{invitation_id}：拒绝邀请。
    func declineRepoInvitation(invitationID: Int) async throws {
        try await sendNoContent(makeRequest(
            "user/repository_invitations/\(invitationID)",
            method: "DELETE"))
    }

    // MARK: - 分支保护规则（查看）

    /// GET /repos/{owner}/{repo}/branches/{branch}/protection
    /// 没设保护返回 404 → 这里转成 nil（正常状态，不是错误）；
    /// 没 admin 权限返回 403/404 之外的错误原样抛。
    /// 分支名含斜杠时整段编码（enc 把 / 编成 %2F），GitHub 按分支名解析。
    func branchProtection(repo: Repository,
                          branch: String) async throws -> BranchProtection? {
        do {
            let protection: BranchProtection = try await send(makeRequest(
                "repos/\(repo.fullName)/branches/\(enc(branch))/protection"))
            return protection
        } catch let error as GitHubError where error.isNotFound {
            return nil
        }
    }

    // MARK: - Webhook（查看 / 测试 ping）

    /// GET /repos/{owner}/{repo}/hooks：需要仓库 admin 权限，
    /// 没权限时 GitHub 返回 404/403，错误原样抛给界面如实说明。
    func repoHooks(repo: Repository) async throws -> [RepoHook] {
        try await send(makeRequest("repos/\(repo.fullName)/hooks",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// POST /repos/{owner}/{repo}/hooks/{hook_id}/pings：发一个测试 ping，
    /// 对方服务器收到 ping 事件，可在网页的 Recent Deliveries 里看结果。
    func pingRepoHook(repo: Repository, hookID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/hooks/\(hookID)/pings", method: "POST"))
    }

    // MARK: - 部署（Deployments）

    /// GET /repos/{owner}/{repo}/deployments：最近的部署记录。
    func deployments(repo: Repository) async throws -> [Deployment] {
        try await send(makeRequest("repos/\(repo.fullName)/deployments",
                                   query: [URLQueryItem(name: "per_page", value: "30")]))
    }

    /// GET /repos/{owner}/{repo}/deployments/{deployment_id}/statuses
    /// 状态按时间倒序返回，第一个就是当前状态。
    func deploymentStatuses(repo: Repository,
                            deploymentID: Int) async throws -> [DeploymentStatus] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/deployments/\(deploymentID)/statuses",
            query: [URLQueryItem(name: "per_page", value: "30")]))
    }

    // MARK: - PR 行内评论（review comments）

    /// GET /repos/{owner}/{repo}/pulls/{pull_number}/comments
    /// 这是挂在 diff 行上的行内评论，和 issues/{n}/comments 的普通评论是两套。
    /// 按创建时间升序返回，界面层用 ReviewThreadLogic 分组成线程。
    func reviewComments(repo: Repository, number: Int) async throws -> [ReviewComment] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)/comments",
            query: [URLQueryItem(name: "per_page", value: "100"),
                    URLQueryItem(name: "sort", value: "created"),
                    URLQueryItem(name: "direction", value: "asc")]))
    }

    /// 回复一条行内评论：POST /pulls/{n}/comments {body, in_reply_to}。
    /// in_reply_to 必须是线程根评论的 id（见 ReviewThreadLogic.replyTargetId）。
    @discardableResult
    func replyReviewComment(repo: Repository, number: Int,
                            inReplyTo rootCommentID: Int,
                            body: String) async throws -> ReviewComment {
        try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)/comments",
            method: "POST",
            body: jsonBody(["body": body, "in_reply_to": rootCommentID])))
    }

    /// 在 diff 某一行新建行内评论：
    /// POST /pulls/{n}/comments {body, commit_id, path, line, side}。
    /// commit_id 用 PR head SHA；side RIGHT=新文件行号、LEFT=旧文件行号，
    /// 由 PatchLineParser 算好。行不在当前 diff 里时 GitHub 回 422，原样抛。
    @discardableResult
    func createReviewComment(repo: Repository, number: Int,
                             commitID: String, path: String,
                             line: Int, side: String,
                             body: String) async throws -> ReviewComment {
        try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)/comments",
            method: "POST",
            body: jsonBody(["body": body, "commit_id": commitID,
                            "path": path, "line": line, "side": side])))
    }

    /// PATCH /repos/{owner}/{repo}/pulls/comments/{comment_id}：编辑自己的行内评论。
    @discardableResult
    func updateReviewComment(repo: Repository, commentID: Int,
                             body: String) async throws -> ReviewComment {
        try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/comments/\(commentID)",
            method: "PATCH", body: jsonBody(["body": body])))
    }

    /// DELETE /repos/{owner}/{repo}/pulls/comments/{comment_id}
    func deleteReviewComment(repo: Repository, commentID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/pulls/comments/\(commentID)",
            method: "DELETE"))
    }

    // MARK: - PR 检查状态

    /// GET /repos/{owner}/{repo}/commits/{ref}/check-runs
    /// ref 用 PR head 的 SHA，查的是这个 PR 最新提交的检查。
    /// filter=latest 只回每个检查的最新一次运行。
    func checkRuns(repo: Repository, ref: String) async throws -> [CheckRun] {
        let response: CheckRunsResponse = try await send(makeRequest(
            "repos/\(repo.fullName)/commits/\(encPath(ref))/check-runs",
            query: [URLQueryItem(name: "per_page", value: "100"),
                    URLQueryItem(name: "filter", value: "latest")]))
        return response.checkRuns
    }

    /// GET /repos/{owner}/{repo}/commits/{ref}/status
    /// 旧式 commit statuses 的合并结果，和 check runs 合并展示。
    func combinedStatus(repo: Repository,
                        ref: String) async throws -> CombinedStatusResponse {
        try await send(makeRequest(
            "repos/\(repo.fullName)/commits/\(encPath(ref))/status"))
    }

    // MARK: - Issue / PR 锁定

    /// PUT /repos/{owner}/{repo}/issues/{issue_number}/lock
    /// 需要对仓库有写权限（triage 以上）；没权限 GitHub 返回 403，
    /// 错误原样抛给界面显示。PR 走同一个 issues 接口。
    /// 置顶没有 REST 接口（只有 GraphQL pinIssue），不在这里假装。
    func lockIssue(repo: Repository, number: Int,
                   reason: LockReason?) async throws {
        var payload: [String: Any] = [:]
        if let reason { payload["lock_reason"] = reason.rawValue }
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/issues/\(number)/lock",
            method: "PUT",
            body: payload.isEmpty ? nil : jsonBody(payload)))
    }

    /// DELETE /repos/{owner}/{repo}/issues/{issue_number}/lock
    func unlockIssue(repo: Repository, number: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/issues/\(number)/lock",
            method: "DELETE"))
    }

    // MARK: - GraphQL（讨论区 / 贡献图，REST 没有这些接口）

    /// POST /graphql。GraphQL 失败时 HTTP 仍可能是 200，
    /// 错误在响应 errors 数组里，必须单独检查，不能当成功。
    private func graphql<T: Decodable>(query: String,
                                       variables: [String: Any]) async throws -> T {
        let body = try jsonBody(["query": query, "variables": variables])
        let request = try makeRequest("graphql", method: "POST", body: body)
        let (data, response) = try await perform(request)
        try check(response: response, data: data)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: GraphQLEnvelope<T>
        do {
            envelope = try decoder.decode(GraphQLEnvelope<T>.self, from: data)
        } catch {
            throw GitHubError.invalidResponse
        }
        if let first = envelope.errors?.first {
            // 仓库没开讨论区时 GitHub 返回 NOT_FOUND 类错误，
            // 界面靠 isNotFound 显示「未开启讨论区」空状态
            if first.type == "NOT_FOUND" {
                throw GitHubError.http(404, first.message ?? "")
            }
            throw GitHubError.message(
                first.message ?? NSLocalizedString("请求失败", comment: ""))
        }
        guard let payload = envelope.data else {
            throw GitHubError.invalidResponse
        }
        return payload
    }

    private func splitFullName(_ repo: Repository) -> (owner: String, name: String) {
        (repo.ownerLogin, repo.name)
    }

    /// 讨论列表。仓库没开启讨论区时抛 404（isNotFound），
    /// 界面显示空状态并说明去网页开启，不当普通错误刷。
    func discussions(repo: Repository,
                     after cursor: String? = nil) async throws -> DiscussionPage {
        struct Response: Decodable {
            struct RepoBox: Decodable {
                struct Conn: Decodable {
                    struct PageInfo: Decodable {
                        let hasNextPage: Bool
                        let endCursor: String?
                    }
                    let totalCount: Int
                    let pageInfo: PageInfo
                    let nodes: [DiscussionSummary]?
                }
                let discussions: Conn
            }
            let repository: RepoBox?
        }
        let query = """
        query($owner: String!, $name: String!, $after: String) {
          repository(owner: $owner, name: $name) {
            discussions(first: 30, after: $after,
                        orderBy: {field: UPDATED_AT, direction: DESC}) {
              totalCount
              pageInfo { hasNextPage endCursor }
              nodes {
                id number title url createdAt updatedAt locked closed
                answerChosenAt upvoteCount
                author { login avatarUrl }
                category { id name emoji isAnswerable }
                comments { totalCount }
              }
            }
          }
        }
        """
        let (owner, name) = splitFullName(repo)
        var variables: [String: Any] = ["owner": owner, "name": name]
        if let cursor { variables["after"] = cursor }
        let response: Response = try await graphql(query: query,
                                                   variables: variables)
        guard let conn = response.repository?.discussions else {
            throw GitHubError.http(404, NSLocalizedString("讨论区未开启", comment: ""))
        }
        return DiscussionPage(discussions: conn.nodes ?? [],
                              totalCount: conn.totalCount,
                              hasNextPage: conn.pageInfo.hasNextPage,
                              endCursor: conn.pageInfo.endCursor)
    }

    /// 讨论分类（新建讨论必须选分类，categoryId 是 GraphQL node id）
    func discussionCategories(repo: Repository) async throws -> [DiscussionCategory] {
        struct Response: Decodable {
            struct RepoBox: Decodable {
                struct Conn: Decodable { let nodes: [DiscussionCategory]? }
                let discussionCategories: Conn
            }
            let repository: RepoBox?
        }
        let query = """
        query($owner: String!, $name: String!) {
          repository(owner: $owner, name: $name) {
            discussionCategories(first: 25) {
              nodes { id name emoji isAnswerable }
            }
          }
        }
        """
        let (owner, name) = splitFullName(repo)
        let response: Response = try await graphql(
            query: query, variables: ["owner": owner, "name": name])
        guard let nodes = response.repository?.discussionCategories.nodes else {
            throw GitHubError.http(404, NSLocalizedString("讨论区未开启", comment: ""))
        }
        return nodes
    }

    /// 新建讨论。需要先拉仓库 node id + 分类 id；
    /// 没写权限时 GitHub 在 errors 里拒绝，原因原样抛给界面。
    func createDiscussion(repo: Repository, categoryId: String,
                          title: String, body: String) async throws -> DiscussionSummary {
        struct IdResponse: Decodable {
            struct RepoBox: Decodable { let id: String }
            let repository: RepoBox?
        }
        let (owner, name) = splitFullName(repo)
        let idResponse: IdResponse = try await graphql(
            query: "query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { id } }",
            variables: ["owner": owner, "name": name])
        guard let repositoryId = idResponse.repository?.id else {
            throw GitHubError.http(404, NSLocalizedString("讨论区未开启", comment: ""))
        }
        struct Response: Decodable {
            struct Box: Decodable { let discussion: DiscussionSummary }
            let createDiscussion: Box
        }
        let mutation = """
        mutation($repositoryId: ID!, $categoryId: ID!, $title: String!, $body: String!) {
          createDiscussion(input: {repositoryId: $repositoryId,
                                   categoryId: $categoryId,
                                   title: $title, body: $body}) {
            discussion {
              id number title url createdAt updatedAt locked closed
              answerChosenAt upvoteCount
              author { login avatarUrl }
              category { id name emoji isAnswerable }
              comments { totalCount }
            }
          }
        }
        """
        let response: Response = try await graphql(
            query: mutation,
            variables: ["repositoryId": repositoryId, "categoryId": categoryId,
                        "title": title, "body": body])
        return response.createDiscussion.discussion
    }

    /// 讨论详情 + 评论一页（评论带前 20 条回复）
    func discussion(repo: Repository, number: Int,
                    commentsAfter cursor: String? = nil)
        async throws -> (detail: DiscussionDetail, comments: DiscussionCommentsPage) {
        struct Response: Decodable {
            struct RepoBox: Decodable {
                struct DiscussionBox: Decodable {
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
                    let comments: Conn
                    struct Conn: Decodable {
                        struct PageInfo: Decodable {
                            let hasNextPage: Bool
                            let endCursor: String?
                        }
                        let totalCount: Int
                        let pageInfo: PageInfo
                        let nodes: [DiscussionCommentItem]?
                    }
                }
                let discussion: DiscussionBox?
            }
            let repository: RepoBox?
        }
        let query = """
        query($owner: String!, $name: String!, $number: Int!, $after: String) {
          repository(owner: $owner, name: $name) {
            discussion(number: $number) {
              id number title body url createdAt locked closed
              answerChosenAt upvoteCount
              author { login avatarUrl }
              category { id name emoji isAnswerable }
              comments(first: 30, after: $after) {
                totalCount
                pageInfo { hasNextPage endCursor }
                nodes {
                  id body createdAt isAnswer upvoteCount
                  author { login avatarUrl }
                  replies(first: 20) {
                    totalCount
                    nodes { id body createdAt isAnswer
                            author { login avatarUrl } }
                  }
                }
              }
            }
          }
        }
        """
        let (owner, name) = splitFullName(repo)
        var variables: [String: Any] = ["owner": owner, "name": name,
                                        "number": number]
        if let cursor { variables["after"] = cursor }
        let response: Response = try await graphql(query: query,
                                                   variables: variables)
        guard let box = response.repository?.discussion else {
            throw GitHubError.http(404, NSLocalizedString("讨论不存在", comment: ""))
        }
        let detail = DiscussionDetail(
            id: box.id, number: box.number, title: box.title, body: box.body,
            url: box.url, createdAt: box.createdAt, locked: box.locked,
            closed: box.closed, answerChosenAt: box.answerChosenAt,
            upvoteCount: box.upvoteCount, author: box.author,
            category: box.category)
        let page = DiscussionCommentsPage(
            comments: box.comments.nodes ?? [],
            totalCount: box.comments.totalCount,
            hasNextPage: box.comments.pageInfo.hasNextPage,
            endCursor: box.comments.pageInfo.endCursor)
        return (detail, page)
    }

    /// 发表讨论评论；replyToId 传评论 node id 时是回复该评论，
    /// 不传是顶层评论。锁定讨论没写权限会被 GitHub 拒绝，原因原样显示。
    func addDiscussionComment(discussionId: String, body: String,
                              replyToId: String? = nil) async throws {
        struct Response: Decodable {
            struct Box: Decodable {
                struct CommentBox: Decodable { let id: String }
                let comment: CommentBox
            }
            let addDiscussionComment: Box
        }
        let mutation = """
        mutation($discussionId: ID!, $body: String!, $replyToId: ID) {
          addDiscussionComment(input: {discussionId: $discussionId,
                                       body: $body, replyToId: $replyToId}) {
            comment { id }
          }
        }
        """
        var variables: [String: Any] = ["discussionId": discussionId,
                                        "body": body]
        if let replyToId { variables["replyToId"] = replyToId }
        let _: Response = try await graphql(query: mutation,
                                            variables: variables)
    }

    /// 贡献图（近一年）。REST 没有，只能 GraphQL。
    /// 私有贡献是否计入取决于用户 GitHub 主页设置，界面如实说明。
    func contributionCalendar(login: String) async throws -> ContributionCalendar {
        struct Response: Decodable {
            struct UserBox: Decodable {
                struct Contributions: Decodable {
                    let contributionCalendar: ContributionCalendar
                }
                let contributionsCollection: Contributions
            }
            let user: UserBox?
        }
        let query = """
        query($login: String!) {
          user(login: $login) {
            contributionsCollection {
              contributionCalendar {
                totalContributions
                weeks {
                  firstDay
                  contributionDays {
                    date weekday contributionCount contributionLevel color
                  }
                }
              }
            }
          }
        }
        """
        let response: Response = try await graphql(
            query: query, variables: ["login": login])
        guard let calendar = response.user?.contributionsCollection
            .contributionCalendar else {
            throw GitHubError.http(404, NSLocalizedString("用户不存在", comment: ""))
        }
        return calendar
    }

    /// 用户身份徽章标记。成就徽章（Achievements）没有公开接口，
    /// 只能网页看；这里拿 GraphQL User 上真实存在的身份标记。
    func profileHighlights(login: String) async throws -> ProfileHighlights {
        struct Response: Decodable {
            let user: ProfileHighlights?
        }
        let query = """
        query($login: String!) {
          user(login: $login) {
            isGitHubStar
            isCampusExpert
            isDeveloperProgramMember
            isEmployee
            isHireable
            hasSponsorsListing
            pronouns
            twitterUsername
            status { emoji message indicatesLimitedAvailability }
          }
        }
        """
        let response: Response = try await graphql(
            query: query, variables: ["login": login])
        guard let highlights = response.user else {
            throw GitHubError.http(404, NSLocalizedString("用户不存在", comment: ""))
        }
        return highlights
    }

    // MARK: - 仓库活动动态

    /// GET /repos/{owner}/{repo}/events
    /// GitHub 只保留最近 90 天、最多 300 条；分页拉到空为止（上限 3 页）。
    func repoEvents(repo: Repository, page: Int = 1) async throws -> [RepoEvent] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/events",
            query: [URLQueryItem(name: "per_page", value: "30"),
                    URLQueryItem(name: "page", value: "\(page)")]))
    }

    // MARK: - 星标者 / Fork 列表 / 关注动态流

    /// GET /repos/{owner}/{repo}/stargazers
    /// 带 star+json 头才能拿到 starred_at（星标时间），否则只回用户数组。
    func stargazers(repo: Repository, page: Int = 1,
                    perPage: Int = 50) async throws -> [StargazerEntry] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/stargazers",
            query: [URLQueryItem(name: "per_page",
                                 value: "\(min(max(perPage, 1), 100))"),
                    URLQueryItem(name: "page", value: "\(max(page, 1))")],
            accept: "application/vnd.github.star+json"))
    }

    /// GET /repos/{owner}/{repo}/forks?sort=newest|oldest|stargazers
    func forks(repo: Repository, sort: ForkSort = .newest, page: Int = 1,
               perPage: Int = 50) async throws -> [Repository] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/forks",
            query: [URLQueryItem(name: "sort", value: sort.queryValue),
                    URLQueryItem(name: "per_page",
                                 value: "\(min(max(perPage, 1), 100))"),
                    URLQueryItem(name: "page", value: "\(max(page, 1))")]))
    }

    /// GET /repos/{owner}/{repo}/subscribers：Watch 这个仓库的人。
    /// 注意与 watchers_count 区分：那是星标数别名，订阅人数是
    /// 单仓库接口的 subscribers_count。
    func subscribers(repo: Repository, page: Int = 1,
                     perPage: Int = 50) async throws -> [GitHubUser] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/subscribers",
            query: [URLQueryItem(name: "per_page",
                                 value: "\(min(max(perPage, 1), 100))"),
                    URLQueryItem(name: "page", value: "\(max(page, 1))")]))
    }

    /// GET /users/{login}/received_events：关注的人与 Watch 的仓库的动态。
    /// GitHub 只保留最近 90 天、最多 300 条（10 页）。
    func receivedEvents(login: String, page: Int = 1) async throws -> [RepoEvent] {
        try await send(makeRequest(
            "users/\(enc(login))/received_events",
            query: [URLQueryItem(name: "per_page", value: "30"),
                    URLQueryItem(name: "page", value: "\(max(page, 1))")]))
    }

    /// GET /users/{login}/events：这个人自己发出的动态（同样 90 天/300 条上限）。
    func userEvents(login: String, page: Int = 1) async throws -> [RepoEvent] {
        try await send(makeRequest(
            "users/\(enc(login))/events",
            query: [URLQueryItem(name: "per_page", value: "30"),
                    URLQueryItem(name: "page", value: "\(max(page, 1))")]))
    }
}


enum WorkflowYAMLParser {
    static func parseDispatchInputs(_ yaml: String) -> [DispatchInput] {
        let lines = yaml.components(separatedBy: "\n")
        var inputs: [DispatchInput] = []
        var inDispatch = false
        var inInputs = false
        var inputsIndent = 0
        var nameIndent: Int? = nil   // inputs 子项的实际缩进（2/4 空格都认）
        var current: DispatchInput?
        var inOptions = false

        func indent(of line: String) -> Int {
            line.prefix(while: { $0 == " " }).count
        }
        func flush() {
            if let c = current { inputs.append(c); current = nil }
        }
        func unquote(_ value: String) -> String {
            var v = value.trimmingCharacters(in: .whitespaces)
            if v.count >= 2,
               (v.hasPrefix("\"") && v.hasSuffix("\""))
                || (v.hasPrefix("'") && v.hasSuffix("'")) {
                v = String(v.dropFirst().dropLast())
            }
            return v
        }

        for raw in lines {
            let line = raw.replacingOccurrences(of: "\t", with: "  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let ind = indent(of: line)

            if trimmed.hasPrefix("workflow_dispatch") {
                inDispatch = true
                // workflow_dispatch: { inputs: ... } 这种内联写法解析不了，
                // 按无参数处理，触发时 GitHub 会报错说明缺参数
                continue
            }
            guard inDispatch else { continue }

            if !inInputs {
                if trimmed == "inputs:" { inInputs = true; inputsIndent = ind }
                else if ind == 0 { break }
                continue
            }
            // inputs 结束：缩进回到 inputs 同级或更浅且不是选项列表
            if ind <= inputsIndent && !trimmed.hasPrefix("-") { break }

            if inOptions && trimmed.hasPrefix("-") {
                let opt = unquote(String(trimmed.dropFirst()))
                if !opt.isEmpty { current?.options.append(opt) }
                continue
            }
            inOptions = false

            // 输入名：inputs 的直接子层、冒号结尾、无空格（可带引号）
            let nameCandidate = unquote(String(trimmed.dropLast()))
            if trimmed.hasSuffix(":"), !trimmed.contains(" "),
               nameIndent == nil || ind == nameIndent {
                if nameIndent == nil { nameIndent = ind }
                flush()
                current = DispatchInput(name: nameCandidate)
                continue
            }
            guard current != nil, let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon])
            let value = unquote(String(trimmed[trimmed.index(after: colon)...]))
            switch key {
            case "description": current?.description = value
            case "required": current?.required = (value == "true")
            case "default": current?.defaultValue = value
            case "type": current?.type = value
            case "options":
                if value.hasPrefix("["), value.hasSuffix("]") {
                    // 内联选项：options: [a, b, c]
                    current?.options = value.dropFirst().dropLast()
                        .split(separator: ",")
                        .map { unquote(String($0)) }
                        .filter { !$0.isEmpty }
                } else {
                    inOptions = true
                }
            default: break
            }
        }
        flush()
        return inputs
    }
}

/// 手动触发表单的纯逻辑：初始值与校验，可单测。
enum DispatchFormLogic {
    /// choice 没写 default 时选第一项、boolean 没写 default 时为 false，
    /// 免得界面显示一个值、实际提交时却把参数过滤掉。
    static func initialValues(for inputs: [DispatchInput]) -> [String: String] {
        var values: [String: String] = [:]
        for input in inputs {
            switch input.type {
            case "boolean":
                values[input.name] = input.defaultValue.isEmpty
                    ? "false" : input.defaultValue
            case "choice":
                values[input.name] = input.defaultValue.isEmpty
                    ? (input.options.first ?? "") : input.defaultValue
            default:
                values[input.name] = input.defaultValue
            }
        }
        return values
    }

    /// 返回第一个校验不过的参数名与原因 key；全过返回 nil。
    static func firstInvalid(inputs: [DispatchInput],
                             values: [String: String]) -> (name: String, reason: String)? {
        for input in inputs {
            let value = (values[input.name] ?? "")
                .trimmingCharacters(in: .whitespaces)
            if input.required && value.isEmpty {
                return (input.name, "required")
            }
            if input.type == "number", !value.isEmpty, Double(value) == nil {
                return (input.name, "number")
            }
            if input.type == "choice", !value.isEmpty,
               !input.options.isEmpty, !input.options.contains(value) {
                return (input.name, "choice")
            }
        }
        return nil
    }
}

// MARK: - 分支比较 / Tags / Actions 缓存

extension GitHubAPI {
    /// GET /repos/{owner}/{repo}/compare/{base}...{head}
    /// 分支名含斜杠时整段编码（%2F），否则路径会被拆成多段、
    /// base/head 的分界也分不清。
    func compareBranches(repo: Repository, base: String,
                         head: String) async throws -> CompareResult {
        try await send(makeRequest(
            "repos/\(repo.fullName)/compare/\(enc(base))...\(enc(head))"))
    }

    /// GET /repos/{owner}/{repo}/tags
    func tags(repo: Repository) async throws -> [RepoTag] {
        try await send(makeRequest("repos/\(repo.fullName)/tags",
                                   query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// 新建轻量 Tag：POST /git/refs {ref: refs/tags/<name>, sha: 分支头}
    func createTag(repo: Repository, name: String, branch: String) async throws {
        let sha = try await branchHeadSHA(repo: repo, branch: branch)
        let body = try jsonBody(["ref": "refs/tags/\(name)", "sha": sha])
        try await sendNoContent(makeRequest("repos/\(repo.fullName)/git/refs",
                                            method: "POST", body: body))
    }

    /// DELETE /repos/{owner}/{repo}/git/refs/tags/{name}
    /// Tag 名含斜杠时保留斜杠（它本身就是 ref 路径的一部分）。
    func deleteTag(repo: Repository, name: String) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/git/refs/tags/\(encPath(name))", method: "DELETE"))
    }

    /// GET /repos/{owner}/{repo}/actions/caches（按最近使用排序）
    func actionsCaches(repo: Repository) async throws -> ActionsCachesResponse {
        try await send(makeRequest("repos/\(repo.fullName)/actions/caches", query: [
            URLQueryItem(name: "per_page", value: "100"),
            URLQueryItem(name: "sort", value: "last_accessed_at"),
            URLQueryItem(name: "direction", value: "desc")
        ]))
    }

    /// DELETE /repos/{owner}/{repo}/actions/caches/{id}
    func deleteCache(repo: Repository, id: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/actions/caches/\(id)", method: "DELETE"))
    }

    /// DELETE /repos/{owner}/{repo}/actions/caches?key=…，删同 key 全部，
    /// 返回实际删掉的列表（界面报个数）。
    func deleteCaches(repo: Repository, key: String) async throws -> ActionsCachesResponse {
        try await send(makeRequest("repos/\(repo.fullName)/actions/caches",
                                   method: "DELETE",
                                   query: [URLQueryItem(name: "key", value: key)]))
    }

    // MARK: - Issue / PR 模板与 CODEOWNERS

    /// GET /repos/{owner}/{repo}/contents/{path} 列目录。
    /// 路径不存在时 GitHub 返回 404，原样抛出由调用方判断。
    func directoryContents(repo: Repository, path: String,
                           branch: String) async throws -> [RepoContentEntry] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/contents/\(encPath(path))",
            query: [URLQueryItem(name: "ref", value: branch)]))
    }

    /// 读一个文本文件，不存在返回 nil，其他错误原样抛。
    private func optionalTextFile(repo: Repository, path: String,
                                  branch: String) async throws -> String? {
        do {
            return try await fileContent(repo: repo, path: path,
                                         branch: branch).decodedText
        } catch let error as GitHubError where error.isNotFound {
            return nil
        }
    }

    /// 仓库的 Issue 模板列表 + 是否允许空白 Issue。
    /// 先看 .github/ISSUE_TEMPLATE/ 目录，没有再找单个模板文件；
    /// 都没有就返回空列表（不是错误，界面按无模板处理）。
    func issueTemplates(repo: Repository, branch: String) async throws
        -> (templates: [IssueTemplate], blankIssuesEnabled: Bool) {
        var blankEnabled = true
        do {
            let entries = try await directoryContents(
                repo: repo, path: ".github/ISSUE_TEMPLATE", branch: branch)
            var templates: [IssueTemplate] = []
            for entry in entries where entry.type == "file" {
                let name = entry.name.lowercased()
                if name == "config.yml" || name == "config.yaml" {
                    if let text = try await optionalTextFile(
                        repo: repo, path: entry.path, branch: branch) {
                        blankEnabled = IssueTemplateParser
                            .blankIssuesEnabled(configContent: text)
                    }
                    continue
                }
                guard IssueTemplateParser.isTemplateFile(path: entry.path),
                      templates.count < 20,
                      let text = try await optionalTextFile(
                        repo: repo, path: entry.path, branch: branch)
                else { continue }
                templates.append(IssueTemplateParser.parse(
                    path: entry.path, content: text))
            }
            return (templates.sorted { $0.name < $1.name }, blankEnabled)
        } catch let error as GitHubError where error.isNotFound {
            // 没有模板目录，再找单个模板文件
            for candidate in [".github/ISSUE_TEMPLATE.md",
                              "ISSUE_TEMPLATE.md",
                              "docs/ISSUE_TEMPLATE.md"] {
                if let text = try await optionalTextFile(
                    repo: repo, path: candidate, branch: branch) {
                    return ([IssueTemplateParser.parse(
                        path: candidate, content: text)], true)
                }
            }
            return ([], true)
        }
    }

    /// PR 模板正文。GitHub 认 .github/、根目录、docs/ 三处，
    /// 也支持 .github/PULL_REQUEST_TEMPLATE/ 目录放多个（这里取第一个）。
    func pullRequestTemplate(repo: Repository,
                             branch: String) async throws -> String? {
        for candidate in [".github/pull_request_template.md",
                          ".github/PULL_REQUEST_TEMPLATE.md",
                          "pull_request_template.md",
                          "docs/pull_request_template.md"] {
            if let text = try await optionalTextFile(
                repo: repo, path: candidate, branch: branch),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }
        do {
            let entries = try await directoryContents(
                repo: repo, path: ".github/PULL_REQUEST_TEMPLATE",
                branch: branch)
            if let first = entries.first(where: {
                $0.type == "file" && $0.name.lowercased().hasSuffix(".md")
            }) {
                return try await optionalTextFile(
                    repo: repo, path: first.path, branch: branch)
            }
        } catch let error as GitHubError where error.isNotFound {
            return nil
        }
        return nil
    }

    /// CODEOWNERS 文件（根目录 / .github/ / docs/ 三处 GitHub 都认）。
    /// 返回实际路径和解析后的规则；没有这个文件返回 nil。
    func codeOwners(repo: Repository, branch: String) async throws
        -> (path: String, rules: [CodeOwnerRule])? {
        for candidate in ["CODEOWNERS", ".github/CODEOWNERS",
                          "docs/CODEOWNERS"] {
            if let text = try await optionalTextFile(
                repo: repo, path: candidate, branch: branch) {
                return (candidate, CodeOwnersParser.parse(text))
            }
        }
        return nil
    }

    /// 全部 PR 模板（预览用）：单文件三处 + .github/PULL_REQUEST_TEMPLATE/
    /// 目录下全部 .md。新建 PR 套用仍走 pullRequestTemplate 取第一个，
    /// 这里列全是为了预览时看清仓库到底配了几个。
    func pullRequestTemplates(repo: Repository, branch: String) async throws
        -> [PullRequestTemplate] {
        var result: [PullRequestTemplate] = []
        var seenPaths: Set<String> = []
        for candidate in [".github/pull_request_template.md",
                          ".github/PULL_REQUEST_TEMPLATE.md",
                          "pull_request_template.md",
                          "docs/pull_request_template.md"] {
            if let text = try await optionalTextFile(
                repo: repo, path: candidate, branch: branch),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               seenPaths.insert(candidate.lowercased()).inserted {
                result.append(PullRequestTemplate(path: candidate, body: text))
            }
        }
        do {
            let entries = try await directoryContents(
                repo: repo, path: ".github/PULL_REQUEST_TEMPLATE",
                branch: branch)
            for entry in entries where entry.type == "file"
                && entry.name.lowercased().hasSuffix(".md")
                && result.count < 20 {
                guard seenPaths.insert(entry.path.lowercased()).inserted,
                      let text = try await optionalTextFile(
                        repo: repo, path: entry.path, branch: branch)
                else { continue }
                result.append(PullRequestTemplate(path: entry.path, body: text))
            }
        } catch let error as GitHubError where error.isNotFound {
            // 没有模板目录，单文件结果照样返回
        }
        return result.sorted { $0.path < $1.path }
    }

    /// 仓库健康检查：拉当前分支递归文件树，只取文件路径评估。
    /// truncated 为 true 时 GitHub 没返回全部路径，界面要如实说明
    /// 检查可能不全（大仓库）。
    func repoHealth(repo: Repository, branch: String) async throws
        -> (items: [HealthCheckItem], truncated: Bool) {
        let response = try await tree(repo: repo, branch: branch)
        let paths = response.tree.filter { !$0.isDirectory }.map(\.path)
        return (RepoHealthLogic.evaluate(existingPaths: paths),
                response.truncated)
    }

    // MARK: - 安全：Dependabot 警报 / 安全公告 / 规则集 / 赞助 / 依赖图

    /// GET /repos/{owner}/{repo}/dependabot/alerts
    /// 需要仓库管理员或安全权限；没权限 GitHub 回 403/404，
    /// 界面显示「需要管理员权限」空状态，不当普通错误刷。
    /// state 传 nil 拉全部（open 在界面排前面），最多前 100 条。
    func dependabotAlerts(repo: Repository,
                          state: String? = nil) async throws -> [DependabotAlert] {
        var query = [URLQueryItem(name: "per_page", value: "100"),
                     URLQueryItem(name: "sort", value: "created"),
                     URLQueryItem(name: "direction", value: "desc")]
        if let state {
            query.append(URLQueryItem(name: "state", value: state))
        }
        return try await send(makeRequest(
            "repos/\(repo.fullName)/dependabot/alerts", query: query))
    }

    /// GET /repos/{owner}/{repo}/code-scanning/alerts
    /// CodeQL 等代码扫描的警报。需要管理员或安全权限且仓库已开启
    /// code scanning；没权限/没开启 GitHub 回 403/404，界面如实说明。
    /// 拉全部状态（open 在界面排前面），最多前 100 条。
    func codeScanningAlerts(repo: Repository) async throws
        -> [CodeScanningAlert] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/code-scanning/alerts",
            query: [URLQueryItem(name: "per_page", value: "100"),
                    URLQueryItem(name: "sort", value: "created"),
                    URLQueryItem(name: "direction", value: "desc")]))
    }

    /// GET /repos/{owner}/{repo}/secret-scanning/alerts
    /// 泄露密钥警报。公开仓库免费、私有仓库要 GitHub Advanced Security；
    /// 需要管理员或安全权限，没权限/没开启回 403/404。
    /// 模型故意不解码 secret 明文字段。最多前 100 条。
    func secretScanningAlerts(repo: Repository) async throws
        -> [SecretScanningAlert] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/secret-scanning/alerts",
            query: [URLQueryItem(name: "per_page", value: "100"),
                    URLQueryItem(name: "sort", value: "created"),
                    URLQueryItem(name: "direction", value: "desc")]))
    }

    /// GET /repos/{owner}/{repo}/secret-scanning/alerts/{n}/locations
    /// 一条秘密警报出现过的位置（提交/Issue/PR 等），详情页按需拉。
    func secretScanningLocations(repo: Repository, number: Int) async throws
        -> [SecretScanningLocation] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/secret-scanning/alerts/\(number)/locations",
            query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// GET /repos/{owner}/{repo}/security-advisories
    /// 仓库自己的安全公告（GHSA）；草稿/分诊中的只有有权限的人看得到。
    func securityAdvisories(repo: Repository) async throws -> [RepoSecurityAdvisory] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/security-advisories",
            query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// GET /repos/{owner}/{repo}/rulesets?includes_parents=true
    /// 连组织/企业继承下来的规则集一起拉，界面标明来源。
    func rulesets(repo: Repository) async throws -> [RulesetSummary] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/rulesets",
            query: [URLQueryItem(name: "includes_parents", value: "true"),
                    URLQueryItem(name: "per_page", value: "100")]))
    }

    /// GET /repos/{owner}/{repo}/rulesets/{id}（含继承规则集的详情）
    func ruleset(repo: Repository, id: Int) async throws -> RulesetDetail {
        try await send(makeRequest(
            "repos/\(repo.fullName)/rulesets/\(id)"))
    }

    /// .github/FUNDING.yml 赞助链接。GitHub 只认 .github/ 下这个文件
    /// （.yml/.yaml 都行）；没有返回空数组，不是错误。
    func fundingLinks(repo: Repository,
                      branch: String) async throws -> [FundingLink] {
        for candidate in [".github/FUNDING.yml", ".github/FUNDING.yaml"] {
            if let text = try await optionalTextFile(
                repo: repo, path: candidate, branch: branch) {
                return FundingParser.parse(text)
            }
        }
        return []
    }

    /// 仓库所有者的 GitHub Sponsors 概况（REST 没有，走 GraphQL）。
    /// 所有者可能是用户也可能是组织，用 repositoryOwner 统一查；
    /// 没开通赞助时 isSponsorable=false，界面如实说明。
    func sponsorInfo(ownerLogin: String) async throws -> SponsorInfo {
        struct Response: Decodable {
            struct OwnerBox: Decodable {
                let isSponsorable: Bool?
                let sponsorshipsAsMaintainer: Conn?
                struct Conn: Decodable {
                    let totalCount: Int
                    let nodes: [SponsorshipEntry]?
                }
            }
            let repositoryOwner: OwnerBox?
        }
        let query = """
        query($login: String!) {
          repositoryOwner(login: $login) {
            ... on User {
              isSponsorable
              sponsorshipsAsMaintainer(first: 50) {
                totalCount
                nodes {
                  createdAt privacyLevel isActive
                  sponsorEntity {
                    __typename
                    ... on User { login avatarUrl }
                    ... on Organization { login avatarUrl }
                  }
                  tier { name monthlyPriceInDollars isOneTime }
                }
              }
            }
            ... on Organization {
              isSponsorable
              sponsorshipsAsMaintainer(first: 50) {
                totalCount
                nodes {
                  createdAt privacyLevel isActive
                  sponsorEntity {
                    __typename
                    ... on User { login avatarUrl }
                    ... on Organization { login avatarUrl }
                  }
                  tier { name monthlyPriceInDollars isOneTime }
                }
              }
            }
          }
        }
        """
        let response: Response = try await graphql(
            query: query, variables: ["login": ownerLogin])
        guard let owner = response.repositoryOwner else {
            throw GitHubError.http(404, NSLocalizedString("找不到这个账号", comment: ""))
        }
        return SponsorInfo(
            isSponsorable: owner.isSponsorable ?? false,
            totalCount: owner.sponsorshipsAsMaintainer?.totalCount ?? 0,
            entries: owner.sponsorshipsAsMaintainer?.nodes ?? [])
    }

    /// 依赖图清单（REST 没有，走 GraphQL dependencyGraphManifests）。
    /// 仓库没开启依赖图或没有清单文件时返回空数组，
    /// 界面显示说明空状态；每个清单最多回前 100 条依赖。
    func dependencyManifests(repo: Repository) async throws -> [DependencyManifest] {
        struct Response: Decodable {
            struct RepoBox: Decodable {
                struct Conn: Decodable {
                    let nodes: [DependencyManifest]?
                }
                let dependencyGraphManifests: Conn?
            }
            let repository: RepoBox?
        }
        let query = """
        query($owner: String!, $name: String!) {
          repository(owner: $owner, name: $name) {
            dependencyGraphManifests(first: 50) {
              nodes {
                filename blobPath dependenciesCount
                dependencies(first: 100) {
                  totalCount
                  nodes {
                    packageName requirements packageManager hasDependencies
                    repository { nameWithOwner url }
                  }
                }
              }
            }
          }
        }
        """
        let (owner, name) = splitFullName(repo)
        let response: Response = try await graphql(
            query: query, variables: ["owner": owner, "name": name])
        return response.repository?.dependencyGraphManifests?.nodes ?? []
    }

    // MARK: - 项目看板 Projects（GraphQL projectsV2，REST 没有新版看板）

    /// 仓库关联的项目看板（前 20 个，按更新时间倒序）。
    /// 没关联任何项目时返回空数组，界面显示说明空状态。
    func projects(repo: Repository) async throws -> [ProjectSummary] {
        struct Response: Decodable {
            struct RepoBox: Decodable {
                struct Conn: Decodable {
                    let totalCount: Int?
                    let nodes: [ProjectSummary]?
                }
                let projectsV2: Conn?
            }
            let repository: RepoBox?
        }
        let query = """
        query($owner: String!, $name: String!) {
          repository(owner: $owner, name: $name) {
            projectsV2(first: 20,
                       orderBy: {field: UPDATED_AT, direction: DESC}) {
              totalCount
              nodes {
                id number title shortDescription url closed public updatedAt
                items { totalCount }
              }
            }
          }
        }
        """
        let (owner, name) = splitFullName(repo)
        let response: Response = try await graphql(
            query: query, variables: ["owner": owner, "name": name])
        return ProjectBoardLogic.sorted(
            response.repository?.projectsV2?.nodes ?? [])
    }

    /// 一个看板的前 100 张卡片（含 Status 单选字段值，分组在纯逻辑里做）。
    /// 返回 (卡片, 总数)，超过 100 张时界面如实说明只显示前 100。
    func projectItems(projectID: String) async throws -> ([ProjectItem], Int) {
        struct Response: Decodable {
            struct NodeBox: Decodable {
                struct Conn: Decodable {
                    let totalCount: Int?
                    let nodes: [ProjectItem]?
                }
                let items: Conn?
            }
            let node: NodeBox?
        }
        let query = """
        query($id: ID!) {
          node(id: $id) {
            ... on ProjectV2 {
              items(first: 100) {
                totalCount
                nodes {
                  id type isArchived
                  content {
                    __typename
                    ... on Issue { number title state url }
                    ... on PullRequest { number title state url }
                    ... on DraftIssue { title }
                  }
                  fieldValues(first: 20) {
                    nodes {
                      __typename
                      ... on ProjectV2ItemFieldSingleSelectValue {
                        name
                        field {
                          ... on ProjectV2SingleSelectField { name }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
        """
        let response: Response = try await graphql(
            query: query, variables: ["id": projectID])
        guard let conn = response.node?.items else {
            throw GitHubError.http(404, NSLocalizedString(
                "项目不存在或无权查看", comment: ""))
        }
        let items = conn.nodes ?? []
        return (items, conn.totalCount ?? items.count)
    }
}

// MARK: - 文件树最后提交 / 任意两提交对比 / 贡献者周统计

extension GitHubAPI {
    /// 某路径（文件或文件夹）在该分支的最后一次提交。
    /// GET /repos/{}/commits?sha={branch}&path={path}&per_page=1
    /// 没有提交记录（草稿新文件）返回 nil，不是错误。
    func lastCommit(repo: Repository, path: String,
                    branch: String) async throws -> CommitSummary? {
        let items: [CommitSummary] = try await send(makeRequest(
            "repos/\(repo.fullName)/commits", query: [
                URLQueryItem(name: "sha", value: branch),
                URLQueryItem(name: "path", value: path),
                URLQueryItem(name: "per_page", value: "1")
            ]))
        return items.first
    }

    /// 任意两个提交/分支/Tag 对比，与分支比较同一接口。
    /// GET /repos/{}/compare/{base}...{head}，ref 整段编码（含斜杠的分支名）。
    func compareRefs(repo: Repository, base: String,
                     head: String) async throws -> CompareResult {
        try await send(makeRequest(
            "repos/\(repo.fullName)/compare/\(enc(base))...\(enc(head))"))
    }

    /// GET /repos/{}/stats/contributors：每位贡献者总提交与逐周增删行/提交数。
    /// GitHub 首次常回 202（正在计算）→ 返回 (空, true) 让界面如实说明；
    /// 空仓库 204 → (空, false)。
    func contributorActivity(repo: Repository) async throws
        -> (activity: [ContributorActivity], computing: Bool) {
        let request = try makeRequest(
            "repos/\(repo.fullName)/stats/contributors")
        let (data, response) = try await perform(request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 202 { return ([], true) }
        if code == 204 { return ([], false) }
        try check(response: response, data: data)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return (try decoder.decode([ContributorActivity].self, from: data), false)
        } catch {
            throw GitHubError.invalidResponse
        }
    }

    // MARK: - 表情反应

    /// GET /repos/{}/issues/{n}/reactions 或
    /// GET /repos/{}/issues/comments/{id}/reactions。
    /// 只拉前 100 条：超热门 Issue 的反应可能不全，
    /// 计数按已拉到的算（界面不另编总数）。
    func reactions(repo: Repository,
                   target: ReactionTarget) async throws -> [GitHubReaction] {
        try await send(makeRequest(
            "repos/\(repo.fullName)/\(target.pathSuffix)",
            query: [URLQueryItem(name: "per_page", value: "100")]))
    }

    /// POST 同上 {content}：新建回 201；已经点过同一种回 200 + 原记录，
    /// 两者都解码成 GitHubReaction，调用方按 id 去重。
    func addReaction(repo: Repository, target: ReactionTarget,
                     kind: ReactionKind) async throws -> GitHubReaction {
        try await send(makeRequest(
            "repos/\(repo.fullName)/\(target.pathSuffix)",
            method: "POST",
            body: try jsonBody(["content": kind.rawValue])))
    }

    /// DELETE .../reactions/{reaction_id}：只能删自己的。
    func removeReaction(repo: Repository, target: ReactionTarget,
                        reactionID: Int) async throws {
        try await sendNoContent(makeRequest(
            "repos/\(repo.fullName)/\(target.pathSuffix)/\(reactionID)",
            method: "DELETE"))
    }
}

// MARK: - PR 自动合并 / 仓库合并设置

extension GitHubAPI {
    /// GET /repos/{owner}/{repo}：拿 allow_auto_merge /
    /// delete_branch_on_merge 等单仓库才带的设置。
    func repositoryDetail(repo: Repository) async throws -> Repository {
        try await send(makeRequest("repos/\(repo.fullName)"))
    }

    /// GraphQL 查 PR 的 autoMergeRequest（REST 没有自动合并接口）。
    /// 没开启时返回 nil；仓库没开自动合并功能时也为 nil。
    func autoMergeRequest(repo: Repository,
                          number: Int) async throws -> AutoMergeRequest? {
        struct Response: Decodable {
            struct RepoBox: Decodable {
                struct PRBox: Decodable {
                    let autoMergeRequest: AutoMergeRequest?
                }
                let pullRequest: PRBox?
            }
            let repository: RepoBox?
        }
        let (owner, name) = splitFullName(repo)
        let query = """
        query($owner:String!,$name:String!,$number:Int!){
          repository(owner:$owner,name:$name){
            pullRequest(number:$number){
              autoMergeRequest{ enabledAt enabledBy{login} mergeMethod
                                commitHeadline commitBody }
            }
          }
        }
        """
        let response: Response = try await graphql(
            query: query,
            variables: ["owner": owner, "name": name, "number": number])
        return response.repository?.pullRequest?.autoMergeRequest
    }

    /// GraphQL enablePullRequestAutoMerge。expectedHeadOid 传当前
    /// head SHA，PR 在开启前被推了新提交时 GitHub 会拒绝而不是
    /// 对新代码自动合并。仓库没允许自动合并/没写权限时错误原样抛。
    @discardableResult
    func enableAutoMerge(pullRequestNodeID: String, uiMethod: String,
                         expectedHeadOID: String) async throws -> AutoMergeRequest? {
        struct Response: Decodable {
            struct Payload: Decodable {
                struct PRBox: Decodable {
                    let autoMergeRequest: AutoMergeRequest?
                }
                let pullRequest: PRBox?
            }
            let enablePullRequestAutoMerge: Payload?
        }
        let query = """
        mutation($id:ID!,$method:PullRequestMergeMethod!,$oid:GitObjectID){
          enablePullRequestAutoMerge(input:{
            pullRequestId:$id, mergeMethod:$method, expectedHeadOid:$oid}){
            pullRequest{ autoMergeRequest{ enabledAt enabledBy{login}
              mergeMethod commitHeadline commitBody } }
          }
        }
        """
        let response: Response = try await graphql(
            query: query,
            variables: ["id": pullRequestNodeID,
                        "method": AutoMergeLogic.graphQLMethod(uiMethod),
                        "oid": expectedHeadOID])
        return response.enablePullRequestAutoMerge?.pullRequest?.autoMergeRequest
    }

    /// GraphQL disablePullRequestAutoMerge。
    func disableAutoMerge(pullRequestNodeID: String) async throws {
        struct Response: Decodable {
            struct Payload: Decodable {
                struct PRBox: Decodable { let id: String? }
                let pullRequest: PRBox?
            }
            let disablePullRequestAutoMerge: Payload?
        }
        let query = """
        mutation($id:ID!){
          disablePullRequestAutoMerge(input:{pullRequestId:$id}){
            pullRequest{ id }
          }
        }
        """
        let _: Response = try await graphql(
            query: query, variables: ["id": pullRequestNodeID])
    }

    // MARK: - PR 草稿转换 / 更新分支 / API 配额

    /// 草稿 ↔ 可评审转换。REST 没有这个接口，走 GraphQL：
    /// 草稿转可评审用 markPullRequestReadyForReview，
    /// 反过来用 convertPullRequestToDraft。返回转换后的
    /// isDraft；拿不到时返回 nil，界面按目标状态更新并说明。
    /// 只有 PR 作者/有写权限的人能转，没权限错误原样抛。
    @discardableResult
    func setPullRequestDraft(pullRequestNodeID: String,
                             draft: Bool) async throws -> Bool? {
        struct Response: Decodable {
            struct Payload: Decodable {
                struct PRBox: Decodable { let isDraft: Bool? }
                let pullRequest: PRBox?
            }
            let markPullRequestReadyForReview: Payload?
            let convertPullRequestToDraft: Payload?
        }
        let mutationName = draft
            ? "convertPullRequestToDraft" : "markPullRequestReadyForReview"
        let query = """
        mutation($id:ID!){
          \(mutationName)(input:{pullRequestId:$id}){
            pullRequest{ isDraft }
          }
        }
        """
        let response: Response = try await graphql(
            query: query, variables: ["id": pullRequestNodeID])
        let payload = draft
            ? response.convertPullRequestToDraft
            : response.markPullRequestReadyForReview
        return payload?.pullRequest?.isDraft
    }

    /// 把 base 分支的最新提交合并进 PR 的 head 分支
    /// （PUT /pulls/{n}/update-branch）。expected_head_sha 传
    /// 当前 head，期间有人推了新提交时 GitHub 拒绝而不是
    /// 基于旧代码更新。202 表示已排队异步更新；分支已是
    /// 最新/有冲突时 422，message 原样抛给界面判定。
    @discardableResult
    func updatePullRequestBranch(repo: Repository, number: Int,
                                 expectedHeadSHA: String) async throws -> UpdateBranchResult {
        let body = try jsonBody(["expected_head_sha": expectedHeadSHA])
        return try await send(makeRequest(
            "repos/\(repo.fullName)/pulls/\(number)/update-branch",
            method: "PUT", body: body))
    }

    /// stats 类接口共用：202 = GitHub 正在计算（返回 nil + computing），
    /// 204 = 空仓库（nil 且非计算中），其余走正常错误检查与解码。
    private func statsValue<T: Decodable>(repo: Repository, name: String,
                                          as type: T.Type) async throws
        -> (value: T?, computing: Bool) {
        let request = try makeRequest(
            "repos/\(repo.fullName)/stats/\(name)")
        let (data, response) = try await perform(request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 202 { return (nil, true) }
        if code == 204 { return (nil, false) }
        try check(response: response, data: data)
        do {
            return (try JSONDecoder().decode(T.self, from: data), false)
        } catch {
            throw GitHubError.invalidResponse
        }
    }

    /// 近一年每周提交（GET /stats/commit_activity）。
    func commitActivity(repo: Repository) async throws
        -> (weeks: [CommitActivityWeek], computing: Bool) {
        let result = try await statsValue(
            repo: repo, name: "commit_activity",
            as: [CommitActivityWeek].self)
        return (result.value ?? [], result.computing)
    }

    /// 每周代码增删行（GET /stats/code_frequency）。
    func codeFrequency(repo: Repository) async throws
        -> (weeks: [CodeFrequencyWeek], computing: Bool) {
        let result = try await statsValue(
            repo: repo, name: "code_frequency",
            as: [CodeFrequencyWeek].self)
        return (result.value ?? [], result.computing)
    }

    /// 所有者与全部提交的逐周对比（GET /stats/participation）。
    func participation(repo: Repository) async throws
        -> (stats: ParticipationStats?, computing: Bool) {
        let result = try await statsValue(
            repo: repo, name: "participation",
            as: ParticipationStats.self)
        return (result.value, result.computing)
    }

    /// 当前登录的 API 配额（GET /rate_limit）。
    /// 查配额本身不消耗配额，可以放心刷新。
    func rateLimit() async throws -> RateLimitOverview {
        try await send(makeRequest("rate_limit"))
    }
}
