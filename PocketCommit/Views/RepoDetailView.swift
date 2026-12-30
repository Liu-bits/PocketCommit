import SwiftUI

/// 仓库详情顶部（演示图风格）：仓库名 + 分支胶囊 + 一行描述/统计，
/// 下面只有少量主入口（代码 / Issues / PR / Actions / 本地CI / 更多）。
/// 其余功能全部收进「工具与更多」二级分组页（RepoMoreView），入口一个不删。
/// 页签编号保持旧口径：0 概览 / 1 代码(文件) / 2 提交 / 3 Issues /
/// 4 Actions / 5 Release，6 = Pull Requests，7 = 本地CI；默认进代码页。
struct RepoDetailView: View {
    let repo: Repository
    @EnvironmentObject var drafts: DraftStore
    @EnvironmentObject var downloads: DownloadManager
    @State private var branch: String
    @State private var branches: [Branch] = []
    @State private var tab = 1

    @State private var isStarred: Bool?
    @State private var starring = false
    @State private var subscription: WatchSubscription?
    @State private var subscriptionLoaded = false
    @State private var watchingBusy = false
    @State private var showNewBranch = false
    @State private var newBranchName = ""
    @State private var branchToDelete: Branch?
    @State private var showCodeSearch = false
    @State private var showSettings = false
    @State private var showCompare = false
    @State private var showTags = false
    @State private var showBranchCleanup = false
    @State private var showSubscriptionSettings = false
    @State private var showWatchedRepos = false
    @State private var showFork = false
    @State private var showGenerate = false
    @State private var notice: String?
    @State private var errorMessage: String?
    @State private var branchBusy = false

