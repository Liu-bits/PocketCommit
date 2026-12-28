import SwiftUI

struct RepoDetailView: View {
    let repo: Repository
    @EnvironmentObject var drafts: DraftStore
    @EnvironmentObject var downloads: DownloadManager
    @State private var branch: String
    @State private var branches: [Branch] = []
    @State private var tab = 0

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
    @State private var notice: String?
    @State private var errorMessage: String?
    @State private var branchBusy = false

    init(repo: Repository, initialBranch: String? = nil, initialTab: Int = 0) {
        self.repo = repo
        _branch = State(initialValue: initialBranch ?? repo.defaultBranch)
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("页签", selection: $tab) {
                Text("概览").tag(0)
                Text("文件").tag(1)
                Text("提交").tag(2)
                Text("Issues").tag(3)
                Text("Actions").tag(4)
                Text("Release").tag(5)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if let notice {
                Text(notice)
                    .font(.subheadline)
                    .foregroundStyle(Theme.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(Theme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            switch tab {
            case 0:
                RepoHomeView(repo: repo, branch: branch)
            case 1:
                FileBrowserView(repo: repo, branch: branch)
            case 2:
                CommitsView(repo: repo, branch: branch)
            case 3:
                IssuesView(repo: repo)
            case 4:
                ActionsView(repo: repo, branch: branch)
            default:
                ReleasesView(repo: repo)
            }
        }
        .appBackground()
        .navigationTitle(repo.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .iconButtonAccessibility("仓库设置")
                Button {
                    showCodeSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .iconButtonAccessibility("代码搜索")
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
                Menu {
                    Button {
                        downloadZip()
                    } label: {
                        Label("下载源码 ZIP", systemImage: "archivebox")
                    }
                    RepoShareMenuItems(repo: repo)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .iconButtonAccessibility("分享")
                watchMenu
                branchMenu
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

    private var watchMenu: some View {
        Menu {
            Button {
                Task { await setWatch(subscribed: true, ignored: false) }
            } label: {
                Label(subscription?.isWatching == true ? "正在 Watch" : "Watch 仓库",
                      systemImage: subscription?.isWatching == true
                          ? "checkmark" : "eye")
            }
            Button {
                Task { await setWatch(subscribed: false, ignored: true) }
            } label: {
                Label(subscription?.ignored == true ? "正在忽略" : "忽略仓库",
                      systemImage: subscription?.ignored == true
                          ? "checkmark" : "eye.slash")
            }
            if subscription != nil {
                Divider()
                Button(role: .destructive) {
                    Task { await clearWatch() }
                } label: {
                    Label("取消 Watch", systemImage: "bell.slash")
                }
            }
            Divider()
            Button {
                showSubscriptionSettings = true
            } label: {
                Label("订阅设置…", systemImage: "bell.badge")
            }
            Button {
                showWatchedRepos = true
            } label: {
                Label("我 Watch 的仓库", systemImage: "eye")
            }
        } label: {
            if watchingBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: subscription?.isWatching == true
                      ? "eye.fill"
                      : (subscription?.ignored == true ? "eye.slash" : "eye"))
                    .foregroundStyle(subscription?.isWatching == true
                                     ? Theme.accent : Theme.textPrimary)
            }
        }
        .iconButtonAccessibility("Watch 设置")
        .accessibilityValue(subscription?.isWatching == true
            ? "正在 Watch" : (subscription?.ignored == true ? "正在忽略" : "未 Watch"))
        .disabled(watchingBusy || !subscriptionLoaded)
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

    private var branchMenu: some View {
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
            Divider()
            Button {
                newBranchName = ""
                showNewBranch = true
            } label: {
                Label("新建分支", systemImage: "plus")
            }
            .disabled(branchBusy)
            Menu {
                ForEach(branches.filter {
                    $0.name != branch && $0.name != repo.defaultBranch
                }) { b in
                    Button(role: .destructive) {
                        branchToDelete = b
                    } label: {
                        Label(b.name, systemImage: "trash")
                    }
                    .disabled(branchBusy)
                }
            } label: {
                Label("删除分支", systemImage: "trash")
            }
            Divider()
            Button {
                showCompare = true
            } label: {
                Label("分支比较", systemImage: "arrow.left.arrow.right")
            }
            Button {
                showTags = true
            } label: {
                Label("Tag 管理", systemImage: "tag")
            }
            Button {
                showBranchCleanup = true
            } label: {
                Label("清理已合并分支", systemImage: "trash")
            }
        } label: {
            Label(branch, systemImage: "arrow.triangle.branch")
                .font(.subheadline)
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
    private func downloadZip() {
        do {
            let request = try GitHubAPI.shared.repoZipDownloadRequest(repo: repo, branch: branch)
            downloads.start(
                request: request,
                fileName: "\(repo.name)-\(branch.replacingOccurrences(of: "/", with: "-")).zip",
                source: String(format: NSLocalizedString("源码 ZIP · %@ · %@", comment: ""),
                               repo.fullName, branch),
                extractIPA: false)
            notice = NSLocalizedString("开始下载源码 ZIP，到「下载」页看进度，完成后点记录解压查看", comment: "")
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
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
