import SwiftUI

/// 个人主页：资料、关注者 / 正在关注、仓库列表。
/// login 为 nil 时显示当前登录用户。
struct ProfileView: View {
    var login: String? = nil
    @EnvironmentObject var auth: AuthService

    @State private var profile: GitHubUser?
    @State private var repos: [Repository] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var isFollowing: Bool?
    @State private var followBusy = false

    private var targetLogin: String? { login ?? auth.user?.login }
    private var isSelf: Bool {
        guard let targetLogin, let me = auth.user?.login else { return login == nil }
        return targetLogin == me
    }

    var body: some View {
        Group {
            if loading && profile == nil {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载主页…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let profile {
                List {
                    Section {
                        profileHeader(profile)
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
                    Section {
                        NavigationLink {
                            FollowingFeedView(login: profile.login,
                                              isSelf: isSelf)
                        } label: {
                            Label("关注动态", systemImage: "bolt")
                        }
                        if isSelf {
                            NavigationLink {
                                OrganizationsView()
                            } label: {
                                Label("我的组织", systemImage: "building.2")
                            }
                        }
                    }
                    Section("贡献图") {
                        ContributionGraphSection(login: profile.login)
                    }
                    Section("徽章与成就") {
                        ProfileHighlightsSection(login: profile.login)
                    }
                    Section("仓库") {
                        if repos.isEmpty {
                            Text("还没有公开仓库")
                                .foregroundStyle(Theme.textSecondary)
                        } else {
                            ForEach(repos) { repo in
                                NavigationLink {
                                    RepoDetailView(repo: repo)
                                } label: {
                                    RepoRow(repo: repo)
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage, title: "主页加载失败",
                               icon: "person.crop.circle.badge.exclamationmark") {
                    Task { await load() }
                }
            } else {
                EmptyStateView(icon: "person.crop.circle",
                               title: "正在加载主页…",
                               message: "下拉刷新重试。")
            }
        }
        .appBackground()
        .navigationTitle(isSelf ? LocalizedStringKey("我的")
                             : LocalizedStringKey(profile?.login ?? "主页"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: targetLogin) { await load() }
    }

    @ViewBuilder
    private func profileHeader(_ profile: GitHubUser) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                CachedAsyncImage(url: profile.avatarUrl) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Theme.surfaceElevated)
                }
                .frame(width: 64, height: 64)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name.flatMap { $0.isEmpty ? nil : $0 } ?? profile.login)
                        .font(.title3.bold())
                        .foregroundStyle(Theme.textPrimary)
                    Text("@\(profile.login)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                    if let created = profile.createdAt {
                        Text(String(format: NSLocalizedString("%@ 加入 GitHub", comment: ""),
                                    created.formatted(date: .abbreviated, time: .omitted)))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                if !isSelf {
                    Button {
                        Task { await toggleFollow(profile.login) }
                    } label: {
                        if followBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(LocalizedStringKey(isFollowing == true ? "已关注" : "关注"))
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(isFollowing == true ? Theme.textSecondary : Theme.green)
                    .disabled(followBusy || isFollowing == nil)
                }
            }

            if let bio = profile.bio, !bio.isEmpty {
                Text(bio)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
            }
            HStack(spacing: 14) {
                if let company = profile.company, !company.isEmpty {
                    Label(company, systemImage: "building.2")
                }
                if let location = profile.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 12) {
                NavigationLink {
                    UserListView(login: profile.login, kind: .followers)
                } label: {
                    statCell(value: profile.followers ?? 0, label: "关注者")
                }
                NavigationLink {
                    UserListView(login: profile.login, kind: .following)
                } label: {
                    statCell(value: profile.following ?? 0, label: "正在关注")
                }
                statCell(value: profile.publicRepos ?? repos.count, label: "公开仓库")
            }
        }
        .padding(.vertical, 4)
    }

    private func statCell(value: Int, label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .cardStyle(cornerRadius: 14)
    }

    private func load() async {
        guard let targetLogin else {
            // 自己的资料还没拉到时先等 auth 刷新
            loading = true
            return
        }
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            async let fetchedProfile = GitHubAPI.shared.userProfile(login: targetLogin)
            async let fetchedRepos = GitHubAPI.shared.userRepositories(login: targetLogin)
            profile = try await fetchedProfile
            do {
                repos = try await fetchedRepos
            } catch {
                if error.isCancellationError { return }
                // 仓库拉取失败不能显示成「还没有公开仓库」
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
            if !isSelf {
                do {
                    isFollowing = try await GitHubAPI.shared.isFollowing(
                        login: targetLogin)
                } catch {
                    if error.isCancellationError { return }
                    // 查不到关注状态保持未知（按钮禁用），不能假装没关注
                    isFollowing = nil
                    errorMessage = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                }
            }
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func toggleFollow(_ login: String) async {
        guard !followBusy, let current = isFollowing else { return }
        followBusy = true
        defer { followBusy = false }
        do {
            if current {
                try await GitHubAPI.shared.unfollow(login: login)
                isFollowing = false
                notice = String(format: NSLocalizedString("已取消关注 %@", comment: ""), login)
            } else {
                try await GitHubAPI.shared.follow(login: login)
                isFollowing = true
                notice = String(format: NSLocalizedString("已关注 %@", comment: ""), login)
            }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 关注者 / 正在关注列表，点用户进其主页。
struct UserListView: View {
    let login: String
    let kind: Kind

    enum Kind {
        case followers, following
        var title: LocalizedStringKey {
            self == .followers ? "关注者" : "正在关注"
        }
    }

    @State private var users: [GitHubUser] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && users.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if users.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if users.isEmpty {
                EmptyStateView(icon: "person.2",
                               title: kind == .followers ? "还没有关注者" : "还没有关注任何人",
                               message: "这里暂时是空的。")
            } else {
                List(users) { user in
                    NavigationLink {
                        ProfileView(login: user.login)
                    } label: {
                        HStack(spacing: 12) {
                            CachedAsyncImage(url: user.avatarUrl) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Circle().fill(Theme.surfaceElevated)
                            }
                            .frame(width: 40, height: 40)
                            .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(user.name.flatMap { $0.isEmpty ? nil : $0 } ?? user.login)
                                    .foregroundStyle(Theme.textPrimary)
                                Text("@\(user.login)")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            users = kind == .followers
                ? try await GitHubAPI.shared.followers(login: login)
                : try await GitHubAPI.shared.following(login: login)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
