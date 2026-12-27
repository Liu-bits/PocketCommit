import XCTest
@testable import PocketCommit

final class WatchSubscriptionTests: XCTestCase {

    private func decode(_ json: String) throws -> WatchSubscription {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(WatchSubscription.self, from: Data(json.utf8))
    }

    func testWatchingDecodes() throws {
        let sub = try decode("""
        {"subscribed":true,"ignored":false,"reason":"subscribed",
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        XCTAssertTrue(sub.isWatching)
        XCTAssertEqual(sub.reason, "subscribed")
    }

    func testIgnoredIsNotWatching() throws {
        let sub = try decode("""
        {"subscribed":false,"ignored":true,"reason":null,"created_at":null}
        """)
        XCTAssertFalse(sub.isWatching)
        XCTAssertTrue(sub.ignored)
    }
}

final class IssueMetaDecodeTests: XCTestCase {

    func testIssueWithMilestoneAndAssignees() throws {
        let json = """
        {"id":1,"number":7,"title":"t","body":null,"state":"open",
         "labels":[{"id":2,"name":"bug","color":"d73a4a","description":null,
                    "default":true}],
         "user":{"id":10,"login":"me","avatar_url":null},
         "comments":3,"created_at":"2026-12-28T00:00:00Z",
         "updated_at":"2026-12-28T01:00:00Z","html_url":null,
         "assignees":[{"id":11,"login":"alice","avatar_url":null}],
         "milestone":{"id":9,"number":2,"title":"v1","description":null,
                      "state":"open","open_issues":4,"closed_issues":1,
                      "due_on":null,"html_url":null}}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let issue = try decoder.decode(Issue.self, from: Data(json.utf8))
        XCTAssertEqual(issue.assignees?.map(\.login), ["alice"])
        XCTAssertEqual(issue.milestone?.number, 2)
        XCTAssertEqual(issue.milestone?.title, "v1")
    }

    func testIssueWithoutMilestoneStillDecodes() throws {
        let json = """
        {"id":1,"number":7,"title":"t","body":"b","state":"closed",
         "labels":[],"user":null,"comments":0,
         "created_at":"2026-12-28T00:00:00Z",
         "updated_at":"2026-12-28T01:00:00Z","html_url":null}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let issue = try decoder.decode(Issue.self, from: Data(json.utf8))
        XCTAssertNil(issue.milestone)
        XCTAssertNil(issue.assignees)
    }

    func testPullRequestLabelsAssigneesMilestone() throws {
        let json = """
        {"id":5,"number":12,"title":"pr","body":null,"state":"open",
         "draft":false,"user":{"id":10,"login":"me","avatar_url":null},
         "head":{"ref":"feat","sha":"abc","label":"me:feat"},
         "base":{"ref":"main","sha":"def","label":"me:main"},
         "created_at":"2026-12-28T00:00:00Z",
         "updated_at":"2026-12-28T01:00:00Z","html_url":null,
         "labels":[{"id":2,"name":"enhancement","color":"a2eeef",
                    "description":null,"default":true}],
         "assignees":[{"id":12,"login":"bob","avatar_url":null}],
         "milestone":null}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let pr = try decoder.decode(PullRequest.self, from: Data(json.utf8))
        XCTAssertEqual(pr.labels?.map(\.name), ["enhancement"])
        XCTAssertEqual(pr.assignees?.map(\.login), ["bob"])
        XCTAssertNil(pr.milestone)
    }
}

final class LogSearchTests: XCTestCase {

    func testMatchingLineIndexesCaseInsensitive() {
        let lines = ["Build started", "ERROR: failed", "ok", "error again"]
        XCTAssertEqual(LogSearch.matchingLineIndexes(lines: lines, query: "error"),
                       [1, 3])
    }

    func testEmptyQueryReturnsAll() {
        XCTAssertEqual(LogSearch.matchingLineIndexes(lines: ["a", "b"], query: "  "),
                       [0, 1])
        XCTAssertEqual(LogSearch.matchCount(lines: ["a"], query: ""), 0)
    }

    func testHighlightRangesMultiplePerLine() {
        let line = "Error error ERROR"
        let ranges = LogSearch.highlightRanges(in: line, query: "error")
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges.map { String(line[$0]) },
                       ["Error", "error", "ERROR"])
    }

    func testMatchCountAcrossLines() {
        let lines = ["fail fail", "ok", "FAIL"]
        XCTAssertEqual(LogSearch.matchCount(lines: lines, query: "fail"), 3)
    }

    func testNoMatch() {
        XCTAssertTrue(LogSearch.highlightRanges(in: "hello", query: "xyz").isEmpty)
        XCTAssertEqual(LogSearch.matchingLineIndexes(lines: ["hello"], query: "xyz"),
                       [])
    }
}
