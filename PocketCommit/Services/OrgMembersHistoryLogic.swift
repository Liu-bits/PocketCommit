import Foundation

// MARK: - 组织成员

/// GET /user/memberships/orgs/{org}：我在组织里的成员状态。
/// role 是 admin/member（组织所有者也报 admin），state 是 active/pending。
struct OrgMembership: Codable, Hashable {
    let state: String?
    let role: String?
    let organization: Organization?
}

enum OrgMemberLogic {
    /// 成员分页拼接去重（按 id），保序。
    static func merged(_ existing: [GitHubUser], _ page: [GitHubUser]) -> [GitHubUser] {
        var seen = Set(existing.map(\.id))
        var result = existing
        for user in page where seen.insert(user.id).inserted {
            result.append(user)
        }
        return result
    }

    enum Filter: String, CaseIterable {
        case all, admins, members
    }

    /// 本地筛选已加载成员：管理员集合来自 role=admin 接口，
    /// 没拉到管理员名单时 admins 筛选返回空，界面会如实说明。
    static func filtered(_ users: [GitHubUser], filter: Filter,
                         adminLogins: Set<String>, query: String,
                         adminListKnown: Bool = true) -> [GitHubUser] {
        let admins = Set(adminLogins.map { $0.lowercased() })
        var result = users
        // 管理员名单没拉到时不能把所有人当普通成员（或把管理员筛空），
        // 筛选退回全部，只保留搜索；界面另有橙字说明。
        switch adminListKnown ? filter : .all {
        case .all: break
        case .admins:
            result = result.filter { admins.contains($0.login.lowercased()) }
        case .members:
            result = result.filter { !admins.contains($0.login.lowercased()) }
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return result }
        return result.filter {
            $0.login.lowercased().contains(q)
                || ($0.name?.lowercased().contains(q) ?? false)
        }
    }

    /// 我的组织角色文案 key；未知角色返回 nil，界面原样显示。
    static func roleTitleKey(_ role: String?) -> String? {
        switch role?.lowercased() {
        case "admin": return "组织管理员"
        case "member": return "组织成员"
        default: return nil
        }
    }

    /// 成员状态文案 key（active/pending），未知返回 nil 原样显示。
    static func stateTitleKey(_ state: String?) -> String? {
        switch state?.lowercased() {
        case "active": return "已加入"
        case "pending": return "邀请待接受"
        default: return nil
        }
    }

    /// 团队成员/仓库本地搜索（只搜已加载的，界面明说）。
    static func filteredUsers(_ users: [GitHubUser], query: String) -> [GitHubUser] {
        filtered(users, filter: .all, adminLogins: [], query: query)
    }

    static func filteredRepos(_ repos: [Repository], query: String) -> [Repository] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return repos }
        return repos.filter {
            $0.fullName.lowercased().contains(q)
                || ($0.description?.lowercased().contains(q) ?? false)
        }
    }
}

// MARK: - 仓库归档/可见性本机历史

/// GitHub 没有公开的「可见性/归档变更历史」接口，App 只能记录
/// 在本机亲手改的，以及打开设置时发现与上次记录不一致的变化。
/// 发现型记录只说「打开时发现」，不冒充确切变更时间。
struct RepoStateHistoryEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case madePublic, madePrivate, archived, unarchived
        case observedPublic, observedPrivate, observedArchived, observedUnarchived

        var isObserved: Bool { rawValue.hasPrefix("observed") }
    }

    let id: UUID
    let repoFullName: String
    let kind: Kind
    let date: Date

    var titleKey: String {
        switch kind {
        case .madePublic: return "改为公开仓库"
        case .madePrivate: return "改为私有仓库"
        case .archived: return "归档仓库"
        case .unarchived: return "取消归档"
        case .observedPublic: return "打开设置时发现已是公开"
        case .observedPrivate: return "打开设置时发现已是私有"
        case .observedArchived: return "打开设置时发现已归档"
        case .observedUnarchived: return "打开设置时发现已取消归档"
        }
    }
}

enum RepoStateHistoryLogic {
    static let maxEntriesPerRepo = 20
    /// 全部仓库合计上限，防很多仓库各记 20 条把 UserDefaults 撑大。
    static let maxTotalEntries = 400

