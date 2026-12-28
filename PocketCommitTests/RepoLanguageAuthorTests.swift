import XCTest
@testable import PocketCommit

final class RepoLanguageAuthorTests: XCTestCase {
    func testLanguageRowsSortedCumulativeAndTieBreak() {
        let rows = LanguageDetailLogic.rows(
            from: ["Swift": 700, "C": 200, "HTML": 100, "Zero": 0, "Neg": -5])
        XCTAssertEqual(rows.map(\.name), ["Swift", "C", "HTML"])
        XCTAssertEqual(rows[0].fraction, 0.7, accuracy: 0.0001)
        XCTAssertEqual(rows[1].cumulativeFraction, 0.9, accuracy: 0.0001)
        XCTAssertEqual(rows[2].cumulativeFraction, 1, accuracy: 0.0001)
        let tie = LanguageDetailLogic.rows(from: ["B": 10, "A": 10])
        XCTAssertEqual(tie.map(\.name), ["A", "B"])
        XCTAssertTrue(LanguageDetailLogic.rows(from: [:]).isEmpty)
    }

    func testLanguageSummaryEffectiveLanguages() {
        let single = LanguageDetailLogic.summary(from: ["Swift": 100])
        XCTAssertEqual(single.languageCount, 1)
        XCTAssertEqual(single.topName, "Swift")
        XCTAssertEqual(single.effectiveLanguages, 1, accuracy: 0.0001)
        let even = LanguageDetailLogic.summary(
            from: ["A": 50, "B": 50, "C": 50, "D": 50])
        XCTAssertEqual(even.effectiveLanguages, 4, accuracy: 0.0001)
        let skewed = LanguageDetailLogic.summary(from: ["A": 990, "B": 10])
        XCTAssertGreaterThan(skewed.effectiveLanguages, 1)
        XCTAssertLessThan(skewed.effectiveLanguages, 1.2)
        let empty = LanguageDetailLogic.summary(from: [:])
        XCTAssertEqual(empty.totalBytes, 0)
        XCTAssertNil(empty.topName)
        XCTAssertEqual(empty.effectiveLanguages, 0)
    }

    func testLanguageDisplayRowsMergesSmallTail() {
        let bytes = ["Swift": 9700, "C": 200, "HTML": 60, "CSS": 40]
        let rows = LanguageDetailLogic.displayRows(from: bytes, otherName: "Other")
        XCTAssertEqual(rows.map(\.name), ["Swift", "C", "Other"])
        XCTAssertEqual(rows.last?.bytes, 100)
        XCTAssertEqual(rows.last?.cumulativeFraction, 1)
        XCTAssertEqual(LanguageDetailLogic.mergedCount(from: bytes), 2)
        // 全部都小（均分 200 种）不合并，避免只剩一行「其余」
        let many = Dictionary(uniqueKeysWithValues: (0..<200).map { ("L\($0)", 1) })
        XCTAssertEqual(LanguageDetailLogic.mergedCount(from: many), 0)
        XCTAssertEqual(LanguageDetailLogic.displayRows(
            from: many, otherName: "Other").count, 200)
        // 单语言不合并
        XCTAssertEqual(LanguageDetailLogic.displayRows(
            from: ["Swift": 1], otherName: "Other").count, 1)
    }

    private func activity(login: String?, total: Int,
                          weeks: [(Int, Int, Int, Int)]) -> ContributorActivity {
        ContributorActivity(
            total: total,
            author: login.map {
                GitHubUser(id: 1, login: $0, name: nil, avatarUrl: nil,
                           htmlUrl: nil, bio: nil, company: nil, location: nil,
                           blog: nil, followers: nil, following: nil,
                           publicRepos: nil, createdAt: nil)
            },
            weeks: weeks.map {
                ContributorActivity.Week(w: $0.0, a: $0.1, d: $0.2, c: $0.3)
            })
    }

    func testAuthorRowsAggregateAndDedupWeeks() {
        let rows = AuthorStatsLogic.rows(from: [
            activity(login: "alice", total: 3,
                     weeks: [(100, 10, 2, 2), (200, 5, 1, 1), (200, 5, 1, 1)]),
            activity(login: "dependabot[bot]", total: 1,
                     weeks: [(200, 3, 3, 1)]),
            activity(login: nil, total: 0, weeks: [(100, 0, 0, 0)]),
        ])
        XCTAssertEqual(rows.count, 3)
        let alice = rows.first { $0.name == "alice" }
        XCTAssertEqual(alice?.commits, 3)          // 重复周不双计
        XCTAssertEqual(alice?.additions, 15)
        XCTAssertEqual(alice?.deletions, 3)
        XCTAssertEqual(alice?.netLines, 12)
        XCTAssertEqual(alice?.activeWeeks, 2)
        XCTAssertEqual(alice?.lastActiveWeek,
                       Date(timeIntervalSince1970: 200))
        XCTAssertEqual(rows.first { $0.isBot }?.name, "dependabot[bot]")
        XCTAssertNil(rows.last?.lastActiveWeek)
    }

    func testAuthorSortAndBotShare() {
        let rows = AuthorStatsLogic.rows(from: [
            activity(login: "alice", total: 5, weeks: [(100, 10, 0, 5)]),
            activity(login: "bob", total: 2, weeks: [(100, 500, 400, 2)]),
            activity(login: "ci[bot]", total: 3, weeks: [(100, 1, 1, 3)]),
        ])
        XCTAssertEqual(AuthorStatsLogic.sorted(rows, by: .commits)
            .map(\.name), ["alice", "ci[bot]", "bob"])
        XCTAssertEqual(AuthorStatsLogic.sorted(rows, by: .additions)
            .first?.name, "bob")
        XCTAssertEqual(AuthorStatsLogic.sorted(rows, by: .deletions)
            .first?.name, "bob")
        XCTAssertEqual(AuthorStatsLogic.botShare(rows) ?? -1, 0.3,
                       accuracy: 0.0001)
        XCTAssertNil(AuthorStatsLogic.botShare([]))
        XCTAssertEqual(AuthorStatsLogic.share(commits: 1, total: 0), 0)
        XCTAssertTrue(AuthorStatsLogic.isBot(login: "x[bot]"))
        XCTAssertFalse(AuthorStatsLogic.isBot(login: "bot"))
        XCTAssertFalse(AuthorStatsLogic.isBot(login: nil))
    }

    func testAuthorRecentWindow() {
        let weeks = (0..<30).map { (1000 + $0 * 604800, 1, 0, 1) }
        let rows = AuthorStatsLogic.rows(from: [
            activity(login: "alice", total: 30, weeks: weeks)])
        XCTAssertEqual(rows.first?.commits, 30)
        XCTAssertEqual(rows.first?.recentCommits, 26)
        XCTAssertEqual(rows.first?.activeWeeks, 30)
    }
}
