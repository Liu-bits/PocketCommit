import SwiftUI

/// 仓库订阅设置：三档（全部动态/参与和提及时/忽略全部）逐档说明，
/// 点选即生效。自定义订阅（只收 Release 等）REST 接口没有，
/// 页脚如实说明并给 GitHub 网页入口，不做假开关。
struct RepoSubscriptionView: View {
    let repo: Repository
    /// 切换成功后回调，让仓库页眼睛图标同步
    var onChange: ((WatchSubscription?) -> Void)? = nil

    @State private var subscription: WatchSubscription?
    @State private var loaded = false
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var notice: String?

    private var currentState: RepoWatchState {
        WatchLogic.state(from: subscription)
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(repo.fullName)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    if loaded {
                        HStack(spacing: 6) {
                            Image(systemName: currentState.icon)
                            Text(currentState.titleKey)
                            if let createdAt = subscription?.createdAt {
                                Text("·")
                                Text(createdAt, style: .relative)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        if let reason = subscription?.reason, !reason.isEmpty {
                            if let key = WatchLogic.reasonTitleKey(reason) {
                                Text(LocalizedStringKey(key))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            } else {
                                Text(verbatim: reason)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取订阅状态…")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            if let notice {
                Section {
                    Text(notice)
                        .font(.subheadline)
                        .foregroundStyle(Theme.green)
                }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(Theme.red)
                }
            }

            Section("通知范围") {
                ForEach(RepoWatchState.allCases) { state in
                    Button {
                        Task { await apply(state) }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: state.icon)
                                .font(.title3)
                                .foregroundStyle(state == currentState
                                                 ? Theme.accent
                                                 : Theme.textSecondary)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(state.titleKey)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(state.detailKey)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                            if busy && state != currentState {
                                ProgressView().controlSize(.small)
                            } else if state == currentState && loaded {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy || !loaded)
                    .accessibilityAddTraits(state == currentState
                                            ? [.isSelected] : [])
                }
            }

            Section {
                Text("想只收某类动态（比如只收 Release）是 GitHub 网页上的「自定义」订阅，公开接口没有这个选项，App 里做不了。去网页的 Watch 下拉里选「自定义」即可，选好后这里会显示为全部动态。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Link(destination: URL(string: "https://github.com/\(repo.fullName)")!) {
                    Label("在 GitHub 网页打开这个仓库", systemImage: "safari")
                }
                Link(destination: URL(string: "https://github.com/settings/notifications")!) {
                    Label("GitHub 通知设置", systemImage: "bell.badge")
                }
            } header: {
                Text("自定义订阅")
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("订阅设置")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            subscription = try await GitHubAPI.shared.subscription(repo: repo)
            loaded = true
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            // 读不到就不让改，免得在不知道当前状态时乱切
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func apply(_ target: RepoWatchState) async {
        guard loaded, !busy,
              WatchLogic.needsChange(current: currentState, target: target)
        else { return }
        busy = true
        defer { busy = false }
        do {
            if let payload = target.payload {
                subscription = try await GitHubAPI.shared.setSubscription(
                    repo: repo, subscribed: payload.subscribed,
                    ignored: payload.ignored)
            } else {
                try await GitHubAPI.shared.deleteSubscription(repo: repo)
                subscription = nil
            }
            onChange?(subscription)
            notice = String(
                format: NSLocalizedString("已切换为「%@」", comment: ""),
                NSLocalizedString(target.titleStringKey, comment: ""))
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            notice = nil
        }
    }
}

/// 我 Watch 的仓库：GET /user/subscriptions 分页列表，可搜索，
/// 左滑取消 Watch 或改为忽略，点开进仓库。
struct WatchedReposView: View {
    @State private var repos: [Repository] = []
    @State private var page = 1
    @State private var loading = true
    @State private var loadingMore = false
    @State private var loadedOnce = false
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var query = ""
    @State private var busyIDs: Set<Int> = []

    private let pageSize = 50
    private var mayHaveMore: Bool { repos.count >= page * pageSize }
    private var visible: [Repository] {
        WatchedReposLogic.sorted(
            WatchedReposLogic.filtered(repos, query: query))
    }

    var body: some View {
        content
            .appBackground()
            .navigationTitle("我 Watch 的仓库")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索仓库")
            .refreshable { await load() }
            .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if loading && repos.isEmpty {
            SkeletonListView()
        } else if repos.isEmpty, let errorMessage {
            ErrorRetryView(message: errorMessage) {
                Task { await load() }
            }
        } else if loadedOnce && repos.isEmpty {
            EmptyStateView(
                icon: "eye.slash",
                title: "还没有 Watch 任何仓库",
                message: "Watch 一个仓库后，它的 Issue、PR、Release 等所有动态都会通知你。在仓库页点眼睛图标即可 Watch。")
        } else if visible.isEmpty {
            EmptyStateView(
                icon: "magnifyingglass",
                title: "没有匹配的仓库",
                message: "换个关键词，或者清空搜索看看全部。")
        } else {
            List {
                if let notice {
                    Section {
                        Text(notice)
                            .font(.subheadline)
                            .foregroundStyle(Theme.green)
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(Theme.red)
                    }
                }
                Section {
                    ForEach(visible) { repo in
                        NavigationLink {
                            RepoDetailView(repo: repo)
                        } label: {
                            RepoRow(repo: repo)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await unwatch(repo) }
                            } label: {
                                Label("取消 Watch", systemImage: "bell.slash")
                            }
                            .disabled(busyIDs.contains(repo.id))
                            Button {
                                Task { await ignore(repo) }
                            } label: {
                                Label("忽略", systemImage: "eye.slash")
                            }
                            .tint(Theme.orange)
                            .disabled(busyIDs.contains(repo.id))
                        }
                    }
                    if mayHaveMore && query.isEmpty {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            HStack {
                                Spacer()
                                if loadingMore {
                                    ProgressView().controlSize(.small)
                                }
                                Text("加载更多")
                                Spacer()
                            }
                        }
                        .disabled(loadingMore)
                    }
                } footer: {
                    Text("这里只列 Watch（全部动态）的仓库；设为忽略或默认的仓库不在这里。已加载 \(repos.count) 个。")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            repos = try await GitHubAPI.shared.watchedRepositories(
                page: 1, perPage: pageSize)
            page = 1
            loadedOnce = true
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !loadingMore, mayHaveMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await GitHubAPI.shared.watchedRepositories(
                page: page + 1, perPage: pageSize)
            repos = WatchedReposLogic.merged(existing: repos, page: next)
            page += 1
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func unwatch(_ repo: Repository) async {
        guard !busyIDs.contains(repo.id) else { return }
        busyIDs.insert(repo.id)
        defer { busyIDs.remove(repo.id) }
        do {
            try await GitHubAPI.shared.deleteSubscription(repo: repo)
            repos.removeAll { $0.id == repo.id }
            notice = String(
                format: NSLocalizedString("已取消 Watch %@", comment: ""),
                repo.fullName)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func ignore(_ repo: Repository) async {
        guard !busyIDs.contains(repo.id) else { return }
        busyIDs.insert(repo.id)
        defer { busyIDs.remove(repo.id) }
        do {
            _ = try await GitHubAPI.shared.setSubscription(
                repo: repo, subscribed: false, ignored: true)
            repos.removeAll { $0.id == repo.id }
            notice = String(
                format: NSLocalizedString("已忽略 %@，不再收它的通知",
                                          comment: ""),
                repo.fullName)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
