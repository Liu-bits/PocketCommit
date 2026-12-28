import SwiftUI

/// 组织成员：分页加载、管理员徽章、全部/管理员/普通成员筛选、搜索已加载。
/// 管理员名单来自 role=admin 接口；拉不到时如实说明、筛选退回全部。
struct OrgMembersView: View {
    let orgLogin: String

    @State private var members: [GitHubUser] = []
    @State private var adminLogins: Set<String> = []
    @State private var adminError: String?
    @State private var page = 0
    @State private var hasMore = true
    @State private var loading = true
    @State private var loadingMore = false
    @State private var errorMessage: String?
    @State private var filter: OrgMemberLogic.Filter = .all
    @State private var query = ""

    private var visible: [GitHubUser] {
        OrgMemberLogic.filtered(members, filter: filter,
                                adminLogins: adminLogins, query: query,
                                adminListKnown: adminError == nil)
    }

    var body: some View {
        Group {
            if loading && members.isEmpty {
                SkeletonListView()
            } else if members.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if members.isEmpty {
                EmptyStateView(icon: "person.2",
                               title: "还没有能看到的成员",
                               message: "非组织成员只能看到公开成员；私有成员只有组织内能看。")
            } else {
                List {
                    Section {
                        Picker("成员筛选", selection: $filter) {
                            Text("全部").tag(OrgMemberLogic.Filter.all)
                            Text("管理员").tag(OrgMemberLogic.Filter.admins)
                            Text("普通成员").tag(OrgMemberLogic.Filter.members)
                        }
                        .pickerStyle(.segmented)
                        if let adminError {
                            Text(adminError)
                                .font(.caption)
                                .foregroundStyle(Theme.orange)
                        }
                    }
                    Section {
                        if visible.isEmpty {
                            Text("已加载的成员里没有符合筛选的，加载更多或换个关键词试试。")
                                .foregroundStyle(Theme.textSecondary)
                        } else {
                            ForEach(visible) { member in
                                NavigationLink {
                                    ProfileView(login: member.login)
                                } label: {
                                    memberRow(member)
                                }
                            }
                        }
                        if hasMore {
                            Button(loadingMore ? "正在加载…" : "加载更多成员") {
                                Task { await loadMore() }
                            }
                            .disabled(loadingMore)
                        }
                    } footer: {
                        Text(String(format: NSLocalizedString(
                            "已加载 %lld 名成员。搜索和筛选只作用于已加载的；私有成员是否可见取决于你的组织权限。",
                            comment: ""), members.count))
                    }
                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .searchable(text: $query, prompt: "搜索已加载成员")
            }
        }
        .appBackground()
        .navigationTitle("组织成员")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    @ViewBuilder
    private func memberRow(_ member: GitHubUser) -> some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: member.avatarUrl) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill")
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(width: 38, height: 38)
            .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(member.name ?? member.login)
                    .foregroundStyle(Theme.textPrimary)
                Text(member.login)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if adminLogins.contains(member.login.lowercased()) {
                StatusBadge(text: "组织管理员", color: Theme.accent)
            }
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let first = try await GitHubAPI.shared.organizationMembers(
                login: orgLogin, page: 1)
            members = OrgMemberLogic.merged([], first)
            page = 1
            hasMore = first.count >= 100
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            return
        }
        do {
            adminLogins = try await GitHubAPI.shared.organizationAdminLogins(
                login: orgLogin)
            adminError = nil
        } catch {
            if error.isCancellationError { return }
            // 管理员名单拉不到不挡成员列表，但徽章/筛选不可信要明说
            adminLogins = []
            adminError = NSLocalizedString(
                "管理员名单没拉到，徽章与管理员筛选暂时不可用。", comment: "")
        }
    }

    private func loadMore() async {
        guard hasMore, !loadingMore, !loading else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await GitHubAPI.shared.organizationMembers(
                login: orgLogin, page: page + 1)
            members = OrgMemberLogic.merged(members, next)
            page += 1
            hasMore = next.count >= 100
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
