import Foundation

/// 仓库语言构成详情纯逻辑：总量/主语言/多样性/累计占比/小语种合并。
/// 数据来自 GET /repos/{owner}/{repo}/languages（Linguist 字节数口径：
/// 生成文件与 vendored 代码已被 GitHub 排除，字节数不是行数也不是文件数）。
enum LanguageDetailLogic {
    struct Row: Identifiable, Equatable {
        let name: String
        let bytes: Int
        let fraction: Double
        /// 含本行在内的累计占比（按字节降序）。
        let cumulativeFraction: Double
        var id: String { name }
    }

    struct Summary: Equatable {
        let totalBytes: Int
        let languageCount: Int
        let topName: String?
        let topFraction: Double
        /// 有效语言数 exp(香农熵)：1 表示只有一种语言，等于语言数表示完全均分。
        let effectiveLanguages: Double
    }

    /// 按字节降序的行；同字节按名字升序保证稳定；非正字节丢弃。
    static func rows(from bytesByLanguage: [String: Int]) -> [Row] {
        let positive = bytesByLanguage.filter { $0.value > 0 }
        let total = positive.values.reduce(0, +)
        guard total > 0 else { return [] }
        var cumulative = 0
        return positive
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            .map { entry in
                cumulative += entry.value
                return Row(name: entry.key, bytes: entry.value,
                           fraction: Double(entry.value) / Double(total),
                           cumulativeFraction: min(Double(cumulative) / Double(total), 1))
            }
    }

    static func summary(from bytesByLanguage: [String: Int]) -> Summary {
        let rows = rows(from: bytesByLanguage)
        let total = rows.reduce(0) { $0 + $1.bytes }
        let entropy = rows.reduce(0.0) { acc, row in
            row.fraction > 0 ? acc - row.fraction * log(row.fraction) : acc
        }
        return Summary(totalBytes: total,
                       languageCount: rows.count,
                       topName: rows.first?.name,
                       topFraction: rows.first?.fraction ?? 0,
                       effectiveLanguages: rows.isEmpty ? 0 : exp(entropy))
    }

    /// 展示行：占比低于阈值（默认 1%）的尾巴合并成一行「其余」，
    /// 但至少保留第一名；合并行名字由调用方本地化传入。
    static func displayRows(from bytesByLanguage: [String: Int],
                            otherName: String,
                            threshold: Double = 0.01) -> [Row] {
        let all = rows(from: bytesByLanguage)
        guard all.count > 1 else { return all }
        let head = all.filter { $0.fraction >= threshold }
        let tail = all.filter { $0.fraction < threshold }
        guard !tail.isEmpty, !head.isEmpty else { return all }
        let tailBytes = tail.reduce(0) { $0 + $1.bytes }
        let total = all.reduce(0) { $0 + $1.bytes }
        let other = Row(name: otherName, bytes: tailBytes,
                        fraction: total > 0 ? Double(tailBytes) / Double(total) : 0,
                        cumulativeFraction: 1)
        return head + [other]
    }

    /// 被合并进「其余」的语言数（界面说明用）。
    static func mergedCount(from bytesByLanguage: [String: Int],
                            threshold: Double = 0.01) -> Int {
        let all = rows(from: bytesByLanguage)
        guard all.count > 1 else { return 0 }
        let tail = all.filter { $0.fraction < threshold }
        return tail.isEmpty || tail.count == all.count ? 0 : tail.count
    }
}

/// 提交作者统计纯逻辑：基于 stats/contributors 的逐周数据聚合到人。
/// 口径：GitHub 默认分支历史、近一年逐周；删除行 d 为正数。
enum AuthorStatsLogic {
    struct AuthorRow: Identifiable, Equatable {
        let name: String
        let avatarUrl: URL?
        let isBot: Bool
        let commits: Int
        let additions: Int
        let deletions: Int
        /// 有提交的周数。
        let activeWeeks: Int
        /// 最近 26 周提交数。
        let recentCommits: Int
        /// 最近一次有提交的周起始日；从未提交为 nil。
        let lastActiveWeek: Date?
        var id: String { name }
        var netLines: Int { additions - deletions }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case commits, additions, deletions, recent
        var id: String { rawValue }
    }

