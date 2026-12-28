import SwiftUI

/// 仓库页（演示图布局）：大标题「我的仓库」+ 右上头像/加号胶囊、
/// 搜索框 + 筛选按钮、全部/公开/私有/星标胶囊筛选、玻璃仓库卡片。
/// 原有入口不删：头像进个人主页、加号新建仓库（复用发现页表单），
/// 快捷搜索/发现/通知/Gist 收进搜索框旁的筛选菜单。
struct RepoListView: View {
    @EnvironmentObject var auth: AuthService
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var recentRepos = RecentReposStore.shared
    @State private var repos: [Repository] = []
    @State private var starredIDs: Set<Int> = []
    @State private var filter = 0            // 0 全部，1 公开，2 私有，3 星标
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
    @State private var showCreate = false
    @State private var createdRepo: Repository?
    @FocusState private var searchFocused: Bool
    private let perPage = 50

    /// 一次渲染只算一遍的列表快照。旧版 filtered/partitioned 是计算属性，
    /// body 里每访问一次就全量过滤+分区一遍，滑动时反复重算导致卡顿；
    /// 现在 body 开头算好快照往下传，行视图再用 Equatable 跳过无变化重绘。
    private struct ListSnapshot {
        let filtered: [Repository]
        let recent: [Repository]
        let rest: [Repository]
        let showRecent: Bool
        let recentNames: Set<String>
    }

    private func makeSnapshot() -> ListSnapshot {
        var base = repos
        switch filter {
        case 1: base = base.filter { !$0.isPrivate }
        case 2: base = base.filter { $0.isPrivate }
        case 3: base = base.filter { starredIDs.contains($0.id) }
        default: break
        }
        if !search.isEmpty {
            base = base.filter {
                $0.fullName.localizedCaseInsensitiveContains(search)
                    || ($0.description?.localizedCaseInsensitiveContains(search) ?? false)
            }
        }
        // 最近访问置顶只在「全部 + 无搜索」时出现，搜索/筛选不打乱结果
        let showRecent = filter == 0 && search.isEmpty
        let parts = showRecent
            ? RecentReposLogic.partition(repos: base, recents: recentRepos.items)
            : (recent: [Repository](), rest: base)
        return ListSnapshot(
            filtered: base, recent: parts.recent, rest: parts.rest,
            showRecent: showRecent,
            recentNames: Set(recentRepos.items.map(\.fullName)))
    }

    var body: some View {
        let snapshot = makeSnapshot()
        VStack(spacing: 0) {
            header
            searchRow
            filterChips
            banners
            content(snapshot)
        }
        .background(PocketBackground())
        .toolbar(.hidden, for: .navigationBar)
        // 快捷搜索的 ⌘K 保留（菜单里的按钮关着时不响应快捷键，单独挂一个隐藏按钮）
        .background {
            Button("") { showQuickSearch = true }
                .keyboardShortcut("k", modifiers: .command)
                .hidden()
                .accessibilityHidden(true)
        }
        .sheet(isPresented: $showQuickSearch) {
            QuickSearchView()
        }
        .sheet(isPresented: $showCreate) {
            CreateRepositoryView { repo in
                createdRepo = repo
                notice = String(format: NSLocalizedString("已创建仓库 %@", comment: ""),
                                repo.fullName)
                Task { await load() }
            }
        }
        .navigationDestination(item: $createdRepo) { repo in
            RepoDetailView(repo: repo)
        }
        .refreshable { await load() }
        .task { await load() }
    }

    // MARK: - 头部（大标题 + 头像/加号胶囊）

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("我的仓库")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .headingAccessibility()
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                NavigationLink {
                    ProfileView()
                } label: {
                    CachedAsyncImage(url: auth.user?.avatarUrl) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Circle().fill(Theme.surfaceElevated)
                            .overlay {
                                Image(systemName: "person.fill")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    .overlay {
                        Circle().strokeBorder(
                            PocketPalette.stroke(colorScheme), lineWidth: 0.8)
                    }
                }
                .accessibilityLabel("我的")
                Button {
                    showCreate = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(PocketPalette.blue)
                        .frame(width: 40, height: 40)
                        .background(PocketPalette.card(colorScheme), in: Circle())
                        .overlay {
                            Circle().strokeBorder(
                                PocketPalette.stroke(colorScheme), lineWidth: 0.8)
                        }
                        .contentShape(Circle())
                }
                .accessibilityLabel("新建仓库")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    // MARK: - 搜索框 + 筛选按钮（其余入口收进此菜单）

    private var searchRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.textSecondary)
                    .decorativeAccessibility()
                TextField("搜索仓库", text: $search)
                    .focused($searchFocused)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(PocketPalette.card(colorScheme),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(PocketPalette.stroke(colorScheme), lineWidth: 0.8)
            }

