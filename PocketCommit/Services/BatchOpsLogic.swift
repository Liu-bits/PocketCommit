import Foundation

/// 切片51：Issue/PR 批量操作 + 通知批量已读的纯逻辑。
/// GitHub 没有批量接口，界面逐条调用；这里只负责算「哪些该调、
/// 哪些跳过、结果怎么报」，不发请求、不编造成功。

// MARK: - Issue / PR 批量

enum BatchStateAction: String, CaseIterable {
    case close
    case reopen

    var targetState: String { self == .close ? "closed" : "open" }
}

/// 一个可批量处理的目标（Issue 与 PR 统一成编号+状态+已有标签）。
struct BatchTarget: Equatable, Hashable {
    let number: Int
    let isOpen: Bool
    let labelNames: [String]
}

enum BatchIssueLogic {
    /// 切换选中：已选则取消，未选则加入。返回新集合不改原集合。
    static func toggled(_ selection: Set<Int>, number: Int) -> Set<Int> {
        var next = selection
        if next.contains(number) { next.remove(number) } else { next.insert(number) }
        return next
    }

    /// 全选当前已加载的编号（只选看得见的，不假装选了未翻页的）。
    static func selectAllLoaded(_ numbers: [Int]) -> Set<Int> { Set(numbers) }

    /// 已选里真正需要调接口的：关闭只调打开的，重开只调已关闭的。
    /// 已是目标状态的跳过，不浪费请求也不报假成功。按编号升序稳定执行。
    static func statePlan(targets: [BatchTarget], selected: Set<Int>,
                          action: BatchStateAction) -> [Int] {
        targets
            .filter { selected.contains($0.number) }
            .filter { action == .close ? $0.isOpen : !$0.isOpen }
            .map(\.number)
            .sorted()
            .reduce(into: [Int]()) { if $0.last != $1 { $0.append($1) } }
    }

    /// 已选里因已是目标状态被跳过的个数（界面如实说明）。
    static func stateSkippedCount(targets: [BatchTarget], selected: Set<Int>,
                                  action: BatchStateAction) -> Int {
        let chosen = Set(targets.filter { selected.contains($0.number) }.map(\.number))
        return chosen.count - statePlan(targets: targets, selected: selected,
                                        action: action).count
    }

    /// 批量加标签：已有该标签（大小写不敏感）的跳过。
    static func addLabelPlan(targets: [BatchTarget], selected: Set<Int>,
                             label: String) -> [Int] {
        let wanted = label.lowercased()
        return targets
            .filter { selected.contains($0.number) }
            .filter { !$0.labelNames.contains { $0.lowercased() == wanted } }
            .map(\.number)
            .sorted()
            .reduce(into: [Int]()) { if $0.last != $1 { $0.append($1) } }
    }

    /// 批量移除标签：没有该标签的跳过（调删除接口会 404，不调）。
    static func removeLabelPlan(targets: [BatchTarget], selected: Set<Int>,
                                label: String) -> [Int] {
        let wanted = label.lowercased()
        return targets
            .filter { selected.contains($0.number) }
            .filter { $0.labelNames.contains { $0.lowercased() == wanted } }
            .map(\.number)
            .sorted()
            .reduce(into: [Int]()) { if $0.last != $1 { $0.append($1) } }
    }

    /// 选中项里出现过的全部标签名（移除标签时只列真有的），
    /// 大小写不敏感去重、保留首次写法、按小写排序。
    static func labelsPresent(targets: [BatchTarget],
                              selected: Set<Int>) -> [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for target in targets where selected.contains(target.number) {
            for name in target.labelNames {
                let key = name.lowercased()
                if seen.insert(key).inserted { names.append(name) }
            }
        }
        return names.sorted { $0.lowercased() < $1.lowercased() }
    }
}

/// 一批逐条执行的结果汇总：成功编号、失败编号+原因、跳过个数。
struct BatchOutcome: Equatable {
    var succeeded: [Int] = []
    var failures: [(number: Int, message: String)] = []
    var skipped: Int = 0

    static func == (lhs: BatchOutcome, rhs: BatchOutcome) -> Bool {
        lhs.succeeded == rhs.succeeded && lhs.skipped == rhs.skipped
            && lhs.failures.map(\.number) == rhs.failures.map(\.number)
            && lhs.failures.map(\.message) == rhs.failures.map(\.message)
    }

    var allSucceeded: Bool { failures.isEmpty }
    /// 失败后应保留选中的编号，方便只重试失败的。
    var remainingSelection: Set<Int> { Set(failures.map(\.number)) }
}

// MARK: - 通知批量已读

enum BatchNotificationLogic {
    /// 当前筛选结果里未读的 id（去重保序）。已读的不重复调接口。
    static func unreadIDs(in items: [GitHubNotification]) -> [String] {
        var seen: Set<String> = []
        return items.filter(\.unread).map(\.id).filter { seen.insert($0).inserted }
    }

    /// 选中里真正未读的 id（去重保序，按列表顺序执行）。
    static func selectedUnreadIDs(items: [GitHubNotification],
                                  selected: Set<String>) -> [String] {
        unreadIDs(in: items.filter { selected.contains($0.id) })
    }

    /// 按仓库分组未读数（仓库全名 → 未读条数），多到少、同数按名排序。
    static func unreadByRepository(
        _ items: [GitHubNotification]
    ) -> [(repository: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in items where item.unread {
            counts[item.repository.fullName, default: 0] += 1
        }
        return counts
            .map { (repository: $0.key, count: $0.value) }
            .sorted {
                $0.count != $1.count ? $0.count > $1.count
                    : $0.repository < $1.repository
            }
    }

    /// 某个仓库的未读 id（「这个仓库全部已读」用）。
    static func unreadIDs(items: [GitHubNotification],
                          repositoryFullName: String) -> [String] {
        unreadIDs(in: items.filter { $0.repository.fullName == repositoryFullName })
    }

    /// 本地把一批标为已读：showAll 时保留行只改未读标记，
    /// 只看未读时移出列表。失败的 id 不动。
    static func applyingRead(items: [GitHubNotification],
                             readIDs: Set<String>,
                             showAll: Bool) -> [GitHubNotification] {
        if showAll {
            return items.map { item in
                guard readIDs.contains(item.id), item.unread else { return item }
                return GitHubNotification(
                    id: item.id, unread: false, reason: item.reason,
                    updatedAt: item.updatedAt, subject: item.subject,
                    repository: item.repository)
            }
        }
        return items.filter { !readIDs.contains($0.id) }
    }
}
