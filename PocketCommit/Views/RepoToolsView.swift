import SwiftUI

// MARK: - 仓库内代码搜索

struct CodeSearchView: View {
    let repo: Repository
    let branch: String

    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    @State private var results: [CodeSearchItem] = []
    @State private var searching = false
    @State private var searched = false
    @State private var errorMessage: String?
    @State private var openingPath: String?
    @State private var openedTarget: OpenedTarget?

    struct OpenedTarget: Identifiable, Hashable {
        let path: String
        let headSHA: String
        var id: String { path }
    }

    var body: some View {
        NavigationStack {
            Group {
                if searching && results.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在搜索代码…").foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if results.isEmpty, let errorMessage {
                    ErrorRetryView(message: errorMessage) {
                        Task { await search() }
                    }
                } else if results.isEmpty {
                    EmptyStateView(icon: "magnifyingglass",
                                   title: searched ? "没搜到代码" : "搜这个仓库的代码",
                                   message: searched
                                       ? "换个关键词试试。代码搜索只搜默认分支。"
                                       : "输入关键词按回车，搜函数名、字符串、注释都可以。只搜默认分支。")
                } else {
                    List {
                        if let errorMessage {
                            Section {
                                Text(errorMessage).foregroundStyle(Theme.red)
                                    .font(.subheadline)
                            }
                        }
                        ForEach(results) { item in
                            Button {
                                Task { await open(item) }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.path)
                                        .font(.subheadline.monospaced())
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(2)
                                    if let fragment = item.fragment, !fragment.isEmpty {
                                        Text(fragment.trimmingCharacters(
                                                in: .whitespacesAndNewlines))
                                            .font(.caption.monospaced())
                                            .foregroundStyle(Theme.textSecondary)
                                            .lineLimit(3)
                                    }
                                    if openingPath == item.path {
                                        ProgressView().controlSize(.small)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .disabled(openingPath != nil)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .navigationTitle("代码搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索代码")
            .onSubmit(of: .search) {
                Task { await search() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .navigationDestination(item: $openedTarget) { target in
                // 代码搜索只搜默认分支，打开也必须在默认分支，
                // headSHA 给真值，草稿冲突检测才有效
                EditorTabsView(repo: repo, branch: repo.defaultBranch,
                               initialPath: target.path, headSHA: target.headSHA)
            }
        }
    }

    private func open(_ item: CodeSearchItem) async {
        guard openingPath == nil else { return }
        openingPath = item.path
        defer { openingPath = nil }
        do {
            let sha = try await GitHubAPI.shared.branchHeadSHA(
                repo: repo, branch: repo.defaultBranch)
            openedTarget = OpenedTarget(path: item.path, headSHA: sha)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func search() async {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !searching else { return }
        searching = true
        defer { searching = false }
        do {
            results = try await GitHubAPI.shared.searchCode(repo: repo, query: trimmed)
            searched = true
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            searched = true
            results = []
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 文件历史

struct FileHistoryView: View {
    let repo: Repository
    let branch: String
    let path: String

    @State private var commits: [CommitSummary] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && commits.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载文件历史…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if commits.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if commits.isEmpty {
                EmptyStateView(icon: "clock.arrow.circlepath",
                               title: "没有历史记录",
                               message: "这个文件在这个分支上还没有提交记录。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                    ForEach(commits) { commit in
                        NavigationLink {
                            CommitDetailView(repo: repo, summary: commit)
                        } label: {
                            CommitRow(commit: commit)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("文件历史")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            commits = try await GitHubAPI.shared.fileHistory(
                repo: repo, path: path, branch: branch)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - Blame

struct BlameView: View {
    let repo: Repository
    let branch: String
    let path: String

    @State private var ranges: [BlameRange] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && ranges.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载 Blame…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if ranges.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if ranges.isEmpty {
                EmptyStateView(icon: "person.text.rectangle",
                               title: "没有 Blame 数据",
                               message: "二进制文件或空文件没有 Blame。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                    ForEach(ranges) { range in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(lineRangeText(range))
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                Text(range.authorName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                if let date = range.date {
                                    Text(date, style: .relative)
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                Text(range.shortOID)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Text(range.headline)
                                .font(.subheadline)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("Blame")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func lineRangeText(_ range: BlameRange) -> String {
        range.startingLine == range.endingLine
            ? "L\(range.startingLine)"
            : "L\(range.startingLine)–\(range.endingLine)"
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            ranges = try await GitHubAPI.shared.blame(
                repo: repo, path: path, branch: branch)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
