import SwiftUI
import UIKit

/// 深链接目标解析成可直接展示的页面（拉仓库/分支/Issue 对象）。
/// 快捷搜索点结果、pocketcommit:// 深链接、剪贴板链接共用这一条路。
enum ResolvedDestination: Identifiable, Hashable {
    case repository(Repository)
    case file(repo: Repository, branch: String, path: String,
              headSHA: String, line: Int?)
    case issue(repo: Repository, issue: Issue)
    case pullRequest(repo: Repository, pullRequest: PullRequest)
    case user(login: String)

    var id: String {
        switch self {
        case .repository(let repo): return "repo:" + repo.fullName
        case .file(let repo, let branch, let path, _, _):
            return "file:" + repo.fullName + "@" + branch + "/" + path
        case .issue(let repo, let issue):
            return "issue:" + repo.fullName + "#\(issue.number)"
        case .pullRequest(let repo, let pr):
            return "pull:" + repo.fullName + "#\(pr.number)"
        case .user(let login): return "user:" + login
        }
    }
}

enum DeepLinkResolver {
    static func resolve(_ target: DeepLinkTarget) async throws -> ResolvedDestination {
        switch target {
        case .repository(let fullName):
            let repo = try await GitHubAPI.shared.repository(fullName: fullName)
            return .repository(repo)
        case .user(let login):
            return .user(login: login)
        case .issue(let fullName, let number, let isPullRequest):
            let repo = try await GitHubAPI.shared.repository(fullName: fullName)
            if isPullRequest == true {
                let pr = try await GitHubAPI.shared.pullRequest(
                    repo: repo, number: number)
                return .pullRequest(repo: repo, pullRequest: pr)
            }
            let issue = try await GitHubAPI.shared.issue(repo: repo, number: number)
            // 链接写的是 issues/ 但其实是 PR：换 PR 详情，不拿 Issue 页冒充
            if issue.isPullRequest {
                let pr = try await GitHubAPI.shared.pullRequest(
                    repo: repo, number: number)
                return .pullRequest(repo: repo, pullRequest: pr)
            }
            return .issue(repo: repo, issue: issue)
        case .file(let fullName, let knownBranch, let segments, let line):
            let repo = try await GitHubAPI.shared.repository(fullName: fullName)
            let branch: String
            let path: String
            if let knownBranch {
                branch = knownBranch
                path = segments.joined(separator: "/")
            } else {
                // blob 链接分支可能含斜杠：拿真实分支列表最长前缀匹配；
                // 分支列表拉不到就退回第一段当分支（错误会在打开文件时如实显示）
                let branches = (try? await GitHubAPI.shared.branches(repo: repo))?
                    .map(\.name) ?? []
                guard let split = DeepLinkParser.splitBranchPath(
                    segments: segments, branches: branches) else {
                    throw GitHubError.message(NSLocalizedString(
                        "这个链接里没有文件路径", comment: ""))
                }
                branch = split.branch
                path = split.path
            }
            let sha = try await GitHubAPI.shared.branchHeadSHA(
                repo: repo, branch: branch)
            return .file(repo: repo, branch: branch, path: path,
                         headSHA: sha, line: line)
        }
    }
}

