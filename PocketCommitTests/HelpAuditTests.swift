import XCTest
@testable import PocketCommit

/// 切片54：十四次审计（52-53）回归 + 帮助页扩充。
final class HelpAuditTests: XCTestCase {
    private let identity: (String) -> String = { $0 }

    func testHelpCatalogExpandedTo21Topics() {
        XCTAssertEqual(HelpCatalog.topics.count, 21)
        for id in ["explore", "composer", "pr-advanced",
                   "insights", "data-transfer", "subscriptions"] {
            XCTAssertNotNil(HelpCatalog.topic(id: id), "缺少帮助主题 \(id)")
        }
        XCTAssertEqual(Set(HelpCatalog.topics.map(\.id)).count, 21)
    }

    func testHelpSearchChineseBodyInEnglishUI() {
        // 英文界面 resolve 把正文换成英文，中文正文词仍应能搜到
        let english: (String) -> String = { key in
            key.count > 40 ? "english body text" : key
        }
        let hits = HelpSearch.filter(HelpCatalog.topics, query: "逐行", resolve: english)
        XCTAssertTrue(hits.contains { $0.id == "pr-advanced" })
        let cache = HelpSearch.filter(HelpCatalog.topics, query: "缓存清理", resolve: english)
        XCTAssertTrue(cache.contains { $0.id == "data-transfer" })
    }

    func testHelpSearchNewTopicsEnglishKeywords() {
        XCTAssertTrue(HelpSearch.filter(
            HelpCatalog.topics, query: "trending", resolve: identity)
            .contains { $0.id == "explore" })
        XCTAssertTrue(HelpSearch.filter(
            HelpCatalog.topics, query: "quota", resolve: identity)
            .contains { $0.id == "subscriptions" })
        XCTAssertTrue(HelpSearch.filter(
            HelpCatalog.topics, query: "auto merge", resolve: identity)
            .contains { $0.id == "pr-advanced" })
    }

    private func activity(login: String,
                          weeks: [(Int, Int, Int, Int)]) -> ContributorActivity {
        ContributorActivity(
            total: 0,
            author: GitHubUser(id: 1, login: login, name: nil, avatarUrl: nil,
                               htmlUrl: nil, bio: nil, company: nil, location: nil,
                               blog: nil, followers: nil, following: nil,
                               publicRepos: nil, createdAt: nil),
            weeks: weeks.map {
                ContributorActivity.Week(w: $0.0, a: $0.1, d: $0.2, c: $0.3)
            })
    }

    func testAuthorRecentWindowIsCalendarNotEntryCount() {
        let week = 604_800
        // alice 只有很久以前一周：按条数 suffix 会误算进近 26 周
        // bob 的最新一周把窗口终点推到第 100 周
        let rows = AuthorStatsLogic.rows(from: [
            activity(login: "alice", weeks: [(0, 0, 0, 5)]),
            activity(login: "bob", weeks: [(100 * week, 0, 0, 1)]),
        ])
        XCTAssertEqual(rows.first { $0.name == "alice" }?.recentCommits, 0)
        XCTAssertEqual(rows.first { $0.name == "bob" }?.recentCommits, 1)
        // 隔周一条共 30 条、最后一周为终点：26 周窗口内只有 13 条
        let sparse = (0..<30).map { (100 * week - $0 * 2 * week, 0, 0, 1) }
        let sparseRows = AuthorStatsLogic.rows(from: [
            activity(login: "carol", weeks: sparse)])
        XCTAssertEqual(sparseRows.first?.commits, 30)
        XCTAssertEqual(sparseRows.first?.recentCommits, 13)
    }

    func testAuthorDuplicateWeekMergesMaxPerField() {
        let rows = AuthorStatsLogic.rows(from: [
            activity(login: "alice",
                     weeks: [(100, 10, 0, 1), (100, 0, 7, 3)]),
        ])
        XCTAssertEqual(rows.first?.additions, 10)
        XCTAssertEqual(rows.first?.deletions, 7)
        XCTAssertEqual(rows.first?.commits, 3)
    }

    func testCSVFieldBlocksFormulaInjection() {
        XCTAssertEqual(DownloadExportLogic.csvField("=2+5"), "'=2+5")
        XCTAssertEqual(DownloadExportLogic.csvField("+cmd"), "'+cmd")
        XCTAssertEqual(DownloadExportLogic.csvField("-cmd"), "'-cmd")
        XCTAssertEqual(DownloadExportLogic.csvField("@SUM(1)"), "'@SUM(1)")
        XCTAssertEqual(DownloadExportLogic.csvField("=a,b"), "\"'=a,b\"")
        XCTAssertEqual(DownloadExportLogic.csvField("plain.txt"), "plain.txt")
    }

    func testDownloadMarkdownEscapesSourceAndFileNameExtension() {
        let item = DownloadExportItem(
            fileName: "a.ipa", source: "[点我](https://example.com)",
            sizeBytes: 10, savedPath: "/tmp/a.ipa",
            finishedAt: Date(timeIntervalSince1970: 0), fileExists: true)
        let md = DownloadExportLogic.markdown(
            title: "下载记录", countLabel: "1 条", missingLabel: "已移动",
            items: [item], date: Date(timeIntervalSince1970: 0))
        XCTAssertFalse(md.contains("](https://example.com)"))
        XCTAssertTrue(md.contains("\\[点我\\]"))
        let name = DownloadExportLogic.fileName(fileExtension: "m/d")
        XCTAssertTrue(name.hasSuffix(".md"))
        XCTAssertFalse(name.contains("/"))
        XCTAssertTrue(DownloadExportLogic.fileName(fileExtension: "")
            .hasSuffix(".txt"))
    }
}
