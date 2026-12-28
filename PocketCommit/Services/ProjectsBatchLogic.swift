import Foundation

// MARK: - 项目看板 Projects（GraphQL projectsV2，REST 没有新版看板接口）

/// 仓库关联的 ProjectV2 摘要。字段全可选兜底，GitHub 少回字段不解码失败。
struct ProjectSummary: Decodable, Identifiable, Hashable {
    let id: String
    let number: Int?
    let title: String?
    let shortDescription: String?
    let url: URL?
    let closed: Bool?
    let isPublic: Bool?
    let updatedAt: Date?
    let items: ItemCount?

    struct ItemCount: Decodable, Hashable { let totalCount: Int? }

    enum CodingKeys: String, CodingKey {
        case id, number, title, shortDescription, url, closed, updatedAt, items
        case isPublic = "public"
    }

    var displayTitle: String {
        let t = title?.trimmingCharacters(in: .whitespaces) ?? ""
        return t.isEmpty
            ? String(format: NSLocalizedString("项目 #%lld", comment: ""), number ?? 0)
            : t
    }
    var isClosed: Bool { closed == true }
    var itemCount: Int { items?.totalCount ?? 0 }
}

/// 看板里的一张卡片：Issue / PR / 草稿。
struct ProjectItem: Decodable, Identifiable, Hashable {
    let id: String
    let type: String?
    let isArchived: Bool?
    let content: Content?
    let fieldValues: FieldValues?

    struct Content: Decodable, Hashable {
        let typename: String?
        let number: Int?
        let title: String?
        let state: String?
        let url: URL?
        enum CodingKeys: String, CodingKey {
            case number, title, state, url
            case typename = "__typename"
        }
    }

    struct FieldValues: Decodable, Hashable {
        let nodes: [FieldValue]?
    }

    struct FieldValue: Decodable, Hashable {
        let typename: String?
        let name: String?
        let field: FieldRef?
        struct FieldRef: Decodable, Hashable { let name: String? }
        enum CodingKeys: String, CodingKey {
            case name, field
            case typename = "__typename"
        }
    }

    var title: String {
        let t = content?.title?.trimmingCharacters(in: .whitespaces) ?? ""
        return t.isEmpty ? NSLocalizedString("（无标题）", comment: "") : t
    }

    /// 卡片类型文案：Issue / PR / 草稿 / 未知原样显示不吞。
    var kindText: String {
        switch content?.typename ?? type ?? "" {
        case "Issue", "ISSUE": return "Issue"
        case "PullRequest", "PULL_REQUEST": return "PR"
        case "DraftIssue", "DRAFT_ISSUE":
            return NSLocalizedString("草稿", comment: "")
        case "REDACTED": return NSLocalizedString("无权查看", comment: "")
        case let other where !other.isEmpty: return other
        default: return NSLocalizedString("卡片", comment: "")
        }
    }

    var numberText: String? {
        guard let number = content?.number else { return nil }
        return "#\(number)"
    }

    var isDoneState: Bool {
        let s = (content?.state ?? "").uppercased()
        return s == "CLOSED" || s == "MERGED"
    }

    /// Status 单选字段的值；没有 Status 字段时退回第一个单选值，都没有为 nil。
    var statusName: String? {
        let singles = (fieldValues?.nodes ?? []).filter {
            $0.typename == "ProjectV2ItemFieldSingleSelectValue"
                && !($0.name ?? "").isEmpty
        }
        if let status = singles.first(where: {
            ($0.field?.name ?? "").caseInsensitiveCompare("Status") == .orderedSame
        }) {
            return status.name
        }
        return singles.first?.name
    }
}

struct ProjectColumn: Identifiable, Hashable {
    let name: String
    let items: [ProjectItem]
    var id: String { name }
}

enum ProjectBoardLogic {
    /// 常见状态列的优先顺序（中英都认），其余按首次出现顺序排后面，
    /// 没状态的卡片统一进最后一列。
    private static let preferredOrder = [
        "todo", "to do", "backlog", "待办", "未开始",
        "in progress", "doing", "进行中",
        "in review", "review", "审查中",
        "done", "completed", "已完成", "完成",
    ]

    static func columns(from items: [ProjectItem]) -> [ProjectColumn] {
        let visible = items.filter { $0.isArchived != true }
        var order: [String] = []
        var grouped: [String: [ProjectItem]] = [:]
        let noStatus = NSLocalizedString("无状态", comment: "")
        for item in visible {
            let key = item.statusName ?? noStatus
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(item)
        }
        func rank(_ name: String) -> Int {
            if name == noStatus { return Int.max }
            let lower = name.lowercased()
            return preferredOrder.firstIndex(of: lower) ?? (1000 + (order.firstIndex(of: name) ?? 0))
        }
        return order
            .sorted { rank($0) < rank($1) }
            .map { ProjectColumn(name: $0, items: grouped[$0] ?? []) }
    }