    init(repo: Repository, initialBranch: String? = nil, initialTab: Int = 1) {
        self.repo = repo
        _branch = State(initialValue: initialBranch ?? repo.defaultBranch)
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            entryBar

            if let notice {
                banner(notice, icon: "checkmark.circle.fill",
                       color: Theme.green)
            }
            if let errorMessage {
                banner(errorMessage, icon: "exclamationmark.circle.fill",
                       color: Theme.red)
            }

            switch tab {
            case 0:
                RepoHomeView(repo: repo, branch: branch)
            case 2:
                CommitsView(repo: repo, branch: branch)
            case 3:
                IssuesView(repo: repo, initialKind: 0)
            case 6:
                IssuesView(repo: repo, initialKind: 1)
            case 4:
                ActionsView(repo: repo, branch: branch)
            case 7:
                LocalCIView(repo: repo, branch: branch)
            case 5:
                ReleasesView(repo: repo)
            default:
                FileBrowserView(repo: repo, branch: branch)
            }
        }
        .appBackground()
        // 仓库名已在顶部 header 里大字显示，导航栏不再重复一遍
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 导航栏只留星标一个快捷按钮，其余全在「更多」里
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await toggleStar() }
                } label: {
                    if starring {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: isStarred == true ? "star.fill" : "star")
                            .foregroundStyle(isStarred == true ? .yellow : Theme.textPrimary)
                    }
                }
                .iconButtonAccessibility(isStarred == true ? "取消星标" : "星标")
                .accessibilityValue(isStarred == true ? "已星标" : "未星标")
                .disabled(starring || isStarred == nil)
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { RepoSettingsView(repo: repo) }
        }
        .sheet(isPresented: $showCodeSearch) {
            CodeSearchView(repo: repo, branch: branch)
        }
        .sheet(isPresented: $showCompare) {
            NavigationStack {
                BranchCompareView(repo: repo, currentBranch: branch)
            }
        }
        .sheet(isPresented: $showTags) {
            NavigationStack {
                TagsView(repo: repo, currentBranch: branch)
            }
        }
        .sheet(isPresented: $showBranchCleanup) {
            NavigationStack {
                BranchCleanupView(repo: repo, currentBranch: branch)
            }
        }
        .sheet(isPresented: $showSubscriptionSettings) {
            NavigationStack {
                RepoSubscriptionView(repo: repo) { updated in
                    subscription = updated
                    subscriptionLoaded = true
                }
            }
        }
        .sheet(isPresented: $showWatchedRepos) {
            NavigationStack { WatchedReposView() }
        }
        .sheet(isPresented: $showFork) {
            ForkRepoView(repo: repo)
        }
        .sheet(isPresented: $showGenerate) {
            GenerateFromTemplateView(template: repo)
        }
        .alert("新建分支", isPresented: $showNewBranch) {
            TextField("新分支名", text: $newBranchName)
                .autocapitalization(.none)
            Button("取消", role: .cancel) { newBranchName = "" }
            Button("创建") {
                Task { await createBranch() }
            }
            .disabled(!InputValidation.isValidBranchName(newBranchName))
        } message: {
            Text(String(format: NSLocalizedString("从当前分支 %@ 创建", comment: ""), branch))
        }
        .confirmationDialog(
            branchToDelete.map {
                String(format: NSLocalizedString("删除分支 %@？", comment: ""), $0.name)
            } ?? "",
            isPresented: Binding(get: { branchToDelete != nil },
                                 set: { if !$0 { branchToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除分支", role: .destructive) {
                if let target = branchToDelete {
                    Task { await deleteBranch(target) }
                }
                branchToDelete = nil
            }
            Button("取消", role: .cancel) { branchToDelete = nil }
        } message: {
            Text("分支删掉后，上面独有的提交可能找不回来。")
        }
        .task {
            RecentReposStore.shared.record(fullName: repo.fullName)
            await loadBranches()
            do {
                isStarred = try await GitHubAPI.shared.isStarred(repo: repo)
            } catch {
                if !error.isCancellationError {
                    // 查不到星标状态就保持未知（按钮禁用），不能假装没星标
                    errorMessage = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                }
            }
            do {
                subscription = try await GitHubAPI.shared.subscription(repo: repo)
                subscriptionLoaded = true
            } catch {
                if !error.isCancellationError {
                    errorMessage = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                    subscriptionLoaded = true
                }
            }
        }
    }

    // MARK: - 顶部 header：图标 + 仓库名 + 徽章 + 描述 + 统计三卡 + 分支/克隆

    private func banner(_ text: String, icon: String, color: Color)
        -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .decorativeAccessibility()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(color.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 16,
                                         style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(color.opacity(0.35), lineWidth: 0.7)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: repo.isPrivate
                      ? "lock.fill" : "book.closed.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 46, height: 46)
                    .glassEffect(.regular.tint(Theme.accent.opacity(0.20)),
                                 in: RoundedRectangle(cornerRadius: 14,
                                                      style: .continuous))
                    .decorativeAccessibility()
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(repo.fullName)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        StatusBadge(
                            text: repo.isPrivate ? "私有" : "公开",
                            color: repo.isPrivate ? Theme.orange
                                                  : Theme.green)
                        if repo.isFork == true {
                            StatusBadge(text: "Fork", color: Theme.accent)
                        }
                        if repo.isTemplate == true {
                            StatusBadge(text: "模板", color: Theme.green)
                        }
                    }
                    if let description = repo.description,
                       !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    }
                    if let language = repo.language, !language.isEmpty {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Theme.accent)
                                .frame(width: 8, height: 8)
                                .decorativeAccessibility()
                            Text(language)
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }

            // 统计三卡：星标 / Fork / 关注。关注数列表接口不带，
            // 缺失显示「—」，不用星标数冒充（见 Repository 注释）。
            HStack(spacing: 10) {
                statCard(icon: "star.fill", iconColor: .yellow,
                         value: "\(repo.stargazersCount)", label: "星标")
                statCard(icon: "arrow.triangle.branch",
                         iconColor: Theme.accent,
                         value: "\(repo.forksCount ?? 0)", label: "Fork")
                statCard(icon: "eye.fill", iconColor: Theme.textSecondary,
                         value: repo.subscribersCount.map { "\($0)" } ?? "—",
                         label: "关注")
            }

            HStack(spacing: 10) {
                branchPill
                Spacer(minLength: 8)
                // 蓝色克隆：进已有的克隆命令页（入口原在「更多 > 工具」，
                // 这里只是按演示图把同一入口提到顶部，不新增功能）
                NavigationLink {
                    CloneGitignoreView(repo: repo, branch: branch)
                } label: {
                    Label("克隆", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    private func statCard(icon: String, iconColor: Color,
                          value: String, label: LocalizedStringKey)
        -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(iconColor)
                    .decorativeAccessibility()
                Text(value)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
            }
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 16,
                                         style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7)
        }
        .accessibilityElement(children: .combine)
    }

    /// 分支胶囊：只做切换，分支的新建/删除/比较/Tag/清理在「更多 > 分支」。
    private var branchPill: some View {
        Menu {
            ForEach(branches) { b in
                Button {
                    branch = b.name
                } label: {
                    if b.name == branch {
                        Label(b.name, systemImage: "checkmark")
                    } else {
                        Text(b.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(Theme.accent)
                Text(branch)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .glassEffect(.regular, in: Capsule())
        }
        .accessibilityLabel("切换分支")
        .accessibilityValue(branch)
    }

    // MARK: - 主入口条：代码 / Issues / PR / Actions / 更多（下划线 Tab）

    private var entryBar: some View {
        HStack(spacing: 0) {
            entryButton(title: "代码",
                        icon: "chevron.left.forwardslash.chevron.right",
                        tabValue: 1)
            entryButton(title: "Issues", icon: "exclamationmark.circle",
                        tabValue: 3)
            entryButton(title: "PR", icon: "arrow.triangle.pull",
                        tabValue: 6, accessibilityTitle: "Pull Requests")
            entryButton(title: "Actions", icon: "play.circle",
                        tabValue: 4)
            // 本地CI 与 Actions 并排，全 App 只此一个入口（Actions 页内不再重复放按钮）
            entryButton(title: "本地CI", icon: "hammer",
                        tabValue: 7)
            NavigationLink {
                moreView
            } label: {
                entryLabel(title: "更多", icon: "ellipsis.circle",
                           selected: tab == 0 || tab == 2 || tab == 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("工具与更多")
        }
        .padding(.horizontal, 8)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(height: 0.7)
        }
        .padding(.bottom, 6)
    }

    private func entryButton(title: LocalizedStringKey, icon: String,
                             tabValue: Int,
                             accessibilityTitle: LocalizedStringKey? = nil)
        -> some View {
        Button {
            tab = tabValue
        } label: {
            entryLabel(title: title, icon: icon, selected: tab == tabValue)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityTitle ?? title)
        .accessibilityAddTraits(tab == tabValue ? .isSelected : [])
    }

    private func entryLabel(title: LocalizedStringKey, icon: String,
                            selected: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.subheadline)
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
        }
        .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            // 演示图下划线选中态：蓝色 2.5pt 圆头下划线
            Capsule()
                .fill(selected ? Theme.accent : Color.clear)
                .frame(height: 2.5)
                .padding(.horizontal, 10)
        }
    }

    // MARK: - 「工具与更多」二级页（状态与动作仍归本页持有）

    private var moreView: some View {
        RepoMoreView(
            repo: repo, branch: branch, branches: branches,
            isStarred: isStarred, starring: starring,
            subscription: subscription,
            subscriptionLoaded: subscriptionLoaded,
            watchingBusy: watchingBusy, branchBusy: branchBusy,
            onSelectTab: { tab = $0 },
            onSelectBranch: { branch = $0 },
            onNewBranch: { newBranchName = ""; showNewBranch = true },
            onDeleteBranch: { branchToDelete = $0 },
            onCompare: { showCompare = true },
            onTags: { showTags = true },
            onBranchCleanup: { showBranchCleanup = true },
            onCodeSearch: { showCodeSearch = true },
            onSettings: { showSettings = true },
            onSubscriptionSettings: { showSubscriptionSettings = true },
            onWatchedRepos: { showWatchedRepos = true },
            onFork: { showFork = true },
            onGenerate: { showGenerate = true },
            onDownloadZip: { downloadZip() },
            onToggleStar: { Task { await toggleStar() } },
            onSetWatch: { subscribed, ignored in
                Task { await setWatch(subscribed: subscribed, ignored: ignored) }
            },
            onClearWatch: { Task { await clearWatch() } })
    }

    private func setWatch(subscribed: Bool, ignored: Bool) async {
        guard !watchingBusy else { return }
        watchingBusy = true
        defer { watchingBusy = false }
        do {
            subscription = try await GitHubAPI.shared.setSubscription(
                repo: repo, subscribed: subscribed, ignored: ignored)
            notice = ignored
                ? String(format: NSLocalizedString("已忽略 %@，不再收它的通知",
                                                   comment: ""), repo.fullName)
                : String(format: NSLocalizedString("已 Watch %@，有动态会通知你",
                                                   comment: ""), repo.fullName)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func clearWatch() async {
        guard !watchingBusy else { return }
        watchingBusy = true
        defer { watchingBusy = false }
        do {
            try await GitHubAPI.shared.deleteSubscription(repo: repo)
            subscription = nil
            notice = String(format: NSLocalizedString("已取消 Watch %@",
                                                       comment: ""), repo.fullName)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadBranches() async {
        do {
            branches = try await GitHubAPI.shared.branches(repo: repo)
        } catch {
            if !error.isCancellationError {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
            return
        }
        if !branches.contains(where: { $0.name == branch }),
           let first = branches.first {
            branch = first.name
        }
    }

    /// 下载当前分支源码 ZIP：走下载管理器（选路径/进度/暂停），完成后在下载页解压查看。
    /// 返回是否成功开始，供「更多」页当场给反馈（notice 在详情页，二级页看不到）。
    @discardableResult
    private func downloadZip() -> Bool {
        do {
            let request = try GitHubAPI.shared.repoZipDownloadRequest(repo: repo, branch: branch)
            downloads.start(
                request: request,
                fileName: "\(repo.name)-\(branch.replacingOccurrences(of: "/", with: "-")).zip",
                source: String(format: NSLocalizedString("源码 ZIP · %@ · %@", comment: ""),
                               repo.fullName, branch),
                extractIPA: false)
            notice = NSLocalizedString("开始下载源码 ZIP，到「下载」页看进度，完成后点记录解压查看", comment: "")
            return true
        } catch {
            if error.isCancellationError { return false }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private func toggleStar() async {
        guard !starring, let current = isStarred else { return }
        starring = true
        defer { starring = false }
        do {
            if current {
                try await GitHubAPI.shared.unstar(repo: repo)
                isStarred = false
                notice = String(format: NSLocalizedString("已取消星标 %@", comment: ""),
                                repo.fullName)
            } else {
                try await GitHubAPI.shared.star(repo: repo)
                isStarred = true
                notice = String(format: NSLocalizedString("已星标 %@", comment: ""),
                                repo.fullName)
            }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func createBranch() async {
        guard !branchBusy else { return }
        branchBusy = true
        defer { branchBusy = false }
        let name = newBranchName.trimmingCharacters(in: .whitespaces)
        newBranchName = ""
        guard InputValidation.isValidBranchName(name) else {
            errorMessage = NSLocalizedString(
                "分支名不合法：不能含空格和 ~ ^ : ? * [ \\，不能以 / 或 . 开头结尾",
                comment: "")
            return
        }
        if branches.contains(where: { $0.name == name }) {
            errorMessage = String(format: NSLocalizedString("分支 %@ 已存在", comment: ""), name)
            return
        }
        do {
            try await GitHubAPI.shared.createBranch(repo: repo, name: name, from: branch)
            await loadBranches()
            branch = name
            notice = String(format: NSLocalizedString("已创建并切换到分支 %@", comment: ""), name)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteBranch(_ target: Branch) async {
        guard !branchBusy else { return }
        branchBusy = true
        defer { branchBusy = false }
        do {
            try await GitHubAPI.shared.deleteBranch(repo: repo, name: target.name)
            await loadBranches()
            notice = String(format: NSLocalizedString("已删除分支 %@", comment: ""), target.name)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 工具与更多（二级分组页）

/// 详情顶部收起来的全部入口，按组排在 List 里（懒加载，滑动不卡）。
/// 状态与动作都由 RepoDetailView 持有，这里只负责排版和回调；
/// 弹窗（设置/搜索/比较/Tag/清理/订阅/Fork/模板/新建删除分支）
/// 仍由详情页的 sheet/alert 呈现，关掉后回到本页。
struct RepoMoreView: View {
    let repo: Repository
    let branch: String
    let branches: [Branch]
    let isStarred: Bool?
    let starring: Bool
    let subscription: WatchSubscription?
    let subscriptionLoaded: Bool
    let watchingBusy: Bool
    let branchBusy: Bool
    var onSelectTab: (Int) -> Void
    var onSelectBranch: (String) -> Void
    var onNewBranch: () -> Void
    var onDeleteBranch: (Branch) -> Void
    var onCompare: () -> Void
    var onTags: () -> Void
    var onBranchCleanup: () -> Void
    var onCodeSearch: () -> Void
    var onSettings: () -> Void
    var onSubscriptionSettings: () -> Void
    var onWatchedRepos: () -> Void
    var onFork: () -> Void
    var onGenerate: () -> Void
    var onDownloadZip: () -> Bool
    var onToggleStar: () -> Void
    var onSetWatch: (Bool, Bool) -> Void
    var onClearWatch: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var zipStarted = false

    var body: some View {
        List {
            repoSection
            shareSection
            branchSection
            starWatchSection
            toolsSection
            settingsSection
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("工具与更多")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 仓库

    private var repoSection: some View {
        Section("仓库") {
            tabRow(title: "概览与 README", icon: "doc.text", tabValue: 0)
            tabRow(title: "提交历史", icon: "clock.arrow.circlepath",
                   tabValue: 2)
            tabRow(title: "Release", icon: "shippingbox", tabValue: 5)
            actionRow(title: "代码搜索", icon: "magnifyingglass",
                      action: onCodeSearch)
            Button {
                zipStarted = onDownloadZip()
            } label: {
                iconLabel(zipStarted ? "已开始下载，去「下载」页看进度"
                                     : "下载源码 ZIP",
                          icon: zipStarted ? "checkmark" : "archivebox",
                          color: zipStarted ? Theme.green : Theme.accent)
            }
            actionRow(title: "Fork 仓库", icon: "arrow.triangle.branch",
                      action: onFork)
            if repo.isTemplate == true {
                actionRow(title: "用模板新建", icon: "doc.on.doc",
                          action: onGenerate)
            }
        }
    }

    private var shareSection: some View {
        Section("分享") {
            RepoShareMenuItems(repo: repo)
        }
    }

    // MARK: 分支

    private var branchSection: some View {
        Section {
            ForEach(branches) { b in
                Button {
                    onSelectBranch(b.name)
                    dismiss()
                } label: {
                    HStack {
                        iconLabel(verbatim: b.name,
                                  icon: "arrow.triangle.branch")
                            .lineLimit(1)
                        Spacer()
                        if b.name == branch {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
                .swipeActions(edge: .trailing) {
                    if b.name != branch && b.name != repo.defaultBranch {
                        Button(role: .destructive) {
                            onDeleteBranch(b)
                        } label: {
                            Label("删除分支", systemImage: "trash")
                        }
                        .disabled(branchBusy)
                    }
                }
            }
            actionRow(title: "新建分支", icon: "plus", action: onNewBranch)
                .disabled(branchBusy)
            actionRow(title: "分支比较", icon: "arrow.left.arrow.right",
                      action: onCompare)
            actionRow(title: "Tag 管理", icon: "tag", action: onTags)
            actionRow(title: "清理已合并分支", icon: "trash",
                      action: onBranchCleanup)
        } header: {
            Text("分支")
        } footer: {
            Text("点分支名切换；左滑可删除分支（当前分支和默认分支除外），删除前会再确认。")
        }
    }

    // MARK: 星标与 Watch

    private var starWatchSection: some View {
        Section("星标与 Watch") {
            Button(action: onToggleStar) {
                HStack {
                    iconLabel(isStarred == true ? "取消星标" : "星标",
                              icon: isStarred == true
                                  ? "star.fill" : "star",
                              color: isStarred == true
                                  ? .yellow : Theme.accent)
                    Spacer()
                    if starring {
                        ProgressView().controlSize(.small)
                    } else if isStarred == true {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .disabled(starring || isStarred == nil)
            Button {
                onSetWatch(true, false)
            } label: {
                stateRow(title: subscription?.isWatching == true
                             ? "正在 Watch" : "Watch 仓库",
                         icon: "eye",
                         active: subscription?.isWatching == true)
            }
            .disabled(watchingBusy || !subscriptionLoaded)
            Button {
                onSetWatch(false, true)
            } label: {
                stateRow(title: subscription?.ignored == true
                             ? "正在忽略" : "忽略仓库",
                         icon: "eye.slash",
                         active: subscription?.ignored == true)
            }
            .disabled(watchingBusy || !subscriptionLoaded)
            if subscription != nil {
                Button(role: .destructive, action: onClearWatch) {
                    iconLabel("取消 Watch", icon: "bell.slash",
                              color: Theme.red)
                }
                .disabled(watchingBusy || !subscriptionLoaded)
            }
            actionRow(title: "订阅设置…", icon: "bell.badge",
                      action: onSubscriptionSettings)
            actionRow(title: "我 Watch 的仓库", icon: "eye",
                      action: onWatchedRepos)
        }
    }

    // MARK: 工具（原概览页 entryCard 全部入口，一项不少）

    private var toolsSection: some View {
        Section("工具") {
            navRow(title: "讨论区",
                   icon: "bubble.left.and.bubble.right") {
                DiscussionsView(repo: repo)
            }
            navRow(title: "活动动态", icon: "bolt") {
                RepoActivityView(repo: repo)
            }
            navRow(title: "CODEOWNERS",
                   icon: "person.2.badge.gearshape") {
                CodeOwnersView(repo: repo, branch: branch)
            }
            navRow(title: "项目看板", icon: "rectangle.3.group") {
                ProjectsView(repo: repo)
            }
            navRow(title: "安全与规则", icon: "shield.lefthalf.filled") {
                RepoSecurityView(repo: repo, branch: branch)
            }
            navRow(title: "Pages 与统计", icon: "chart.bar") {
                RepoStatsView(repo: repo, branch: branch)
            }
            navRow(title: "健康检查与模板", icon: "heart.text.square") {
                RepoHealthView(repo: repo, branch: branch)
            }
            navRow(title: "星标者、Fork 与订阅者", icon: "star") {
                RepoAudienceView(repo: repo)
            }
            navRow(title: "我的权限", icon: "key") {
                MyPermissionView(repo: repo)
            }
            if repo.isFork == true {
                navRow(title: "同步上游",
                       icon: "arrow.triangle.2.circlepath") {
                    ForkSyncView(repo: repo, branch: branch)
                }
            }
            navRow(title: "转移状态", icon: "arrow.right.circle") {
                TransferStatusView()
            }
            navRow(title: repo.license?.isRecognized == true
                       ? LocalizedStringKey(repo.license?.spdxId ?? "许可证")
                       : "许可证",
                   icon: "doc.badge.gearshape") {
                RepoLicenseView(repo: repo)
            }
            if let language = repo.language, !language.isEmpty {
                navRow(title: LocalizedStringKey(language),
                       icon: "chevron.left.forwardslash.chevron.right") {
                    LanguageReposView(language: language)
                }
            }
            navRow(title: "README 徽章", icon: "rosette") {
                RepoBadgesView(repo: repo, branch: branch)
            }
            navRow(title: "克隆与 .gitignore", icon: "arrow.down.doc") {
                CloneGitignoreView(repo: repo, branch: branch)
            }
        }
    }

    private var settingsSection: some View {
        Section("设置") {
            actionRow(title: "仓库设置", icon: "gearshape",
                      action: onSettings)
        }
    }

    // MARK: 行组件

    /// 演示图行样式：蓝色图标方块 + 标题
    private func iconLabel(_ title: LocalizedStringKey, icon: String,
                           color: Color = Theme.accent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 9,
                                                 style: .continuous))
                .decorativeAccessibility()
            Text(title)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    /// 分支名等原样文本版（不走本地化键，避免同名键误译）
    private func iconLabel(verbatim title: String, icon: String,
                           color: Color = Theme.accent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 9,
                                                 style: .continuous))
                .decorativeAccessibility()
            Text(verbatim: title)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private func tabRow(title: LocalizedStringKey, icon: String,
                        tabValue: Int) -> some View {
        Button {
            onSelectTab(tabValue)
            dismiss()
        } label: {
            iconLabel(title, icon: icon)
        }
    }

    private func actionRow(title: LocalizedStringKey, icon: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            iconLabel(title, icon: icon)
        }
    }

    private func navRow<Destination: View>(
        title: LocalizedStringKey, icon: String,
        @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            iconLabel(title, icon: icon)
        }
    }

    private func stateRow(title: LocalizedStringKey, icon: String,
                          active: Bool) -> some View {
        HStack {
            iconLabel(title, icon: icon)
            Spacer()
            if watchingBusy {
                ProgressView().controlSize(.small)
            } else if active {
                Image(systemName: "checkmark")
                    .foregroundStyle(Theme.accent)
            }
        }
    }
}
