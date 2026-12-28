import SwiftUI

/// 我的组织：列表（头像/名称/描述）→ 组织详情（资料 + 仓库列表）。
struct OrganizationsView: View {
    @State private var organizations: [Organization] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && organizations.isEmpty {
                SkeletonListView()
            } else if organizations.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if organizations.isEmpty {
                EmptyStateView(icon: "building.2",
                               title: "还没有组织",
                               message: "你加入的 GitHub 组织会出现在这里。")
            } else {
                List(organizations) { org in
                    NavigationLink {
                        OrganizationDetailView(login: org.login)
                    } label: {
                        OrganizationRow(org: org)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("我的组织")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            organizations = try await GitHubAPI.shared.organizations()
                .sorted { $0.login.lowercased() < $1.login.lowercased() }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct OrganizationRow: View {
    let org: Organization

    var body: some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: org.avatarUrl) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "building.2.fill")
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(org.displayName)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(org.login)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                if let description = org.description, !description.isEmpty {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

/// 组织详情：资料头 + 组织仓库（点开进仓库，和自己的仓库一样能编辑）。
struct OrganizationDetailView: View {
    let login: String

    @State private var org: Organization?
    @State private var membership: OrgMembership?
    @State private var repos: [Repository] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && org == nil {
                SkeletonListView()
            } else if org == nil, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else {
                List {
                    if let org {
                        Section {
                            header(org)
                        }
                    }
                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                    Section {
                        if let membership {
                            HStack(spacing: 8) {
                                Label("我的角色", systemImage: "person.badge.key")
                                Spacer()
                                if let key = OrgMemberLogic.roleTitleKey(membership.role) {
                                    StatusBadge(text: LocalizedStringKey(key),
                                                color: Theme.accent)
                                } else if let role = membership.role, !role.isEmpty {
                                    StatusBadge(text: LocalizedStringKey(role),
                                                color: Theme.orange)
                                }
                                if let key = OrgMemberLogic.stateTitleKey(membership.state) {
                                    StatusBadge(text: LocalizedStringKey(key),
                                                color: membership.state == "active"
                                                    ? Theme.green : Theme.orange)
                                }
                            }
                        }
                        NavigationLink {
                            OrgMembersView(orgLogin: login)
                        } label: {
                            Label("组织成员", systemImage: "person.2")
                        }
                        NavigationLink {
                            OrgTeamsView(orgLogin: login)
                        } label: {
                            Label("组织团队", systemImage: "person.3")
                        }
                    }
                    Section("组织仓库") {
                        if repos.isEmpty {
                            Text(loading ? "正在加载…" : "这个组织还没有你能看到的仓库")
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
            }
        }
        .appBackground()
        .navigationTitle(org?.displayName ?? login)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    @ViewBuilder
    private func header(_ org: Organization) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                CachedAsyncImage(url: org.avatarUrl) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "building.2.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(org.displayName)
                        .font(.title3.bold())
                        .foregroundStyle(Theme.textPrimary)
                    Text(org.login)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if let description = org.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
            }
            HStack(spacing: 14) {
                if let location = org.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                }
                if let blog = org.blog, !blog.isEmpty {
                    Label(blog, systemImage: "link")
                        .lineLimit(1)
                }
                if let count = org.publicRepos {
                    Label(String(format: NSLocalizedString("%lld 个公开仓库", comment: ""),
                                 count),
                          systemImage: "folder")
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
            async let fetchedOrg = GitHubAPI.shared.organization(login: login)
            async let fetchedRepos = GitHubAPI.shared.organizationRepositories(login: login)
            org = try await fetchedOrg
            do {
                repos = try await fetchedRepos
                errorMessage = nil
            } catch {
                if error.isCancellationError { return }
                // 仓库拉取失败不能显示成「还没有仓库」
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        // 我的角色独立加载：不是成员回 404 就不显示，不刷错误
        membership = try? await GitHubAPI.shared.myOrganizationMembership(login: login)
    }
}
