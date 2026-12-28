import Foundation

// MARK: - 用户成就 / 徽章
//
// 如实说明：GitHub 主页上的 Achievements（成就徽章，如 Pull Shark、
// Quickdraw）没有公开的 REST / GraphQL 接口，网页端是唯一入口。
// App 能真拿到的是 GraphQL User 上的身份类标记（GitHub Star、
// Campus Expert、Developer Program、员工、开放招聘、开通 Sponsors），
// 这里把这些做成徽章展示，成就本身给网页直达链接，不编造数据。

/// GraphQL user 的身份标记。字段全可选，GitHub 不返回时按没有处理。
struct ProfileHighlights: Decodable, Hashable {
    let isGitHubStar: Bool?
    let isCampusExpert: Bool?
    let isDeveloperProgramMember: Bool?
    let isEmployee: Bool?
    let isHireable: Bool?
    let hasSponsorsListing: Bool?
    let pronouns: String?
    let twitterUsername: String?
    let status: Status?

    struct Status: Decodable, Hashable {
        let emoji: String?
        let message: String?
        let indicatesLimitedAvailability: Bool?
    }
}

/// 一枚可展示的徽章：文案 key + 图标名，颜色由界面按 kind 决定。
struct ProfileBadge: Identifiable, Hashable {
    enum Kind: String, Hashable {
        case gitHubStar, campusExpert, developerProgram
        case employee, hireable, sponsors, limitedAvailability
    }

    let kind: Kind
    var id: String { kind.rawValue }

    var titleKey: String {
        switch kind {
        case .gitHubStar: return "GitHub Star"
        case .campusExpert: return "Campus Expert"
        case .developerProgram: return "开发者计划成员"
        case .employee: return "GitHub 员工"
        case .hireable: return "开放招聘联系"
        case .sponsors: return "已开通 Sponsors"
        case .limitedAvailability: return "忙碌中"
        }
    }

    var icon: String {
        switch kind {
        case .gitHubStar: return "star.fill"
        case .campusExpert: return "graduationcap.fill"
        case .developerProgram: return "hammer.fill"
        case .employee: return "building.2.fill"
        case .hireable: return "briefcase.fill"
        case .sponsors: return "heart.fill"
        case .limitedAvailability: return "moon.fill"
        }
    }
}

enum ProfileHighlightLogic {
    /// 按重要程度排徽章；标记为 false / nil 都不显示，不假装有。
    static func badges(from highlights: ProfileHighlights) -> [ProfileBadge] {
        var result: [ProfileBadge] = []
        if highlights.isGitHubStar == true { result.append(ProfileBadge(kind: .gitHubStar)) }
        if highlights.isCampusExpert == true { result.append(ProfileBadge(kind: .campusExpert)) }
        if highlights.isEmployee == true { result.append(ProfileBadge(kind: .employee)) }
        if highlights.isDeveloperProgramMember == true {
            result.append(ProfileBadge(kind: .developerProgram))
        }
        if highlights.hasSponsorsListing == true { result.append(ProfileBadge(kind: .sponsors)) }
        if highlights.isHireable == true { result.append(ProfileBadge(kind: .hireable)) }
        if highlights.status?.indicatesLimitedAvailability == true {
            result.append(ProfileBadge(kind: .limitedAvailability))
        }
        return result
    }

    /// 状态行文案：emoji + message，两个都空返回 nil（不显示空行）。
    static func statusText(from highlights: ProfileHighlights) -> String? {
        let emoji = highlights.status?.emoji?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let message = highlights.status?.message?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let joined = [emoji, message].filter { !$0.isEmpty }.joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }

    /// 成就网页直达：github.com/<login>?tab=achievements
    static func achievementsURL(login: String) -> URL? {
        let trimmed = login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://github.com/\(encoded)?tab=achievements")
    }
}

// MARK: - 仓库流量来源（referrers / paths，近 14 天，需 push 权限）

/// GET /repos/{owner}/{repo}/traffic/popular/referrers 的一行。
struct TrafficReferrer: Codable, Identifiable, Hashable {
    let referrer: String
    let count: Int
    let uniques: Int
    var id: String { referrer }
}

/// GET /repos/{owner}/{repo}/traffic/popular/paths 的一行。
struct TrafficPath: Codable, Identifiable, Hashable {
    let path: String
    let title: String?
    let count: Int
    let uniques: Int
    var id: String { path }
}

enum TrafficSourceLogic {
    /// 按浏览量倒序，同量按独立访客倒序，再按名字稳定排序。
    static func sortedReferrers(_ referrers: [TrafficReferrer]) -> [TrafficReferrer] {
        referrers.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.uniques != $1.uniques { return $0.uniques > $1.uniques }
            return $0.referrer < $1.referrer
        }
    }

    static func sortedPaths(_ paths: [TrafficPath]) -> [TrafficPath] {
        paths.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.uniques != $1.uniques { return $0.uniques > $1.uniques }
            return $0.path < $1.path
        }
    }

    /// 占总浏览量的比例（0...1），总数为 0 时返回 0 防除零。
    static func share(count: Int, total: Int) -> Double {
        guard total > 0, count > 0 else { return 0 }
        return min(1, Double(count) / Double(total))
    }

    /// 路径展示：去掉 "/owner/repo" 前缀只留仓库内部分；
    /// 仓库根路径显示 "/"，不属于本仓库的原样显示。
    static func displayPath(_ path: String, repoFullName: String) -> String {
        let prefix = "/" + repoFullName
        guard path == prefix || path.hasPrefix(prefix + "/") else { return path }
        let rest = String(path.dropFirst(prefix.count))
        return rest.isEmpty ? "/" : rest
    }

    /// 来源展示名：空字符串（直接访问 GitHub 偶尔回空）如实标未知来源。
    static func displayReferrer(_ referrer: String) -> String {
        let trimmed = referrer.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty
            ? NSLocalizedString("未知来源", comment: "") : trimmed
    }
}
