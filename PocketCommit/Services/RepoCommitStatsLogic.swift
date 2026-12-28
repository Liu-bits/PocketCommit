import Foundation

/// 仓库提交统计（GitHub stats 接口）：近一年每周提交、代码增删、所有者参与。
/// 三个接口首次请求都可能回 202（GitHub 正在计算），界面如实说明、不画假图。

/// GET /repos/{}/stats/commit_activity 的一周：
/// week 为周日 00:00 UTC 的 Unix 时间戳，days 为周日到周六每天的提交数。
struct CommitActivityWeek: Decodable, Identifiable, Equatable {
    let days: [Int]
    let total: Int
    let week: Int

    var id: Int { week }
    var weekStart: Date { Date(timeIntervalSince1970: TimeInterval(week)) }
}

/// GET /repos/{}/stats/code_frequency 的一周，原始格式是
/// [周时间戳, 新增行数, 删除行数]（删除为负数），这里解成具名字段。
struct CodeFrequencyWeek: Decodable, Identifiable, Equatable {
    let week: Int
    let additions: Int
    /// 删除行数，GitHub 回负数；存正数方便展示，net 计算时相减。
    let deletions: Int

    var id: Int { week }
    var weekStart: Date { Date(timeIntervalSince1970: TimeInterval(week)) }
    var net: Int { additions - deletions }

    init(week: Int, additions: Int, deletions: Int) {
        self.week = week
        self.additions = additions
        self.deletions = abs(deletions)
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        let week = try container.decode(Int.self)
        let additions = try container.decode(Int.self)
        let deletions = try container.decode(Int.self)
        self.init(week: week, additions: additions, deletions: deletions)
    }
}

/// GET /repos/{}/stats/participation：近 52 周每周提交数，
/// all 为所有人，owner 只算仓库所有者。两数组长度可能不一致，
/// 按较短的对齐，不编造缺失周的数据。
struct ParticipationStats: Decodable, Equatable {
    let all: [Int]
    let owner: [Int]
}

enum RepoCommitStatsLogic {

    // MARK: - 提交活跃（commit_activity）

    /// 按 week 升序、同一周去重（保留后出现的），GitHub 偶尔回乱序。
    static func sortedWeeks(_ weeks: [CommitActivityWeek]) -> [CommitActivityWeek] {
        var byWeek: [Int: CommitActivityWeek] = [:]
        for week in weeks { byWeek[week.week] = week }
        return byWeek.values.sorted { $0.week < $1.week }
    }

    static func totalCommits(_ weeks: [CommitActivityWeek]) -> Int {
        sortedWeeks(weeks).reduce(0) { $0 + max($1.total, 0) }
    }

    /// 有提交的周数（活跃周），total 为 0 的周不算。
    static func activeWeekCount(_ weeks: [CommitActivityWeek]) -> Int {
        sortedWeeks(weeks).filter { $0.total > 0 }.count
    }

    /// 提交最多的一周；并列时取最近的一周。全部为 0 时返回 nil，
    /// 界面不把零提交周说成「最活跃」。
    static func busiestWeek(_ weeks: [CommitActivityWeek]) -> CommitActivityWeek? {
        sortedWeeks(weeks)
            .filter { $0.total > 0 }
            .max { lhs, rhs in
                lhs.total == rhs.total ? lhs.week < rhs.week : lhs.total < rhs.total
            }
    }

    /// 周日到周六每天的提交合计（长度恒为 7，days 缺位按 0、多余截断）。
    static func weekdayTotals(_ weeks: [CommitActivityWeek]) -> [Int] {
        var totals = [Int](repeating: 0, count: 7)
        for week in sortedWeeks(weeks) {
            for (index, count) in week.days.prefix(7).enumerated() {
                totals[index] += max(count, 0)
            }
        }
        return totals
    }

    /// 提交最多的星期（0=周日 … 6=周六）；全零返回 nil，并列取靠前的一天。
    static func busiestWeekday(_ weeks: [CommitActivityWeek]) -> Int? {
        let totals = weekdayTotals(weeks)
        guard let best = totals.max(), best > 0 else { return nil }
        return totals.firstIndex(of: best)
    }

    /// 最近连续有提交的周数：从最后一周往前数，最后一周为 0 时
    /// 先跳过它（本周还没提交不算断），再往前断了就停。
    static func currentStreak(_ weeks: [CommitActivityWeek]) -> Int {
        let sorted = sortedWeeks(weeks)
        var index = sorted.count - 1
        if index >= 0, sorted[index].total == 0 { index -= 1 }
        var streak = 0
        while index >= 0, sorted[index].total > 0 {
            streak += 1
            index -= 1
        }
        return streak
    }

    // MARK: - 代码增删（code_frequency）

    static func sortedCodeWeeks(_ weeks: [CodeFrequencyWeek]) -> [CodeFrequencyWeek] {
        var byWeek: [Int: CodeFrequencyWeek] = [:]
        for week in weeks { byWeek[week.week] = week }
        return byWeek.values.sorted { $0.week < $1.week }
    }

    static func totalAdditions(_ weeks: [CodeFrequencyWeek]) -> Int {
        sortedCodeWeeks(weeks).reduce(0) { $0 + max($1.additions, 0) }
    }

    static func totalDeletions(_ weeks: [CodeFrequencyWeek]) -> Int {
        sortedCodeWeeks(weeks).reduce(0) { $0 + $1.deletions }
    }

    /// 净增行数（新增 - 删除），可以为负。
    static func netLines(_ weeks: [CodeFrequencyWeek]) -> Int {
        totalAdditions(weeks) - totalDeletions(weeks)
    }

    /// 最近 N 周（按时间升序返回，供柱状图从左到右画）。
    static func recentCodeWeeks(_ weeks: [CodeFrequencyWeek],
                                count: Int = 26) -> [CodeFrequencyWeek] {
        Array(sortedCodeWeeks(weeks).suffix(max(count, 0)))
    }

    /// 柱状图纵轴上限：增删两侧的最大绝对值，至少 1 防除零。
    static func codeScale(_ weeks: [CodeFrequencyWeek]) -> Int {
        max(weeks.map { max($0.additions, $0.deletions) }.max() ?? 0, 1)
    }

    // MARK: - 所有者参与（participation）

    /// 对齐后的 (全部, 所有者) 周数对，按较短数组截断。
    static func alignedParticipation(_ stats: ParticipationStats)
        -> [(all: Int, owner: Int)] {
        zip(stats.all, stats.owner).map {
            (all: max($0.0, 0), owner: min(max($0.1, 0), max($0.0, 0)))
        }
    }

    static func participationTotals(_ stats: ParticipationStats)
        -> (all: Int, owner: Int) {
        let pairs = alignedParticipation(stats)
        return (pairs.reduce(0) { $0 + $1.all },
                pairs.reduce(0) { $0 + $1.owner })
    }

    /// 所有者提交占比（0…1）；总提交为 0 时 nil，界面不显示假百分比。
    static func ownerShare(_ stats: ParticipationStats) -> Double? {
        let totals = participationTotals(stats)
        guard totals.all > 0 else { return nil }
        return Double(totals.owner) / Double(totals.all)
    }
}
