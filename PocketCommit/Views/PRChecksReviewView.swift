import SwiftUI

// MARK: - 锁定状态的本地副本更新（lock 接口只回 204，没有更新后的对象）

extension Issue {
    func withLocked(_ locked: Bool, reason: LockReason?) -> Issue {
        Issue(id: id, number: number, title: title, body: body, state: state,
              labels: labels, user: user, comments: comments,
              createdAt: createdAt, updatedAt: updatedAt, htmlUrl: htmlUrl,
              pullRequest: pullRequest, assignees: assignees,
              milestone: milestone, locked: locked,
              activeLockReason: locked ? reason?.rawValue : nil)
    }
}

extension PullRequest {
    func withLocked(_ locked: Bool, reason: LockReason?) -> PullRequest {
        PullRequest(id: id, number: number, title: title, body: body,
                    state: state, draft: draft, user: user, head: head,
                    base: base, createdAt: createdAt, updatedAt: updatedAt,
                    htmlUrl: htmlUrl, labels: labels, assignees: assignees,
                    milestone: milestone, locked: locked,
                    activeLockReason: locked ? reason?.rawValue : nil,
                    nodeId: nodeId)
    }
}

// MARK: - 锁定横幅与管理页（Issue / PR 共用）

struct LockBannerView: View {
    let reasonText: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundStyle(Theme.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(reasonText.map {
                    String(format: NSLocalizedString("已锁定（%@）", comment: ""), $0)
                } ?? NSLocalizedString("已锁定", comment: ""))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("锁定后只有对仓库有写权限的人能评论。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

/// 锁定 / 解锁 / 置顶说明。置顶没有 REST 接口（只有 GraphQL pinIssue），
/// 这里如实说明并给网页入口，不做假按钮。
struct LockManageSheet: View {
    let repo: Repository
    let number: Int
    let isLocked: Bool
    let reasonText: String?
    let htmlUrl: URL?
    var onChanged: (Bool, LockReason?) -> Void = { _, _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var reason: LockReason?
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isLocked {
                    Section {
                        LockBannerView(reasonText: reasonText)
                        Button {
                            Task { await unlock() }
                        } label: {
                            if busy {
                                HStack(spacing: 10) {
                                    ProgressView()
                                    Text("正在解锁…")
                                }
                            } else {
                                Label("解锁", systemImage: "lock.open")
                            }
                        }
                        .disabled(busy)
                    }
                } else {
                    Section("锁定") {
                        Picker("锁定原因", selection: $reason) {
                            Text("不填原因").tag(LockReason?.none)
                            ForEach(LockReason.allCases) { item in
                                Text(LocalizedStringKey(item.label))
                                    .tag(LockReason?.some(item))
                            }
                        }
                        Button {
                            Task { await lock() }
                        } label: {
                            if busy {
                                HStack(spacing: 10) {
                                    ProgressView()
                                    Text("正在锁定…")
                                }
                            } else {
                                Label("锁定讨论", systemImage: "lock")
                            }
                        }
                        .disabled(busy)
                        Text("锁定后只有对仓库有写权限的人能评论。锁定和解锁需要对仓库有写权限，没权限时 GitHub 会拒绝并在这里显示原因。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Section("置顶") {
                    Text("置顶 Issue 只能在 GitHub 网页上做：GitHub 的 REST 接口没有置顶功能（只有网页和 GraphQL 能置顶），所以 App 里没法直接置顶，不假装有这个按钮。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                    if let htmlUrl {
                        Link(destination: htmlUrl) {
                            Label("在 GitHub 网页打开", systemImage: "safari")
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(Theme.red)
                            .font(.subheadline)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("锁定与置顶")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(busy)
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private func lock() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await GitHubAPI.shared.lockIssue(
                repo: repo, number: number, reason: reason)
            onChanged(true, reason)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func unlock() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await GitHubAPI.shared.unlockIssue(repo: repo, number: number)
            onChanged(false, nil)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - PR 检查状态（check runs + commit statuses 合并展示）

struct PRChecksView: View {
    let repo: Repository
    let headSHA: String

    @State private var checkRuns: [CheckRun] = []
    @State private var statuses: [CommitStatus] = []
    @State private var loading = true
    @State private var loadedOnce = false
    @State private var errorMessage: String?

    private var counts: ChecksSummary.Counts {
        ChecksSummary.counts(checkRuns: checkRuns, statuses: statuses)
    }
    private var overall: ChecksSummary.Overall {
        ChecksSummary.overall(checkRuns: checkRuns, statuses: statuses)
    }

    var body: some View {
        Group {
            if loading && !loadedOnce {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在加载检查…").foregroundStyle(Theme.textSecondary)
                }
            } else if let errorMessage, counts.total == 0 {
                VStack(alignment: .leading, spacing: 8) {
                    Text(errorMessage)
                        .foregroundStyle(Theme.red)
                        .font(.subheadline)
                    Button("重新加载") { Task { await load() } }
                        .disabled(loading)
                }
            } else if counts.total == 0 {
                Text("这个提交还没有检查（没有 CI 或第三方检查报告状态）。")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                summaryRow
                ForEach(ChecksSummary.sortedCheckRuns(checkRuns)) { run in
                    CheckRunRow(run: run)
                }
                ForEach(ChecksSummary.sortedStatuses(statuses)) { status in
                    CommitStatusRow(status: status)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.red)
                        .font(.caption)
                }
                Button {
                    Task { await load() }
                } label: {
                    if loading {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在刷新检查…")
                        }
                    } else {
                        Label("刷新检查", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(loading)
            }
        }
        .task { await load() }
    }

    private var summaryRow: some View {
        HStack(spacing: 10) {
            Image(systemName: overallIcon)
                .foregroundStyle(overallColor)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(overallText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(countsText)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private var overallText: String {
        switch overall {
        case .none:
            return NSLocalizedString("没有检查", comment: "")
        case .failure:
            return NSLocalizedString("有检查失败", comment: "")
        case .pending:
            return NSLocalizedString("检查运行中", comment: "")
        case .success:
            return NSLocalizedString("全部检查通过", comment: "")
        }
    }

    private var overallIcon: String {
        switch overall {
        case .none: return "questionmark.circle.fill"
        case .failure: return "xmark.circle.fill"
        case .pending: return "clock.fill"
        case .success: return "checkmark.circle.fill"
        }
    }

    private var overallColor: Color {
        switch overall {
        case .none: return Theme.textSecondary
        case .failure: return Theme.red
        case .pending: return Theme.orange
        case .success: return Theme.green
        }
    }

    private var countsText: String {
        var parts: [String] = []
        if counts.passed > 0 {
            parts.append(String(format: NSLocalizedString(
                "%lld 通过", comment: ""), counts.passed))
        }
        if counts.failed > 0 {
            parts.append(String(format: NSLocalizedString(
                "%lld 失败", comment: ""), counts.failed))
        }
        if counts.pending > 0 {
            parts.append(String(format: NSLocalizedString(
                "%lld 运行中", comment: ""), counts.pending))
        }
        if counts.skipped > 0 {
            parts.append(String(format: NSLocalizedString(
                "%lld 跳过", comment: ""), counts.skipped))
        }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        loading = true
        defer {
            loading = false
            loadedOnce = true
        }
        do {
            async let fetchedRuns = GitHubAPI.shared.checkRuns(
                repo: repo, ref: headSHA)
            async let fetchedStatuses = GitHubAPI.shared.combinedStatus(
                repo: repo, ref: headSHA)
            checkRuns = try await fetchedRuns
            statuses = try await fetchedStatuses.statuses
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

private struct CheckRunRow: View {
    let run: CheckRun

    var body: some View {
        if let url = run.htmlUrl ?? run.detailsUrl {
            Link(destination: url) { content }
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.name)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                if let appName = run.app?.name, !appName.isEmpty {
                    Text(appName)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer()
            StatusBadge(text: LocalizedStringKey(run.stateText), color: color)
            if run.htmlUrl != nil || run.detailsUrl != nil {
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private var icon: String {
        if run.isFailure { return "xmark.circle.fill" }
        if run.isPending { return "clock.fill" }
        if run.isSuccess { return "checkmark.circle.fill" }
        if run.isCancelled { return "minus.circle.fill" }
        return "forward.circle.fill"
    }

    private var color: Color {
        if run.isFailure { return Theme.red }
        if run.isPending { return Theme.orange }
        if run.isSuccess { return Theme.green }
        return Theme.textSecondary
    }
}

private struct CommitStatusRow: View {
    let status: CommitStatus

    var body: some View {
        if let url = status.targetUrl {
            Link(destination: url) { content }
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.context)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                if let description = status.description, !description.isEmpty {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            StatusBadge(text: LocalizedStringKey(status.stateText), color: color)
            if status.targetUrl != nil {
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private var icon: String {
        if status.isFailure { return "xmark.circle.fill" }
        if status.isPending { return "clock.fill" }
        if status.isSuccess { return "checkmark.circle.fill" }
        return "questionmark.circle.fill"
    }

    private var color: Color {
        if status.isFailure { return Theme.red }
        if status.isPending { return Theme.orange }
        if status.isSuccess { return Theme.green }
        return Theme.textSecondary
    }
}

// MARK: - PR 行内评论线程（查看 / 回复 / 编辑 / 删除自己的）

struct ReviewThreadsView: View {
    let repo: Repository
    let number: Int
    let isLocked: Bool
    let currentLogin: String?
    var onChanged: () -> Void = {}

    @State private var comments: [ReviewComment] = []
    @State private var loading = true
    @State private var loadedOnce = false
    @State private var errorMessage: String?
    @State private var replyingToRootId: Int?
    @State private var replyDraft = ""
    @State private var sendingReply = false

    private var threads: [ReviewThread] { ReviewThreadLogic.group(comments) }

    var body: some View {
        Group {
            if loading && !loadedOnce {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在加载行内评论…").foregroundStyle(Theme.textSecondary)
                }
            } else if let errorMessage, comments.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(errorMessage)
                        .foregroundStyle(Theme.red)
                        .font(.subheadline)
                    Button("重新加载") { Task { await load() } }
                        .disabled(loading)
                }
            } else if threads.isEmpty {
                Text("还没有行内评论（挂在代码行上的审查意见会出现在这里）。")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(threads) { thread in
                    threadView(thread)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.red)
                        .font(.caption)
                }
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func threadView(_ thread: ReviewThread) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            threadHeader(thread.root)
            ForEach(thread.allComments) { comment in
                ReviewCommentRow(
                    comment: comment,
                    isReply: comment.id != thread.root.id,
                    isOwn: comment.user?.login != nil
                        && comment.user?.login == currentLogin,
                    repo: repo,
                    onEdit: { edited in
                        if let i = comments.firstIndex(
                            where: { $0.id == edited.id }) {
                            comments[i] = edited
                        }
                    },
                    onDelete: {
                        comments.removeAll { $0.id == comment.id }
                        onChanged()
                    })
            }
            if replyingToRootId == thread.root.id {
                replyComposer(thread)
            } else if isLocked {
                Text("讨论已锁定，回复需要对仓库有写权限。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if replyingToRootId != thread.root.id {
                Button {
                    replyingToRootId = thread.root.id
                    replyDraft = ""
                } label: {
                    Label("回复这条", systemImage: "arrowshape.turn.up.left")
                        .font(.caption.weight(.semibold))
                }
                .disabled(sendingReply)
            }
        }
        .padding(.vertical, 4)
    }

    private func threadHeader(_ root: ReviewComment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "text.bubble")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                Text(locationText(root))
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if root.isOutdated {
                    StatusBadge(text: "已过期", color: Theme.orange)
                }
                Spacer()
            }
            if let lastLine = root.hunkLastLine, !lastLine.isEmpty {
                Text(lastLine)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle(cornerRadius: 10)
            }
        }
    }

    private func locationText(_ root: ReviewComment) -> String {
        let path = root.path ?? NSLocalizedString("未知文件", comment: "")
        if let line = root.displayLine {
            if let start = root.startLine, start != line {
                return "\(path):\(start)-\(line)"
            }
            return "\(path):\(line)"
        }
        return path
    }

    private func replyComposer(_ thread: ReviewThread) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("回复这条行内评论…", text: $replyDraft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .cardStyle(cornerRadius: 14)
            HStack(spacing: 12) {
                Button("取消") {
                    replyingToRootId = nil
                    replyDraft = ""
                }
                .disabled(sendingReply)
                Spacer()
                Button {
                    Task { await sendReply(thread) }
                } label: {
                    if sendingReply {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在发送…")
                        }
                    } else {
                        Label("发送回复", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.green)
                .disabled(sendingReply || replyDraft
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func load() async {
        loading = true
        defer {
            loading = false
            loadedOnce = true
        }
        do {
            comments = try await GitHubAPI.shared.reviewComments(
                repo: repo, number: number)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func sendReply(_ thread: ReviewThread) async {
        let body = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !sendingReply else { return }
        sendingReply = true
        defer { sendingReply = false }
        do {
            let created = try await GitHubAPI.shared.replyReviewComment(
                repo: repo, number: number,
                inReplyTo: ReviewThreadLogic.replyTargetId(thread: thread),
                body: body)
            comments.append(created)
            replyDraft = ""
            replyingToRootId = nil
            errorMessage = nil
            onChanged()
        } catch {
            if error.isCancellationError { return }
            // 发送失败保留输入框和已打的文字，不能让人重打
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

private struct ReviewCommentRow: View {
    let comment: ReviewComment
    let isReply: Bool
    let isOwn: Bool
    let repo: Repository
    var onEdit: (ReviewComment) -> Void = { _ in }
    var onDelete: () -> Void = {}

    @State private var showEdit = false
    @State private var editDraft = ""
    @State private var saving = false
    @State private var showDeleteConfirm = false
    @State private var deleting = false
    @State private var errorMessage: String?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if isReply {
                Image(systemName: "arrow.turn.down.right")
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.top, 3)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    CachedAsyncImage(url: comment.user?.avatarUrl) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "person.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(width: 20, height: 20)
                    .clipShape(Circle())
                    Text(comment.user?.login
                         ?? NSLocalizedString("未知作者", comment: ""))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(comment.createdAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    if comment.updatedAt > comment.createdAt.addingTimeInterval(60) {
                        Text("已编辑")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    if isOwn {
                        Menu {
                            Button {
                                editDraft = comment.body
                                showEdit = true
                            } label: {
                                Label("编辑评论", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                showDeleteConfirm = true
                            } label: {
                                Label("删除评论", systemImage: "trash")
                            }
                        } label: {
                            if deleting {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "ellipsis")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .disabled(deleting)
                    }
                }
                MarkdownText(text: comment.body)
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(Theme.red)
                }
            }
        }
        .padding(.leading, isReply ? 14 : 0)
        .sheet(isPresented: $showEdit) {
            NavigationStack {
                VStack(spacing: 0) {
                    TextEditor(text: $editDraft)
                        .padding(12)
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 10)
                    }
                }
                .appBackground()
                .navigationTitle("编辑评论")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showEdit = false }
                            .disabled(saving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            Task { await saveEdit() }
                        } label: {
                            if saving { ProgressView().controlSize(.small) }
                            else { Text("保存") }
                        }
                        .disabled(saving || editDraft
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .isEmpty)
                    }
                }
                .interactiveDismissDisabled(saving)
            }
        }
        .confirmationDialog("删除这条评论？", isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("删除评论", role: .destructive) {
                Task { await deleteComment() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删掉后找不回来。")
        }
    }

    private func saveEdit() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let updated = try await GitHubAPI.shared.updateReviewComment(
                repo: repo, commentID: comment.id,
                body: editDraft.trimmingCharacters(in: .whitespacesAndNewlines))
            onEdit(updated)
            showEdit = false
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteComment() async {
        guard !deleting else { return }
        deleting = true
        defer { deleting = false }
        do {
            try await GitHubAPI.shared.deleteReviewComment(
                repo: repo, commentID: comment.id)
            onDelete()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
