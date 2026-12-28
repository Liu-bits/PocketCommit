import SwiftUI

/// Issues / Pull Requests：列表（开/关筛选）、详情、评论；PR 只读。
/// 类型由详情顶部主入口决定（Issues / PR 两个入口分别直达），页内不再重复放类型页签。
struct IssuesView: View {
    let repo: Repository

    @State private var kind: Int           // 0 = Issues，1 = Pull Requests

    init(repo: Repository, initialKind: Int = 0) {
        self.repo = repo
        _kind = State(initialValue: initialKind)
    }
    @State private var stateFilter = "open"
    @State private var issues: [Issue] = []
    @State private var pullRequests: [PullRequest] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var showCreateIssue = false
    @State private var showCreatePR = false
    @State private var issuePage = 1
    @State private var prPage = 1
    @State private var issueHasMore = false
    @State private var prHasMore = false
    @State private var loadingMore = false
    private let perPage = 50
    // 批量操作（切片51）：多选模式只作用当前类型已加载的条目
    @State private var selecting = false
    @State private var selectedNumbers: Set<Int> = []
    @State private var batchBusy = false
    @State private var batchProgress: String?
    @State private var batchNotice: String?
    @State private var confirmBatchAction: BatchStateAction?
    @State private var showAddLabel = false
    @State private var showRemoveLabel = false
    @State private var repoLabels: [IssueLabel] = []
    @State private var labelsLoading = false
    @State private var labelsError: String?

