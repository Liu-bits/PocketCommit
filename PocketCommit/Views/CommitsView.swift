import SwiftUI

/// 提交历史：当前分支的提交列表，点开看该提交改了哪些文件。
struct CommitsView: View {
    let repo: Repository
    let branch: String

    @State private var commits: [CommitSummary] = []
    @State private var loading = true
    @State private var loadingMore = false
    @State private var page = 1
    @State private var reachedEnd = false
    @State private var errorMessage: String?
    @State private var showCompare = false

    var body: some View {
        Group {
            if loading && commits.isEmpty {
                SkeletonListView()
            } else if commits.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if commits.isEmpty {
                EmptyStateView(icon: "clock.arrow.circlepath",
                               title: "还没有提交",
                               message: "这个分支还没有提交记录，或者仓库是空的。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                        }
                    }
                    ForEach(commits) { commit in
                        NavigationLink {
                            CommitDetailView(repo: repo, summary: commit)
                        } label: {
                            CommitRow(commit: commit)
                        }
                        .onAppear {
                            // 滚到最后一条自动续载，不用每次点按钮
                            if commit.sha == commits.last?.sha {
                                Task { await loadMore() }
                            }
                        }
                    }
                    if !reachedEnd {
                        HStack {
                            Spacer()
                            if loadingMore {
                                ProgressView()
                            } else {
                                Button("加载更多") { Task { await loadMore() } }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                            }
                            Spacer()
                        }
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .refreshable { await load() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showCompare = true } label: {
                    Label("提交对比", systemImage: "arrow.left.arrow.right")
                }
                .disabled(commits.isEmpty)
            }
        }
        .sheet(isPresented: $showCompare) {
            CommitCompareView(repo: repo, branch: branch, knownCommits: commits)
        }
        .task(id: branch) { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let items = try await GitHubAPI.shared.listCommits(repo: repo, branch: branch)
            commits = items
            page = 1
            reachedEnd = !PaginationLogic.hasMore(receivedCount: items.count, perPage: 30)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !loadingMore, !reachedEnd else { return }
        loadingMore = true
        defer { loadingMore = false }
        let requestedBranch = branch
        do {
            let items = try await GitHubAPI.shared.listCommits(
                repo: repo, branch: requestedBranch, page: page + 1)
            // 加载期间切了分支：旧分支的结果不能拼到新列表里
            guard requestedBranch == branch else { return }
            page += 1
            commits = PaginationLogic.merged(commits, items) { $0.sha }
            reachedEnd = !PaginationLogic.hasMore(receivedCount: items.count, perPage: 30)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct CommitRow: View {
    let commit: CommitSummary

    var body: some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: commit.author?.avatarUrl) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill")
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(width: 36, height: 36)
            .clipShape(Circle())
            .glassEffect(.regular, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(commit.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(commit.authorName)
                    if let date = commit.date {
                        Text("·")
                        Text(date, style: .relative)
                    }
                    Text("·")
                    Text(commit.shortSHA).font(.caption.monospaced())
                    if let v = commit.commit.verification, v.verified {
                        Label("已验证", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(Theme.green)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

struct CommitDetailView: View {
    let repo: Repository
    let summary: CommitSummary

    @State private var detail: CommitDetail?
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(summary.title)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    if !summary.body.isEmpty {
                        Text(summary.body)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    HStack(spacing: 6) {
                        Text(summary.authorName)
                        if let date = summary.date {
                            Text("·")
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    Text(summary.sha)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                    if let stats = detail?.stats {
                        HStack(spacing: 12) {
                            Label(String(format: NSLocalizedString("+%lld 行", comment: ""),
                                         stats.additions),
                                  systemImage: "plus")
                                .foregroundStyle(Theme.green)
                            Label(String(format: NSLocalizedString("−%lld 行", comment: ""),
                                         stats.deletions),
                                  systemImage: "minus")
                                .foregroundStyle(Theme.red)
                            Label(String(format: NSLocalizedString("%lld 个文件", comment: ""),
                                         detail?.files?.count ?? 0),
                                  systemImage: "doc.on.doc")
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                .padding(.vertical, 4)
            }

            Section("改动的文件") {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载改动…").foregroundStyle(Theme.textSecondary)
                    }
                } else if let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                        Button("重试") { Task { await load() } }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                } else if let files = detail?.files, !files.isEmpty {
                    ForEach(files) { file in
                        CommitFileRow(file: file)
                    }
                } else {
                    Text("这个提交没有文件改动")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(summary.shortSHA)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            detail = try await GitHubAPI.shared.commitDetail(repo: repo, sha: summary.sha)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct CommitFileRow: View {
    let file: CommitFileChange
    @State private var showPatch = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusBadge(text: LocalizedStringKey(file.statusText),
                            color: badgeColor)
                Text(file.filename)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Spacer()
                Text("+\(file.additions)")
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(Theme.green)
                Text("−\(file.deletions)")
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(Theme.red)
            }
            if let previous = file.previousFilename, previous != file.filename {
                Text(String(format: NSLocalizedString("原路径：%@", comment: ""), previous))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if file.patch?.isEmpty != false {
                Text("没有 diff（文件过大或二进制）")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let patch = file.patch, !patch.isEmpty {
                Button(showPatch ? "收起 diff" : "查看 diff") {
                    withAnimation { showPatch.toggle() }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glass)
                .controlSize(.small)
                if showPatch {
                    PatchView(patch: patch)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var badgeColor: Color {
        switch file.status {
        case "added": return Theme.green
        case "removed": return Theme.red
        case "renamed", "copied": return Theme.orange
        default: return Theme.accent
        }
    }
}

/// unified diff 逐行上色：+ 绿、− 红、@@ 橙。
struct PatchView: View {
    let patch: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(patch.components(separatedBy: "\n").enumerated()),
                        id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line)
                        .font(.caption2.monospaced())
                        .foregroundStyle(color(for: line))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(10)
        }
        .cardStyle(cornerRadius: 14)
    }

    private func color(for line: String) -> Color {
        if line.hasPrefix("@@") { return Theme.orange }
        if line.hasPrefix("+") { return Theme.green }
        if line.hasPrefix("-") { return Theme.red }
        return Theme.textSecondary
    }
}
