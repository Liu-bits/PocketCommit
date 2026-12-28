import Foundation

// MARK: - API 配额（GET /rate_limit）

/// 单个资源的配额。used 是较新字段，老响应可能没有；
/// reset 是 Unix 秒（不是 ISO 日期），所以单独按 TimeInterval 解。
struct RateLimitResource: Decodable, Equatable {
    let limit: Int
    let remaining: Int
    let used: Int?
    let reset: TimeInterval

    var resetDate: Date { Date(timeIntervalSince1970: reset) }
    /// 实际已用：优先 used，缺失时用 limit - remaining 推，
    /// 推出来为负（配额中途调整）时钳到 0，不显示负数。
    var usedCount: Int { max(used ?? (limit - remaining), 0) }
}

/// /rate_limit 响应：resources 是各资源配额，
/// rate 是 core 的旧式副本，只在 resources 缺失时兜底。
struct RateLimitOverview: Decodable {
    let resources: [String: RateLimitResource]?
    let rate: RateLimitResource?
}

struct RateLimitEntry: Identifiable, Equatable {
    let name: String
    let resource: RateLimitResource
    var id: String { name }
}

enum RateLimitLevel: Equatable {
    case ok        // 剩余 > 25%
    case low       // 剩余 10%~25%
    case critical  // 剩余 >0 但 ≤10%
    case exhausted // 剩余 0，请求会被限流
}

enum RateLimitLogic {
    /// 常用资源排前面，其余按名字排；未知资源也展示不吞。
    static let knownOrder = [
        "core", "search", "code_search", "graphql",
        "integration_manifest", "source_import",
        "code_scanning_upload", "actions_runner_registration",
        "scim", "dependency_snapshots", "audit_log"
    ]

    /// 资源名的中文文案 key；认不出的返回 nil，界面原样显示英文名。
    static func displayNameKey(_ name: String) -> String? {
        switch name {
        case "core": return "核心接口"
        case "search": return "搜索接口"
        case "code_search": return "代码搜索"
        case "graphql": return "GraphQL 接口"
        case "integration_manifest": return "集成清单"
        case "source_import": return "源码导入"
        case "code_scanning_upload": return "代码扫描上传"
        case "actions_runner_registration": return "Actions 运行器注册"
        case "scim": return "SCIM 同步"
        case "dependency_snapshots": return "依赖快照"
        case "audit_log": return "审计日志"
        default: return nil
        }
    }

    static func entries(_ overview: RateLimitOverview) -> [RateLimitEntry] {
        var dict = overview.resources ?? [:]
        if dict.isEmpty, let rate = overview.rate {
            dict = ["core": rate]
        }
        return dict
            .map { RateLimitEntry(name: $0.key, resource: $0.value) }
            .sorted { lhs, rhs in
                let l = knownOrder.firstIndex(of: lhs.name) ?? Int.max
                let r = knownOrder.firstIndex(of: rhs.name) ?? Int.max
                if l != r { return l < r }
                return lhs.name < rhs.name
            }
    }

    /// 剩余比例 0~1；limit 为 0（该资源不可用）时返回 0，
    /// 不做除零，也不假装还有配额。
    static func remainingFraction(_ resource: RateLimitResource) -> Double {
        guard resource.limit > 0 else { return 0 }
        return min(max(Double(resource.remaining) / Double(resource.limit), 0), 1)
    }

    static func level(_ resource: RateLimitResource) -> RateLimitLevel {
        if resource.remaining <= 0 { return .exhausted }
        let fraction = remainingFraction(resource)
        if fraction <= 0.10 { return .critical }
        if fraction <= 0.25 { return .low }
        return .ok
    }

    /// 距重置还有几分钟（向上取整）；已过重置时间返回 0，
    /// 界面提示下拉刷新拿新配额，不显示负数倒计时。
    static func minutesUntilReset(_ resource: RateLimitResource,
                                  now: Date = Date()) -> Int {
        let seconds = resource.resetDate.timeIntervalSince(now)
        guard seconds > 0 else { return 0 }
        return Int(ceil(seconds / 60))
    }

    /// 最吃紧的资源（剩余比例最低）；同比例时剩余绝对数少的在前。
    /// 全部宽裕时也返回最低的那个，界面只在 low 以下才提醒。
    static func mostConstrained(_ entries: [RateLimitEntry]) -> RateLimitEntry? {
        entries.min { lhs, rhs in
            let l = remainingFraction(lhs.resource)
            let r = remainingFraction(rhs.resource)
            if l != r { return l < r }
            return lhs.resource.remaining < rhs.resource.remaining
        }
    }
}

// MARK: - PR 草稿转换与更新分支

enum PRDraftLogic {
    /// 草稿转换走 GraphQL，需要 node_id；PR 已关闭时 GitHub 不让转。
    static func canToggleDraft(isOpen: Bool, nodeID: String?) -> Bool {
        isOpen && !(nodeID ?? "").isEmpty
    }

    /// 按钮文案 key：草稿时是「标记为可评审」，否则「转为草稿」。
    static func toggleTitleKey(isDraft: Bool) -> String {
        isDraft ? "标记为可评审" : "转为草稿"
    }

    /// 更新分支只对打开的 PR 有意义；已关闭/合并的不给入口。
    static func canUpdateBranch(isOpen: Bool) -> Bool { isOpen }

    /// update-branch 在分支已是最新时回 422，message 含
    /// "already up-to-date" 之类。这不是真失败，界面按
    /// 「已经是最新」提示，不刷红色错误。其余 422（如冲突）
    /// 原样报错。
    static func isAlreadyUpToDate(message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("up-to-date") || lower.contains("up to date")
    }
}

/// PUT update-branch 的响应（202）：message 说明更新已排队，
/// 真正的合并提交由 GitHub 异步完成，界面如实说明稍后刷新。
struct UpdateBranchResult: Decodable {
    let message: String?
    let url: URL?
}
