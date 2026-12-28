import Foundation
import SwiftUI

// MARK: - 星标者 / Fork 列表 / 关注动态流 纯逻辑
//
// 星标者：GET /repos/{owner}/{repo}/stargazers，带
// Accept: application/vnd.github.star+json 时每条是 {starred_at, user}，
// 能显示星标时间；不带这个头只回用户数组。
// Fork：GET /repos/{owner}/{repo}/forks?sort=newest|oldest|stargazers。
// 关注动态：GET /users/{login}/received_events（关注的人与 Watch 的仓库的动态），
// 本人动态：GET /users/{login}/events。两者 GitHub 都只保留最近 90 天、最多 300 条。

/// 星标者一条：谁、什么时候星标的（starred_at 可能缺失，缺失就不显示时间）。
struct StargazerEntry: Codable, Identifiable, Hashable {
    let starredAt: Date?
    let user: GitHubUser

    var id: Int { user.id }

    enum CodingKeys: String, CodingKey {
        case user
        case starredAt = "starred_at"
    }
}

/// Fork 列表排序，与 GitHub forks 接口 sort 参数一一对应。
enum ForkSort: String, CaseIterable, Identifiable {
    case newest
    case oldest
    case stargazers

    var id: String { rawValue }
    /// 传给 GitHub 的 sort 值
    var queryValue: String { rawValue }
    var titleKey: LocalizedStringKey {
        switch self {
        case .newest: return "最新 Fork"
        case .oldest: return "最早 Fork"
        case .stargazers: return "星标最多"
        }
    }
}

enum AudienceLogic {
    /// 翻页拼接星标者：按用户 id 去重（翻页期间有人新星标时同一人可能
    /// 在两页都出现），保持 GitHub 返回顺序。
    static func mergedStargazers(_ existing: [StargazerEntry],
                                 _ newPage: [StargazerEntry]) -> [StargazerEntry] {
        PaginationLogic.merged(existing, newPage, id: \.id)
    }

    /// 已加载数与总数之差（总数来自仓库 stargazers_count / forks_count，
    /// 可能与列表实际条数有出入，差为负时按 0 算，不显示负数）。
    static func remainingCount(loaded: Int, total: Int) -> Int {
        max(0, total - loaded)
    }

    /// 已加载 Fork 的星标总和（只算已加载的，界面如实标注口径）。
    static func forksTotalStars(_ forks: [Repository]) -> Int {
        forks.reduce(0) { $0 + $1.stargazersCount }
    }

    /// 翻页拼接订阅者：按用户 id 去重保序（与星标者同理）。
    static func mergedUsers(_ existing: [GitHubUser],
                            _ newPage: [GitHubUser]) -> [GitHubUser] {
        PaginationLogic.merged(existing, newPage, id: \.id)
    }

    /// 已加载订阅者里按用户名/昵称过滤（本地过滤已加载的，
    /// 口径界面明说；空查询原样返回）。
    static func filteredUsers(_ users: [GitHubUser],
                              query: String) -> [GitHubUser] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return users }
        return users.filter {
            $0.login.lowercased().contains(q)
                || ($0.name?.lowercased().contains(q) ?? false)
        }
    }

    /// 已加载 Fork 里星标最高的一个；并列取先出现的；空列表 nil。
    static func mostStarredFork(_ forks: [Repository]) -> Repository? {
        forks.max { $0.stargazersCount < $1.stargazersCount }
    }
}

// MARK: - 关注动态流筛选与分组

/// 动态流分类筛选。未知事件类型只出现在「全部」里，不吞不编。
enum FeedFilter: String, CaseIterable, Identifiable {
    case all
    case pushes
    case pullRequests
    case issues
    case releases
    case starsAndForks

    var id: String { rawValue }

    var titleKey: LocalizedStringKey {
        switch self {
        case .all: return "全部"
        case .pushes: return "推送"
        case .pullRequests: return "PR"
        case .issues: return "Issue"
        case .releases: return "Release"
        case .starsAndForks: return "星标与 Fork"
        }
    }

    func matches(_ event: RepoEvent) -> Bool {
        switch self {
        case .all:
            return true
        case .pushes:
            return event.type == "PushEvent"
        case .pullRequests:
            return ["PullRequestEvent", "PullRequestReviewEvent",
                    "PullRequestReviewCommentEvent"].contains(event.type)
        case .issues:
            return ["IssuesEvent", "IssueCommentEvent"].contains(event.type)
        case .releases:
            return event.type == "ReleaseEvent"
        case .starsAndForks:
            return ["WatchEvent", "ForkEvent"].contains(event.type)
        }
    }
}

/// 动态按天分组：今天 / 昨天 / 更早。
enum FeedDay: String, CaseIterable, Identifiable {
    case today
    case yesterday
    case earlier

    var id: String { rawValue }
    var titleKey: LocalizedStringKey {
        switch self {
        case .today: return "今天"
        case .yesterday: return "昨天"
        case .earlier: return "更早"
        }
    }
}

enum FeedLogic {
    static func filtered(_ events: [RepoEvent], by filter: FeedFilter) -> [RepoEvent] {
        events.filter { filter.matches($0) }
    }

    /// 每个分类在已加载动态里的条数（chips 上显示，口径是已加载不是服务端总数）。
    static func counts(in events: [RepoEvent]) -> [FeedFilter: Int] {
        var result: [FeedFilter: Int] = [:]
        for filter in FeedFilter.allCases {
            result[filter] = events.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
        }
        return result
    }

    /// 按今天/昨天/更早分组，组内保持原顺序（GitHub 按时间倒序），空组不出现。
    /// now/calendar 可注入方便单测；未来时间的事件（时钟偏差）算今天不丢。
    static func groupedByDay(_ events: [RepoEvent], now: Date = Date(),
                             calendar: Calendar = .current)
        -> [FeedDayGroup] {
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1,
                                             to: startOfToday) ?? startOfToday
        var buckets: [FeedDay: [RepoEvent]] = [:]
        for event in events {
            let day: FeedDay
            if event.createdAt >= startOfToday {
                day = .today
            } else if event.createdAt >= startOfYesterday {
                day = .yesterday
            } else {
                day = .earlier
            }
            buckets[day, default: []].append(event)
        }
        return FeedDay.allCases.compactMap { day in
            guard let list = buckets[day], !list.isEmpty else { return nil }
            return FeedDayGroup(day: day, events: list)
        }
    }
}


/// 动态按天分组（Identifiable，避免元组 keypath）。
struct FeedDayGroup: Identifiable {
    let day: FeedDay
    let events: [RepoEvent]
    var id: String { day.id }
}
