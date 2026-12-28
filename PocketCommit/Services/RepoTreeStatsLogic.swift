import Foundation

// MARK: - 文件树增强（大小汇总 / 最后提交）

/// 文件树纯逻辑：文件夹递归汇总、仓库总量、最大文件、占比。
/// 输入是递归 tree 接口的全部条目；草稿-only 文件 size 为 nil 按 0 计，
/// 界面需如实说明草稿文件大小未计入（内容在本地草稿里）。
enum FileTreeLogic {
    struct FolderStats: Equatable {
        let fileCount: Int
        let totalBytes: Int64
    }

    /// 某个文件夹（含全部子目录）的文件数与总大小。
    /// folderPath 为空串表示仓库根（全仓库）。
    static func folderStats(entries: [TreeEntry], folderPath: String) -> FolderStats {
        let prefix = folderPath.isEmpty ? "" : folderPath + "/"
        var count = 0
        var bytes: Int64 = 0
        for entry in entries where !entry.isDirectory {
            guard prefix.isEmpty || entry.path.hasPrefix(prefix) else { continue }
            count += 1
            bytes += Int64(max(entry.size ?? 0, 0))
        }
        return FolderStats(fileCount: count, totalBytes: bytes)
    }

    /// 当前目录直接子文件数（不含子目录里的），界面标注口径用。
    static func directFileCount(entries: [TreeEntry], folderPath: String) -> Int {
        let prefix = folderPath.isEmpty ? "" : folderPath + "/"
        return entries.filter { entry in
            guard !entry.isDirectory, entry.path.hasPrefix(prefix) else { return false }
            let rest = String(entry.path.dropFirst(prefix.count))
            return !rest.isEmpty && !rest.contains("/")
        }.count
    }

    /// 全仓库最大的 N 个文件（同大小按路径排，保证顺序稳定）。
    static func largestFiles(entries: [TreeEntry], limit: Int = 5) -> [TreeEntry] {
        entries.filter { !$0.isDirectory && ($0.size ?? 0) > 0 }
            .sorted {
                let a = $0.size ?? 0, b = $1.size ?? 0
                return a != b ? a > b : $0.path < $1.path
            }
            .prefix(max(limit, 0))
            .map { $0 }
    }

    /// 单文件占仓库总大小的比例，防除零、封顶 1。
    static func share(size: Int?, totalBytes: Int64) -> Double {
        guard let size, size > 0, totalBytes > 0 else { return 0 }
        return min(Double(size) / Double(totalBytes), 1)
    }

    /// 最后提交一行摘要：作者 · 相对时间由界面拼，这里只给标题截断。
    static func lastCommitTitle(_ commit: CommitSummary, maxLength: Int = 60) -> String {
        let title = commit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count > maxLength else { return title }
        return String(title.prefix(max(maxLength - 1, 1))) + "…"
    }
}

// MARK: - 任意两提交对比

/// 提交对比纯逻辑：ref 校验（短/长 SHA、分支名、Tag 名都认）。
enum CommitCompareLogic {
    /// 合法对比端点：4–40 位十六进制 SHA，或不含空白与 .. 的 ref 名。
    static func isValidRef(_ raw: String) -> Bool {
        let ref = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ref.isEmpty, ref.count <= 200 else { return false }
        if ref.range(of: "^[0-9a-fA-F]{4,40}$", options: .regularExpression) != nil {
            return true
        }
        // ref 名：不含空白、..、~ ^ : ? * [ \，不以 / 或 . 开头结尾
        let bad = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "~^:?*[\\"))
        if ref.rangeOfCharacter(from: bad) != nil { return false }
        if ref.contains("..") || ref.contains("//") { return false }
        if ref.hasPrefix("/") || ref.hasSuffix("/") { return false }
        if ref.hasPrefix(".") || ref.hasSuffix(".") { return false }
        if ref.hasSuffix(".lock") { return false }
        return true
    }

    static func canCompare(base: String, head: String) -> Bool {
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let h = head.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidRef(b) && isValidRef(h) && b != h
    }

    /// 界面展示用短名：长 SHA 只显示前 7 位，其它原样。
    static func displayRef(_ raw: String) -> String {
        let ref = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if ref.count == 40,
           ref.range(of: "^[0-9a-fA-F]{40}$", options: .regularExpression) != nil {
            return String(ref.prefix(7))
        }
        return ref
    }
}