    var body: some View {
        VStack(spacing: 0) {
            stateChips

            if let batchNotice {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.green)
                        .decorativeAccessibility()
                    Text(batchNotice)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.green.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 16,
                                                 style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.green.opacity(0.35),
                                      lineWidth: 0.7)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            content

            if selecting { batchBar }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "完成" : "批量") {
                    selecting.toggle()
                    if !selecting { selectedNumbers = [] }
                }
                .disabled(batchBusy)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if kind == 0 { showCreateIssue = true } else { showCreatePR = true }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(kind == 0 ? "新建 Issue" : "新建 Pull Request")
                .disabled(selecting)
            }
        }
        .onChange(of: kind) { _, _ in selectedNumbers = [] }
        .onChange(of: stateFilter) { _, _ in selectedNumbers = [] }
        .confirmationDialog(
            confirmBatchAction == .close ? "批量关闭" : "批量重开",
            isPresented: Binding(
                get: { confirmBatchAction != nil },
                set: { if !$0 { confirmBatchAction = nil } }),
            titleVisibility: .visible
        ) {
            if let action = confirmBatchAction {
                Button(action == .close ? "关闭选中的" : "重开选中的",
                       role: action == .close ? .destructive : nil) {
                    confirmBatchAction = nil
                    Task { await runBatchState(action) }
                }
            }
            Button("取消", role: .cancel) { confirmBatchAction = nil }
        } message: {
            if let action = confirmBatchAction {
                Text(batchConfirmMessage(action))
            }
        }
        .sheet(isPresented: $showAddLabel) { addLabelSheet }
        .sheet(isPresented: $showRemoveLabel) { removeLabelSheet }
        .sheet(isPresented: $showCreateIssue) {
            CreateIssueView(repo: repo) { Task { await load() } }
        }
        .sheet(isPresented: $showCreatePR) {
            CreatePullRequestView(repo: repo) { Task { await load() } }
        }
        .refreshable { await load() }
        .task(id: stateFilter) { await load() }
    }

    /// 状态筛选胶囊：选中蓝填充白字，未选玻璃底（演示图同款）
    private var stateChips: some View {
        HStack(spacing: 8) {
            stateChip(title: "打开的", value: "open")
            stateChip(title: "已关闭", value: "closed")
            stateChip(title: "全部", value: "all")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("状态")
    }

    private func stateChip(title: LocalizedStringKey, value: String)
        -> some View {
        let selected = stateFilter == value
        return Button {
            stateFilter = value
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white
                                          : Theme.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(selected ? Theme.accent
                                     : Color.primary.opacity(0.08),
                            in: Capsule())
                .overlay {
                    if !selected {
                        Capsule().strokeBorder(
                            Color.primary.opacity(0.10), lineWidth: 0.7)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var content: some View {
        if loading && issues.isEmpty && pullRequests.isEmpty {
            SkeletonListView()
        } else if kind == 0 {
            if issues.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if issues.isEmpty {
                EmptyStateView(icon: "exclamationmark.circle",
                               title: "没有 Issue",
                               message: "这个仓库在当前筛选下没有 Issue。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                                .cardRow()
                        }
                    }
                    ForEach(issues) { issue in
                        if selecting {
                            Button {
                                selectedNumbers = BatchIssueLogic.toggled(
                                    selectedNumbers, number: issue.number)
                            } label: {
                                HStack(spacing: 10) {
                                    selectionMark(issue.number)
                                    IssueRow(issue: issue)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(batchBusy)
                            .cardRow()
                        } else {
                            NavigationLink {
                                IssueDetailView(repo: repo, issue: issue) {
                                    Task { await load() }
                                }
                            } label: {
                                IssueRow(issue: issue)
                            }
                            .cardRow()
                        }
                    }
                    if issueHasMore { loadMoreRow }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        } else {
            if pullRequests.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if pullRequests.isEmpty {
                EmptyStateView(icon: "arrow.triangle.pull",
                               title: "没有 Pull Request",
                               message: "这个仓库在当前筛选下没有 Pull Request。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                                .cardRow()
                        }
                    }
                    ForEach(pullRequests) { pr in
                        if selecting {
                            Button {
                                selectedNumbers = BatchIssueLogic.toggled(
                                    selectedNumbers, number: pr.number)
                            } label: {
                                HStack(spacing: 10) {
                                    selectionMark(pr.number)
                                    PullRequestRow(pullRequest: pr)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(batchBusy)
                            .cardRow()
                        } else {
                            NavigationLink {
                                PullRequestDetailView(repo: repo, pullRequest: pr) {
                                    Task { await load() }
                                }
                            } label: {
                                PullRequestRow(pullRequest: pr)
                            }
                            .cardRow()
                        }
                    }
                    if prHasMore { loadMoreRow }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    // MARK: - 批量操作

    private func selectionMark(_ number: Int) -> some View {
        Image(systemName: selectedNumbers.contains(number)
              ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(selectedNumbers.contains(number)
                             ? Theme.accent : Theme.textSecondary)
            .accessibilityLabel(selectedNumbers.contains(number) ? "已选中" : "未选中")
    }

    private var currentTargets: [BatchTarget] {
        if kind == 0 {
            return issues.map {
                BatchTarget(number: $0.number, isOpen: $0.isOpen,
                            labelNames: $0.labels.map(\.name))
            }
        }
        return pullRequests.map {
            BatchTarget(number: $0.number, isOpen: $0.isOpen,
                        labelNames: ($0.labels ?? []).map(\.name))
        }
    }

    private var batchBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text("已选 \(selectedNumbers.count) 个")
                    .font(.subheadline.weight(.semibold))
                if let batchProgress {
                    Text(batchProgress)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("全选已加载") {
                    selectedNumbers = BatchIssueLogic.selectAllLoaded(
                        currentTargets.map(\.number))
                }
                .disabled(batchBusy || currentTargets.isEmpty)
                Button("清空选择") { selectedNumbers = [] }
                    .disabled(batchBusy || selectedNumbers.isEmpty)
            }
            .font(.subheadline)
            HStack(spacing: 8) {
                Button {
                    confirmBatchAction = .close
                } label: {
                    Label("批量关闭", systemImage: "checkmark.circle")
                }
                Button {
                    confirmBatchAction = .reopen
                } label: {
                    Label("批量重开", systemImage: "arrow.uturn.backward.circle")
                }
                Button {
                    showAddLabel = true
                    Task { await loadRepoLabels() }
                } label: {
                    Label("加标签", systemImage: "tag")
                }
                Button {
                    showRemoveLabel = true
                } label: {
                    Label("移除标签", systemImage: "tag.slash")
                }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .disabled(batchBusy || selectedNumbers.isEmpty)
            Text("批量只作用已加载并选中的条目，逐条调用 GitHub 接口；已是目标状态或已有/没有该标签的会跳过。")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16,
                                                    style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func batchConfirmMessage(_ action: BatchStateAction) -> String {
        let plan = BatchIssueLogic.statePlan(
            targets: currentTargets, selected: selectedNumbers, action: action)
        let skipped = BatchIssueLogic.stateSkippedCount(
            targets: currentTargets, selected: selectedNumbers, action: action)
        var text = String(
            format: NSLocalizedString(
                "将逐条%@ %lld 个，跳过已是该状态的 %lld 个。",
                comment: ""),
            NSLocalizedString(action == .close ? "关闭" : "重开", comment: ""),
            plan.count, skipped)
        if kind == 1, action == .reopen {
            text += NSLocalizedString(
                "已合并的 PR 不能重开，会逐条报错保留选中。", comment: "")
        }
        return text
    }

    private var addLabelSheet: some View {
        NavigationStack {
            Group {
                if labelsLoading {
                    ProgressView()
                } else if let labelsError {
                    ErrorRetryView(message: labelsError) {
                        Task { await loadRepoLabels() }
                    }
                } else if repoLabels.isEmpty {
                    EmptyStateView(icon: "tag", title: "这个仓库还没有标签",
                                   message: "先到仓库设置的标签管理里新建标签。")
                } else {
                    List(repoLabels) { label in
                        Button {
                            showAddLabel = false
                            Task { await runBatchLabel(label.name, adding: true) }
                        } label: {
                            HStack {
                                LabelChip(label: label)
                                Spacer()
                                Text("加到 \(BatchIssueLogic.addLabelPlan(targets: currentTargets, selected: selectedNumbers, label: label.name).count) 个")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .disabled(batchBusy)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("批量加标签")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAddLabel = false }
                }
            }
            .interactiveDismissDisabled(batchBusy)
        }
    }

    private var removeLabelSheet: some View {
        let present = BatchIssueLogic.labelsPresent(
            targets: currentTargets, selected: selectedNumbers)
        return NavigationStack {
            Group {
                if present.isEmpty {
                    EmptyStateView(icon: "tag.slash", title: "选中的条目没有标签",
                                   message: "没有可移除的标签。")
                } else {
                    List(present, id: \.self) { name in
                        Button(role: .destructive) {
                            showRemoveLabel = false
                            Task { await runBatchLabel(name, adding: false) }
                        } label: {
                            HStack {
                                Text(name)
                                Spacer()
                                Text("从 \(BatchIssueLogic.removeLabelPlan(targets: currentTargets, selected: selectedNumbers, label: name).count) 个移除")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .disabled(batchBusy)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("批量移除标签")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showRemoveLabel = false }
                }
            }
            .interactiveDismissDisabled(batchBusy)
        }
    }

    private func loadRepoLabels() async {
        labelsLoading = true
        defer { labelsLoading = false }
        do {
            repoLabels = try await GitHubAPI.shared.labels(repo: repo)
            labelsError = nil
        } catch {
            if error.isCancellationError { return }
            labelsError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 逐条执行一批编号，收集成功/失败；进度实时显示，失败保留选中。
    private func runBatch(numbers: [Int], skipped: Int,
                          operation: (Int) async throws -> Void) async -> BatchOutcome {
        var outcome = BatchOutcome(skipped: skipped)
        for (index, number) in numbers.enumerated() {
            batchProgress = "\(index + 1)/\(numbers.count)"
            do {
                try await operation(number)
                outcome.succeeded.append(number)
            } catch {
                if error.isCancellationError { break }
                outcome.failures.append((
                    number: number,
                    message: (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription))
            }
        }
        batchProgress = nil
        return outcome
    }

    private func finishBatch(_ outcome: BatchOutcome, verb: String) async {
        if outcome.failures.isEmpty {
            batchNotice = String(
                format: NSLocalizedString("已%@ %lld 个，跳过 %lld 个",
                                          comment: ""),
                verb, outcome.succeeded.count, outcome.skipped)
            selectedNumbers = []
            errorMessage = nil
        } else {
            let detail = outcome.failures
                .map { "#\($0.number)：\($0.message)" }
                .joined(separator: "；")
            errorMessage = String(
                format: NSLocalizedString(
                    "成功 %lld 个，失败 %lld 个（已保留选中可重试）：%@",
                    comment: ""),
                outcome.succeeded.count, outcome.failures.count, detail)
            selectedNumbers = outcome.remainingSelection
        }
        await load()
    }

    private func runBatchState(_ action: BatchStateAction) async {
        guard !batchBusy else { return }
        let plan = BatchIssueLogic.statePlan(
            targets: currentTargets, selected: selectedNumbers, action: action)
        let skipped = BatchIssueLogic.stateSkippedCount(
            targets: currentTargets, selected: selectedNumbers, action: action)
        guard !plan.isEmpty else {
            batchNotice = NSLocalizedString("选中的都已是该状态，无需操作", comment: "")
            return
        }
        batchBusy = true
        defer { batchBusy = false }
        let isPR = kind == 1
        let outcome = await runBatch(numbers: plan, skipped: skipped) { number in
            if isPR {
                try await GitHubAPI.shared.setPullRequestState(
                    repo: repo, number: number, state: action.targetState)
            } else {
                try await GitHubAPI.shared.setIssueState(
                    repo: repo, number: number, state: action.targetState)
            }
        }
        await finishBatch(
            outcome,
            verb: NSLocalizedString(action == .close ? "关闭" : "重开",
                                    comment: ""))
    }

    private func runBatchLabel(_ label: String, adding: Bool) async {
        guard !batchBusy else { return }
        let plan = adding
            ? BatchIssueLogic.addLabelPlan(
                targets: currentTargets, selected: selectedNumbers, label: label)
            : BatchIssueLogic.removeLabelPlan(
                targets: currentTargets, selected: selectedNumbers, label: label)
        let skipped = selectedNumbers.count - plan.count
        guard !plan.isEmpty else {
            batchNotice = adding
                ? NSLocalizedString("选中的都已有这个标签，无需操作", comment: "")
                : NSLocalizedString("选中的都没有这个标签，无需操作", comment: "")
            return
        }
        batchBusy = true
        defer { batchBusy = false }
        let outcome = await runBatch(numbers: plan, skipped: skipped) { number in
            if adding {
                try await GitHubAPI.shared.addLabels(
                    repo: repo, number: number, labels: [label])
            } else {
                try await GitHubAPI.shared.removeLabel(
                    repo: repo, number: number, label: label)
            }
        }
        await finishBatch(
            outcome,
            verb: adding
                ? NSLocalizedString("加标签", comment: "")
                : NSLocalizedString("移除标签", comment: ""))
    }

    private var loadMoreRow: some View {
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

    private func load() async {
        loading = true
        defer { loading = false }
        let requestedState = stateFilter
        do {
            async let fetchedIssues = GitHubAPI.shared.issues(
                repo: repo, state: requestedState, page: 1, perPage: perPage)
            async let fetchedPRs = GitHubAPI.shared.pullRequests(
                repo: repo, state: requestedState, page: 1, perPage: perPage)
            let allIssues = try await fetchedIssues
            guard requestedState == stateFilter else { return }
            issues = allIssues.filter { !$0.isPullRequest }
            issuePage = 1
            // issues 接口混入 PR，按原始条数判断还有没有下一页
            issueHasMore = PaginationLogic.hasMore(
                receivedCount: allIssues.count, perPage: perPage)
            let prs = try await fetchedPRs
            guard requestedState == stateFilter else { return }
            pullRequests = prs
            prPage = 1
            prHasMore = PaginationLogic.hasMore(
                receivedCount: prs.count, perPage: perPage)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !loadingMore else { return }
        let requestedKind = kind
        let requestedState = stateFilter
        loadingMore = true
        defer { loadingMore = false }
        do {
            if requestedKind == 0 {
                guard issueHasMore else { return }
                let items = try await GitHubAPI.shared.issues(
                    repo: repo, state: requestedState,
                    page: issuePage + 1, perPage: perPage)
                guard requestedState == stateFilter, kind == 0 else { return }
                issuePage += 1
                issueHasMore = PaginationLogic.hasMore(
                    receivedCount: items.count, perPage: perPage)
                issues = PaginationLogic.merged(
                    issues, items.filter { !$0.isPullRequest }) { $0.id }
            } else {
                guard prHasMore else { return }
                let items = try await GitHubAPI.shared.pullRequests(
                    repo: repo, state: requestedState,
                    page: prPage + 1, perPage: perPage)
                guard requestedState == stateFilter, kind == 1 else { return }
                prPage += 1
                prHasMore = PaginationLogic.hasMore(
                    receivedCount: items.count, perPage: perPage)
                pullRequests = PaginationLogic.merged(
                    pullRequests, items) { $0.id }
            }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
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
            .background(color.opacity(0.18), in: Capsule())
            .overlay {
                Capsule().strokeBorder(color.opacity(0.40), lineWidth: 0.7)
            }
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
            // 状态色：打开绿、已关闭紫（GitHub 同口径）
            Image(systemName: issue.isOpen
                  ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.body)
                .foregroundStyle(issue.isOpen ? Theme.green : Color.purple)
                .frame(width: 38, height: 38)
                .background((issue.isOpen ? Theme.green : Color.purple)
                                .opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 11,
                                                 style: .continuous))
                .decorativeAccessibility()
            VStack(alignment: .leading, spacing: 5) {
                Text(issue.title)
                    .font(.subheadline.weight(.semibold))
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
                    StatusBadge(text: issue.isOpen ? "打开的" : "已关闭",
                                color: issue.isOpen ? Theme.green
                                                    : Color.purple)
                    Text("#\(issue.number)")
                    if let login = issue.user?.login {
                        Text("·")
                        Text(login)
                            .lineLimit(1)
                    }
                    Text("·")
                    Text(issue.updatedAt, style: .relative)
                    if issue.isLocked {
                        Text("·")
                        Label("已锁定", systemImage: "lock.fill")
                            .foregroundStyle(Theme.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            if issue.comments > 0 {
                Label("\(issue.comments)", systemImage: "bubble.left")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

struct PullRequestRow: View {
    let pullRequest: PullRequest

    /// 状态色：打开绿、草稿橙、已关闭红
    /// （列表模型没有 merged 字段，已合并与已关闭同为 closed，不猜）
    private var stateColor: Color {
        if pullRequest.draft == true { return Theme.orange }
        return pullRequest.isOpen ? Theme.green : Theme.red
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.pull")
                .font(.body)
                .foregroundStyle(stateColor)
                .frame(width: 38, height: 38)
                .background(stateColor.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 11,
                                                 style: .continuous))
                .decorativeAccessibility()
            VStack(alignment: .leading, spacing: 5) {
                Text(pullRequest.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                if let labels = pullRequest.labels, !labels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(labels) { LabelChip(label: $0) }
                        }
                    }
                }
                HStack(spacing: 6) {
                    StatusBadge(
                        text: pullRequest.draft == true ? "草稿"
                            : (pullRequest.isOpen ? "打开的" : "已关闭"),
                        color: stateColor)
                    Text("#\(pullRequest.number)")
                    if let login = pullRequest.user?.login {
                        Text("·")
                        Text(login)
                            .lineLimit(1)
                    }
                    Text("·")
                    Text(pullRequest.updatedAt, style: .relative)
                    if pullRequest.isLocked {
                        Text("·")
                        Label("已锁定", systemImage: "lock.fill")
                            .foregroundStyle(Theme.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 6) {
                    Text(verbatim: pullRequest.head.ref)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.accent.opacity(0.14),
                                    in: Capsule())
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .decorativeAccessibility()
                    Text(verbatim: pullRequest.base.ref)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.08),
                                    in: Capsule())
                }
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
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
    @State private var showMetaEdit = false
    @State private var showLockManage = false
    @EnvironmentObject var auth: AuthService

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
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.textPrimary)
                        HStack(spacing: 8) {
                            StatusBadge(text: issue.isOpen ? "打开的" : "已关闭",
                                        color: issue.isOpen ? Theme.green : Color.purple)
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
                        IssueMetaSummary(assignees: issue.assignees ?? [],
                                         milestone: issue.milestone)
                        if issue.isLocked {
                            LockBannerView(reasonText: issue.lockReasonText)
                        }
                        if let body = issue.body, !body.isEmpty {
                            MarkdownText(text: body)
                        } else {
                            Text("（没有正文）")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        ReactionsBar(repo: repo,
                                     target: .issue(number: issue.number))
                    }
                    .cardRow()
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
                            CommentRow(comment: comment,
                                       isOwn: comment.user?.login == auth.user?.login,
                                       onEdit: { edited in
                                           if let i = comments.firstIndex(
                                               where: { $0.id == edited.id }) {
                                               comments[i] = edited
                                           }
                                       },
                                       onDelete: {
                                           comments.removeAll { $0.id == comment.id }
                                           onChanged()
                                       },
                                       repo: repo)
                            .cardRow()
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
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showMetaEdit = true
                } label: {
                    Image(systemName: "tag")
                }
                .iconButtonAccessibility("编辑标签、指派人与里程碑")
                Button(issue.isOpen ? "关闭 Issue" : "重开 Issue") {
                    Task { await toggleState() }
                }
                .disabled(togglingState)
                Menu {
                    Button {
                        showLockManage = true
                    } label: {
                        Label(issue.isLocked ? "解锁讨论" : "锁定讨论",
                              systemImage: issue.isLocked ? "lock.open" : "lock")
                    }
                    Button {
                        showLockManage = true
                    } label: {
                        Label("置顶说明", systemImage: "pin")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .iconButtonAccessibility("更多操作")
            }
        }
        .sheet(isPresented: $showLockManage) {
            LockManageSheet(
                repo: repo, number: issue.number,
                isLocked: issue.isLocked,
                reasonText: issue.lockReasonText,
                htmlUrl: issue.htmlUrl) { locked, reason in
                issue = issue.withLocked(locked, reason: reason)
                onChanged()
            }
        }
        .sheet(isPresented: $showMetaEdit) {
            IssueMetaEditView(
                repo: repo, number: issue.number,
                currentLabels: issue.labels.map(\.name),
                currentAssignees: (issue.assignees ?? []).map(\.login),
                currentMilestone: issue.milestone?.number) { updated in
                issue = updated
                onChanged()
            }
        }
        .task { await loadComments() }
    }

    private var commentComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if issue.isLocked {
                Label("讨论已锁定，只有对仓库有写权限的人能评论。",
                      systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.orange)
            }
            MarkdownComposerBar(repo: repo, text: $draft)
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
            .tint(Theme.accent)
            .iconButtonAccessibility("发送评论")
            .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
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
            if error.isCancellationError { return }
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
            if error.isCancellationError { return }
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
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct CommentRow: View {
    let comment: IssueComment
    var isOwn = false
    var onEdit: (IssueComment) -> Void = { _ in }
    var onDelete: () -> Void = {}
    var repo: Repository?

    @State private var showEdit = false
    @State private var editDraft = ""
    @State private var saving = false
    @State private var showDeleteConfirm = false
    @State private var deleting = false
    @State private var errorMessage: String?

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
                if comment.updatedAt > comment.createdAt.addingTimeInterval(60) {
                    Text("已编辑")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if isOwn, repo != nil {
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
                    .iconButtonAccessibility("评论操作")
                    .disabled(deleting)
                }
            }
            MarkdownText(text: comment.body)
            if let repo {
                ReactionsBar(repo: repo,
                             target: .issueComment(commentID: comment.id))
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(Theme.red)
            }
        }
        .padding(.vertical, 4)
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
        guard let repo, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let updated = try await GitHubAPI.shared.updateIssueComment(
                repo: repo, commentID: comment.id,
                body: editDraft.trimmingCharacters(in: .whitespacesAndNewlines))
            onEdit(updated)
            showEdit = false
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            // 保存失败保留编辑页和已改文字，不能关掉让人重打
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteComment() async {
        guard let repo, !deleting else { return }
        deleting = true
        defer { deleting = false }
        do {
            try await GitHubAPI.shared.deleteIssueComment(
                repo: repo, commentID: comment.id)
            onDelete()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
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
    @State private var showMetaEdit = false
    @State private var showLockManage = false
    @State private var lineCommentTarget: PRLineCommentTarget?
    @State private var commentDraft = ""
    @State private var sendingComment = false
    @State private var metaLabels: [IssueLabel]
    @State private var metaAssignees: [GitHubUser]
    @State private var metaMilestone: Milestone?
    @EnvironmentObject var auth: AuthService

    init(repo: Repository, pullRequest: PullRequest,
         onChanged: @escaping () -> Void = {}) {
        self.repo = repo
        _pullRequest = State(initialValue: pullRequest)
        _metaLabels = State(initialValue: pullRequest.labels ?? [])
        _metaAssignees = State(initialValue: pullRequest.assignees ?? [])
        _metaMilestone = State(initialValue: pullRequest.milestone)
        self.onChanged = onChanged
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(pullRequest.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 8) {
                        StatusBadge(text: pullRequest.isOpen ? "打开的" : "已关闭",
                                    color: pullRequest.isOpen ? Theme.green : Theme.red)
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
                    if !metaLabels.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(metaLabels) { LabelChip(label: $0) }
                            }
                        }
                    }
                    IssueMetaSummary(assignees: metaAssignees,
                                     milestone: metaMilestone)
                    if pullRequest.isLocked {
                        LockBannerView(reasonText: pullRequest.lockReasonText)
                    }
                    if let body = pullRequest.body, !body.isEmpty {
                        MarkdownText(text: body)
                    } else {
                        Text("（没有正文）")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ReactionsBar(repo: repo,
                                 target: .issue(number: pullRequest.number))
                }
                .cardRow()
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

            Section("检查") {
                PRChecksView(repo: repo, headSHA: pullRequest.head.sha)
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
                    .iconButtonAccessibility("发送评论")
                    .disabled(merging || pullRequest.draft == true)
                    if pullRequest.draft == true {
                        Text("草稿 PR 不能合并，先在下面标记为可评审。")
                            .font(.caption)
                            .foregroundStyle(Theme.orange)
                    }
                } else {
                    Text("这个 PR 已经关闭或合并了。")
                        .foregroundStyle(Theme.textSecondary)
                }
                AutoMergeSection(repo: repo, pullRequest: pullRequest,
                                 mergeMethod: mergeMethod)
                PRDraftUpdateSection(repo: repo, pullRequest: pullRequest) { draft in
                    pullRequest = pullRequest.withDraft(draft)
                    onChanged()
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

            Section("请求审查") {
                ReviewRequestSection(repo: repo, number: pullRequest.number,
                                     authorLogin: pullRequest.user?.login,
                                     isOpen: pullRequest.isOpen)
            }

            Section("行内评论") {
                ReviewThreadsView(
                    repo: repo, number: pullRequest.number,
                    isLocked: pullRequest.isLocked,
                    currentLogin: auth.user?.login,
                    onChanged: onChanged)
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
                        CommitFileRow(file: file, onCommentLine: pullRequest.isOpen ? { line in
                            lineCommentTarget = PRLineCommentTarget(
                                path: file.filename, line: line)
                        } : nil)
                    }
                    if pullRequest.isOpen {
                        Text("展开 diff 后，点每行尾的评论按钮可以在这一行新建行内评论。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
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
                        CommentRow(comment: comment,
                                   isOwn: comment.user?.login == auth.user?.login,
                                   onEdit: { edited in
                                       if let i = comments.firstIndex(
                                           where: { $0.id == edited.id }) {
                                           comments[i] = edited
                                       }
                                   },
                                   onDelete: {
                                       comments.removeAll { $0.id == comment.id }
                                       onChanged()
                                   },
                                   repo: repo)
                    }
                }
                if pullRequest.isLocked {
                    Label("讨论已锁定，只有对仓库有写权限的人能评论。",
                          systemImage: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.orange)
                }
                MarkdownComposerBar(repo: repo, text: $commentDraft)
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("写一条评论…", text: $commentDraft, axis: .vertical)
                        .lineLimit(1...5)
                    Button {
                        Task { await sendComment() }
                    } label: {
                        if sendingComment {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "paperplane.fill")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.green)
                    .iconButtonAccessibility("发送评论")
                    .disabled(sendingComment
                              || commentDraft.trimmingCharacters(
                                  in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("#\(pullRequest.number)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showMetaEdit = true
                } label: {
                    Image(systemName: "tag")
                }
                .iconButtonAccessibility("编辑标签、指派人与里程碑")
                Menu {
                    Button {
                        showLockManage = true
                    } label: {
                        Label(pullRequest.isLocked ? "解锁讨论" : "锁定讨论",
                              systemImage: pullRequest.isLocked
                                  ? "lock.open" : "lock")
                    }
                    Button {
                        showLockManage = true
                    } label: {
                        Label("置顶说明", systemImage: "pin")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .iconButtonAccessibility("更多操作")
            }
        }
        .sheet(isPresented: $showLockManage) {
            LockManageSheet(
                repo: repo, number: pullRequest.number,
                isLocked: pullRequest.isLocked,
                reasonText: pullRequest.lockReasonText,
                htmlUrl: pullRequest.htmlUrl) { locked, reason in
                pullRequest = pullRequest.withLocked(locked, reason: reason)
                onChanged()
            }
        }
        .sheet(item: $lineCommentTarget) { target in
            PRLineCommentComposer(
                repo: repo, number: pullRequest.number,
                headSHA: pullRequest.head.sha,
                path: target.path, line: target.line) {
                onChanged()
            }
        }
        .sheet(isPresented: $showMetaEdit) {
            IssueMetaEditView(
                repo: repo, number: pullRequest.number,
                currentLabels: metaLabels.map(\.name),
                currentAssignees: metaAssignees.map(\.login),
                currentMilestone: metaMilestone?.number) { updated in
                metaLabels = updated.labels
                metaAssignees = updated.assignees ?? []
                metaMilestone = updated.milestone
                onChanged()
            }
        }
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
            if error.isCancellationError { return }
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
            if error.isCancellationError { return }
            reviewError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func sendComment() async {
        let body = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !sendingComment else { return }
        sendingComment = true
        defer { sendingComment = false }
        do {
            let created = try await GitHubAPI.shared.addIssueComment(
                repo: repo, number: pullRequest.number, body: body)
            comments.append(created)
            commentDraft = ""
            errorMessage = nil
            onChanged()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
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
            if error.isCancellationError { return }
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
                // 刷新 PR 状态（state 变 closed），直接拉单个 PR，
                // 别拉前 50 个列表再找（找不到还会丢标签等字段）
                if let updated = try? await GitHubAPI.shared.pullRequest(
                    repo: repo, number: pullRequest.number) {
                    pullRequest = updated
                } else {
                    pullRequest = PullRequest(
                        id: pullRequest.id, number: pullRequest.number,
                        title: pullRequest.title, body: pullRequest.body,
                        state: "closed", draft: pullRequest.draft,
                        user: pullRequest.user, head: pullRequest.head,
                        base: pullRequest.base, createdAt: pullRequest.createdAt,
                        updatedAt: Date(), htmlUrl: pullRequest.htmlUrl,
                        labels: pullRequest.labels, assignees: pullRequest.assignees,
                        milestone: pullRequest.milestone,
                        locked: pullRequest.locked,
                        activeLockReason: pullRequest.activeLockReason)
                }
                onChanged()
            } else {
                errorMessage = result.message
            }
        } catch {
            if error.isCancellationError { return }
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
                CachedAsyncImage(url: review.user?.avatarUrl) { image in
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

/// 演示图列表卡行：白 8% 玻璃感底 + 高光描边，圆角 16。
/// 用 listRowBackground，系统 chevron / 左滑留在卡面内。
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
