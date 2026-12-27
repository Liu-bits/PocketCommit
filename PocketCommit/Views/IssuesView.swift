import SwiftUI

/// Issues / Pull Requests：列表（开/关筛选）、详情、评论；PR 只读。
struct IssuesView: View {
    let repo: Repository

    @State private var kind = 0            // 0 = Issues，1 = Pull Requests
    @State private var stateFilter = "open"
    @State private var issues: [Issue] = []
    @State private var pullRequests: [PullRequest] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            Picker("类型", selection: $kind) {
                Text("Issues").tag(0)
                Text("Pull Requests").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 10)

            Picker("状态", selection: $stateFilter) {
                Text("打开的").tag("open")
                Text("已关闭").tag("closed")
                Text("全部").tag("all")
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            content
        }
        .refreshable { await load() }
        .task(id: stateFilter) { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if loading && issues.isEmpty && pullRequests.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在加载…").foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if kind == 0 {
            if issues.isEmpty {
                EmptyStateView(icon: "exclamationmark.circle",
                               title: "没有 Issue",
                               message: LocalizedStringKey(errorMessage
                                   ?? NSLocalizedString("这个仓库在当前筛选下没有 Issue。", comment: "")))
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                        }
                    }
                    ForEach(issues) { issue in
                        NavigationLink {
                            IssueDetailView(repo: repo, issue: issue) {
                                Task { await load() }
                            }
                        } label: {
                            IssueRow(issue: issue)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        } else {
            if pullRequests.isEmpty {
                EmptyStateView(icon: "arrow.triangle.pull",
                               title: "没有 Pull Request",
                               message: LocalizedStringKey(errorMessage
                                   ?? NSLocalizedString("这个仓库在当前筛选下没有 Pull Request。", comment: "")))
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                        }
                    }
                    ForEach(pullRequests) { pr in
                        NavigationLink {
                            PullRequestDetailView(repo: repo, pullRequest: pr) {
                                Task { await load() }
                            }
                        } label: {
                            PullRequestRow(pullRequest: pr)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let fetchedIssues = GitHubAPI.shared.issues(repo: repo, state: stateFilter)
            async let fetchedPRs = GitHubAPI.shared.pullRequests(repo: repo, state: stateFilter)
            let allIssues = try await fetchedIssues
            issues = allIssues.filter { !$0.isPullRequest }
            pullRequests = try await fetchedPRs
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 行

struct LabelChip: View {
    let label: IssueLabel

    var body: some View {
        Text(label.name)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .glassEffect(.regular.tint(color.opacity(0.35)), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        var hex = label.color
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else {
            return Theme.accent
        }
        return Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

struct IssueRow: View {
    let issue: Issue

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: issue.isOpen
                  ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(issue.isOpen ? Theme.green : Theme.textSecondary)
                .padding(8)
                .glassEffect(.regular, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(issue.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                if !issue.labels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(issue.labels) { LabelChip(label: $0) }
                        }
                    }
                }
                HStack(spacing: 6) {
                    Text("#\(issue.number)")
                    if let login = issue.user?.login {
                        Text("·")
                        Text(login)
                    }
                    Text("·")
                    Text(issue.updatedAt, style: .relative)
                    if issue.comments > 0 {
                        Text("·")
                        Label("\(issue.comments)", systemImage: "bubble.left")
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

struct PullRequestRow: View {
    let pullRequest: PullRequest

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.pull")
                .foregroundStyle(pullRequest.isOpen ? Theme.green : Theme.textSecondary)
                .padding(8)
                .glassEffect(.regular, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(pullRequest.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    if pullRequest.draft == true {
                        StatusBadge(text: "草稿", color: Theme.orange)
                    }
                }
                HStack(spacing: 6) {
                    Text("#\(pullRequest.number)")
                    if let login = pullRequest.user?.login {
                        Text("·")
                        Text(login)
                    }
                    Text("·")
                    Text(pullRequest.updatedAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                Text("\(pullRequest.head.ref) → \(pullRequest.base.ref)")
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Issue 详情

struct IssueDetailView: View {
    let repo: Repository
    @State private var issue: Issue
    var onChanged: () -> Void = {}

    @State private var comments: [IssueComment] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var draft = ""
    @State private var sending = false
    @State private var togglingState = false

    init(repo: Repository, issue: Issue, onChanged: @escaping () -> Void = {}) {
        self.repo = repo
        _issue = State(initialValue: issue)
        self.onChanged = onChanged
    }

    var body: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(issue.title)
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                        HStack(spacing: 8) {
                            StatusBadge(text: issue.isOpen ? "打开的" : "已关闭",
                                        color: issue.isOpen ? Theme.green : Theme.textSecondary)
                            Text("#\(issue.number)")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            if let login = issue.user?.login {
                                Text(login)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Text(issue.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        if !issue.labels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(issue.labels) { LabelChip(label: $0) }
                                }
                            }
                        }
                        if let body = issue.body, !body.isEmpty {
                            MarkdownText(text: body)
                        } else {
                            Text("（没有正文）")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("评论") {
                    if loading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载评论…").foregroundStyle(Theme.textSecondary)
                        }
                    } else if comments.isEmpty {
                        Text("还没有评论")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        ForEach(comments) { comment in
                            CommentRow(comment: comment)
                        }
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)

            commentComposer
        }
        .appBackground()
        .navigationTitle("#\(issue.number)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(issue.isOpen ? "关闭 Issue" : "重开 Issue") {
                    Task { await toggleState() }
                }
                .disabled(togglingState)
            }
        }
        .task { await loadComments() }
    }

    private var commentComposer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("写一条评论…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .cardStyle(cornerRadius: 18)
            Button {
                Task { await sendComment() }
            } label: {
                if sending {
                    ProgressView()
                } else {
                    Image(systemName: "paperplane.fill")
                }
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.green)
            .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func loadComments() async {
        loading = true
        defer { loading = false }
        do {
            comments = try await GitHubAPI.shared.issueComments(repo: repo, number: issue.number)
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func sendComment() async {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            let created = try await GitHubAPI.shared.addIssueComment(
                repo: repo, number: issue.number, body: body)
            comments.append(created)
            draft = ""
            errorMessage = nil
            onChanged()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func toggleState() async {
        guard !togglingState else { return }
        togglingState = true
        defer { togglingState = false }
        do {
            issue = try await GitHubAPI.shared.setIssueState(
                repo: repo, number: issue.number,
                state: issue.isOpen ? "closed" : "open")
            errorMessage = nil
            onChanged()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct CommentRow: View {
    let comment: IssueComment

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(comment.user?.login
                     ?? NSLocalizedString("未知作者", comment: ""))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(comment.createdAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            MarkdownText(text: comment.body)
        }
        .padding(.vertical, 4)
    }
}

/// 轻量 Markdown：行内格式走 AttributedString，失败退回纯文本。
struct MarkdownText: View {
    let text: String

    var body: some View {
        if let attributed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            Text(attributed)
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
        } else {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
        }
    }
}

// MARK: - PR 详情（文件改动 + 合并 + 评论）

struct PullRequestDetailView: View {
    let repo: Repository
    @State private var pullRequest: PullRequest
    var onChanged: () -> Void = {}

    @State private var comments: [IssueComment] = []
    @State private var files: [CommitFileChange] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var mergeMethod = "merge"
    @State private var merging = false
    @State private var showMergeConfirm = false
    @State private var reviews: [PullRequestReview] = []
    @State private var reviewsLoading = true
    @State private var reviewError: String?
    @State private var reviewEvent: ReviewEvent = .approve
    @State private var reviewBody = ""
    @State private var submittingReview = false

    init(repo: Repository, pullRequest: PullRequest,
         onChanged: @escaping () -> Void = {}) {
        self.repo = repo
        _pullRequest = State(initialValue: pullRequest)
        self.onChanged = onChanged
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(pullRequest.title)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 8) {
                        StatusBadge(text: pullRequest.isOpen ? "打开的" : "已关闭",
                                    color: pullRequest.isOpen ? Theme.green : Theme.textSecondary)
                        if pullRequest.draft == true {
                            StatusBadge(text: "草稿", color: Theme.orange)
                        }
                        Text("#\(pullRequest.number)")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        if let login = pullRequest.user?.login {
                            Text(login)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Text("\(pullRequest.head.label ?? pullRequest.head.ref) → \(pullRequest.base.label ?? pullRequest.base.ref)")
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                    if let body = pullRequest.body, !body.isEmpty {
                        MarkdownText(text: body)
                    } else {
                        Text("（没有正文）")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.vertical, 4)
            }

            if let notice {
                Section {
                    Text(notice).foregroundStyle(Theme.green).font(.subheadline)
                }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                }
            }

            Section("合并") {
                if pullRequest.isOpen {
                    Picker("合并方式", selection: $mergeMethod) {
                        Text("Merge").tag("merge")
                        Text("Squash").tag("squash")
                        Text("Rebase").tag("rebase")
                    }
                    .pickerStyle(.segmented)
                    Button {
                        showMergeConfirm = true
                    } label: {
                        if merging {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在合并…")
                            }
                        } else {
                            Label("合并 Pull Request", systemImage: "arrow.triangle.merge")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.green)
                    .disabled(merging || pullRequest.draft == true)
                    if pullRequest.draft == true {
                        Text("草稿 PR 不能合并，先在 GitHub 上标记为可评审。")
                            .font(.caption)
                            .foregroundStyle(Theme.orange)
                    }
                } else {
                    Text("这个 PR 已经关闭或合并了。")
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            Section("审查") {
                if reviewsLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载审查…").foregroundStyle(Theme.textSecondary)
                    }
                } else if reviews.isEmpty {
                    Text("还没有人审查")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(reviews) { review in
                        ReviewRow(review: review)
                    }
                }
                if let reviewError {
                    Text(reviewError).foregroundStyle(Theme.red).font(.subheadline)
                }
                if pullRequest.isOpen {
                    Picker("审查结论", selection: $reviewEvent) {
                        ForEach(ReviewEvent.allCases) { event in
                            Text(LocalizedStringKey(event.label)).tag(event)
                        }
                    }
                    .pickerStyle(.segmented)
                    TextField(reviewEvent.requiresBody
                              ? "写审查意见（必填）" : "写审查意见（可不填）",
                              text: $reviewBody, axis: .vertical)
                        .lineLimit(1...5)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .cardStyle(cornerRadius: 14)
                    if reviewEvent.requiresBody
                        && reviewBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("请求修改和仅评论必须写意见，不然 GitHub 会拒绝。")
                            .font(.caption)
                            .foregroundStyle(Theme.orange)
                    }
                    Button {
                        Task { await submitReview() }
                    } label: {
                        if submittingReview {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在提交审查…")
                            }
                        } else {
                            Label("提交审查", systemImage: "checkmark.seal")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(reviewEvent == .requestChanges ? Theme.orange : Theme.green)
                    .disabled(submittingReview
                              || (reviewEvent.requiresBody
                                  && reviewBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    Text("不能批准或请求修改自己的 PR，GitHub 会拒绝并在这里显示原因。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            Section("改动的文件") {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载改动…").foregroundStyle(Theme.textSecondary)
                    }
                } else if files.isEmpty {
                    Text("这个 PR 没有文件改动")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(files) { file in
                        CommitFileRow(file: file)
                    }
                }
            }

            Section("评论") {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载评论…").foregroundStyle(Theme.textSecondary)
                    }
                } else if comments.isEmpty {
                    Text("还没有评论")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(comments) { comment in
                        CommentRow(comment: comment)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("#\(pullRequest.number)")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("确认合并？", isPresented: $showMergeConfirm,
                            titleVisibility: .visible) {
            Button("合并") {
                Task { await merge() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(String(format: NSLocalizedString(
                "用 %@ 方式把 %@ 合并进 %@，合并后不能撤销。",
                comment: ""), mergeMethod, pullRequest.head.ref, pullRequest.base.ref))
        }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let fetchedComments = GitHubAPI.shared.issueComments(
                repo: repo, number: pullRequest.number)
            async let fetchedFiles = GitHubAPI.shared.pullRequestFiles(
                repo: repo, number: pullRequest.number)
            comments = try await fetchedComments
            files = try await fetchedFiles
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        await loadReviews()
    }

    private func loadReviews() async {
        reviewsLoading = true
        defer { reviewsLoading = false }
        do {
            reviews = try await GitHubAPI.shared.pullRequestReviews(
                repo: repo, number: pullRequest.number)
            reviewError = nil
        } catch {
            reviewError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func submitReview() async {
        guard !submittingReview else { return }
        let body = reviewBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if reviewEvent.requiresBody && body.isEmpty {
            reviewError = NSLocalizedString("请求修改和仅评论必须写意见，不然 GitHub 会拒绝。", comment: "")
            return
        }
        submittingReview = true
        defer { submittingReview = false }
        do {
            let created = try await GitHubAPI.shared.submitReview(
                repo: repo, number: pullRequest.number,
                event: reviewEvent, body: body)
            reviews.append(created)
            reviewBody = ""
            reviewError = nil
            notice = NSLocalizedString("审查已提交", comment: "")
            onChanged()
        } catch {
            reviewError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func merge() async {
        guard !merging else { return }
        merging = true
        defer { merging = false }
        do {
            let result = try await GitHubAPI.shared.mergePullRequest(
                repo: repo, number: pullRequest.number, method: mergeMethod)
            if result.merged {
                notice = result.message.isEmpty
                    ? NSLocalizedString("合并成功", comment: "")
                    : result.message
                // 刷新 PR 状态（state 变 closed）
                if let refreshed = try? await GitHubAPI.shared.pullRequests(
                    repo: repo, state: "all"),
                   let updated = refreshed.first(where: { $0.number == pullRequest.number }) {
                    pullRequest = updated
                } else {
                    pullRequest = PullRequest(
                        id: pullRequest.id, number: pullRequest.number,
                        title: pullRequest.title, body: pullRequest.body,
                        state: "closed", draft: pullRequest.draft,
                        user: pullRequest.user, head: pullRequest.head,
                        base: pullRequest.base, createdAt: pullRequest.createdAt,
                        updatedAt: Date(), htmlUrl: pullRequest.htmlUrl)
                }
                onChanged()
            } else {
                errorMessage = result.message
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}


struct ReviewRow: View {
    let review: PullRequestReview

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AsyncImage(url: review.user?.avatarUrl) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "person.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(width: 24, height: 24)
                .clipShape(Circle())
                Text(review.user?.login
                     ?? NSLocalizedString("未知作者", comment: ""))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                StatusBadge(text: LocalizedStringKey(review.stateText), color: stateColor)
                Spacer()
                if let submitted = review.submittedAt {
                    Text(submitted, style: .relative)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if let body = review.body, !body.isEmpty {
                MarkdownText(text: body)
            }
        }
        .padding(.vertical, 4)
    }

    private var stateColor: Color {
        switch review.state {
        case "APPROVED": return Theme.green
        case "CHANGES_REQUESTED": return Theme.red
        case "COMMENTED": return Theme.accent
        case "PENDING": return Theme.orange
        default: return Theme.textSecondary
        }
    }
}