/// 深链接落地页：解析中骨架屏，失败可重试，成功直接展示目标页。
/// 以 sheet 呈现时自带 NavigationStack，目标页内部跳转都留在 sheet 里。
struct DeepLinkDestinationView: View {
    let target: DeepLinkTarget
    @Environment(\.dismiss) private var dismiss
    @State private var resolved: ResolvedDestination?
    @State private var errorMessage: String?
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            Group {
                if let resolved {
                    destination(resolved)
                } else if let errorMessage {
                    ErrorRetryView(message: errorMessage) { attempt += 1 }
                } else {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(String(format: NSLocalizedString(
                            "正在打开 %@", comment: ""), target.displayText))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .appBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task(id: attempt) { await load() }
    }

    @ViewBuilder
    private func destination(_ resolved: ResolvedDestination) -> some View {
        switch resolved {
        case .repository(let repo):
            RepoDetailView(repo: repo)
        case .file(let repo, let branch, let path, let headSHA, let line):
            FileView(repo: repo, branch: branch, path: path,
                     headSHA: headSHA, initialLine: line)
        case .issue(let repo, let issue):
            IssueDetailView(repo: repo, issue: issue)
        case .pullRequest(let repo, let pr):
            PullRequestDetailView(repo: repo, pullRequest: pr)
        case .user(let login):
            ProfileView(login: login)
        }
    }

    private func load() async {
        errorMessage = nil
        do {
            resolved = try await DeepLinkResolver.resolve(target)
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 全局快捷搜索：一个输入框同时搜仓库 / Issue·PR / 文件（代码），
/// 结果分区展示点开直达；空输入时给最近访问与搜索历史；
/// 输入 GitHub 链接或 owner/repo 时顶部直接给「打开」入口；
/// 剪贴板链接只在用户点按钮时才读，不偷偷读。
struct QuickSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var recentRepos = RecentReposStore.shared
    @ObservedObject private var history = SearchHistoryStore.shared
    @FocusState private var focused: Bool

    @State private var query = ""
    @State private var repos: [Repository] = []
    @State private var issues: [GlobalIssueSearchItem] = []
    @State private var codeItems: [CodeSearchItem] = []
    @State private var searching = false
    @State private var searched = false
    @State private var errorMessage: String?
    @State private var clipboardMessage: String?
    @State private var openingID: String?
    @State private var destination: ResolvedDestination?
    @State private var searchTask: Task<Void, Never>?

    /// 输入本身就是链接 / owner/repo 时的直达目标
    private var directTarget: DeepLinkTarget? {
        DeepLinkParser.extract(fromText: query)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 最近访问按模糊匹配过滤（空输入时全给），不发网络请求、即时出结果
    private var recentMatches: [RecentRepo] {
        if trimmedQuery.isEmpty { return Array(recentRepos.items.prefix(8)) }
        return FuzzyMatch.ranked(recentRepos.items, query: trimmedQuery) {
            $0.fullName
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let clipboardMessage {
                    Section {
                        Text(clipboardMessage)
                            .font(.subheadline)
                            .foregroundStyle(Theme.red)
                    }
                }
                if let errorMessage, searched {
                    Section {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(Theme.red)
                    }
                }

                if let directTarget {
                    Section {
                        Button {
                            open(target: directTarget)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "link")
                                    .foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("直接打开")
                                        .font(.headline)
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(directTarget.displayText)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if openingID == directTarget.id {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                        .disabled(openingID != nil)
                    }
                }

                if trimmedQuery.isEmpty {
                    if !history.items.isEmpty {
                        Section {
                            ForEach(history.items, id: \.self) { item in
                                Button {
                                    query = item
                                } label: {
                                    Label(item, systemImage: "clock.arrow.circlepath")
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                }
                            }
                            Button(role: .destructive) {
                                history.clear()
                            } label: {
                                Label("清空搜索历史", systemImage: "trash")
                            }
                        } header: {
                            Text("搜索历史")
                        }
                    }
                    if !recentMatches.isEmpty {
                        Section {
                            ForEach(recentMatches) { recent in
                                Button {
                                    open(target: .repository(
                                        fullName: recent.fullName))
                                } label: {
                                    Label(recent.fullName,
                                          systemImage: "clock")
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                }
                                .disabled(openingID != nil)
                            }
                        } header: {
                            Text("最近访问")
                        }
                    }
                    Section {
                        Button {
                            openClipboard()
                        } label: {
                            Label("打开剪贴板里的 GitHub 链接",
                                  systemImage: "doc.on.clipboard")
                        }
                        .disabled(openingID != nil)
                    } footer: {
                        Text("在别的 App 里复制 GitHub 仓库、文件、Issue 或 PR 链接，回来点这里就能在 PocketCommit 里打开。剪贴板只在你点这个按钮时读取。")
                    }
                } else {
                    if searching && repos.isEmpty && issues.isEmpty
                        && codeItems.isEmpty {
                        Section { SkeletonListView() }
                    }
                    if !repos.isEmpty {
                        Section {
                            ForEach(repos) { repo in
                                Button {
                                    history.record(trimmedQuery)
                                    destination = .repository(repo)
                                } label: {
                                    RepoRow(repo: repo)
                                }
                            }
                        } header: {
                            Text("仓库")
                        }
                    }
                    if !issues.isEmpty {
                        Section {
                            ForEach(issues) { item in
                                Button {
                                    guard let fullName = item.repoFullName
                                    else { return }
                                    history.record(trimmedQuery)
                                    open(target: .issue(
                                        fullName: fullName,
                                        number: item.number,
                                        isPullRequest: item.isPullRequest))
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.isPullRequest
                                              ? "arrow.triangle.pull"
                                              : (item.isOpen
                                                 ? "circle.dotted"
                                                 : "checkmark.circle"))
                                            .foregroundStyle(item.isOpen
                                                             ? Theme.green
                                                             : Theme.textSecondary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.subheadline)
                                                .foregroundStyle(Theme.textPrimary)
                                                .lineLimit(2)
                                            Text("\(item.repoFullName ?? "") #\(item.number)")
                                                .font(.caption.monospaced())
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                        Spacer()
                                        StatusBadge(
                                            text: item.isPullRequest ? "PR" : "Issue",
                                            color: item.isPullRequest
                                                ? Theme.accent : Theme.orange)
                                    }
                                    .padding(.vertical, 2)
                                }
                                .disabled(openingID != nil)
                            }
                        } header: {
                            Text("Issue / PR")
                        }
                    }
                    if !codeItems.isEmpty {
                        Section {
                            ForEach(codeItems) { item in
                                Button {
                                    history.record(trimmedQuery)
                                    open(target: .file(
                                        fullName: item.repository.fullName,
                                        branch: item.repository.defaultBranch,
                                        branchPathSegments: item.path
                                            .split(separator: "/")
                                            .map(String.init),
                                        line: nil))
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.path)
                                            .font(.subheadline.monospaced())
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Text(item.repository.fullName)
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                        if let fragment = item.fragment,
                                           !fragment.isEmpty {
                                            Text(fragment)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(Theme.textSecondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                                .disabled(openingID != nil)
                            }
                        } header: {
                            Text("文件")
                        }
                    }
                    if searched && !searching && repos.isEmpty
                        && issues.isEmpty && codeItems.isEmpty
                        && directTarget == nil {
                        Section {
                            EmptyStateView(
                                icon: "magnifyingglass",
                                title: "没搜到",
                                message: "换个关键词试试，也可以直接粘贴 GitHub 链接或输入 owner/repo。")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("快捷搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query,
                        prompt: "搜仓库、Issue、文件，或粘贴链接")
            .searchFocused($focused)
            .onSubmit(of: .search) {
                history.record(trimmedQuery)
                searchTask?.cancel()
                searchTask = Task { await search() }
            }
            .onChange(of: query) { _, _ in
                // 输入停顿 350ms 自动搜；链接输入不发搜索请求
                searchTask?.cancel()
                searched = false
                guard trimmedQuery.count >= 2, directTarget == nil else {
                    repos = []; issues = []; codeItems = []
                    searching = false
                    return
                }
                searchTask = Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    await search()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .navigationDestination(item: $destination) { resolved in
                switch resolved {
                case .repository(let repo):
                    RepoDetailView(repo: repo)
                case .file(let repo, let branch, let path, let headSHA, let line):
                    FileView(repo: repo, branch: branch, path: path,
                             headSHA: headSHA, initialLine: line)
                case .issue(let repo, let issue):
                    IssueDetailView(repo: repo, issue: issue)
                case .pullRequest(let repo, let pr):
                    PullRequestDetailView(repo: repo, pullRequest: pr)
                case .user(let login):
                    ProfileView(login: login)
                }
            }
            .onAppear { focused = true }
            .onDisappear { searchTask?.cancel() }
        }
    }

    /// 三路并行搜；任一路失败不拖垮另外两路，全部失败才报错误。
    private func search() async {
        let keyword = trimmedQuery
        guard keyword.count >= 2 else { return }
        searching = true
        defer { searching = false }
        async let repoResult = optionalResult {
            try await GitHubAPI.shared.searchRepositories(query: keyword)
        }
        async let issueResult = optionalResult {
            try await GitHubAPI.shared.searchIssues(query: keyword)
        }
        async let codeResult = optionalResult {
            try await GitHubAPI.shared.searchCodeGlobal(query: keyword)
        }
        let (foundRepos, foundIssues, foundCode) =
            await (repoResult, issueResult, codeResult)
        guard !Task.isCancelled, keyword == trimmedQuery else { return }
        repos = foundRepos ?? []
        issues = Array((foundIssues ?? []).prefix(10))
        codeItems = Array((foundCode ?? []).prefix(10))
        searched = true
        if foundRepos == nil && foundIssues == nil && foundCode == nil {
            errorMessage = NSLocalizedString(
                "搜索失败，检查网络后重试", comment: "")
        } else {
            errorMessage = nil
        }
    }

    /// 单路搜索失败转 nil，不拖垮另外两路（代码搜索限流最严，经常先挂）。
    private func optionalResult<T>(
        _ operation: () async throws -> T) async -> T? {
        try? await operation()
    }

    private func open(target: DeepLinkTarget) {
        guard openingID == nil else { return }
        openingID = target.id
        clipboardMessage = nil
        Task {
            defer { openingID = nil }
            do {
                destination = try await DeepLinkResolver.resolve(target)
                errorMessage = nil
            } catch {
                if error.isCancellationError { return }
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
                searched = true
            }
        }
    }

    /// 只在用户点了按钮时读剪贴板（系统会弹粘贴提示，这是 iOS 的规矩）。
    private func openClipboard() {
        clipboardMessage = nil
        guard let text = UIPasteboard.general.string,
              let target = DeepLinkParser.extract(fromText: text) else {
            clipboardMessage = NSLocalizedString(
                "剪贴板里没有能打开的 GitHub 链接。先去复制一个仓库、文件、Issue 或 PR 链接再回来。", comment: "")
            return
        }
        open(target: target)
    }
}