// MARK: - 贡献者提交统计图

/// GET /repos/{owner}/{repo}/stats/contributors 的一条。
/// GitHub 首次请求常回 202（正在计算），界面要如实说明稍后再看。
struct ContributorActivity: Codable, Identifiable, Hashable {
    let total: Int
    let author: GitHubUser?
    let weeks: [Week]

    struct Week: Codable, Hashable {
        let w: Int          // 周起始时间戳（周日 00:00 UTC）
        let a: Int          // 新增行
        let d: Int          // 删除行
        let c: Int          // 提交数
        var date: Date { Date(timeIntervalSince1970: TimeInterval(w)) }
    }

    var id: String { author?.login ?? "anon-\(total)" }
    var displayName: String {
        author?.login ?? NSLocalizedString("匿名贡献者", comment: "")
    }
}

/// 贡献者统计纯逻辑：总量/占比/集中度/周聚合，可单测。
enum ContributorStatsLogic {
    static func totalCommits(_ contributors: [Contributor]) -> Int {
        contributors.reduce(0) { $0 + max($1.contributions, 0) }
    }

    /// 单人占比，防除零、封顶 1。
    static func share(contributions: Int, total: Int) -> Double {
        guard contributions > 0, total > 0 else { return 0 }
        return min(Double(contributions) / Double(total), 1)
    }

    /// 前 N 名合计占比（集中度），名单先按贡献降序排。
    static func topShare(_ contributors: [Contributor], top: Int) -> Double {
        let total = totalCommits(contributors)
        guard total > 0, top > 0 else { return 0 }
        let head = contributors
            .sorted { $0.contributions > $1.contributions }
            .prefix(top)
            .reduce(0) { $0 + max($1.contributions, 0) }
        return min(Double(head) / Double(total), 1)
    }

    struct WeekTotal: Identifiable, Equatable {
        let weekStart: Date
        let commits: Int
        let additions: Int
        let deletions: Int
        var id: Date { weekStart }
    }

    /// 把所有贡献者的周数据按周聚合，只保留最近 N 周（按时间升序）。
    /// 某周全员 0 提交也保留（图上是空柱），不编造缺失的周。
    static func weeklyTotals(_ activity: [ContributorActivity],
                             lastWeeks: Int = 26) -> [WeekTotal] {
        var byWeek: [Int: (commits: Int, additions: Int, deletions: Int)] = [:]
        for person in activity {
            for week in person.weeks {
                var bucket = byWeek[week.w] ?? (0, 0, 0)
                bucket.commits += max(week.c, 0)
                bucket.additions += max(week.a, 0)
                bucket.deletions += max(week.d, 0)
                byWeek[week.w] = bucket
            }
        }
        let sorted = byWeek.keys.sorted()
        return sorted.suffix(max(lastWeeks, 0)).map { w in
            let bucket = byWeek[w] ?? (0, 0, 0)
            return WeekTotal(weekStart: Date(timeIntervalSince1970: TimeInterval(w)),
                             commits: bucket.commits,
                             additions: bucket.additions,
                             deletions: bucket.deletions)
        }
    }

    /// 某贡献者最近 N 周提交数（个人小图/排序校验用）。
    static func recentCommits(_ person: ContributorActivity, lastWeeks: Int = 26) -> Int {
        person.weeks.sorted { $0.w < $1.w }
            .suffix(max(lastWeeks, 0))
            .reduce(0) { $0 + max($1.c, 0) }
    }
}
