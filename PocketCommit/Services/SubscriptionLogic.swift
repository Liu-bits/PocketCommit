import Foundation
import SwiftUI

// MARK: - 仓库订阅 / 通知设置细化
//
// GitHub 的仓库订阅 REST 接口只有三档：
// - 全部动态（subscribed=true）：所有 Issue/PR/Release 等都通知
// - 忽略（ignored=true）：连 @提及也不通知
// - 默认（无订阅记录）：只有参与过或被 @提及时才通知
// 网页上还有「自定义」（只收 Release 等），REST 接口没有，
// 界面如实说明并给出网页入口，不做假开关。

/// 仓库订阅三档状态。
enum RepoWatchState: String, CaseIterable, Identifiable {
    case watching       // 全部动态
    case participating  // 默认：参与或被提及时
    case ignored        // 忽略全部

    var id: String { rawValue }

    var titleStringKey: String {
        switch self {
        case .watching: return "全部动态"
        case .participating: return "参与和提及时"
        case .ignored: return "忽略全部"
        }
    }

    var titleKey: LocalizedStringKey { LocalizedStringKey(titleStringKey) }

    var detailKey: LocalizedStringKey {
        switch self {
        case .watching:
            return "这个仓库的 Issue、PR、Release 等所有动态都会通知你，仓库活跃时通知会很多。"
        case .participating:
            return "默认状态。只有你参与过的话题有新回复、或有人 @提及你时才通知。"
        case .ignored:
            return "这个仓库的任何通知都不再发给你，包括 @提及。之后在通知里也找不到它。"
        }
    }

    var icon: String {
        switch self {
        case .watching: return "bell.fill"
        case .participating: return "bell"
        case .ignored: return "bell.slash"
        }
    }

    /// 切到这一档要发给 GitHub 的参数；participating 是删除订阅记录，
    /// 返回 nil 表示走 DELETE。
    var payload: (subscribed: Bool, ignored: Bool)? {
        switch self {
        case .watching: return (true, false)
        case .ignored: return (false, true)
        case .participating: return nil
        }
    }
}

enum WatchLogic {
    /// 从订阅记录判定当前档位；没有记录（接口 404）就是默认档。
    /// subscribed 与 ignored 同时为 true 时 GitHub 以忽略为准，
    /// 这里也按忽略显示，不假装在 Watch。
    static func state(from subscription: WatchSubscription?) -> RepoWatchState {
        guard let subscription else { return .participating }
        if subscription.ignored { return .ignored }
        if subscription.subscribed { return .watching }
        return .participating
    }

    /// 切换是否真的需要发请求：已经是目标档位就不用重复发。
    static func needsChange(current: RepoWatchState,
                            target: RepoWatchState) -> Bool {
        current != target
    }

    /// 订阅原因的人话 key；未知原因返回 nil，界面原样显示 GitHub 给的值。
    static func reasonTitleKey(_ reason: String?) -> String? {
        switch reason?.lowercased() {
        case "subscribed": return "你主动 Watch 了这个仓库"
        case "manual": return "你手动订阅了这个话题"
        case "author": return "你是这个话题的作者"
        case "comment": return "你评论过这个话题"
        case "mention": return "有人 @提及了你"
        case "team_mention": return "你的团队被 @提及"
        case "assign": return "这个话题指派给了你"
        case "review_requested": return "有人请你审查这个 PR"
        case "state_change": return "你改过这个话题的状态"
        case "ci_activity": return "你触发的工作流有结果"
        default: return nil
        }
    }
}

/// GET /notifications/threads/{thread_id}/subscription 的返回。
/// 与仓库订阅同形状，但单独建模：话题订阅多了「忽略此话题」语义，
/// 界面文案不同，混用容易把仓库级和话题级搞混。
struct ThreadSubscription: Codable, Hashable {
    let subscribed: Bool
    let ignored: Bool
    let reason: String?
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case subscribed, ignored, reason
        case createdAt = "created_at"
    }

    var isIgnored: Bool { ignored }
}

// MARK: - 我 Watch 的仓库列表

enum WatchedReposLogic {
    /// 分页拼接去重（按仓库 id），保序。
    static func merged(existing: [Repository],
                       page: [Repository]) -> [Repository] {
        var seen = Set(existing.map(\.id))
        var result = existing
        for repo in page where seen.insert(repo.id).inserted {
            result.append(repo)
        }
        return result
    }

    /// 本地搜索：匹配全名或描述，大小写不敏感；空查询返回全部。
    static func filtered(_ repos: [Repository], query: String) -> [Repository] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return repos }
        return repos.filter {
            $0.fullName.localizedCaseInsensitiveContains(q)
                || ($0.description?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    /// 排序：最近更新在前（updated_at 倒序），同时间按全名稳定排。
    static func sorted(_ repos: [Repository]) -> [Repository] {
        repos.sorted {
            if $0.updatedAt != $1.updatedAt {
                return $0.updatedAt > $1.updatedAt
            }
            return $0.fullName.lowercased() < $1.fullName.lowercased()
        }
    }
}
