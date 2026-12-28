import SwiftUI

/// 仓库管理：协作者邀请/移除、分支保护、Webhook、部署四个入口。
/// 挂在仓库设置的「管理」页签下；多数接口需要仓库 admin 权限，
/// 没权限时各页如实显示 GitHub 的拒绝原因，不假装能用。
struct RepoAdminView: View {
    let repo: Repository

    var body: some View {
        List {
            Section {
                NavigationLink {
                    CollaboratorsManageView(repo: repo)
                } label: {
                    adminRow(icon: "person.2.fill", color: Theme.accent,
                             title: "协作者",
                             subtitle: "邀请、移除协作者，查看待接受的邀请")
                }
                NavigationLink {
                    BranchProtectionView(repo: repo)
                } label: {
                    adminRow(icon: "shield.fill", color: Theme.green,
                             title: "分支保护",
                             subtitle: "查看每个分支的保护规则")
                }
                NavigationLink {
                    WebhooksView(repo: repo)
                } label: {
                    adminRow(icon: "bolt.horizontal.fill", color: Theme.orange,
                             title: "Webhook",
                             subtitle: "查看回调地址、事件与最近投递结果")
                }
                NavigationLink {
                    DeploymentsView(repo: repo)
                } label: {
                    adminRow(icon: "shippingbox.fill", color: Theme.accent,
                             title: "部署",
                             subtitle: "查看部署记录与每次部署的状态")
                }
            } footer: {
                Text("协作者、分支保护和 Webhook 需要仓库管理员权限；没有权限时 GitHub 会拒绝，App 会显示原因。")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func adminRow(icon: String, color: Color,
                          title: LocalizedStringKey,
                          subtitle: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .padding(8)
                .glassEffect(.regular, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// 管理页共用小头像。
private struct AdminAvatar: View {
    let url: URL?
    var body: some View {
        CachedAsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.circle.fill")
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(width: 32, height: 32)
        .clipShape(Circle())
        .glassEffect(.regular, in: Circle())
    }
}

// MARK: - 协作者邀请 / 移除

struct CollaboratorsManageView: View {
    let repo: Repository

    @State private var collaborators: [Collaborator] = []
    @State private var invitations: [RepoInvitation] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var invitationsError: String?
    @State private var notice: String?
    @State private var showInvite = false
    @State private var inviteName = ""
    @State private var invitePermission: CollaboratorPermission = .push
    @State private var inviting = false
    @State private var toRemove: Collaborator?
    @State private var removingLogin: String?
    @State private var toCancel: RepoInvitation?
    @State private var busyInvitationID: Int?

    private var trimmedInviteName: String {
        inviteName.trimmingCharacters(in: .whitespaces)
    }
    private var inviteNameValid: Bool {
        InputValidation.isValidGitHubUsername(trimmedInviteName)
    }

    var body: some View {
        Group {
            if loading && collaborators.isEmpty && invitations.isEmpty {
                SkeletonListView()
            } else if collaborators.isEmpty && invitations.isEmpty,
                      let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else {
                list
            }
        }
        .appBackground()
        .navigationTitle("协作者")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showInvite = true
                } label: {
                    Image(systemName: "person.badge.plus")
                }
                .accessibilityLabel("邀请协作者")
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showInvite) { inviteSheet }
        .confirmationDialog("移除这位协作者？",
                            isPresented: Binding(
                                get: { toRemove != nil },
                                set: { if !$0 { toRemove = nil } }),
                            titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                if let person = toRemove {
                    Task { await remove(person) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let person = toRemove {
                Text(String(format: NSLocalizedString(
                    "移除后 %@ 会立刻失去这个仓库的访问权。", comment: ""),
                    person.login))
            }
        }
        .confirmationDialog("撤销这条邀请？",
                            isPresented: Binding(
                                get: { toCancel != nil },
                                set: { if !$0 { toCancel = nil } }),
                            titleVisibility: .visible) {
            Button("撤销邀请", role: .destructive) {
                if let invitation = toCancel {
                    Task { await cancel(invitation) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let invitation = toCancel, let login = invitation.invitee?.login {
                Text(String(format: NSLocalizedString(
                    "撤销后 %@ 就不能再用这条邀请加入仓库。", comment: ""), login))
            }
        }
    }

    private var list: some View {
        List {
            if let notice {
                Section { Text(notice).foregroundStyle(Theme.green).font(.subheadline) }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline) }
            }
            Section("协作者") {
                if collaborators.isEmpty {
                    Text("这个仓库没有协作者").foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(collaborators) { person in
                        HStack(spacing: 12) {
                            AdminAvatar(url: person.avatarUrl)
                            Text(person.login).foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if person.login == repo.ownerLogin {
                                StatusBadge(text: "所有者", color: Theme.orange)
                            } else {
                                StatusBadge(
                                    text: LocalizedStringKey(person.permissionText),
                                    color: Theme.accent)
                            }
                        }
                        .padding(.vertical, 2)
                        .swipeActions {
                            if person.login != repo.ownerLogin {
                                Button(role: .destructive) {
                                    toRemove = person
                                } label: {
                                    Label("移除", systemImage: "person.badge.minus")
                                }
                                .disabled(removingLogin == person.login)
                            }
                        }
                    }
                }
            }
            Section {

                if let invitationsError {
                    Text(invitationsError)
                        .foregroundStyle(Theme.red).font(.subheadline)
                } else if invitations.isEmpty {
                    Text("没有待接受的邀请").foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(invitations) { invitation in
                        HStack(spacing: 12) {
                            AdminAvatar(url: invitation.invitee?.avatarUrl)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(invitation.invitee?.login
                                     ?? NSLocalizedString("未知用户", comment: ""))
                                    .foregroundStyle(Theme.textPrimary)
                                if let created = invitation.createdAt {
                                    Text(created, style: .relative)
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            Spacer()
                            if invitation.expired == true {
                                StatusBadge(text: "已过期", color: Theme.red)
                            } else {
                                StatusBadge(
                                    text: LocalizedStringKey(invitation.permissionText),
                                    color: Theme.orange)
                            }
                        }
                        .padding(.vertical, 2)
                        .swipeActions {
                            Button(role: .destructive) {
                                toCancel = invitation
                            } label: {
                                Label("撤销邀请", systemImage: "xmark.circle")
                            }
                            .disabled(busyInvitationID == invitation.id)
                        }
                        .contextMenu {
                            ShareLink(item: InvitationLogic.shareText(
                                repoFullName: repo.fullName,
                                inviteeLogin: invitation.invitee?.login,
                                permissionText: invitation.permissionText,
                                htmlURL: invitation.htmlUrl)) {
                                Label("分享邀请提醒", systemImage: "square.and.arrow.up")
                            }
                            if let url = invitation.htmlUrl {
                                Button {
                                    UIPasteboard.general.string = url.absoluteString
                                } label: {
                                    Label("复制邀请链接", systemImage: "link")
                                }
                            }
                            if let login = invitation.invitee?.login {
                                Button {
                                    Task { await resend(invitation, login: login) }
                                } label: {
                                    Label("重新邀请", systemImage: "arrow.clockwise")
                                }
                                .disabled(busyInvitationID == invitation.id)
                            }
                        }
                    }
                }
            } header: {
                Text("待接受的邀请")
            } footer: {
                let sum = InvitationLogic.summary(invitations)
                if sum.pending + sum.expired > 0 {
                    Text(String(format: NSLocalizedString(
                        "待接受 %lld 条，已过期 %lld 条。长按邀请可以分享提醒、复制链接或重新邀请；GitHub 没有生成邀请链接的接口，链接来自邀请本身。",
                        comment: ""), sum.pending, sum.expired))
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var inviteSheet: some View {
        NavigationStack {
            Form {
                Section("邀请协作者") {
                    TextField("GitHub 用户名", text: $inviteName)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    if !trimmedInviteName.isEmpty && !inviteNameValid {
                        Text("用户名只能含字母、数字和连字符，不能以连字符开头或结尾")
                            .font(.caption).foregroundStyle(Theme.red)
                    }
                    Picker("权限", selection: $invitePermission) {
                        ForEach(CollaboratorPermission.allCases) { permission in
                            Text(verbatim: permission.label).tag(permission)
                        }
                    }
                    Text("权限档位只对组织仓库生效；个人仓库邀请对方接受后默认可推送。邀请需要仓库管理员权限。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.red) }
                }
            }
            .navigationTitle("邀请协作者")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showInvite = false }
                        .disabled(inviting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(inviting ? "发送中…" : "发送邀请") {
                        Task { await invite() }
                    }
                    .disabled(inviting || !inviteNameValid)
                }
            }
            .interactiveDismissDisabled(inviting)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        async let collabs: Void = loadCollaborators()
        async let invites: Void = loadInvitations()
        _ = await (collabs, invites)
    }

    private func loadCollaborators() async {
        do {
            collaborators = try await GitHubAPI.shared.collaborators(repo: repo)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadInvitations() async {
        do {
            invitations = InvitationLogic.sorted(
                try await GitHubAPI.shared.repoInvitations(repo: repo))
            invitationsError = nil
        } catch {
            if error.isCancellationError { return }
            invitationsError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func invite() async {
        inviting = true
        defer { inviting = false }
        do {
            let invited = try await GitHubAPI.shared.inviteCollaborator(
                repo: repo, username: trimmedInviteName,
                permission: invitePermission)
            notice = invited
                ? String(format: NSLocalizedString(
                    "已向 %@ 发送邀请，对方接受后成为协作者", comment: ""),
                    trimmedInviteName)
                : String(format: NSLocalizedString(
                    "%@ 已是协作者，权限已更新", comment: ""), trimmedInviteName)
            errorMessage = nil
            inviteName = ""
            showInvite = false
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func remove(_ person: Collaborator) async {
        removingLogin = person.login
        defer { removingLogin = nil }
        do {
            try await GitHubAPI.shared.removeCollaborator(
                repo: repo, username: person.login)
            notice = String(format: NSLocalizedString(
                "已移除协作者 %@", comment: ""), person.login)
            errorMessage = nil
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 重新邀请：GitHub 没有重发接口，再 PUT 一次邀请。
    /// 权限档位认不出时按可推送（个人仓库默认档）发，不猜更高权限。
    private func resend(_ invitation: RepoInvitation,
                        login: String) async {
        busyInvitationID = invitation.id
        defer { busyInvitationID = nil }
        do {
            _ = try await GitHubAPI.shared.inviteCollaborator(
                repo: repo, username: login,
                permission: InvitationLogic.collaboratorPermission(
                    fromPermissions: invitation.permissions) ?? .push)
            notice = String(format: NSLocalizedString(
                "已重新向 %@ 发送邀请", comment: ""), login)
            errorMessage = nil
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func cancel(_ invitation: RepoInvitation) async {
        busyInvitationID = invitation.id
        defer { busyInvitationID = nil }
        do {
            try await GitHubAPI.shared.cancelRepoInvitation(
                repo: repo, invitationID: invitation.id)
            notice = NSLocalizedString("已撤销邀请", comment: "")
            errorMessage = nil
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 分支保护规则（查看）

struct BranchProtectionView: View {
    let repo: Repository

    @State private var branches: [Branch] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && branches.isEmpty {
                SkeletonListView()
            } else if branches.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if branches.isEmpty {
                EmptyStateView(icon: "arrow.triangle.branch",
                               title: "没有分支",
                               message: "这个仓库还没有分支。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(Theme.red).font(.subheadline)
                        }
                    }
                    Section {
                        ForEach(branches) { branch in
                            NavigationLink {
                                BranchProtectionDetailView(repo: repo,
                                                           branch: branch)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: branch.isProtected
                                          ? "shield.fill" : "shield.slash")
                                        .foregroundStyle(branch.isProtected
                                                         ? Theme.green
                                                         : Theme.textSecondary)
                                    Text(branch.name)
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    if branch.name == repo.defaultBranch {
                                        StatusBadge(text: "默认", color: Theme.accent)
                                    }
                                    StatusBadge(
                                        text: branch.isProtected ? "已保护" : "未保护",
                                        color: branch.isProtected
                                            ? Theme.green : Theme.textSecondary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    } footer: {
                        Text("点分支看保护规则详情。规则只能查看，修改请到 GitHub 网页的仓库设置里。")
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("分支保护")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            branches = try await GitHubAPI.shared.branches(repo: repo)
                .sorted { lhs, rhs in
                    if lhs.name == repo.defaultBranch { return true }
                    if rhs.name == repo.defaultBranch { return false }
                    return lhs.name < rhs.name
                }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct BranchProtectionDetailView: View {
    let repo: Repository
    let branch: Branch

    @State private var protection: BranchProtection?
    @State private var loaded = false
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var forbidden = false

    var body: some View {
        Group {
            if loading && !loaded {
                SkeletonListView(rows: 4)
            } else if forbidden {
                EmptyStateView(
                    icon: "lock",
                    title: "没有查看保护规则的权限",
                    message: "分支保护规则需要仓库管理员权限才能查看。")
            } else if let errorMessage, !loaded {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if let protection {
                detailList(protection)
            } else {
                EmptyStateView(
                    icon: "shield.slash",
                    title: "这个分支没有保护规则",
                    message: "任何有推送权限的人都可以直接推送、强推或删除这个分支。要加保护请到 GitHub 网页的仓库设置里。")
            }
        }
        .appBackground()
        .navigationTitle(branch.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func detailList(_ protection: BranchProtection) -> some View {
        List {
            Section("已启用的保护") {
                if protection.enabledFeatures.isEmpty {
                    Text("保护规则存在，但没有启用任何一项")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(protection.enabledFeatures, id: \.self) { feature in
                        Label(featureLabel(feature),
                              systemImage: "checkmark.shield.fill")
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
            }
            if let reviews = protection.requiredPullRequestReviews {
                Section("合并前审查") {
                    if let count = reviews.requiredApprovingReviewCount {
                        detailRow(title: "需要的批准数", value: "\(count)")
                    }
                    detailRow(title: "代码所有者必须审查",
                              value: yesNo(reviews.requireCodeOwnerReviews))
                    detailRow(title: "新推送后批准失效",
                              value: yesNo(reviews.dismissStaleReviews))
                    detailRow(title: "最后一次推送需他人批准",
                              value: yesNo(reviews.requireLastPushApproval))
                }
            }
            if let checks = protection.requiredStatusChecks {
                Section("必须通过的状态检查") {
                    detailRow(title: "分支必须与目标分支同步",
                              value: yesNo(checks.strict))
                    if checks.requiredContexts.isEmpty {
                        Text("没有指定具体的检查项")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        ForEach(checks.requiredContexts, id: \.self) { context in
                            Label(context, systemImage: "checkmark.circle")
                                .foregroundStyle(Theme.textPrimary)
                        }
                    }
                }
            }
            if let restrictions = protection.restrictions,
               !restrictions.actorNames.isEmpty {
                Section("只有这些人可以推送") {
                    ForEach(restrictions.actorNames, id: \.self) { name in
                        Label(name, systemImage: "person.fill")
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
            }
            Section {
                Text("规则只能查看，修改请到 GitHub 网页的仓库设置里。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func detailRow(title: LocalizedStringKey, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(verbatim: value).foregroundStyle(Theme.textSecondary)
        }
    }

    private func yesNo(_ value: Bool?) -> String {
        value == true
            ? NSLocalizedString("是", comment: "")
            : NSLocalizedString("否", comment: "")
    }

    private func featureLabel(_ feature: String) -> LocalizedStringKey {
        switch feature {
        case "pr_reviews": return "合并前必须通过审查"
        case "status_checks": return "合并前状态检查必须通过"
        case "enforce_admins": return "管理员也受规则约束"
        case "restrictions": return "限制谁可以推送"
        case "linear_history": return "要求线性提交历史"
        case "conversation_resolution": return "讨论必须全部解决才能合并"
        case "forbid_force_push": return "禁止强推"
        case "forbid_deletion": return "禁止删除分支"
        case "block_creations": return "禁止新建匹配的分支"
        case "lock_branch": return "分支已锁定（只读）"
        case "fork_syncing": return "允许 Fork 同步上游"
        default: return LocalizedStringKey(feature)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            protection = try await GitHubAPI.shared.branchProtection(
                repo: repo, branch: branch.name)
            loaded = true
            forbidden = false
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            if case GitHubError.http(let code, _) = error, code == 403 {
                forbidden = true
                loaded = true
            } else {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

// MARK: - Webhook（查看 / 测试 ping）

struct WebhooksView: View {
    let repo: Repository

    @State private var hooks: [RepoHook] = []
    @State private var loading = true
    @State private var loaded = false
    @State private var errorMessage: String?
    @State private var forbidden = false
    @State private var notice: String?
    @State private var pingingID: Int?

    var body: some View {
        Group {
            if loading && !loaded {
                SkeletonListView()
            } else if forbidden {
                EmptyStateView(
                    icon: "lock",
                    title: "没有查看 Webhook 的权限",
                    message: "Webhook 需要仓库管理员权限才能查看。")
            } else if hooks.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if hooks.isEmpty {
                EmptyStateView(
                    icon: "bolt.horizontal",
                    title: "还没有 Webhook",
                    message: "Webhook 会在仓库有事件时通知你的服务器。新建请到 GitHub 网页的仓库设置里。")
            } else {
                list
            }
        }
        .appBackground()
        .navigationTitle("Webhook")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private var list: some View {
        List {
            if let notice {
                Section { Text(notice).foregroundStyle(Theme.green).font(.subheadline) }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline) }
            }
            Section {
                ForEach(hooks) { hook in
                    hookRow(hook)
                }
            } footer: {
                Text("发送测试 ping 会向回调地址发一个 ping 事件，结果可在 GitHub 网页的 Recent Deliveries 里看。新建和修改 Webhook 请到网页。")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func hookRow(_ hook: RepoHook) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.fill")
                    .foregroundStyle(hook.isActive ? Theme.orange
                                     : Theme.textSecondary)
                Text(hook.displayHost)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                StatusBadge(text: hook.isActive ? "已启用" : "已停用",
                            color: hook.isActive ? Theme.green
                            : Theme.textSecondary)
            }
            if let url = hook.config?.url, !url.isEmpty {
                Text(verbatim: url)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            if let events = hook.events, !events.isEmpty {
                Text(String(format: NSLocalizedString("事件：%@", comment: ""),
                            events.joined(separator: ", ")))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 10) {
                lastResponseLabel(hook)
                Spacer()
                Button {
                    Task { await ping(hook) }
                } label: {
                    if pingingID == hook.id {
                        ProgressView()
                    } else {
                        Label("发送测试 ping", systemImage: "paperplane")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.glass)
                .disabled(pingingID != nil)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func lastResponseLabel(_ hook: RepoHook) -> some View {
        if let last = hook.lastResponse, last.hasDelivered {
            Label(
                last.isSuccess
                    ? String(format: NSLocalizedString(
                        "最近投递成功（%lld）", comment: ""), last.code ?? 0)
                    : String(format: NSLocalizedString(
                        "最近投递失败（%lld）", comment: ""), last.code ?? 0),
                systemImage: last.isSuccess
                    ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(last.isSuccess ? Theme.green : Theme.red)
        } else {
            Label("尚未投递", systemImage: "clock")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            hooks = try await GitHubAPI.shared.repoHooks(repo: repo)
            loaded = true
            forbidden = false
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            loaded = true
            if case GitHubError.http(let code, _) = error,
               code == 403 || code == 404 {
                forbidden = true
            } else {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func ping(_ hook: RepoHook) async {
        pingingID = hook.id
        defer { pingingID = nil }
        do {
            try await GitHubAPI.shared.pingRepoHook(repo: repo, hookID: hook.id)
            notice = String(format: NSLocalizedString(
                "已向 %@ 发送测试 ping", comment: ""), hook.displayHost)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 部署（Deployments）

struct DeploymentsView: View {
    let repo: Repository

    @State private var deployments: [Deployment] = []
    @State private var loading = true
    @State private var loaded = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && !loaded {
                SkeletonListView()
            } else if deployments.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if deployments.isEmpty {
                EmptyStateView(
                    icon: "shippingbox",
                    title: "还没有部署记录",
                    message: "通过 GitHub 部署 API 或 Actions 环境部署后，这里会显示记录。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(Theme.red).font(.subheadline)
                        }
                    }
                    ForEach(deployments) { deployment in
                        NavigationLink {
                            DeploymentDetailView(repo: repo,
                                                 deployment: deployment)
                        } label: {
                            deploymentRow(deployment)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("部署")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func deploymentRow(_ deployment: Deployment) -> some View {
        HStack(spacing: 12) {
            AdminAvatar(url: deployment.creator?.avatarUrl)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(deployment.environmentName)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    if deployment.productionEnvironment == true {
                        StatusBadge(text: "生产环境", color: Theme.orange)
                    }
                }
                Text(deploymentSubtitle(deployment))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if let created = deployment.createdAt {
                Text(created, style: .relative)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func deploymentSubtitle(_ deployment: Deployment) -> String {
        var parts: [String] = []
        if let ref = deployment.ref, !ref.isEmpty { parts.append(ref) }
        if !deployment.shortSHA.isEmpty { parts.append(deployment.shortSHA) }
        if let login = deployment.creator?.login { parts.append(login) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            deployments = try await GitHubAPI.shared.deployments(repo: repo)
            loaded = true
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            loaded = true
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct DeploymentDetailView: View {
    let repo: Repository
    let deployment: Deployment

    @State private var statuses: [DeploymentStatus] = []
    @State private var loading = true
    @State private var loaded = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section("部署") {
                infoRow(title: "环境", value: deployment.environmentName)
                if let ref = deployment.ref, !ref.isEmpty {
                    infoRow(title: "引用", value: ref)
                }
                if !deployment.shortSHA.isEmpty {
                    infoRow(title: "提交", value: deployment.shortSHA)
                }
                if let login = deployment.creator?.login {
                    infoRow(title: "发起人", value: login)
                }
                if let created = deployment.createdAt {
                    HStack {
                        Text("时间").foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(created, style: .relative)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                if let description = deployment.description,
                   !description.isEmpty {
                    Text(verbatim: description)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Section("状态") {
                if loading && !loaded {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载状态…")
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else if statuses.isEmpty, let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(Theme.red).font(.subheadline)
                        Button("重试") { Task { await load() } }
                    }
                } else if statuses.isEmpty {
                    Text("这次部署还没有状态记录")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(statuses) { status in
                        statusRow(status)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(deployment.environmentName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func infoRow(title: LocalizedStringKey, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(verbatim: value)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    private func statusRow(_ status: DeploymentStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: status.stateIcon)
                    .foregroundStyle(stateColor(status.state))
                Text(verbatim: status.stateText)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if let created = status.createdAt {
                    Text(created, style: .relative)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if let description = status.description, !description.isEmpty {
                Text(verbatim: description)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 16) {
                if let url = status.environmentUrl {
                    Link(destination: url) {
                        Label("打开环境", systemImage: "safari")
                            .font(.caption.weight(.semibold))
                    }
                }
                if let url = status.logUrl {
                    Link(destination: url) {
                        Label("查看日志", systemImage: "doc.text")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func stateColor(_ state: String) -> Color {
        switch state {
        case "success": return Theme.green
        case "failure", "error": return Theme.red
        case "in_progress", "queued", "pending": return Theme.orange
        default: return Theme.textSecondary
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            statuses = try await GitHubAPI.shared.deploymentStatuses(
                repo: repo, deploymentID: deployment.id)
            loaded = true
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            loaded = true
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 我收到的协作者邀请

/// 别人邀请我当协作者、还没处理的邀请：接受或拒绝。
/// 入口在通知页工具栏信封图标。
struct MyInvitationsView: View {
    @State private var invitations: [RepoInvitation] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var busyID: Int?
    @State private var toDecline: RepoInvitation?

    var body: some View {
        Group {
            if loading && invitations.isEmpty {
                SkeletonListView()
            } else if invitations.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if invitations.isEmpty {
                EmptyStateView(icon: "envelope.open",
                               title: "没有待处理的邀请",
                               message: "别人邀请你当仓库协作者时会出现在这里。")
            } else {
                List {
                    if let notice {
                        Section {
                            Text(notice).foregroundStyle(Theme.green)
                                .font(.subheadline)
                        }
                    }
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                    Section {
                        ForEach(invitations) { invitation in
                            row(invitation)
                        }
                    } footer: {
                        Text("接受后你就成为该仓库的协作者；拒绝后对方需要重新邀请你。")
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("我收到的邀请")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog("拒绝这条邀请？",
                            isPresented: Binding(
                                get: { toDecline != nil },
                                set: { if !$0 { toDecline = nil } }),
                            titleVisibility: .visible) {
            Button("拒绝邀请", role: .destructive) {
                if let invitation = toDecline {
                    Task { await decline(invitation) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let invitation = toDecline {
                Text(String(format: NSLocalizedString(
                    "拒绝后你不会加入 %@。", comment: ""),
                    invitation.repository?.fullName
                        ?? NSLocalizedString("这个仓库", comment: "")))
            }
        }
    }

    private func row(_ invitation: RepoInvitation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                AdminAvatar(url: invitation.inviter?.avatarUrl)
                VStack(alignment: .leading, spacing: 2) {
                    Text(invitation.repository?.fullName
                         ?? NSLocalizedString("未知仓库", comment: ""))
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(String(format: NSLocalizedString(
                        "%@ 邀请你加入 · %@", comment: ""),
                        invitation.inviter?.login
                            ?? NSLocalizedString("未知用户", comment: ""),
                        invitation.permissionText))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    if let created = invitation.createdAt {
                        Text(created, style: .relative)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                if invitation.expired == true {
                    StatusBadge(text: "已过期", color: Theme.red)
                }
            }
            HStack(spacing: 10) {
                Button {
                    Task { await accept(invitation) }
                } label: {
                    if busyID == invitation.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("接受邀请", systemImage: "checkmark")
                    }
                }
                .buttonStyle(.glass)
                .disabled(busyID != nil || invitation.expired == true)
                Button(role: .destructive) {
                    toDecline = invitation
                } label: {
                    Label("拒绝", systemImage: "xmark")
                }
                .buttonStyle(.glass)
                .disabled(busyID != nil)
                if let url = invitation.htmlUrl {
                    ShareLink(item: url) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            invitations = InvitationLogic.sorted(
                try await GitHubAPI.shared.myRepoInvitations())
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func accept(_ invitation: RepoInvitation) async {
        busyID = invitation.id
        defer { busyID = nil }
        do {
            try await GitHubAPI.shared.acceptRepoInvitation(
                invitationID: invitation.id)
            invitations.removeAll { $0.id == invitation.id }
            notice = String(format: NSLocalizedString(
                "已接受邀请，加入 %@", comment: ""),
                invitation.repository?.fullName ?? "")
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func decline(_ invitation: RepoInvitation) async {
        busyID = invitation.id
        defer { busyID = nil }
        do {
            try await GitHubAPI.shared.declineRepoInvitation(
                invitationID: invitation.id)
            invitations.removeAll { $0.id == invitation.id }
            notice = NSLocalizedString("已拒绝邀请", comment: "")
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
