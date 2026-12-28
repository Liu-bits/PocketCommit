import Foundation

// MARK: - PR 自动合并（GraphQL autoMergeRequest，REST 没有这个接口）

/// GraphQL PullRequest.autoMergeRequest；没开启自动合并时整个为 nil。
struct AutoMergeRequest: Decodable, Hashable {
    let enabledAt: Date?
    let enabledBy: EnabledBy?
    let mergeMethod: String?      // MERGE / SQUASH / REBASE
    let commitHeadline: String?
    let commitBody: String?

    struct EnabledBy: Decodable, Hashable { let login: String? }
}

enum AutoMergeLogic {
    /// GraphQL mergeMethod 枚举 → 界面文案 key；未知原样显示不猜。
    static func methodLabel(_ raw: String?) -> String? {
        switch raw?.uppercased() {
        case "MERGE": return "Merge（保留合并提交）"
        case "SQUASH": return "Squash（压成一个提交）"
        case "REBASE": return "Rebase（变基合并）"
        case .some(let other) where !other.isEmpty: return other
        default: return nil
        }
    }

    /// 界面 merge/squash/rebase → GraphQL PullRequestMergeMethod 枚举。
    static func graphQLMethod(_ uiMethod: String) -> String {
        switch uiMethod.lowercased() {
        case "squash": return "SQUASH"
        case "rebase": return "REBASE"
        default: return "MERGE"
        }
    }

    /// 能不能开启自动合并：PR 打开、非草稿、仓库允许、还没开启。
    /// 仓库是否允许读不到（nil）时不拦，交给 GitHub 拒绝并原样显示原因。
    static func canEnable(isOpen: Bool, isDraft: Bool,
                          repoAllowsAutoMerge: Bool?,
                          alreadyEnabled: Bool) -> Bool {
        isOpen && !isDraft && repoAllowsAutoMerge != false && !alreadyEnabled
    }
}

// MARK: - 已合并分支清理

/// 一个分支相对默认分支的合并状态。
enum BranchMergeState: Equatable {
    case merged          // 独有提交为 0，已完全并入默认分支
    case unmerged(ahead: Int)
    case unknown         // compare 失败/还没查，不猜
}

struct BranchCleanupItem: Identifiable, Equatable {
    let name: String
    let sha: String
    let isProtected: Bool
    var state: BranchMergeState = .unknown
    var id: String { name }
    /// 受保护分支永不进可删清单（GitHub 也会拒绝）。
    var isDeletable: Bool { state == .merged && !isProtected }
}

enum BranchCleanupLogic {
    /// compare 默认分支...目标分支：ahead_by 为 0 就是没有独有提交。
    /// 注意 squash/rebase 合并的分支提交不在默认分支历史里，
    /// ahead 仍大于 0，会被判未合并——界面要如实说明这个口径。
    static func state(aheadBy: Int) -> BranchMergeState {
        aheadBy <= 0 ? .merged : .unmerged(ahead: aheadBy)
    }

    /// 候选分支：排除默认分支与当前分支，其余（含受保护，展示但不可删）。
    static func candidates(branches: [Branch], defaultBranch: String,
                           currentBranch: String) -> [BranchCleanupItem] {
        branches
            .filter { $0.name != defaultBranch && $0.name != currentBranch }
            .map { BranchCleanupItem(name: $0.name, sha: $0.commit.sha,
                                     isProtected: $0.isProtected) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 排序：可删的在前，其次未合并，最后未知的；同组按名字。
    static func sorted(_ items: [BranchCleanupItem]) -> [BranchCleanupItem] {
        func rank(_ item: BranchCleanupItem) -> Int {
            if item.isDeletable { return 0 }
            switch item.state {
            case .merged: return 1        // 已合并但受保护
            case .unmerged: return 2
            case .unknown: return 3
            }
        }
        return items.sorted {
            rank($0) != rank($1) ? rank($0) < rank($1)
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// 选择集修剪：刷新后只保留仍可删的选中项。
    static func prunedSelection(_ selected: Set<String>,
                                items: [BranchCleanupItem]) -> Set<String> {
        selected.intersection(Set(items.filter(\.isDeletable).map(\.name)))
    }

    static func summaryText(deleted: Int, failed: Int) -> String {
        if failed == 0 {
            return String(format: NSLocalizedString(
                "已删除 %lld 个已合并分支", comment: ""), deleted)
        }
        return String(format: NSLocalizedString(
            "已删除 %lld 个，%lld 个删除失败（保留选中可重试）",
            comment: ""), deleted, failed)
    }
}
