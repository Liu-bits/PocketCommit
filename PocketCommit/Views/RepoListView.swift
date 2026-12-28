import SwiftUI

struct RepoListView: View {
    @EnvironmentObject var auth: AuthService
    @EnvironmentObject var drafts: DraftStore
    @ObservedObject private var recentRepos = RecentReposStore.shared
    @State private var repos: [Repository] = []
    @State private var starredIDs: Set<Int> = []
    @State private var filter = 0            // 0 = 全部，1 = 星标
    @State private var search = ""
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var busyRepoID: Int?
    @State private var page = 1
    @State private var hasMore = false
    @State private var loadingMore = false
    /// 当前列表来自离线缓存时的时间；拉到新数据后清空
    @State private var cachedAt: Date?
    @State private var showQuickSearch = false
    private let perPage = 50

    private var filtered: [Repository] {
        var base = repos
        if filter == 1 {
            base = base.filter { starredIDs.contains($0.id) }
        }
        guard !search.isEmpty else { return base }
        return base.filter {
            $0.fullName.localizedCaseInsensitiveContains(search)
                || ($0.description?.localizedCaseInsensitiveContains(search) ?? false)
        }
    }

    /// 最近访问置顶只在「全部 + 无搜索」时出现，搜索/星标筛选不打乱结果
    private var showRecentSection: Bool { filter == 0 && search.isEmpty }
    private var partitioned: (recent: [Repository], rest: [Repository]) {
        RecentReposLogic.partition(repos: filtered, recents: recentRepos.items)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("筛选", selection: $filter) {
                Text("全部").tag(0)
                Text("星标").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if let errorMessage, !repos.isEmpty {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(Theme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            if let cachedAt {
                Label(String(format: NSLocalizedString(
                    "离线缓存 · %@", comment: ""),
                    cachedAt.formatted(date: .abbreviated, time: .shortened)),
                      systemImage: "wifi.slash")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            if let notice {
                Text(notice)
                    .font(.subheadline)
                    .foregroundStyle(Theme.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            content
        }
        .appBackground()
        .navigationTitle("仓库")
        .searchable(text: $search, prompt: "搜索仓库")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showQuickSearch = true
                } label: {
                    Label("快捷搜索", systemImage: "magnifyingglass")
                }
                .keyboardShortcut("k", modifiers: .command)
                NavigationLink {
                    DraftsInboxView()
                } label: {
                    Label("草稿箱", systemImage: drafts.changes.isEmpty
                          ? "tray" : "tray.full.fill")
                }
                .badge(drafts.changes.count)
                NavigationLink {
                    ExploreView()
                } label: {
                    Label("发现", systemImage: "safari")
                }
            }
        }
        .sheet(isPresented: $showQuickSearch) {
            QuickSearchView()
        }
        .refreshable { await load() }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if loading && repos.isEmpty {
            SkeletonListView()
        } else if let errorMessage, repos.isEmpty {
            ErrorRetryView(message: errorMessage) {
                Task { await load() }
            }
        } else if filtered.isEmpty {
            EmptyStateView(icon: filter == 1 ? "star" : "folder",
                           title: filter == 1 ? "还没有星标仓库"
                               : (search.isEmpty ? "还没有仓库" : "没搜到"),
                           message: filter == 1
                               ? "长按任意仓库点「星标」，就会出现在这里"
                               : (search.isEmpty
                                   ? "这个账号下暂时没有可访问的仓库"
                                   : "换个关键词试试"))
        } else {
            List {
                if showRecentSection, !partitioned.recent.isEmpty {
                    Section {
                        ForEach(partitioned.recent) { repo in
                            repoLink(repo)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        recentRepos.remove(fullName: repo.fullName)
                                    } label: {
                                        Label("移出最近", systemImage: "clock.badge.xmark")
                                    }
                                }
                        }
                    } header: {
                        HStack {
                            Label("最近访问", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Button("清空") { recentRepos.clear() }
                                .font(.caption)
                        }
                    }
                    Section("全部仓库") {
                        ForEach(partitioned.rest) { repo in
                            repoLink(repo)
                        }
                    }
                } else {
                    ForEach(filtered) { repo in
                        repoLink(repo)
                    }
                }
                if hasMore {
                    HStack {
                        Spacer()
                        if loadingMore {
                            ProgressView()
                        } else {
                            Button("加载更多仓库") {
                                Task { await loadMore() }
                            }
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

    @ViewBuilder
    private func repoLink(_ repo: Repository) -> some View {
        NavigationLink {
            RepoDetailView(repo: repo)
        } label: {
            RepoRow(repo: repo, isStarred: starredIDs.contains(repo.id))
        }
        .contextMenu {
            Button {
                Task { await toggleStar(repo) }
            } label: {
                Label(LocalizedStringKey(starredIDs.contains(repo.id) ? "取消星标" : "星标"),
                      systemImage: starredIDs.contains(repo.id)
                          ? "star.slash" : "star")
            }
            .disabled(busyRepoID == repo.id)
            if recentRepos.items.contains(where: { $0.fullName == repo.fullName }) {
                Button(role: .destructive) {
                    recentRepos.remove(fullName: repo.fullName)
                } label: {
                    Label("移出最近访问", systemImage: "clock.badge.xmark")
                }
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                Task { await toggleStar(repo) }
            } label: {
                Label(LocalizedStringKey(starredIDs.contains(repo.id) ? "取消星标" : "星标"),
                      systemImage: starredIDs.contains(repo.id)
                          ? "star.slash.fill" : "star.fill")
            }
            .tint(.yellow)
            .disabled(busyRepoID == repo.id)
        }
    }

    private func load() async {
        // 先亮离线缓存（有的话），断网也能看仓库列表，不白屏转圈
        if repos.isEmpty,
           let cached = OfflineCacheStore.shared.load(
               [Repository].self, forKey: OfflineCacheStore.repoListKey()) {
            repos = cached.value
            cachedAt = cached.savedAt
            if let ids = OfflineCacheStore.shared.load(
                [Int].self, forKey: OfflineCacheStore.starredIDsKey()) {
                starredIDs = Set(ids.value)
            }
        }
        loading = true
        defer { loading = false }
        do {
            async let fetchedRepos = GitHubAPI.shared.repositories(
                page: 1, perPage: perPage)
            async let fetchedStarred = GitHubAPI.shared.starredRepositories()
            let firstPage = try await fetchedRepos
            repos = firstPage
            page = 1
            hasMore = PaginationLogic.hasMore(
                receivedCount: firstPage.count, perPage: perPage)
            // 星标拉取失败不挡仓库列表，只影响筛选与星标标记
            if let starred = try? await fetchedStarred {
                starredIDs = Set(starred.map(\.id))
                // 星标了但不在自己仓库列表里的（别人的仓库）也补进来，
                // 这样「星标」筛选能看到全部星标仓库
                repos = PaginationLogic.merged(repos, starred) { $0.id }
                repos.sort { $0.updatedAt > $1.updatedAt }
            }
            errorMessage = nil
            cachedAt = nil
            saveCache()
        } catch {
            if error.isCancellationError { return }
            // 有缓存/旧列表时保留展示，错误只作横幅提示
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        guard hasMore, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let items = try await GitHubAPI.shared.repositories(
                page: page + 1, perPage: perPage)
            page += 1
            hasMore = PaginationLogic.hasMore(
                receivedCount: items.count, perPage: perPage)
            repos = PaginationLogic.merged(repos, items) { $0.id }
            repos.sort { $0.updatedAt > $1.updatedAt }
            errorMessage = nil
            saveCache()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func saveCache() {
        OfflineCacheStore.shared.save(
            repos, forKey: OfflineCacheStore.repoListKey())
        OfflineCacheStore.shared.save(
            Array(starredIDs), forKey: OfflineCacheStore.starredIDsKey())
    }

    private func toggleStar(_ repo: Repository) async {
        guard busyRepoID == nil else { return }
        busyRepoID = repo.id
        defer { busyRepoID = nil }
        let wasStarred = starredIDs.contains(repo.id)
        do {
            if wasStarred {
                try await GitHubAPI.shared.unstar(repo: repo)
                starredIDs.remove(repo.id)
                notice = String(format: NSLocalizedString("已取消星标 %@", comment: ""),
                                repo.fullName)
            } else {
                try await GitHubAPI.shared.star(repo: repo)
                starredIDs.insert(repo.id)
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
}

struct RepoRow: View {
    let repo: Repository
    var isStarred: Bool = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: repo.isPrivate ? "lock.fill" : "book.closed.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text(repo.fullName)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if isStarred {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                }
                if repo.isPrivate {
                    StatusBadge(text: "私有", color: Theme.orange)
                }
            }
            if let description = repo.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            HStack(spacing: 14) {
                if let language = repo.language {
                    Label(language, systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Label("\(repo.stargazersCount)", systemImage: "star")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                if let forks = repo.forksCount, forks > 0 {
                    Label("\(forks)", systemImage: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(repo.updatedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }
}
