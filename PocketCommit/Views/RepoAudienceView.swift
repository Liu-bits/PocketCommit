import SwiftUI

/// 仓库星标者与 Fork 列表：星标者带星标时间，Fork 可按最新/最早/星标最多排序。
/// 两边都分页加载（每页 50），总数口径来自仓库计数，与列表条数可能有出入时如实标注。
struct RepoAudienceView: View {
    let repo: Repository
    var initialTab: Tab = .stargazers

    enum Tab: String, CaseIterable, Identifiable {
        case stargazers, forks
        var id: String { rawValue }
        var titleKey: LocalizedStringKey {
            self == .stargazers ? "星标者" : "Fork 列表"
        }
    }

    @State private var tab: Tab = .stargazers
    @State private var didApplyInitialTab = false

    // 星标者
    @State private var stargazers: [StargazerEntry] = []
    @State private var stargazerPage = 1
    @State private var stargazersMayHaveMore = false
    @State private var stargazersLoading = true
    @State private var stargazersLoadingMore = false
    @State private var stargazersError: String?
    @State private var stargazersLoadedOnce = false

    // Fork
    @State private var forks: [Repository] = []
    @State private var forkSort: ForkSort = .newest
    @State private var forkPage = 1
    @State private var forksMayHaveMore = false
    @State private var forksLoading = false
    @State private var forksLoadingMore = false
    @State private var forksError: String?
    @State private var forksLoadedOnce = false

    private let perPage = 50

