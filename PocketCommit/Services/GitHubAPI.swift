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

    /// 解析 workflow YAML 里的 workflow_dispatch inputs，生成动态表单。
    /// 这是轻量解析，只处理常见写法；解析不到就按无参数触发。
    func dispatchInputs(repo: Repository, workflow: Workflow, branch: String) async -> [DispatchInput] {
        guard let file = try? await fileContent(repo: repo, path: workflow.path, branch: branch),
              let yaml = file.decodedText else { return [] }
        return WorkflowYAMLParser.parseDispatchInputs(yaml)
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
