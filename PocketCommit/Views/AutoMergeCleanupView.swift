import SwiftUI

// MARK: - PR 自动合并段（嵌 PR 详情合并段下方）

/// 查看/开启/取消自动合并。REST 没有这个接口，走 GraphQL
/// autoMergeRequest + enable/disablePullRequestAutoMerge。
/// 仓库没允许自动合并时如实说明去网页设置，不做假开关。
struct AutoMergeSection: View {
    let repo: Repository
    let pullRequest: PullRequest
    let mergeMethod: String

    @State private var request: AutoMergeRequest?
    @State private var repoAllows: Bool?
    @State private var deleteOnMerge: Bool?
    @State private var loading = true
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var notice: String?

    var body: some View {
        Group {
            if loading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在查自动合并状态…")
                        .foregroundStyle(Theme.textSecondary)
                }
            } else if let request {
                VStack(alignment: .leading, spacing: 6) {
                    Label("已开启自动合并", systemImage: "bolt.fill")
                        .foregroundStyle(Theme.green)
                        .font(.subheadline.weight(.semibold))
                    Text("必需检查和审查都通过后，GitHub 会自动合并这个 PR。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                    if let method = AutoMergeLogic.methodLabel(request.mergeMethod) {
                        Text(String(format: NSLocalizedString(
                            "合并方式：%@", comment: ""),
                            NSLocalizedString(method, comment: "")))
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    if let login = request.enabledBy?.login {
                        Text(String(format: NSLocalizedString(
                            "由 %@ 开启", comment: ""), login))
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    if let headline = request.commitHeadline, !headline.isEmpty {
                        Text(String(format: NSLocalizedString(
                            "合并提交标题：%@", comment: ""), headline))
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
                Button(role: .destructive) {
                    Task { await disable() }
                } label: {
                    if busy {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在取消…")
                        }
                    } else {
                        Label("取消自动合并", systemImage: "bolt.slash")
                    }
                }
                .disabled(busy)
            } else if repoAllows == false {
                VStack(alignment: .leading, spacing: 6) {
                    Label("这个仓库没允许自动合并", systemImage: "bolt.slash")
                        .foregroundStyle(Theme.orange)
                        .font(.subheadline.weight(.semibold))
                    Text("仓库管理员要在 GitHub 网页 Settings → General → Pull Requests 里勾选 Allow auto-merge，之后这里才能开启。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            } else if pullRequest.isOpen {
                VStack(alignment: .leading, spacing: 6) {
                    Text("自动合并还没开启。开启后，必需检查和审查都通过时 GitHub 会自动合并，不用守着点。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                    if pullRequest.draft == true {
                        Text("草稿 PR 不能开启自动合并，先标记为可评审。")
                            .font(.caption).foregroundStyle(Theme.orange)
                    }
                }
                Button {
                    Task { await enable() }
                } label: {
                    if busy {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在开启…")
                        }
                    } else {
                        Label("开启自动合并", systemImage: "bolt")
                    }
                }
                .buttonStyle(.glass)
                .disabled(busy || !AutoMergeLogic.canEnable(
                    isOpen: pullRequest.isOpen,
                    isDraft: pullRequest.draft == true,
                    repoAllowsAutoMerge: repoAllows,
                    alreadyEnabled: false))
            } else {
                Text("这个 PR 已经关闭或合并了，自动合并设置不再适用。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            if let deleteOnMerge {
                Text(deleteOnMerge
                     ? "仓库设置：合并后自动删除源分支已开启。"
                     : "仓库设置：合并后自动删除源分支未开启，合并完可在分支菜单里清理已合并分支。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            if let notice {
                Text(notice).font(.caption).foregroundStyle(Theme.green)
            }
            if let errorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(errorMessage).font(.caption).foregroundStyle(Theme.red)
                    Button("重试") { Task { await load() } }
                        .buttonStyle(.glass).controlSize(.small)
                        .disabled(busy)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        // 两边独立拉：一边失败不挡另一边
        async let requestTask = GitHubAPI.shared.autoMergeRequest(
            repo: repo, number: pullRequest.number)
        async let detailTask = GitHubAPI.shared.repositoryDetail(repo: repo)
        do {
            request = try await requestTask
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        if let detail = try? await detailTask {
            repoAllows = detail.allowAutoMerge
            deleteOnMerge = detail.deleteBranchOnMerge
        }
    }

    private func enable() async {
        guard !busy else { return }
        guard let nodeID = pullRequest.nodeId, !nodeID.isEmpty else {
            errorMessage = NSLocalizedString(
                "拿不到这个 PR 的节点 id，刷新详情后再试。", comment: "")
            return
        }
        busy = true
        defer { busy = false }
        do {
            request = try await GitHubAPI.shared.enableAutoMerge(
                pullRequestNodeID: nodeID, uiMethod: mergeMethod,
                expectedHeadOID: pullRequest.head.sha)
            if request == nil { await load() }
            notice = NSLocalizedString("自动合并已开启", comment: "")
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func disable() async {
        guard !busy else { return }
        guard let nodeID = pullRequest.nodeId, !nodeID.isEmpty else {
            errorMessage = NSLocalizedString(
                "拿不到这个 PR 的节点 id，刷新详情后再试。", comment: "")
            return
        }
        busy = true
        defer { busy = false }
        do {
            try await GitHubAPI.shared.disableAutoMerge(
                pullRequestNodeID: nodeID)
            request = nil
            notice = NSLocalizedString("自动合并已取消", comment: "")
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 已合并分支清理

/// 列出已完全并入默认分支的分支，多选批量删除。
/// 口径如实：compare 默认分支...目标分支，独有提交为 0 才算已合并；
/// squash/rebase 合并的分支不在默认分支历史里，会显示未合并，
/// 不会被误列进可删清单。受保护分支展示但不可选。
struct BranchCleanupView: View {
    let repo: Repository
    let currentBranch: String

    @State private var items: [BranchCleanupItem] = []
    @State private var selected: Set<String> = []
    @State private var loading = true
    @State private var checking = false
    @State private var deleting = false
    @State private var checkedCount = 0
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var showDeleteConfirm = false

    /// compare 逐个分支发请求，候选太多时只查前这么多并明说。
    private let checkLimit = 50

    private var deletable: [BranchCleanupItem] { items.filter(\.isDeletable) }

    var body: some View {
        Group {
            if loading && items.isEmpty {
                SkeletonListView(rows: 5)
            } else if items.isEmpty {
                EmptyStateView(
                    icon: "arrow.triangle.branch",
                    title: "没有可清理的分支",
                    message: "除了默认分支和当前分支，这个仓库没有其他分支。")
            } else {
                List {
                    Section {
                        if checking {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text(String(format: NSLocalizedString(
                                    "正在逐个比对分支… %lld/%lld", comment: ""),
                                    checkedCount, min(items.count, checkLimit)))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        } else {
                            Text(String(format: NSLocalizedString(
                                "共 %lld 个候选分支，其中 %lld 个已完全合并进 %@，可以删除。",
                                comment: ""),
                                items.count, deletable.count, repo.defaultBranch))
                                .font(.subheadline)
                        }
                        Text("判定口径：和默认分支比对，独有提交为 0 才算已合并。Squash 或 Rebase 合并的分支提交不在默认分支历史里，会显示未合并，需要手动确认后再删。受保护分支不能删。")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                        if items.count > checkLimit {
                            Text(String(format: NSLocalizedString(
                                "候选分支太多，只比对了前 %lld 个，其余显示未知。",
                                comment: ""), checkLimit))
                                .font(.caption).foregroundStyle(Theme.orange)
                        }
                        if let notice {
                            Text(notice).font(.subheadline)
                                .foregroundStyle(Theme.green)
                        }
                        if let errorMessage {
                            Text(errorMessage).font(.subheadline)
                                .foregroundStyle(Theme.red)
                        }
                    }
                    Section {
                        ForEach(BranchCleanupLogic.sorted(items)) { item in
                            row(item)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .appBackground()
        .navigationTitle("清理已合并分支")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selected.count == deletable.count && !deletable.isEmpty
                       ? "取消全选" : "全选可删") {
                    selected = selected.count == deletable.count
                        ? [] : Set(deletable.map(\.name))
                }
                .disabled(deletable.isEmpty || checking || deleting)
            }
            ToolbarItem(placement: .bottomBar) {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    if deleting {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在删除…")
                        }
                    } else {
                        Label(String(format: NSLocalizedString(
                            "删除选中的 %lld 个分支", comment: ""),
                            selected.count),
                              systemImage: "trash")
                    }
                }
                .disabled(selected.isEmpty || checking || deleting)
            }
        }
        .confirmationDialog(
            String(format: NSLocalizedString(
                "删除这 %lld 个已合并分支？", comment: ""), selected.count),
            isPresented: $showDeleteConfirm, titleVisibility: .visible
        ) {
            Button("删除分支", role: .destructive) {
                Task { await deleteSelected() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这些分支的提交都已经在默认分支里，删掉分支本身不丢代码。")
        }
        .task { await load() }
    }

    @ViewBuilder
    private func row(_ item: BranchCleanupItem) -> some View {
        HStack(spacing: 10) {
            if item.isDeletable {
                Image(systemName: selected.contains(item.name)
                      ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected.contains(item.name)
                                     ? Theme.accent : Theme.textSecondary)
            } else {
                Image(systemName: item.isProtected ? "lock.fill" : "circle.slash")
                    .foregroundStyle(Theme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.subheadline.monospaced())
                Text(stateText(item))
                    .font(.caption)
                    .foregroundStyle(item.isDeletable
                                     ? Theme.green : Theme.textSecondary)
            }
            Spacer()
            Text(String(item.sha.prefix(7)))
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textSecondary)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard item.isDeletable, !deleting else { return }
            if selected.contains(item.name) {
                selected.remove(item.name)
            } else {
                selected.insert(item.name)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name)，\(stateText(item))")
        .accessibilityAddTraits(item.isDeletable ? .isButton : [])
    }

    private func stateText(_ item: BranchCleanupItem) -> String {
        if item.isProtected {
            switch item.state {
            case .merged:
                return NSLocalizedString("已合并，但受保护不能删", comment: "")
            case .unmerged(let ahead):
                return String(format: NSLocalizedString(
                    "受保护 · 独有 %lld 个提交", comment: ""), ahead)
            case .unknown:
                return NSLocalizedString("受保护分支", comment: "")
            }
        }
        switch item.state {
        case .merged:
            return NSLocalizedString("已完全合并，可以删除", comment: "")
        case .unmerged(let ahead):
            return String(format: NSLocalizedString(
                "未合并 · 独有 %lld 个提交", comment: ""), ahead)
        case .unknown:
            return NSLocalizedString("还没比对出来", comment: "")
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let branches = try await GitHubAPI.shared.branches(repo: repo)
            items = BranchCleanupLogic.candidates(
                branches: branches, defaultBranch: repo.defaultBranch,
                currentBranch: currentBranch)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            return
        }
        await checkMerged()
        selected = BranchCleanupLogic.prunedSelection(selected, items: items)
    }

    private func checkMerged() async {
        checking = true
        checkedCount = 0
        defer { checking = false }
        for index in items.indices.prefix(checkLimit) {
            if Task.isCancelled { return }
            do {
                let result = try await GitHubAPI.shared.compareBranches(
                    repo: repo, base: repo.defaultBranch,
                    head: items[index].name)
                items[index].state = BranchCleanupLogic.state(
                    aheadBy: result.aheadBy)
            } catch {
                if error.isCancellationError { return }
                // 单个分支比对失败保持未知，不挡其他分支
                items[index].state = .unknown
            }
            checkedCount += 1
        }
    }

    private func deleteSelected() async {
        guard !deleting, !selected.isEmpty else { return }
        deleting = true
        defer { deleting = false }
        var deleted = 0
        var failedNames: Set<String> = []
        for name in selected.sorted() {
            do {
                try await GitHubAPI.shared.deleteBranch(repo: repo, name: name)
                deleted += 1
                items.removeAll { $0.name == name }
            } catch {
                if error.isCancellationError { return }
                failedNames.insert(name)
            }
        }
        selected = failedNames
        notice = BranchCleanupLogic.summaryText(
            deleted: deleted, failed: failedNames.count)
        errorMessage = nil
    }
}