    var body: some View {
        VStack(spacing: 0) {
            Picker("星标者与 Fork", selection: $tab) {
                ForEach(Tab.allCases) { item in
                    Text(item.titleKey).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if tab == .stargazers {
                stargazerList
            } else {
                forkList
            }
        }
        .appBackground()
        .navigationTitle("星标者与 Fork")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !didApplyInitialTab {
                tab = initialTab
                didApplyInitialTab = true
            }
            await loadStargazers()
            if initialTab == .forks { await loadForks() }
        }
        .onChange(of: tab) { _, newTab in
            // 切到 Fork 才拉 Fork，没切过不白发请求
            if newTab == .forks, !forksLoadedOnce {
                Task { await loadForks() }
            }
        }
    }

    // MARK: - 星标者

    @ViewBuilder
    private var stargazerList: some View {
        if stargazersLoading && stargazers.isEmpty {
            SkeletonListView()
        } else if stargazers.isEmpty, let stargazersError {
            ErrorRetryView(message: stargazersError, title: "星标者加载失败") {
                Task { await loadStargazers() }
            }
        } else if stargazers.isEmpty {
            EmptyStateView(
                icon: "star",
                title: "还没有星标者",
                message: "有人给这个仓库点星标后，会出现在这里。")
        } else {
            List {
                if let stargazersError {
                    Section {
                        Text(stargazersError)
                            .foregroundStyle(Theme.red)
                            .font(.subheadline)
                    }
                }
                Section {
                    ForEach(stargazers) { entry in
                        NavigationLink {
                            ProfileView(login: entry.user.login)
                        } label: {
                            stargazerRow(entry)
                        }
                    }
                    if stargazersMayHaveMore {
                        loadMoreButton(loading: stargazersLoadingMore) {
                            Task { await loadMoreStargazers() }
                        }
                    }
                } header: {
                    Text(String(format: NSLocalizedString(
                        "共 %lld 位星标者，已加载 %lld 位", comment: ""),
                        repo.stargazersCount, stargazers.count))
                } footer: {
                    Text("星标时间来自 GitHub。总数是仓库计数，与列表条数可能有出入。")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable { await loadStargazers() }
        }
    }

    private func stargazerRow(_ entry: StargazerEntry) -> some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: entry.user.avatarUrl) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Circle().fill(Theme.surfaceElevated)
            }
            .frame(width: 40, height: 40)
            .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.user.name.flatMap { $0.isEmpty ? nil : $0 }
                     ?? entry.user.login)
                    .foregroundStyle(Theme.textPrimary)
                Text("@\(entry.user.login)")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
            if let starredAt = entry.starredAt {
                VStack(alignment: .trailing, spacing: 2) {
                    Label("星标于", systemImage: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                    Text(starredAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Fork

    @ViewBuilder
    private var forkList: some View {
        VStack(spacing: 0) {
            Picker("Fork 排序", selection: $forkSort) {
                ForEach(ForkSort.allCases) { sort in
                    Text(sort.titleKey).tag(sort)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .onChange(of: forkSort) { _, _ in
                Task { await loadForks() }
            }

            if forksLoading && forks.isEmpty {
                SkeletonListView()
            } else if forks.isEmpty, let forksError {
                ErrorRetryView(message: forksError, title: "Fork 列表加载失败") {
                    Task { await loadForks() }
                }
            } else if forks.isEmpty && forksLoadedOnce {
                EmptyStateView(
                    icon: "arrow.triangle.branch",
                    title: "还没有 Fork",
                    message: "有人 Fork 这个仓库后，会出现在这里。")
            } else {
                List {
                    if let forksError {
                        Section {
                            Text(forksError)
                                .foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                    Section {
                        ForEach(forks) { fork in
                            NavigationLink {
                                RepoDetailView(repo: fork)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    RepoRow(repo: fork)
                                    if let createdAt = fork.createdAt {
                                        Text(String(format: NSLocalizedString(
                                            "Fork 于 %@", comment: ""),
                                            createdAt.formatted(
                                                date: .abbreviated, time: .omitted)))
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                            }
                        }
                        if forksMayHaveMore {
                            loadMoreButton(loading: forksLoadingMore) {
                                Task { await loadMoreForks() }
                            }
                        }
                    } header: {
                        Text(String(format: NSLocalizedString(
                            "共 %lld 个 Fork，已加载 %lld 个", comment: ""),
                            repo.forksCount ?? forks.count, forks.count))
                    } footer: {
                        if let top = AudienceLogic.mostStarredFork(forks),
                           top.stargazersCount > 0 {
                            Text(String(format: NSLocalizedString(
                                "已加载的 Fork 共获得 %lld 个星标，最多的是 %@（%lld）。",
                                comment: ""),
                                AudienceLogic.forksTotalStars(forks),
                                top.fullName, top.stargazersCount))
                        } else {
                            Text("Fork 的星标数与仓库计数可能有出入，以 GitHub 为准。")
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await loadForks() }
            }
        }
    }

    private func loadMoreButton(loading: Bool,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if loading {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("正在加载…")
                }
            } else {
                Text("加载更多")
            }
        }
        .disabled(loading)
    }

    // MARK: - 加载

    private func loadStargazers() async {
        stargazersLoading = true
        defer { stargazersLoading = false }
        do {
            let first = try await GitHubAPI.shared.stargazers(
                repo: repo, page: 1, perPage: perPage)
            stargazers = AudienceLogic.mergedStargazers([], first)
            stargazerPage = 1
            stargazersMayHaveMore = PaginationLogic.hasMore(
                receivedCount: first.count, perPage: perPage)
            stargazersError = nil
            stargazersLoadedOnce = true
        } catch {
            if error.isCancellationError { return }
            stargazersError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMoreStargazers() async {
        guard !stargazersLoadingMore, stargazersMayHaveMore else { return }
        stargazersLoadingMore = true
        defer { stargazersLoadingMore = false }
        do {
            let next = try await GitHubAPI.shared.stargazers(
                repo: repo, page: stargazerPage + 1, perPage: perPage)
            stargazers = AudienceLogic.mergedStargazers(stargazers, next)
            stargazerPage += 1
            stargazersMayHaveMore = PaginationLogic.hasMore(
                receivedCount: next.count, perPage: perPage)
            stargazersError = nil
        } catch {
            if error.isCancellationError { return }
            stargazersError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadForks() async {
        forksLoading = true
        defer { forksLoading = false }
        let sortAtStart = forkSort
        do {
            let first = try await GitHubAPI.shared.forks(
                repo: repo, sort: sortAtStart, page: 1, perPage: perPage)
            // 加载期间用户又切了排序，旧结果不覆盖新排序的列表
            guard sortAtStart == forkSort else { return }
            forks = PaginationLogic.merged([], first, id: \.id)
            forkPage = 1
            forksMayHaveMore = PaginationLogic.hasMore(
                receivedCount: first.count, perPage: perPage)
            forksError = nil
            forksLoadedOnce = true
        } catch {
            if error.isCancellationError { return }
            guard sortAtStart == forkSort else { return }
            forksError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            forksLoadedOnce = true
        }
    }

    private func loadMoreForks() async {
        guard !forksLoadingMore, forksMayHaveMore else { return }
        forksLoadingMore = true
        defer { forksLoadingMore = false }
        let sortAtStart = forkSort
        do {
            let next = try await GitHubAPI.shared.forks(
                repo: repo, sort: sortAtStart, page: forkPage + 1,
                perPage: perPage)
            guard sortAtStart == forkSort else { return }
            forks = PaginationLogic.merged(forks, next, id: \.id)
            forkPage += 1
            forksMayHaveMore = PaginationLogic.hasMore(
                receivedCount: next.count, perPage: perPage)
            forksError = nil
        } catch {
            if error.isCancellationError { return }
            forksError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
