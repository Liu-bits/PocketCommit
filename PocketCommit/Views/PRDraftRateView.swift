import SwiftUI

extension PullRequest {
    /// 草稿状态的本地副本更新（GraphQL 只回 isDraft）。
    /// nodeId 必须带上，否则转完一次就丢了、第二次转不了。
    func withDraft(_ draft: Bool) -> PullRequest {
        PullRequest(id: id, number: number, title: title, body: body,
                    state: state, draft: draft, user: user, head: head,
                    base: base, createdAt: createdAt, updatedAt: updatedAt,
                    htmlUrl: htmlUrl, labels: labels, assignees: assignees,
                    milestone: milestone, locked: locked,
                    activeLockReason: activeLockReason, nodeId: nodeId)
    }
}

// MARK: - PR 草稿转换 + 更新分支（嵌在 PR 详情「合并」段）

struct PRDraftUpdateSection: View {
    let repo: Repository
    let pullRequest: PullRequest
    var onDraftChanged: (Bool) -> Void = { _ in }

    @State private var togglingDraft = false
    @State private var updatingBranch = false
    @State private var showUpdateConfirm = false
    @State private var message: String?
    @State private var messageIsError = false

    private var isDraft: Bool { pullRequest.draft == true }
    private var busy: Bool { togglingDraft || updatingBranch }

