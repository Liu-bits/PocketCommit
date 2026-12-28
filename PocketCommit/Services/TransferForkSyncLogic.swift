import Foundation

// MARK: - 仓库转移状态 / 接收转移 + Fork 同步上游
//
// 评估如实：
// - 转移：POST /repos/{}/transfer 发起后，GitHub 没有公开接口
//   查询「待接受的转移」列表，也没有接口代替接收方接受转移；
//   转给个人时接收方要在网页上打开新地址点 Accept transfer。
//   App 能真做的是：发起时把待处理转移记在本机，之后用
//   GET /repos/{newOwner}/{name} 核查所有者是否已变成新所有者，
//   并给接收方网页入口。不编造「已接受/已过期」状态。
// - Fork 同步：POST /repos/{}/merge-upstream {branch} 是真接口，
//   200 回 merge_type（merge/fast-forward/none），409=冲突，
//   422=其他原因同步不了。同步前用 compare 接口看落后多少。

/// 本机记录的一条待处理转移（发起方视角）。
struct PendingTransfer: Codable, Identifiable, Equatable {
    var id: String { oldFullName.lowercased() + "->" + newOwner.lowercased() }
    /// 发起时的仓库全名 owner/repo。
    let oldFullName: String
    /// 仓库名（不含所有者），新地址 = newOwner/repoName。
    let repoName: String
    let newOwner: String
    let initiatedAt: Date

    var expectedFullName: String { "\(newOwner)/\(repoName)" }

    /// 接收方在网页接受转移要打开的新地址。
    var acceptWebURL: URL? {
        URL(string: "https://github.com/\(expectedFullName)")
    }
}

enum TransferLogic {
    enum Status: Equatable {
        /// 新地址已能查到且所有者就是新所有者：转移已完成。
        case completed(currentFullName: String)
        /// 仓库还在旧所有者名下：对方还没接受（或转移未生效）。
        case stillOldOwner
        /// 仓库在第三个所有者名下（又被转走/改名），原样报全名。
        case movedElsewhere(currentFullName: String)
        /// 新旧地址都查不到/没权限看，不能下结论。
        case notVisible
    }

    /// 用核查到的仓库（按新地址或旧地址查到的都行）判定状态；
    /// 查不到传 nil。所有者比较大小写不敏感。
    static func status(pending: PendingTransfer,
                       fetched: Repository?) -> Status {
        guard let fetched else { return .notVisible }
        let owner = fetched.ownerLogin.lowercased()
        if owner == pending.newOwner.lowercased() {
            return .completed(currentFullName: fetched.fullName)
        }
        let oldOwner = pending.oldFullName
            .split(separator: "/").first.map(String.init) ?? ""
        if owner == oldOwner.lowercased() {
            return .stillOldOwner
        }
        return .movedElsewhere(currentFullName: fetched.fullName)
    }

    /// 手输 owner/repo 校验（接收转移时填预期新地址用）：
    /// 恰好一段/一段，两段都非空且不含空格。
    static func isValidFullName(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        return parts.allSatisfy {
            !$0.isEmpty && !$0.contains(where: { $0.isWhitespace })
        }
    }

    /// 从手输全名拆 (owner, name)，不合法返回 nil。
    static func splitFullName(_ input: String) -> (owner: String, name: String)? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard isValidFullName(trimmed) else { return nil }
        let parts = trimmed.split(separator: "/")
        return (String(parts[0]), String(parts[1]))
    }

    /// 记录合并：同 oldFullName+newOwner 只留最新一条，
    /// 按发起时间倒序，上限 20 条。
    static func merged(_ existing: [PendingTransfer],
                       adding new: PendingTransfer) -> [PendingTransfer] {
        var byID: [String: PendingTransfer] = [:]
        for item in existing { byID[item.id] = item }
        byID[new.id] = new
        return Array(byID.values
            .sorted { $0.initiatedAt > $1.initiatedAt }
            .prefix(20))
    }
}

/// 待处理转移的本机存储（UserDefaults JSON）。
/// 只记发起信息，不记任何凭据；换设备/重装就没有了，界面明说。
struct PendingTransferStore {
    static let key = "pendingTransfers.v1"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [PendingTransfer] {
        guard let data = defaults.data(forKey: Self.key),
              let items = try? JSONDecoder().decode(
                [PendingTransfer].self, from: data)
        else { return [] }
        return items.sorted { $0.initiatedAt > $1.initiatedAt }
    }

    func save(_ items: [PendingTransfer]) {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: Self.key)
        }
    }

    @discardableResult
    func record(oldFullName: String, repoName: String,
                newOwner: String, now: Date = Date()) -> [PendingTransfer] {
        let items = TransferLogic.merged(
            load(),
            adding: PendingTransfer(oldFullName: oldFullName,
                                    repoName: repoName,
                                    newOwner: newOwner,
                                    initiatedAt: now))
        save(items)
        return items
    }

    @discardableResult
    func remove(id: String) -> [PendingTransfer] {
        let items = load().filter { $0.id != id }
        save(items)
        return items
    }
}

// MARK: - Fork 同步上游

/// POST /repos/{}/merge-upstream 的返回。
struct MergeUpstreamResult: Decodable, Equatable {
    let message: String?
    /// merge / fast-forward / none，未知值原样保留不猜。
    let mergeType: String?
    let baseBranch: String?

    enum CodingKeys: String, CodingKey {
        case message
        case mergeType = "merge_type"
        case baseBranch = "base_branch"
    }
}

enum ForkSyncLogic {
    enum State: Equatable {
        /// 与上游一致，不用同步。
        case upToDate
        /// 只落后上游，同步是快进/干净合并。
        case behind(Int)
        /// 自己有上游没有的提交且不落后，不用同步。
        case aheadOnly(Int)
        /// 两边都有独有提交，同步会产生合并提交，可能冲突。
        case diverged(ahead: Int, behind: Int)
    }

    /// compare 的 ahead/behind 口径：以 Fork 分支为 head、
    /// 上游同名分支为 base 时，ahead=自己独有，behind=落后上游。
    static func state(aheadBy: Int, behindBy: Int) -> State {
        switch (aheadBy > 0, behindBy > 0) {
        case (false, false): return .upToDate
        case (false, true): return .behind(behindBy)
        case (true, false): return .aheadOnly(aheadBy)
        case (true, true): return .diverged(ahead: aheadBy, behind: behindBy)
        }
    }

    /// 落后上游才有同步的必要（分叉也算落后）。
    static func canSync(aheadBy: Int, behindBy: Int) -> Bool {
        behindBy > 0
    }

    /// compare 接口里上游分支的写法：上游所有者:分支名。
    static func upstreamRef(parentOwner: String, branch: String) -> String {
        "\(parentOwner):\(branch)"
    }

    /// merge_type 的人话文案 key；未知值返回 nil，界面原样显示。
    static func mergeTypeTextKey(_ mergeType: String?) -> String? {
        switch mergeType?.lowercased() {
        case "fast-forward": return "已快进到上游最新"
        case "merge": return "已合并上游更新"
        case "none": return "已经是最新，不用同步"
        default: return nil
        }
    }

    /// 同步失败是不是冲突（409）：冲突要去网页/PR 里解决，
    /// App 不硬同步覆盖。
    static func isConflict(statusCode: Int?) -> Bool {
        statusCode == 409
    }
}
