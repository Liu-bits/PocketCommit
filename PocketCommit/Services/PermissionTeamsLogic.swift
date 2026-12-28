import Foundation

// MARK: - 仓库协作者权限检查

/// GET /repos/{owner}/{repo}/collaborators/{username}/permission 的返回。
/// permission 是粗档位（admin/write/read/none，组织仓库可能给 maintain/triage），
/// role_name 是更细的角色名（自定义角色也在这里），user 是被查的人。
struct CollaboratorPermissionResult: Codable, Hashable {
    let permission: String?
    let roleName: String?
    let user: GitHubUser?

    enum CodingKeys: String, CodingKey {
        case permission, user
        case roleName = "role_name"
    }
}

/// 权限档位，从高到低。unknown 保留 GitHub 原始值，界面原样显示不猜。
enum RepoPermissionLevel: Equatable {
    case admin
    case maintain
    case write
    case triage
    case read
    case none
    case unknown(String)

    /// 排序权重，越大权限越高；unknown 按只读以下处理但不冒充 none。
    var rank: Int {
        switch self {
        case .admin: return 5
        case .maintain: return 4
        case .write: return 3
        case .triage: return 2
        case .read: return 1
        case .none, .unknown: return 0
        }
    }

    var isUnknown: Bool {
        if case .unknown = self { return true }
        return false
    }
}

enum PermissionLogic {
    /// 从接口返回判定档位：role_name 更细优先认（maintain/triage 只在
    /// role_name 里出现），认不出再退 permission 粗档位，都认不出保留原文。
    static func level(permission: String?, roleName: String?) -> RepoPermissionLevel {
        for raw in [roleName, permission] {
            guard let value = raw?.lowercased(), !value.isEmpty else { continue }
            switch value {
            case "admin": return .admin
            case "maintain": return .maintain
            case "write", "push": return .write
            case "triage": return .triage
            case "read", "pull": return .read
            case "none": return .none
            default: continue
            }
        }
        let raw = [roleName, permission].compactMap { $0 }.first { !$0.isEmpty }
        return raw.map(RepoPermissionLevel.unknown) ?? .none
    }

    /// 一项能力：文案 key + 该档位能不能做。
    struct Capability: Equatable {
        let titleKey: String
        let allowed: Bool
    }

    /// 按 GitHub 官方权限表列能力。只是档位层面的结论，
    /// 分支保护/规则集还可能进一步限制推送与合并，界面会明说。
    static func capabilities(for level: RepoPermissionLevel) -> [Capability] {
        // 自定义角色认不出档位时返回空清单，界面如实说明，
        // 不能按无权限全打叉误导人。
        if level.isUnknown { return [] }
        let rank = level.rank
        return [
            Capability(titleKey: "查看代码与 Issue", allowed: rank >= 1),
            Capability(titleKey: "评论 Issue 与 PR", allowed: rank >= 1),
            Capability(titleKey: "管理 Issue 与 PR（标签/指派/关闭）", allowed: rank >= 2),
            Capability(titleKey: "推送代码到仓库", allowed: rank >= 3),
            Capability(titleKey: "合并 PR", allowed: rank >= 3),
            Capability(titleKey: "管理 Release 与工作流", allowed: rank >= 3),
            Capability(titleKey: "管理协作者与仓库设置", allowed: rank >= 5),
            Capability(titleKey: "转让或删除仓库", allowed: rank >= 5),
        ]
    }

    /// 档位文案 key；unknown 返回 nil，界面原样显示 GitHub 给的值。
    static func titleKey(for level: RepoPermissionLevel) -> String? {
        switch level {
        case .admin: return "管理员"
        case .maintain: return "维护者"
        case .write: return "可推送"
        case .triage: return "可分诊"
        case .read: return "只读"
        case .none: return "无权限"
        case .unknown: return nil
        }
    }

    /// 查别人权限时输入的用户名校验：GitHub 用户名规则的宽松版，
    /// 只拦明显写错的（空、含空格/斜杠、超长），其余交给 GitHub 回答。
    static func isCheckableUsername(_ text: String) -> Bool {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 39 else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
    }
}

// MARK: - 组织团队

/// GET /orgs/{org}/teams 的单项。字段全可选兜底；
/// parent 是上级团队（嵌套团队），只取名字展示。
struct OrgTeam: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let slug: String
    let description: String?
    let privacy: String?        // closed / secret
    let permission: String?     // pull / push / admin（团队对仓库的默认权限）
    let htmlUrl: URL?
    let membersCount: Int?
    let reposCount: Int?
    let parent: Parent?

    struct Parent: Codable, Hashable {
        let id: Int?
        let name: String?
        let slug: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, name, slug, description, privacy, permission, parent
        case htmlUrl = "html_url"
        case membersCount = "members_count"
        case reposCount = "repos_count"
    }

    var isSecret: Bool { privacy == "secret" }
}

enum TeamLogic {
    /// 团队默认权限文案 key（pull/push/admin），未知返回 nil 原样显示。
    static func permissionTitleKey(_ permission: String?) -> String? {
        switch permission?.lowercased() {
        case "pull": return "只读"
        case "push": return "可推送"
        case "admin": return "管理员"
        case "triage": return "可分诊"
        case "maintain": return "维护者"
        default: return nil
        }
    }

    /// 团队排序：公开团队在前、秘密团队在后，同组按名字（不分大小写）。
    static func sorted(_ teams: [OrgTeam]) -> [OrgTeam] {
        teams.sorted {
            if $0.isSecret != $1.isSecret { return !$0.isSecret }
            return $0.name.lowercased() < $1.name.lowercased()
        }
    }

    /// 分页拼接去重（按 id），保序。
    static func merged(_ existing: [OrgTeam], _ page: [OrgTeam]) -> [OrgTeam] {
        var seen = Set(existing.map(\.id))
        var result = existing
        for team in page where seen.insert(team.id).inserted {
            result.append(team)
        }
        return result
    }
}
