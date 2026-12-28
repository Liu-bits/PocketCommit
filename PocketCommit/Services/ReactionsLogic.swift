import Foundation

// MARK: - 表情反应（Issue / PR / 评论）
//
// GitHub REST 反应接口只有 8 种 content，顺序与网页一致：
// +1 / -1 / laugh / confused / heart / hooray / rocket / eyes。
// Issue 与 PR 共用 issues 接口（PR 本质是带代码的 Issue），
// 评论走 issues/comments/{id}，两处路径形状相同、只是中段不同。

enum ReactionKind: String, CaseIterable, Identifiable, Hashable {
    case thumbsUp = "+1"
    case thumbsDown = "-1"
    case laugh
    case confused
    case heart
    case hooray
    case rocket
    case eyes

    var id: String { rawValue }

    var emoji: String {
        switch self {
        case .thumbsUp: return "👍"
        case .thumbsDown: return "👎"
        case .laugh: return "😄"
        case .confused: return "😕"
        case .heart: return "❤️"
        case .hooray: return "🎉"
        case .rocket: return "🚀"
        case .eyes: return "👀"
        }
    }

    /// 文案 key（中文原文），界面用 LocalizedStringKey / NSLocalizedString 取
    var labelKey: String {
        switch self {
        case .thumbsUp: return "赞同"
        case .thumbsDown: return "反对"
        case .laugh: return "好笑"
        case .confused: return "困惑"
        case .heart: return "喜欢"
        case .hooray: return "庆祝"
        case .rocket: return "起飞"
        case .eyes: return "在看"
        }
    }
}

/// 一条反应记录。user 可能为 nil（账号已注销），照样计数、只是没名字。
struct GitHubReaction: Codable, Identifiable, Hashable {
    let id: Int
    let content: String
    let user: GitHubUser?
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, content, user
        case createdAt = "created_at"
    }

    var kind: ReactionKind? { ReactionKind(rawValue: content) }
}

/// 反应挂在谁身上。路径拼装放纯逻辑里，测试锁形状，
/// API 层只管发请求。
enum ReactionTarget: Hashable {
    /// Issue 或 PR 正文（number 是 Issue/PR 编号）
    case issue(number: Int)
    /// Issue / PR 的一条评论（commentID 是评论 id，不是编号）
    case issueComment(commentID: Int)

    /// repos/{owner}/{repo} 之后的相对路径
    var pathSuffix: String {
        switch self {
        case .issue(let number):
            return "issues/\(number)/reactions"
        case .issueComment(let commentID):
            return "issues/comments/\(commentID)/reactions"
        }
    }
}

/// 一种反应的汇总：总数、我点没点、点的人（按反应先后）。
struct ReactionGroup: Identifiable, Hashable {
    let kind: ReactionKind
    let count: Int
    /// 我自己的那条反应 id，点了才能删；没点为 nil
    let myReactionID: Int?
    let userLogins: [String]

    var id: String { kind.rawValue }
    var isMine: Bool { myReactionID != nil }
}

enum ReactionsLogic {
    /// 按 GitHub 网页顺序分组，只保留有人点的种类。
    /// 未知 content（GitHub 以后新增的）不吞：不进分组，
    /// 但 total 仍算它，界面可如实提示还有别的反应。
    static func groups(from reactions: [GitHubReaction],
                       myLogin: String?) -> [ReactionGroup] {
        ReactionKind.allCases.compactMap { kind in
            let mine = reactions.filter { $0.kind == kind }
            guard !mine.isEmpty else { return nil }
            let sorted = mine.sorted {
                ($0.createdAt ?? .distantPast, $0.id)
                    < ($1.createdAt ?? .distantPast, $1.id)
            }
            return ReactionGroup(
                kind: kind,
                count: mine.count,
                myReactionID: myReactionID(in: mine, myLogin: myLogin),
                userLogins: sorted.compactMap { $0.user?.login })
        }
    }

    static func myReactionID(in reactions: [GitHubReaction],
                             myLogin: String?) -> Int? {
        guard let myLogin, !myLogin.isEmpty else { return nil }
        return reactions.first {
            $0.user?.login.caseInsensitiveCompare(myLogin) == .orderedSame
        }?.id
    }

    /// 反应只拉前 100 条；拉满时计数可能不全，界面要如实说明，
    /// 不能把已拉到的当总数。
    static func mayBeTruncated(loadedCount: Int) -> Bool {
        loadedCount >= 100
    }

    /// 还没被任何人点的种类（添加菜单里标出来，避免重复找）
    static func unusedKinds(from reactions: [GitHubReaction])
        -> [ReactionKind] {
        let used = Set(reactions.compactMap { $0.kind })
        return ReactionKind.allCases.filter { !used.contains($0) }
    }

    /// 点完之后的本地列表：加一条（已存在同 id 不重复加，
    /// GitHub 对重复添加回 200 + 原记录），删一条按 id 移除。
    static func applyingAdd(_ reaction: GitHubReaction,
                            to reactions: [GitHubReaction])
        -> [GitHubReaction] {
        guard !reactions.contains(where: { $0.id == reaction.id })
        else { return reactions }
        return reactions + [reaction]
    }

    static func applyingRemove(reactionID: Int,
                               from reactions: [GitHubReaction])
        -> [GitHubReaction] {
        reactions.filter { $0.id != reactionID }
    }

    /// 「谁点的」一行文案：前 3 个名字 + 其余人数。
    /// 名字缺失（注销账号）不编造，整组没名字返回 nil。
    static func whoText(logins: [String]) -> String? {
        guard !logins.isEmpty else { return nil }
        let shown = logins.prefix(3).joined(separator: "、")
        let rest = logins.count - min(logins.count, 3)
        guard rest > 0 else { return shown }
        return String(format: NSLocalizedString(
            "%@ 等 %lld 人", comment: ""), shown, rest + 3)
    }
}