            Menu {
                Button {
                    showQuickSearch = true
                } label: {
                    Label("快捷搜索", systemImage: "magnifyingglass")
                }
                NavigationLink {
                    ExploreView()
                } label: {
                    Label("发现", systemImage: "safari")
                }
                NavigationLink {
                    NotificationsView()
                } label: {
                    Label("通知", systemImage: "bell")
                }
                NavigationLink {
                    GistsView()
                } label: {
                    Label("Gist", systemImage: "doc.text")
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(PocketPalette.card(colorScheme),
                                in: RoundedRectangle(cornerRadius: 14,
                                                     style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(PocketPalette.stroke(colorScheme),
                                          lineWidth: 0.8)
                    }
            }
            .accessibilityLabel("筛选与更多入口")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    // MARK: - 胶囊筛选

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部", tag: 0)
                chip(title: "公开", tag: 1)
                chip(title: "私有", tag: 2)
                chip(title: "星标", tag: 3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .padding(.bottom, 10)
    }

    private func chip(title: LocalizedStringKey, tag: Int) -> some View {
        let selected = filter == tag
        return Button {
            withAnimation(.snappy(duration: 0.22)) { filter = tag }
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Theme.textSecondary)
                .padding(.horizontal, 18)
                .frame(height: 34)
                .background(selected ? PocketPalette.blue
                                     : PocketPalette.card(colorScheme),
                            in: Capsule())
                .overlay {
                    Capsule().strokeBorder(
                        selected ? Color.clear
                                 : PocketPalette.stroke(colorScheme),
                        lineWidth: 0.8)
                }
                .shadow(color: selected
                        ? PocketPalette.blue.opacity(0.35) : Color.clear,
                        radius: 8, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 横幅（错误/离线缓存/提示）

    @ViewBuilder
    private var banners: some View {
        if let errorMessage, !repos.isEmpty {
            bannerText(errorMessage, color: Theme.red)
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
            bannerText(notice, color: Theme.green)
        }
    }

    private func bannerText(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
    }

    // MARK: - 列表（LazyVStack 懒加载，只建可见卡片）

    @ViewBuilder
    private func content(_ snapshot: ListSnapshot) -> some View {
        if loading && repos.isEmpty {
            SkeletonListView()
        } else if let errorMessage, repos.isEmpty {
            ErrorRetryView(message: errorMessage) {
                Task { await load() }
            }
        } else if snapshot.filtered.isEmpty {
            EmptyStateView(icon: emptyIcon,
                           title: emptyTitle,
                           message: emptyMessage)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if snapshot.showRecent, !snapshot.recent.isEmpty {
                        sectionHeader {
                            Label("最近访问", systemImage: "clock.arrow.circlepath")
                        } trailing: {
                            Button("清空") { recentRepos.clear() }
                                .font(.caption)
                        }
                        ForEach(snapshot.recent) { repo in
                            repoLink(repo, snapshot: snapshot)
                        }
                        sectionHeader {
                            Text("全部仓库")
                        } trailing: {
                            EmptyView()
                        }
                    }
                    ForEach(snapshot.rest) { repo in
                        repoLink(repo, snapshot: snapshot)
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
                                .tint(PocketPalette.blue)
                                .controlSize(.small)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private var emptyIcon: String {
        switch filter {
        case 3: return "star"
        case 2: return "lock"
        default: return "folder"
        }
    }

    private var emptyTitle: LocalizedStringKey {
        if !search.isEmpty { return "没搜到" }
        switch filter {
        case 1: return "还没有公开仓库"
        case 2: return "还没有私有仓库"
        case 3: return "还没有星标仓库"
        default: return "还没有仓库"
        }
    }

    private var emptyMessage: LocalizedStringKey {
        if !search.isEmpty { return "换个关键词试试" }
        switch filter {
        case 3: return "长按任意仓库点「星标」，就会出现在这里"
        case 1, 2: return "换个筛选看看，或点右上角加号新建仓库"
        default: return "这个账号下暂时没有可访问的仓库"
        }
    }

    private func sectionHeader<Title: View, Trailing: View>(
        @ViewBuilder title: () -> Title,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack {
            title()
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            trailing()
        }
        .padding(.top, 6)
    }

    private func repoLink(_ repo: Repository, snapshot: ListSnapshot) -> some View {
        NavigationLink {
            RepoDetailView(repo: repo)
        } label: {
            RepoRow(repo: repo, isStarred: starredIDs.contains(repo.id),
                    isCard: true)
                .equatable()
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                Task { await toggleStar(repo) }
            } label: {
                Label(LocalizedStringKey(starredIDs.contains(repo.id) ? "取消星标" : "星标"),
                      systemImage: starredIDs.contains(repo.id)
                          ? "star.slash" : "star")
            }
            .disabled(busyRepoID == repo.id)
            if snapshot.recentNames.contains(repo.fullName) {
                Button(role: .destructive) {
                    recentRepos.remove(fullName: repo.fullName)
                } label: {
                    Label("移出最近访问", systemImage: "clock.badge.xmark")
                }
            }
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

/// 仓库行。isCard = 演示图玻璃卡片（仓库页用）；默认普通行，
/// 发现/主页/趋势等二级页沿用原样，不受这次改版影响。
/// Equatable + 预计算相对时间：父视图重渲染时无变化的行直接跳过，
/// 也不再用 Text(style: .relative) 每秒刷新所有可见行。
struct RepoRow: View, Equatable {
    let repo: Repository
    var isStarred: Bool = false
    var isCard: Bool = false
    private let relativeText: String

    init(repo: Repository, isStarred: Bool = false, isCard: Bool = false) {
        self.repo = repo
        self.isStarred = isStarred
        self.isCard = isCard
        self.relativeText = Self.relativeFormatter
            .localizedString(for: repo.updatedAt, relativeTo: Date())
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    var body: some View {
        if isCard {
            cardBody
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pocketGlassCard(cornerRadius: 18)
                .contentShape(RoundedRectangle(
                    cornerRadius: 18, style: .continuous))
        } else {
            plainBody.padding(.vertical, 4)
        }
    }

    // MARK: 卡片（演示图：图标、名字+公开/私有徽章、描述、语言点+星+fork+相对时间）

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text(repo.name)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if isStarred {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .decorativeAccessibility()
                }
                Spacer(minLength: 8)
                visibilityBadge
            }
            if let description = repo.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
            } else {
                Text(repo.owner.login)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            metaRow
                .padding(.top, 3)
        }
    }

    /// 右上小徽章：公开灰白、私有黄色带锁（新演示图）。
    private var visibilityBadge: some View {
        HStack(spacing: 3) {
            if repo.isPrivate {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8, weight: .bold))
                    .decorativeAccessibility()
            }
            Text(repo.isPrivate ? "私有" : "公开")
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(repo.isPrivate
                         ? Color(red: 0.98, green: 0.78, blue: 0.20)
                         : Theme.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(repo.isPrivate
                    ? Color(red: 0.98, green: 0.78, blue: 0.20).opacity(0.16)
                    : Color.primary.opacity(0.08),
                    in: Capsule())
        .overlay {
            Capsule().strokeBorder(
                repo.isPrivate
                    ? Color(red: 0.98, green: 0.78, blue: 0.20).opacity(0.35)
                    : Color.primary.opacity(0.12),
                lineWidth: 0.7)
        }
    }

    private var metaRow: some View {
        HStack(spacing: 16) {
            if let language = repo.language {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Self.languageColor(language))
                        .frame(width: 8, height: 8)
                    Text(language)
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            }
            Label("\(repo.stargazersCount)", systemImage: "star")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            if let forks = repo.forksCount, forks > 0 {
                Label("\(forks)", systemImage: "arrow.triangle.branch")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
            Text(verbatim: relativeText)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    /// 常见语言的 GitHub 配色点，未收录的用次要色，不猜。
    private static func languageColor(_ language: String) -> Color {
        switch language {
        case "Swift": return .orange
        case "Kotlin", "Java": return Color(red: 0.69, green: 0.30, blue: 0.20)
        case "TypeScript": return Color(red: 0.19, green: 0.42, blue: 0.75)
        case "JavaScript": return Color(red: 0.95, green: 0.85, blue: 0.10)
        case "Python": return Color(red: 0.22, green: 0.45, blue: 0.66)
        case "Go": return Color(red: 0.00, green: 0.68, blue: 0.85)
        case "Rust": return Color(red: 0.87, green: 0.47, blue: 0.28)
        case "C", "C++", "Objective-C": return Color(red: 0.34, green: 0.37, blue: 0.50)
        case "HTML": return Color(red: 0.89, green: 0.30, blue: 0.15)
        case "CSS": return Color(red: 0.33, green: 0.24, blue: 0.66)
        case "Shell": return Color(red: 0.54, green: 0.88, blue: 0.32)
        case "Ruby": return Color(red: 0.44, green: 0.08, blue: 0.10)
        case "PHP": return Color(red: 0.31, green: 0.34, blue: 0.57)
        case "Dart": return Color(red: 0.00, green: 0.71, blue: 0.68)
        default: return Theme.textSecondary
        }
    }

    // MARK: 普通行（二级页沿用原布局）

    private var plainBody: some View {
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
                Text(verbatim: relativeText)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}