    /// 追加一条并按仓库裁剪到上限，最新在前（按日期排序，
    /// 不假设传入数组已有序，损坏/旧版本数据也不会把旧记录当最新）。
    static func appending(_ entry: RepoStateHistoryEntry,
                          to entries: [RepoStateHistoryEntry]) -> [RepoStateHistoryEntry] {
        var result = ([entry] + entries).sorted { $0.date > $1.date }
        var counts: [String: Int] = [:]
        result = result.filter { item in
            let key = item.repoFullName.lowercased()
            let count = (counts[key] ?? 0) + 1
            counts[key] = count
            return count <= maxEntriesPerRepo
        }
        return Array(result.prefix(maxTotalEntries))
    }

    /// 当前状态与最近记录推出的状态不一致时，生成发现型记录；
    /// 没有任何记录时不生成（第一次打开不能假装发现了变化）。
    static func observedEntries(repoFullName: String, isPrivate: Bool,
                                archived: Bool,
                                entries: [RepoStateHistoryEntry],
                                now: Date = Date()) -> [RepoStateHistoryEntry] {
        let mine = entries.filter {
            $0.repoFullName.lowercased() == repoFullName.lowercased()
        }
        guard !mine.isEmpty else { return [] }
        var result: [RepoStateHistoryEntry] = []
        if let lastVisibility = mine.filter({
            [.madePublic, .madePrivate, .observedPublic, .observedPrivate]
                .contains($0.kind)
        }).max(by: { $0.date < $1.date }) {
            let recordedPrivate = lastVisibility.kind == .madePrivate
                || lastVisibility.kind == .observedPrivate
            if recordedPrivate != isPrivate {
                result.append(RepoStateHistoryEntry(
                    id: UUID(), repoFullName: repoFullName,
                    kind: isPrivate ? .observedPrivate : .observedPublic,
                    date: now))
            }
        }
        if let lastArchive = mine.filter({
            [.archived, .unarchived, .observedArchived, .observedUnarchived]
                .contains($0.kind)
        }).max(by: { $0.date < $1.date }) {
            let recordedArchived = lastArchive.kind == .archived
                || lastArchive.kind == .observedArchived
            if recordedArchived != archived {
                result.append(RepoStateHistoryEntry(
                    id: UUID(), repoFullName: repoFullName,
                    kind: archived ? .observedArchived : .observedUnarchived,
                    date: now))
            }
        }
        return result
    }

    static func entries(for repoFullName: String,
                        in entries: [RepoStateHistoryEntry]) -> [RepoStateHistoryEntry] {
        entries.filter { $0.repoFullName.lowercased() == repoFullName.lowercased() }
    }
}

/// 本机历史落盘（UserDefaults JSON），只存仓库全名/类型/时间，
/// 不存账号与令牌。损坏数据读空不崩。
enum RepoStateHistoryStore {
    private static let key = "repo-state-history-v1"

    static func load(defaults: UserDefaults = .standard) -> [RepoStateHistoryEntry] {
        guard let data = defaults.data(forKey: key),
              let entries = try? JSONDecoder().decode(
                [RepoStateHistoryEntry].self, from: data)
        else { return [] }
        return entries
    }

    static func save(_ entries: [RepoStateHistoryEntry],
                     defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: key)
    }

    @discardableResult
    static func record(repoFullName: String,
                       kind: RepoStateHistoryEntry.Kind,
                       defaults: UserDefaults = .standard) -> [RepoStateHistoryEntry] {
        let entry = RepoStateHistoryEntry(
            id: UUID(), repoFullName: repoFullName, kind: kind, date: Date())
        let updated = RepoStateHistoryLogic.appending(entry, to: load(defaults: defaults))
        save(updated, defaults: defaults)
        return updated
    }

    static func clear(repoFullName: String,
                      defaults: UserDefaults = .standard) -> [RepoStateHistoryEntry] {
        let updated = load(defaults: defaults).filter {
            $0.repoFullName.lowercased() != repoFullName.lowercased()
        }
        save(updated, defaults: defaults)
        return updated
    }
}