    /// 项目列表排序：未关闭在前，各自按更新时间倒序（没时间的排后面）。
    static func sorted(_ projects: [ProjectSummary]) -> [ProjectSummary] {
        projects.sorted { a, b in
            if a.isClosed != b.isClosed { return !a.isClosed }
            switch (a.updatedAt, b.updatedAt) {
            case let (x?, y?): return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.displayTitle < b.displayTitle
            }
        }
    }
}

// MARK: - 标签 / 里程碑批量操作纯逻辑

struct BatchResult: Equatable {
    var succeeded = 0
    var failed = 0
    var skipped = 0

    var total: Int { succeeded + failed + skipped }

    /// 给界面的一句话汇总（失败/跳过为 0 时不提，免得吓人）。
    var summaryText: String {
        var parts = [String(format: NSLocalizedString("成功 %lld 个", comment: ""),
                            succeeded)]
        if failed > 0 {
            parts.append(String(format: NSLocalizedString("失败 %lld 个", comment: ""),
                                failed))
        }
        if skipped > 0 {
            parts.append(String(format: NSLocalizedString(
                "跳过 %lld 个（状态已经是目标状态）", comment: ""), skipped))
        }
        return parts.joined(separator: " · ")
    }
}

enum BatchLogic {
    /// 批量关里程碑只动打开的，已关闭的算跳过不发请求。
    static func milestonesToClose(_ selected: [Milestone]) -> [Milestone] {
        selected.filter(\.isOpen)
    }
    /// 批量重开只动已关闭的。
    static func milestonesToReopen(_ selected: [Milestone]) -> [Milestone] {
        selected.filter { !$0.isOpen }
    }
    /// 选中集合在新列表里还存在的保留（刷新后失效的选择清掉）。
    static func prunedSelection<ID: Hashable>(_ selected: Set<ID>,
                                              existing: [ID]) -> Set<ID> {
        selected.intersection(Set(existing))
    }
    /// 全选切换：已全选则清空，否则全选。
    static func toggledAll<ID: Hashable>(_ selected: Set<ID>,
                                         all: [ID]) -> Set<ID> {
        selected.count == all.count && !all.isEmpty ? [] : Set(all)
    }
}

// MARK: - 归档 / 可见性变更影响说明

enum RepoChangeKind {
    case makePublic
    case makePrivate
    case archive
    case unarchive

    var title: String {
        switch self {
        case .makePublic: return NSLocalizedString("把仓库改为公开？", comment: "")
        case .makePrivate: return NSLocalizedString("把仓库改为私有？", comment: "")
        case .archive: return NSLocalizedString("归档这个仓库？", comment: "")
        case .unarchive: return NSLocalizedString("取消归档？", comment: "")
        }
    }

    var actionTitle: String {
        switch self {
        case .makePublic: return NSLocalizedString("改为公开", comment: "")
        case .makePrivate: return NSLocalizedString("改为私有", comment: "")
        case .archive: return NSLocalizedString("归档仓库", comment: "")
        case .unarchive: return NSLocalizedString("取消归档", comment: "")
        }
    }

    /// 影响逐条列清，不夸大也不藏：只写 GitHub 确实会发生的事。
    var impacts: [String] {
        switch self {
        case .makePublic:
            return [
                NSLocalizedString("任何人都能看到全部代码、提交历史、Issue、PR 和 Release，包括以前的私有提交。", comment: ""),
                NSLocalizedString("仓库可能被搜索引擎收录，公开后别人 Fork 的副本收不回来。", comment: ""),
                NSLocalizedString("先检查历史里有没有密钥、令牌或个人信息，公开前删掉也已经在历史里了，需要改写历史才算清掉。", comment: ""),
            ]
        case .makePrivate:
            return [
                NSLocalizedString("只有协作者能看到这个仓库，星标和关注会被清零。", comment: ""),
                NSLocalizedString("已有 Fork 副本不会被删除，但别人不能再从这个仓库新建 Fork。", comment: ""),
                NSLocalizedString("GitHub Pages 站点会下线；免费账号的私有仓库功能（分支保护等）可能受限。", comment: ""),
            ]
        case .archive:
            return [
                NSLocalizedString("仓库变成只读：不能再推送、开 Issue/PR 或评论。", comment: ""),
                NSLocalizedString("代码、Issue、Release 都还在，任何人仍可查看和 Fork（公开仓库）。", comment: ""),
                NSLocalizedString("定时触发的工作流会停；随时可以取消归档恢复正常。", comment: ""),
            ]
        case .unarchive:
            return [
                NSLocalizedString("恢复后可以正常推送、开 Issue/PR 和评论。", comment: ""),
                NSLocalizedString("归档期间没有丢任何东西，内容和归档前一样。", comment: ""),
            ]
        }
    }

    /// 改公开最不可逆，要求手输仓库全名；其余二次确认即可。
    var requiresTypedConfirmation: Bool { self == .makePublic }
}
