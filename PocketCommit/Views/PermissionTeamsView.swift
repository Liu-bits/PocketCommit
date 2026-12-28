import SwiftUI

// MARK: - 我的权限（协作者权限检查）

/// 查我（或任意用户）在当前仓库的权限档位与能力清单。
/// 数据来自 collaborators/{username}/permission 接口，不是本地猜测。
struct MyPermissionView: View {
    let repo: Repository

    @State private var me: GitHubUser?
    @State private var result: CollaboratorPermissionResult?
    @State private var checkedLogin: String?
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var otherName = ""
    @State private var checkingOther = false

    var body: some View {
        List {
            if loading && result == nil {
                Section { SkeletonListView() }
            } else if result == nil, let errorMessage {
                Section {
                    ErrorRetryView(message: errorMessage) {
                        Task { await loadMine() }
                    }
                }
            } else if let result {
                Section("权限档位") {
                    permissionHeader(result)
                }
                Section("能做什么") {
                    if PermissionLogic.level(
                        permission: result.permission,
                        roleName: result.roleName).isUnknown {
                        Text("这是组织自定义角色，公开接口只给角色名、不给具体能做什么，这里不猜。实际权限以组织管理员的设置为准。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(PermissionLogic.capabilities(
                        for: PermissionLogic.level(permission: result.permission,
                                                   roleName: result.roleName)),
                            id: \.titleKey) { capability in
                        HStack(spacing: 10) {
                            Image(systemName: capability.allowed
                                  ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundStyle(capability.allowed
                                                 ? Theme.green : Theme.textSecondary)
                            Text(LocalizedStringKey(capability.titleKey))
                                .foregroundStyle(capability.allowed
                                                 ? Theme.textPrimary : Theme.textSecondary)
                        }
                    }
                    Text("这是权限档位层面的结论。分支保护和规则集还可能进一步限制推送与合并，实际操作被拒时以 GitHub 返回的原因准。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Section("查其他人的权限") {
                HStack(spacing: 10) {
                    TextField("GitHub 用户名", text: $otherName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await checkOther() } }
                    Button("检查") {
                        Task { await checkOther() }
                    }
                    .disabled(checkingOther
                              || !PermissionLogic.isCheckableUsername(otherName))
                }
                if checkingOther {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在检查…")
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                if let me, checkedLogin != nil, checkedLogin != me.login {
                    Button("回到我的权限") {
                        Task { await loadMine() }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("我的权限")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadMine() }
        .task { await loadMine() }
    }

    @ViewBuilder
    private func permissionHeader(_ result: CollaboratorPermissionResult) -> some View {
        let level = PermissionLogic.level(permission: result.permission,
                                          roleName: result.roleName)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                CachedAsyncImage(url: result.user?.avatarUrl ?? me?.avatarUrl) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "person.crop.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(width: 44, height: 44)
                .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(checkedLogin ?? me?.login ?? repo.fullName)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(repo.fullName)
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if let titleKey = PermissionLogic.titleKey(for: level) {
                    StatusBadge(text: LocalizedStringKey(titleKey),
                                color: level.rank >= 3 ? Theme.green
                                    : (level.rank >= 1 ? Theme.accent : Theme.orange))
                } else if case .unknown(let raw) = level {
                    // GitHub 给了没见过的角色名，原样显示不猜
                    StatusBadge(text: LocalizedStringKey(raw), color: Theme.orange)
                }
            }
            if let roleName = result.roleName, !roleName.isEmpty {
                Text(String(format: NSLocalizedString("GitHub 角色：%@", comment: ""),
                            roleName))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if level == .none {
                Text("不是这个仓库的协作者。公开仓库任何人都能看代码和提 Issue，但不能直接推送。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if repo.ownerLogin.lowercased() == (checkedLogin ?? me?.login ?? "").lowercased() {
                Text("这是仓库所有者，拥有全部权限。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func loadMine() async {
        loading = true
        defer { loading = false }
        do {
            let user = try await GitHubAPI.shared.currentUser()
            me = user
            result = try await GitHubAPI.shared.collaboratorPermission(
                repo: repo, username: user.login)
            checkedLogin = user.login
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func checkOther() async {
        let name = otherName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PermissionLogic.isCheckableUsername(name), !checkingOther else { return }
        checkingOther = true
        defer { checkingOther = false }
        do {
            result = try await GitHubAPI.shared.collaboratorPermission(
                repo: repo, username: name)
            checkedLogin = name
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            // 查失败保留上一次结果，把原因报出来，不假装查到了
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 组织团队

/// 组织团队列表：公开在前、秘密在后，点开看成员与仓库。
struct OrgTeamsView: View {
    let orgLogin: String

    @State private var teams: [OrgTeam] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var noAccess = false

    var body: some View {
        Group {
            if loading && teams.isEmpty {
                SkeletonListView()
            } else if noAccess {
                EmptyStateView(icon: "person.2.slash",
                               title: "看不到这个组织的团队",
                               message: "团队列表只有组织成员能看。如果你是成员却看不到，可能是登录授权范围不够，去 GitHub 网页确认。")
            } else if teams.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if teams.isEmpty {
                EmptyStateView(icon: "person.2",
                               title: "这个组织还没有团队",
                               message: "组织管理员在 GitHub 网页创建团队后，会出现在这里。")
            } else {
                List(teams) { team in
                    NavigationLink {
                        OrgTeamDetailView(orgLogin: orgLogin, team: team)
                    } label: {
                        teamRow(team)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("组织团队")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    @ViewBuilder
    private func teamRow(_ team: OrgTeam) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: team.isSecret ? "lock.fill" : "person.2.fill")
                    .foregroundStyle(Theme.accent)
                Text(team.name)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                if team.isSecret {
                    StatusBadge(text: "秘密团队", color: Theme.orange)
                }
                Spacer()
                if let permission = team.permission {
                    if let key = TeamLogic.permissionTitleKey(permission) {
                        StatusBadge(text: LocalizedStringKey(key), color: Theme.accent)
                    } else {
                        StatusBadge(text: LocalizedStringKey(permission),
                                    color: Theme.accent)
                    }
                }
            }
            Text("@\(orgLogin)/\(team.slug)")
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textSecondary)
            if let description = team.description, !description.isEmpty {
                Text(description)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            HStack(spacing: 12) {
                if let count = team.membersCount {
                    Label(String(format: NSLocalizedString("%lld 名成员", comment: ""),
                                 count),
                          systemImage: "person")
                }
                if let count = team.reposCount {
                    Label(String(format: NSLocalizedString("%lld 个仓库", comment: ""),
                                 count),
                          systemImage: "folder")
                }
                if let parent = team.parent?.name, !parent.isEmpty {
                    Label(String(format: NSLocalizedString("上级团队：%@", comment: ""),
                                 parent),
                          systemImage: "arrow.turn.up.right")
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            teams = try await GitHubAPI.shared.organizationTeams(login: orgLogin)
            errorMessage = nil
            noAccess = false
        } catch let error as GitHubError {
            // 不是组织成员时 GitHub 回 403/404，按看不到处理不刷错误
            var code = 0
            if case .http(let httpCode, _) = error { code = httpCode }
            if (code == 403 || code == 404), teams.isEmpty {
                noAccess = true
            } else if !error.isCancellationError {
                errorMessage = error.errorDescription
            }
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 团队详情：成员与仓库两段，独立加载互不拖垮。
struct OrgTeamDetailView: View {
    let orgLogin: String
    let team: OrgTeam

    @State private var members: [GitHubUser] = []
    @State private var repos: [Repository] = []
    @State private var membersError: String?
    @State private var reposError: String?
    @State private var loading = true
    @State private var query = ""

    private var visibleMembers: [GitHubUser] {
        OrgMemberLogic.filteredUsers(members, query: query)
    }
    private var visibleRepos: [Repository] {
        OrgMemberLogic.filteredRepos(repos, query: query)
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(team.name)
                        .font(.title3.bold())
                        .foregroundStyle(Theme.textPrimary)
                    Text("@\(orgLogin)/\(team.slug)")
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                    if let description = team.description, !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    if team.isSecret {
                        Text("秘密团队：只有团队成员和组织管理员能看到这个团队。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("团队成员") {
                if let membersError {
                    Text(membersError)
                        .foregroundStyle(Theme.red)
                        .font(.subheadline)
                } else if members.isEmpty {
                    Text(loading ? "正在加载…" : "这个团队还没有成员")
                        .foregroundStyle(Theme.textSecondary)
                } else if visibleMembers.isEmpty {
                    Text("已加载的成员里没有符合搜索的。")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(visibleMembers) { member in
                        NavigationLink {
                            ProfileView(login: member.login)
                        } label: {
                            HStack(spacing: 12) {
                                CachedAsyncImage(url: member.avatarUrl) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    Image(systemName: "person.crop.circle.fill")
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                .frame(width: 36, height: 36)
                                .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(member.name ?? member.login)
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(member.login)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                    }
                    if members.count >= 300 {
                        Text("只显示前 300 名成员，完整名单去 GitHub 网页看。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            Section("团队仓库") {
                if let reposError {
                    Text(reposError)
                        .foregroundStyle(Theme.red)
                        .font(.subheadline)
                } else if repos.isEmpty {
                    Text(loading ? "正在加载…" : "这个团队还没有能访问的仓库")
                        .foregroundStyle(Theme.textSecondary)
                } else if visibleRepos.isEmpty {
                    Text("已加载的仓库里没有符合搜索的。")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(visibleRepos) { repo in
                        NavigationLink {
                            RepoDetailView(repo: repo)
                        } label: {
                            RepoRow(repo: repo)
                        }
                    }
                    if repos.count >= 300 {
                        Text("只显示前 300 个仓库，完整列表去 GitHub 网页看。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(team.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索已加载成员与仓库")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            members = try await GitHubAPI.shared.teamMembers(
                org: orgLogin, slug: team.slug)
            membersError = nil
        } catch {
            if error.isCancellationError { return }
            membersError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        do {
            repos = try await GitHubAPI.shared.teamRepositories(
                org: orgLogin, slug: team.slug)
            reposError = nil
        } catch {
            if error.isCancellationError { return }
            reposError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
