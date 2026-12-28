import XCTest
@testable import PocketCommit

final class RepoCommitStatsTests: XCTestCase {

    private func weeks() throws -> [CommitActivityWeek] {
        try JSONDecoder().decode(
            [CommitActivityWeek].self,
            from: Data(#"""
            [{"days":[1,2,0,0,0,0,0],"total":3,"week":1704067200},
             {"days":[0,0,5,0,0,0,1],"total":6,"week":1704672000},
             {"days":[0,0,0,0,0,0,0],"total":0,"week":1705276800}]
            """#.utf8))
    }

    func testCommitActivityDecodeAndTotals() throws {
        let weeks = try weeks()
        XCTAssertEqual(RepoCommitStatsLogic.totalCommits(weeks), 9)
        XCTAssertEqual(RepoCommitStatsLogic.activeWeekCount(weeks), 2)
        XCTAssertEqual(RepoCommitStatsLogic.busiestWeek(weeks)?.total, 6)
        XCTAssertEqual(RepoCommitStatsLogic.weekdayTotals(weeks),
                       [1, 2, 5, 0, 0, 0, 1])
        XCTAssertEqual(RepoCommitStatsLogic.busiestWeekday(weeks), 2)
    }

    func testSortedWeeksDedupesAndOrders() throws {
        let shuffled = Array(try weeks().reversed())
        XCTAssertEqual(
            RepoCommitStatsLogic.sortedWeeks(shuffled).map(\.week),
            [1704067200, 1704672000, 1705276800])
        let duplicated = shuffled + [shuffled[0]]
        XCTAssertEqual(RepoCommitStatsLogic.sortedWeeks(duplicated).count, 3)
    }

    func testBusiestWeekTieTakesLatestAndAllZeroIsNil() {
        let tie = [
            CommitActivityWeek(days: [], total: 4, week: 100),
            CommitActivityWeek(days: [], total: 4, week: 200),
        ]
        XCTAssertEqual(RepoCommitStatsLogic.busiestWeek(tie)?.week, 200)
        let zero = [CommitActivityWeek(days: [], total: 0, week: 100)]
        XCTAssertNil(RepoCommitStatsLogic.busiestWeek(zero))
        XCTAssertNil(RepoCommitStatsLogic.busiestWeekday(zero))
    }

    func testCurrentStreakSkipsEmptyCurrentWeek() throws {
        // 最后一周为 0（本周还没提交）不算断，往前两周都有提交
        XCTAssertEqual(RepoCommitStatsLogic.currentStreak(try weeks()), 2)
        let broken = [
            CommitActivityWeek(days: [], total: 1, week: 100),
            CommitActivityWeek(days: [], total: 0, week: 200),
            CommitActivityWeek(days: [], total: 1, week: 300),
        ]
        XCTAssertEqual(RepoCommitStatsLogic.currentStreak(broken), 1)
        XCTAssertEqual(RepoCommitStatsLogic.currentStreak([]), 0)
    }

    func testWeekdayTotalsTruncatesExtraDays() {
        let week = CommitActivityWeek(
            days: [1, 1, 1, 1, 1, 1, 1, 99], total: 106, week: 100)
        XCTAssertEqual(RepoCommitStatsLogic.weekdayTotals([week]),
                       [1, 1, 1, 1, 1, 1, 1])
    }

    func testCodeFrequencyDecodeNegativeDeletions() throws {
        let weeks = try JSONDecoder().decode(
            [CodeFrequencyWeek].self,
            from: Data("[[1704067200,120,-30],[1704672000,10,-50]]".utf8))
        XCTAssertEqual(weeks[0].deletions, 30)
        XCTAssertEqual(weeks[0].net, 90)
        XCTAssertEqual(RepoCommitStatsLogic.totalAdditions(weeks), 130)
        XCTAssertEqual(RepoCommitStatsLogic.totalDeletions(weeks), 80)
        XCTAssertEqual(RepoCommitStatsLogic.netLines(weeks), 50)
        XCTAssertEqual(RepoCommitStatsLogic.codeScale(weeks), 120)
        XCTAssertEqual(RepoCommitStatsLogic.codeScale([]), 1)
    }

    func testRecentCodeWeeksTakesLatestInOrder() {
        let weeks = (0..<30).map {
            CodeFrequencyWeek(week: $0 * 100, additions: $0, deletions: 0)
        }
        let recent = RepoCommitStatsLogic.recentCodeWeeks(
            Array(weeks.reversed()), count: 26)
        XCTAssertEqual(recent.count, 26)
        XCTAssertEqual(recent.first?.week, 400)
        XCTAssertEqual(recent.last?.week, 2900)
    }

    func testParticipationShareAndAlignment() throws {
        let stats = try JSONDecoder().decode(
            ParticipationStats.self,
            from: Data(#"{"all":[10,0,6],"owner":[4,0,6,99]}"#.utf8))
        // 按较短数组对齐，多出的 owner 周不编造
        let totals = RepoCommitStatsLogic.participationTotals(stats)
        XCTAssertEqual(totals.all, 16)
        XCTAssertEqual(totals.owner, 10)
        XCTAssertEqual(RepoCommitStatsLogic.ownerShare(stats) ?? 0,
                       0.625, accuracy: 0.0001)
        let empty = ParticipationStats(all: [0, 0], owner: [0, 0])
        XCTAssertNil(RepoCommitStatsLogic.ownerShare(empty))
        // owner 大于 all 的脏数据钳到 all，占比不超过 1
        let dirty = ParticipationStats(all: [2], owner: [5])
        XCTAssertEqual(RepoCommitStatsLogic.ownerShare(dirty), 1)
    }
}
