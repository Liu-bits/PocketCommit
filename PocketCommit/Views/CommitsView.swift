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
                    Section {
                        HStack(spacing: 8) {
                            Label(branch, systemImage: "arrow.triangle.branch")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .glassEffect(.regular, in: Capsule())
                            Spacer(minLength: 8)
                            Text(String(format: NSLocalizedString(
                                "已加载 %lld 次提交", comment: ""),
                                commits.count))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16,
                                                  bottom: 2, trailing: 16))
                    }
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                                .cardRow()
                        }
                    }
                    ForEach(commits) { commit in
                        NavigationLink {
                            CommitDetailView(repo: repo, summary: commit)
                        } label: {
                            CommitRow(commit: commit)
                        }
                        .cardRow()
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
        HStack(alignment: .top, spacing: 12) {
            CachedAsyncImage(url: commit.author?.avatarUrl) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill")
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(width: 40, height: 40)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(Theme.accent.opacity(0.45),
                                      lineWidth: 1.2)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(commit.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(commit.authorName)
                        .lineLimit(1)
                    if let date = commit.date {
                        Text("·")
                        Text(date, style: .relative)
                    }
                    Text(verbatim: commit.shortSHA)
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.accent.opacity(0.14),
                                    in: Capsule())
                    if let v = commit.commit.verification, v.verified {
                        Label("已验证", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(Theme.green)
                    } else if let v = commit.commit.verification,
                              VerificationDetailLogic.category(
                                verified: v.verified,
                                reason: v.reason) == .problem {
                        Label("签名有问题",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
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
                        .font(.title3.weight(.bold))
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
                .cardRow()
            }

            verificationSection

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
                            .cardRow()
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

    /// 签名验证详情：状态、GitHub 给的原因人话解释、签名类型与验证时间。
    /// 详情接口回来前先用列表里带的 verification，回来后以详情为准。
    @ViewBuilder
    private var verificationSection: some View {
        let inner = detail?.commit ?? summary.commit
        Section("签名验证") {
            if let verification = inner.verification {
                let category = VerificationDetailLogic.category(
                    verified: verification.verified,
                    reason: verification.reason)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: verificationIcon(category))
                            .foregroundStyle(verificationColor(category))
                            .accessibilityHidden(true)
                        Text(verification.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(verificationColor(category))
                        Spacer()
                        Text(verification.reason)
                            .font(.caption2.monospaced())
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if let explanation = VerificationDetailLogic
                        .explanationKey(reason: verification.reason) {
                        Text(LocalizedStringKey(explanation))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Text(String(format: NSLocalizedString(
                            "GitHub 返回的原因是 %@，App 还不认识这个原因，原样显示。", comment: ""),
                            verification.reason))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    verificationRows(inner: inner, verification: verification)
                }
                .padding(.vertical, 4)
            } else {
                Text("GitHub 没有返回这个提交的签名验证信息。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func verificationRows(
        inner: CommitSummary.Inner,
        verification: CommitSummary.Verification) -> some View {
        if let type = VerificationDetailLogic.signatureType(
            signature: verification.signature) {
            detailRow(title: "签名类型", value: type)
        }
        let lineCount = VerificationDetailLogic.signatureLineCount(
            signature: verification.signature)
        if lineCount > 0 {
            detailRow(title: "签名数据",
                      value: String(format: NSLocalizedString(
                        "%lld 行", comment: ""), lineCount))
        }
        if let verifiedAt = verification.verifiedAt {
            detailRow(title: "验证时间",
                      value: verifiedAt.formatted(
                        date: .abbreviated, time: .shortened))
        }
        if let email = inner.author?.email, !email.isEmpty {
            detailRow(title: "作者邮箱", value: email)
        }
        if let email = inner.committer?.email, !email.isEmpty,
           email != inner.author?.email {
            detailRow(title: "提交者邮箱", value: email)
        }
    }

    private func detailRow(title: LocalizedStringKey,
                           value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.caption)
    }

    private func verificationIcon(
        _ category: VerificationDetailLogic.Category) -> String {
        switch category {
        case .verified: return "checkmark.seal.fill"
        case .unsigned: return "seal"
        case .problem: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    private func verificationColor(
        _ category: VerificationDetailLogic.Category) -> Color {
        switch category {
        case .verified: return Theme.green
        case .unsigned: return Theme.textSecondary
        case .problem: return Theme.orange
        case .unknown: return Theme.textSecondary
        }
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
    /// PR 详情传入时，diff 每行可点评论按钮新建行内评论；其它场景不传。
    var onCommentLine: ((PatchCommentLine) -> Void)? = nil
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
                    PatchView(patch: patch, onCommentLine: onCommentLine)
                }
            }
        }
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
/// 传入 onCommentLine 时（PR 详情），可评论行尾有评论按钮，
/// 点开在这一行新建行内评论；行号由 PatchLineParser 算。
struct PatchView: View {
    let patch: String
    var onCommentLine: ((PatchCommentLine) -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(PatchLineParser.parse(patch)) { line in
                    HStack(spacing: 6) {
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.caption2.monospaced())
                            .foregroundStyle(color(for: line.text))
                            .fixedSize(horizontal: true, vertical: false)
                        if let onCommentLine, line.isCommentable {
                            Button {
                                onCommentLine(line)
                            } label: {
                                Image(systemName: "text.bubble")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)
                            .iconButtonAccessibility("在这一行评论")
                        }
                    }
                }
            }
            .padding(10)
        }
        .cardStyle(cornerRadius: 16)
    }

    private func color(for line: String) -> Color {
        if line.hasPrefix("@@") { return Theme.orange }
        if line.hasPrefix("+") { return Theme.green }
        if line.hasPrefix("-") { return Theme.red }
        return Theme.textSecondary
    }
}

/// 演示图列表卡行：白 8% 玻璃感底 + 高光描边，圆角 16。
/// 用 listRowBackground，系统 chevron 留在卡面内。
fileprivate extension View {
    func cardRow() -> some View {
        listRowBackground(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.07))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10),
                                      lineWidth: 0.7)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 3)
        )
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 11, leading: 30,
                                  bottom: 11, trailing: 30))
    }
}