    var body: some View {
        Group {
        if pullRequest.isOpen {
            Button {
                Task { await toggleDraft() }
            } label: {
                if togglingDraft {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(isDraft ? "正在标记为可评审…" : "正在转为草稿…")
                    }
                } else {
                    Label(LocalizedStringKey(
                        PRDraftLogic.toggleTitleKey(isDraft: isDraft)),
                          systemImage: isDraft
                              ? "checkmark.circle" : "pencil.circle")
                }
            }
            .disabled(busy || !PRDraftLogic.canToggleDraft(
                isOpen: pullRequest.isOpen, nodeID: pullRequest.nodeId))
            if pullRequest.nodeId == nil {
                Text("这个 PR 缺少节点标识，暂时不能在这里切换草稿状态，下拉刷新后重试。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else if isDraft {
                Text("草稿 PR 不会通知审查者、也不能合并；标记为可评审后审查者会收到通知。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Button {
                showUpdateConfirm = true
            } label: {
                if updatingBranch {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在更新分支…")
                    }
                } else {
                    Label("用目标分支更新此分支",
                          systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(busy || !PRDraftLogic.canUpdateBranch(
                isOpen: pullRequest.isOpen))
            Text("把目标分支的最新提交合并进这个 PR 的分支，落后较多或检查要求与最新代码一起跑时用。")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)

            if let message {
                Text(verbatim: message)
                    .font(.subheadline)
                    .foregroundStyle(messageIsError ? Theme.red : Theme.green)
            }
        }
        }
        // confirmationDialog 挂在段外层：PR 关闭时按钮不显示，
        // 对话框状态也不该残留触发
        .confirmationDialog("更新这个 PR 的分支？",
                            isPresented: $showUpdateConfirm,
                            titleVisibility: .visible) {
            Button("更新分支") { Task { await updateBranch() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会把目标分支的最新提交合并进 PR 分支并产生一个合并提交，检查会重新跑一遍。head 分支在 Fork 里且没允许维护者修改时会被拒绝，原因会原样显示。")
        }
    }

    private func toggleDraft() async {
        guard !busy, let nodeID = pullRequest.nodeId else { return }
        togglingDraft = true
        defer { togglingDraft = false }
        let target = !isDraft
        do {
            let result = try await GitHubAPI.shared.setPullRequestDraft(
                pullRequestNodeID: nodeID, draft: target)
            let newValue = result ?? target
            onDraftChanged(newValue)
            messageIsError = false
            message = NSLocalizedString(
                newValue ? "已转为草稿" : "已标记为可评审", comment: "")
        } catch {
            if error.isCancellationError { return }
            messageIsError = true
            message = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func updateBranch() async {
        guard !busy else { return }
        updatingBranch = true
        defer { updatingBranch = false }
        do {
            _ = try await GitHubAPI.shared.updatePullRequestBranch(
                repo: repo, number: pullRequest.number,
                expectedHeadSHA: pullRequest.head.sha)
            messageIsError = false
            message = NSLocalizedString(
                "更新已提交，GitHub 正在合并目标分支，稍后下拉刷新看新提交和检查。",
                comment: "")
        } catch {
            if error.isCancellationError { return }
            let text = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            if PRDraftLogic.isAlreadyUpToDate(message: text) {
                messageIsError = false
                message = NSLocalizedString(
                    "这个分支已经包含目标分支的最新提交，不用更新。",
                    comment: "")
            } else {
                messageIsError = true
                message = text
            }
        }
    }
}

// MARK: - API 配额页（设置入口）

struct RateLimitView: View {
    @State private var entries: [RateLimitEntry] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && entries.isEmpty {
                SkeletonListView(rows: 5)
            } else if let errorMessage, entries.isEmpty {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else {
                List {
                    if let tight = RateLimitLogic.mostConstrained(entries),
                       RateLimitLogic.level(tight.resource) != .ok {
                        Section {
                            Label {
                                Text(String(format: NSLocalizedString(
                                    "「%@」配额快用完了，剩余 %lld 次，%@ 重置。",
                                    comment: ""),
                                    displayName(tight.name),
                                    tight.resource.remaining,
                                    resetTimeText(tight.resource)))
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Theme.orange)
                            }
                            .font(.subheadline)
                        }
                    }
                    Section {
                        ForEach(entries) { entry in
                            entryRow(entry)
                        }
                    } header: {
                        Text("各接口配额")
                    } footer: {
                        Text("核心、搜索、代码搜索、GraphQL 是分开计数的，某一项用完只影响那类操作。查配额本身不消耗配额。GitHub 还有二级限流（短时间请求太密会被临时限制），这里看不到，触发时 App 会显示恢复时间。")
                    }
                    if let errorMessage {
                        Section {
                            Text(verbatim: errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(Theme.red)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .appBackground()
        .navigationTitle("API 配额")
        .task { await load() }
    }

    private func entryRow(_ entry: RateLimitEntry) -> some View {
        let resource = entry.resource
        let level = RateLimitLogic.level(resource)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(verbatim: displayName(entry.name))
                    .foregroundStyle(Theme.textPrimary)
                if entry.name != "core",
                   RateLimitLogic.displayNameKey(entry.name) != nil {
                    Text(verbatim: entry.name)
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                StatusBadge(text: LocalizedStringKey(levelTitleKey(level)),
                            color: levelColor(level))
            }
            ProgressView(
                value: RateLimitLogic.remainingFraction(resource))
                .tint(levelColor(level))
                .accessibilityLabel(Text(verbatim: displayName(entry.name)))
                .accessibilityValue(Text(verbatim: String(format:
                    NSLocalizedString("剩余 %lld / %lld 次", comment: ""),
                    resource.remaining, resource.limit)))
            HStack {
                Text(String(format: NSLocalizedString(
                    "剩余 %lld / %lld 次 · 已用 %lld 次", comment: ""),
                    resource.remaining, resource.limit, resource.usedCount))
                Spacer()
                Text(resetText(resource))
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
            .monospacedDigit()
        }
        .padding(.vertical, 2)
    }

    private func displayName(_ name: String) -> String {
        if let key = RateLimitLogic.displayNameKey(name) {
            return NSLocalizedString(key, comment: "")
        }
        return name
    }

    private func levelTitleKey(_ level: RateLimitLevel) -> String {
        switch level {
        case .ok: return "充足"
        case .low: return "偏低"
        case .critical: return "快用完"
        case .exhausted: return "已用完"
        }
    }

    private func levelColor(_ level: RateLimitLevel) -> Color {
        switch level {
        case .ok: return Theme.green
        case .low: return Theme.orange
        case .critical, .exhausted: return Theme.red
        }
    }

    private func resetTimeText(_ resource: RateLimitResource) -> String {
        resource.resetDate.formatted(date: .omitted, time: .shortened)
    }

    private func resetText(_ resource: RateLimitResource) -> String {
        let minutes = RateLimitLogic.minutesUntilReset(resource)
        if minutes <= 0 {
            return NSLocalizedString("已到重置时间，下拉刷新", comment: "")
        }
        return String(format: NSLocalizedString(
            "%@ 重置（约 %lld 分钟后）", comment: ""),
            resetTimeText(resource), minutes)
    }

    private func load() async {
        if entries.isEmpty { loading = true }
        defer { loading = false }
        do {
            let overview = try await GitHubAPI.shared.rateLimit()
            entries = RateLimitLogic.entries(overview)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