    static func isBot(login: String?) -> Bool {
        guard let login else { return false }
        return login.hasSuffix("[bot]")
    }

    /// 聚合每位作者；同名（匿名同名）合并；周数据重复周按周去重取大值防双计。
    static func rows(from activity: [ContributorActivity]) -> [AuthorRow] {
        struct Acc {
            var avatarUrl: URL?
            var isBot = false
            var weeks: [Int: ContributorActivity.Week] = [:]
        }
        var byName: [String: Acc] = [:]
        var order: [String] = []
        for person in activity {
            let name = person.displayName
            if byName[name] == nil { order.append(name) }
            var acc = byName[name] ?? Acc()
            if acc.avatarUrl == nil { acc.avatarUrl = person.author?.avatarUrl }
            acc.isBot = acc.isBot || isBot(login: person.author?.login)
            for week in person.weeks {
                if let existing = acc.weeks[week.w] {
                    // 重复周逐字段取大：只按提交数选整周会丢掉另一份的增删行
                    acc.weeks[week.w] = ContributorActivity.Week(
                        w: week.w,
                        a: max(existing.a, week.a),
                        d: max(existing.d, week.d),
                        c: max(existing.c, week.c))
                } else {
                    acc.weeks[week.w] = week
                }
            }
            byName[name] = acc
        }
        // 近 26 周按日历窗口算（以全部数据最新一周为终点），
        // 不能按条数 suffix：周数据缺周时 26 条会跨到更早。
        let latestWeek = activity.flatMap(\.weeks).map(\.w).max()
        let recentCutoff = latestWeek.map { $0 - 25 * 604_800 }
        return order.compactMap { name in
            guard let acc = byName[name] else { return nil }
            let weeks = acc.weeks.values.sorted { $0.w < $1.w }
            let active = weeks.filter { $0.c > 0 }
            return AuthorRow(
                name: name,
                avatarUrl: acc.avatarUrl,
                isBot: acc.isBot,
                commits: weeks.reduce(0) { $0 + max($1.c, 0) },
                additions: weeks.reduce(0) { $0 + max($1.a, 0) },
                deletions: weeks.reduce(0) { $0 + max($1.d, 0) },
                activeWeeks: active.count,
                recentCommits: weeks
                    .filter { week in recentCutoff.map { cutoff in cutoff <= week.w } ?? false }
                    .reduce(0) { $0 + max($1.c, 0) },
                lastActiveWeek: active.last?.date)
        }
    }

    static func sorted(_ rows: [AuthorRow], by sort: Sort) -> [AuthorRow] {
        func key(_ row: AuthorRow) -> Int {
            switch sort {
            case .commits: return row.commits
            case .additions: return row.additions
            case .deletions: return row.deletions
            case .recent: return row.recentCommits
            }
        }
        return rows.sorted { lhs, rhs in
            key(lhs) == key(rhs) ? lhs.name < rhs.name : key(lhs) > key(rhs)
        }
    }

    static func totalCommits(_ rows: [AuthorRow]) -> Int {
        rows.reduce(0) { $0 + max($1.commits, 0) }
    }

    /// 机器人提交占比；无提交返回 nil 不编造。
    static func botShare(_ rows: [AuthorRow]) -> Double? {
        let total = totalCommits(rows)
        guard total > 0 else { return nil }
        let bots = rows.filter(\.isBot).reduce(0) { $0 + max($1.commits, 0) }
        return min(Double(bots) / Double(total), 1)
    }

    static func share(commits: Int, total: Int) -> Double {
        guard commits > 0, total > 0 else { return 0 }
        return min(Double(commits) / Double(total), 1)
    }
}
