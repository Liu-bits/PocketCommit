import XCTest
@testable import PocketCommit

final class FileTreeCompareStatsTests: XCTestCase {
    private func entry(_ path: String, _ type: String = "blob",
                       size: Int? = nil) -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "abc", size: size)
    }

    private var sampleEntries: [TreeEntry] {
        [
            entry("README.md", size: 100),
            entry("src", "tree"),
            entry("src/main.swift", size: 300),
            entry("src/util", "tree"),
            entry("src/util/helper.swift", size: 200),
            entry("docs/guide.md", size: 50),
            entry("draft-new.swift")   // 草稿-only，size 为 nil
        ]
    }

    // MARK: 文件树汇总

    func testFolderStatsRecursive() {
        let src = FileTreeLogic.folderStats(entries: sampleEntries, folderPath: "src")
        XCTAssertEqual(src.fileCount, 2)
        XCTAssertEqual(src.totalBytes, 500)
        let root = FileTreeLogic.folderStats(entries: sampleEntries, folderPath: "")
        XCTAssertEqual(root.fileCount, 5)
        XCTAssertEqual(root.totalBytes, 650)
        let none = FileTreeLogic.folderStats(entries: sampleEntries, folderPath: "nope")
        XCTAssertEqual(none, .init(fileCount: 0, totalBytes: 0))
    }

    func testFolderStatsPrefixNotSubstring() {
        // src2 不能被 src 的前缀误算
        let entries = sampleEntries + [entry("src2/other.swift", size: 999)]
        let src = FileTreeLogic.folderStats(entries: entries, folderPath: "src")
        XCTAssertEqual(src.totalBytes, 500)
    }

    func testDirectFileCount() {
        XCTAssertEqual(FileTreeLogic.directFileCount(
            entries: sampleEntries, folderPath: ""), 2)
        XCTAssertEqual(FileTreeLogic.directFileCount(
            entries: sampleEntries, folderPath: "src"), 1)
    }

    func testLargestFilesAndShare() {
        let largest = FileTreeLogic.largestFiles(entries: sampleEntries, limit: 2)
        XCTAssertEqual(largest.map(\.path), ["src/main.swift", "src/util/helper.swift"])
        XCTAssertEqual(FileTreeLogic.share(size: 325, totalBytes: 650), 0.5)
        XCTAssertEqual(FileTreeLogic.share(size: nil, totalBytes: 650), 0)
        XCTAssertEqual(FileTreeLogic.share(size: 10, totalBytes: 0), 0)
        XCTAssertEqual(FileTreeLogic.share(size: 9999, totalBytes: 650), 1)
    }

    func testLastCommitTitleTruncation() throws {
        let json = """
        {"sha":"abc1234","commit":{"message":"\(String(repeating: "长", count: 80))\\n正文",
        "author":{"name":"Mike","email":"m@e.com","date":"2026-12-28T00:00:00Z"}},
        "author":null,"html_url":null}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let commit = try decoder.decode(CommitSummary.self, from: Data(json.utf8))
        let title = FileTreeLogic.lastCommitTitle(commit, maxLength: 10)
        XCTAssertEqual(title.count, 10)
        XCTAssertTrue(title.hasSuffix("…"))
    }

    // MARK: 提交对比 ref 校验

    func testValidRefs() {
        XCTAssertTrue(CommitCompareLogic.isValidRef("abc1234"))
        XCTAssertTrue(CommitCompareLogic.isValidRef(
            "0123456789abcdef0123456789abcdef01234567"))
        XCTAssertTrue(CommitCompareLogic.isValidRef("main"))
        XCTAssertTrue(CommitCompareLogic.isValidRef("feature/login-fix"))
        XCTAssertTrue(CommitCompareLogic.isValidRef("v0.0.1-beta"))
        XCTAssertTrue(CommitCompareLogic.isValidRef(" release/1.0 "))
    }

    func testInvalidRefs() {
        XCTAssertFalse(CommitCompareLogic.isValidRef(""))
        XCTAssertFalse(CommitCompareLogic.isValidRef("   "))
        XCTAssertFalse(CommitCompareLogic.isValidRef("a b"))
        XCTAssertFalse(CommitCompareLogic.isValidRef("main..dev"))
        XCTAssertFalse(CommitCompareLogic.isValidRef("/main"))
        XCTAssertFalse(CommitCompareLogic.isValidRef("main/"))
        XCTAssertFalse(CommitCompareLogic.isValidRef("feat~1"))
        XCTAssertFalse(CommitCompareLogic.isValidRef("x.lock"))
    }

    func testCanCompareAndDisplay() {
        XCTAssertTrue(CommitCompareLogic.canCompare(base: "main", head: "abc1234"))
        XCTAssertFalse(CommitCompareLogic.canCompare(base: "main", head: "main"))
        XCTAssertFalse(CommitCompareLogic.canCompare(base: "", head: "main"))
        XCTAssertEqual(CommitCompareLogic.displayRef(
            "0123456789abcdef0123456789abcdef01234567"), "0123456")
        XCTAssertEqual(CommitCompareLogic.displayRef("feature/x"), "feature/x")
    }

    // MARK: 贡献者统计

    private func contributor(_ login: String, _ count: Int) -> Contributor {
        Contributor(login: login, avatarUrl: nil, htmlUrl: nil,
                    contributions: count, type: "User", name: nil, email: nil)
    }

    func testContributorShareAndConcentration() {
        let people = [contributor("a", 60), contributor("b", 30),
                      contributor("c", 10)]
        XCTAssertEqual(ContributorStatsLogic.totalCommits(people), 100)
        XCTAssertEqual(ContributorStatsLogic.share(contributions: 60, total: 100), 0.6)
        XCTAssertEqual(ContributorStatsLogic.share(contributions: 5, total: 0), 0)
        XCTAssertEqual(ContributorStatsLogic.topShare(people, top: 1), 0.6)
        XCTAssertEqual(ContributorStatsLogic.topShare(people, top: 3), 1)
        XCTAssertEqual(ContributorStatsLogic.topShare([], top: 3), 0)
    }

    func testContributorActivityDecodingAndWeeklyTotals() throws {
        let json = """
        [{"total":5,"author":{"id":1,"login":"Mike","avatar_url":null,"html_url":null},
          "weeks":[{"w":1766275200,"a":10,"d":2,"c":3},
                   {"w":1766880000,"a":1,"d":0,"c":2}]},
         {"total":1,"author":null,
          "weeks":[{"w":1766880000,"a":4,"d":1,"c":1}]}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let activity = try decoder.decode(
            [ContributorActivity].self, from: Data(json.utf8))
        XCTAssertEqual(activity.count, 2)
        XCTAssertEqual(activity[1].displayName.isEmpty, false)
        let weeks = ContributorStatsLogic.weeklyTotals(activity)
        XCTAssertEqual(weeks.count, 2)
        XCTAssertEqual(weeks[0].commits, 3)
        XCTAssertEqual(weeks[1].commits, 3)
        XCTAssertEqual(weeks[1].additions, 5)
        XCTAssertEqual(weeks[1].deletions, 1)
        XCTAssertEqual(ContributorStatsLogic.recentCommits(activity[0]), 5)
        XCTAssertEqual(ContributorStatsLogic.recentCommits(
            activity[0], lastWeeks: 1), 2)
    }

    func testWeeklyTotalsKeepsOnlyRecentWeeks() {
        let weeks = (0..<30).map {
            ContributorActivity.Week(w: 1_700_000_000 + $0 * 604_800,
                                     a: 0, d: 0, c: $0)
        }
        let person = ContributorActivity(total: 435, author: nil, weeks: weeks)
        let totals = ContributorStatsLogic.weeklyTotals([person], lastWeeks: 26)
        XCTAssertEqual(totals.count, 26)
        XCTAssertEqual(totals.first?.commits, 4)
        XCTAssertEqual(totals.last?.commits, 29)
    }
}
