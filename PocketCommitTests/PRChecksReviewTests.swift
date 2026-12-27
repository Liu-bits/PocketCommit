import XCTest
@testable import PocketCommit

final class ReviewCommentTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private func comment(id: Int, replyTo: Int? = nil,
                         created: String = "2026-12-28T00:00:00Z") throws -> ReviewComment {
        var json = """
        {"id":\(id),"body":"c\(id)","path":"Sources/App.swift",
         "diff_hunk":"@@ -1,3 +1,3 @@\\n let a = 1\\n+let b = 2",
         "line":2,"original_line":2,"side":"RIGHT",
         "user":{"id":7,"login":"octocat"},
         "created_at":"\(created)","updated_at":"\(created)"}
        """
        if let replyTo {
            json = json.replacingOccurrences(
                of: "\"side\":\"RIGHT\"",
                with: "\"side\":\"RIGHT\",\"in_reply_to_id\":\(replyTo)")
        }
        return try decoder().decode(ReviewComment.self, from: Data(json.utf8))
    }

    func testReviewCommentDecodes() throws {
        let c = try comment(id: 10)
        XCTAssertEqual(c.path, "Sources/App.swift")
        XCTAssertEqual(c.displayLine, 2)
        XCTAssertFalse(c.isReply)
        XCTAssertFalse(c.isOutdated)
        XCTAssertEqual(c.hunkLastLine, "+let b = 2")
    }

    func testOutdatedCommentFallsBackToOriginalLine() throws {
        let c = try decoder().decode(ReviewComment.self, from: Data("""
        {"id":11,"body":"old","path":"a.swift","line":null,
         "original_line":9,"created_at":"2026-12-28T00:00:00Z",
         "updated_at":"2026-12-28T00:00:00Z"}
        """.utf8))
        XCTAssertTrue(c.isOutdated)
        XCTAssertEqual(c.displayLine, 9)
        XCTAssertNil(c.hunkLastLine)
    }

    func testThreadGrouping() throws {
        let root = try comment(id: 1, created: "2026-12-28T01:00:00Z")
        let replyLate = try comment(id: 3, replyTo: 1,
                                    created: "2026-12-28T03:00:00Z")
        let replyEarly = try comment(id: 2, replyTo: 1,
                                     created: "2026-12-28T02:00:00Z")
        let otherRoot = try comment(id: 4, created: "2026-12-28T00:30:00Z")
        let threads = ReviewThreadLogic.group(
            [replyLate, root, otherRoot, replyEarly])
        XCTAssertEqual(threads.map(\.root.id), [4, 1])
        XCTAssertEqual(threads[1].replies.map(\.id), [2, 3])
        XCTAssertEqual(threads[1].allComments.map(\.id), [1, 2, 3])
    }

    func testOrphanReplyBecomesRoot() throws {
        // 父评论不在列表里（被删/没拉全）时不能吞掉这条回复
        let orphan = try comment(id: 5, replyTo: 999)
        let threads = ReviewThreadLogic.group([orphan])
        XCTAssertEqual(threads.count, 1)
        XCTAssertEqual(threads[0].root.id, 5)
        XCTAssertTrue(threads[0].replies.isEmpty)
    }

    func testReplyTargetIsThreadRoot() throws {
        let root = try comment(id: 1)
        let reply = try comment(id: 2, replyTo: 1)
        let thread = ReviewThread(root: root, replies: [reply])
        XCTAssertEqual(ReviewThreadLogic.replyTargetId(thread: thread), 1)
    }
}

final class ChecksSummaryTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private func run(id: Int, name: String, status: String = "completed",
                     conclusion: String? = "success",
                     appSlug: String = "github-actions",
                     started: String = "2026-12-28T00:00:00Z") throws -> CheckRun {
        let conclusionJSON = conclusion.map { "\"\($0)\"" } ?? "null"
        return try decoder().decode(CheckRun.self, from: Data("""
        {"id":\(id),"name":"\(name)","status":"\(status)",
         "conclusion":\(conclusionJSON),"started_at":"\(started)",
         "app":{"name":"GitHub Actions","slug":"\(appSlug)"}}
        """.utf8))
    }

    private func status(id: Int, context: String, state: String,
                        updated: String = "2026-12-28T00:00:00Z") throws -> CommitStatus {
        try decoder().decode(CommitStatus.self, from: Data("""
        {"id":\(id),"context":"\(context)","state":"\(state)",
         "updated_at":"\(updated)"}
        """.utf8))
    }

    func testCheckRunsResponseDecodes() throws {
        let response = try decoder().decode(CheckRunsResponse.self, from: Data("""
        {"total_count":1,"check_runs":[
          {"id":1,"name":"build","status":"completed","conclusion":"failure",
           "html_url":"https://github.com/o/r/actions/runs/1",
           "started_at":"2026-12-28T00:00:00Z",
           "completed_at":"2026-12-28T00:05:00Z",
           "app":{"name":"GitHub Actions","slug":"github-actions"}}]}
        """.utf8))
        XCTAssertEqual(response.totalCount, 1)
        XCTAssertTrue(response.checkRuns[0].isFailure)
        XCTAssertFalse(response.checkRuns[0].isPending)
    }

    func testLatestCheckRunsDedupesReruns() throws {
        let old = try run(id: 1, name: "build", conclusion: "failure",
                          started: "2026-12-28T00:00:00Z")
        let rerun = try run(id: 2, name: "build", conclusion: "success",
                            started: "2026-12-28T01:00:00Z")
        let otherApp = try run(id: 3, name: "build", conclusion: "failure",
                               appSlug: "circleci",
                               started: "2026-12-28T00:30:00Z")
        let latest = ChecksSummary.latestCheckRuns([old, rerun, otherApp])
        XCTAssertEqual(Set(latest.map(\.id)), [2, 3])
    }

    func testSortedCheckRunsFailureFirst() throws {
        let ok = try run(id: 1, name: "aaa", conclusion: "success")
        let bad = try run(id: 2, name: "zzz", conclusion: "failure")
        let running = try run(id: 3, name: "mmm", status: "in_progress",
                              conclusion: nil)
        let skipped = try run(id: 4, name: "bbb", conclusion: "skipped")
        let sorted = ChecksSummary.sortedCheckRuns([ok, skipped, running, bad])
        XCTAssertEqual(sorted.map(\.id), [2, 3, 1, 4])
    }

    func testCountsAndOverall() throws {
        let runs = [
            try run(id: 1, name: "build", conclusion: "success"),
            try run(id: 2, name: "test", conclusion: "skipped"),
            try run(id: 3, name: "lint", status: "queued", conclusion: nil),
        ]
        let statuses = [try status(id: 1, context: "ci/legacy", state: "success")]
        let counts = ChecksSummary.counts(checkRuns: runs, statuses: statuses)
        XCTAssertEqual(counts.passed, 2)
        XCTAssertEqual(counts.failed, 0)
        XCTAssertEqual(counts.pending, 1)
        XCTAssertEqual(counts.skipped, 1)
        XCTAssertEqual(counts.total, 4)
        XCTAssertEqual(ChecksSummary.overall(checkRuns: runs, statuses: statuses),
                       .pending)

        let failed = [try run(id: 9, name: "build", conclusion: "timed_out")]
        XCTAssertEqual(ChecksSummary.overall(checkRuns: failed, statuses: []),
                       .failure)
        XCTAssertEqual(ChecksSummary.overall(checkRuns: [], statuses: []), .none)
        let cancelled = [try run(id: 10, name: "build", conclusion: "cancelled")]
        XCTAssertEqual(ChecksSummary.overall(checkRuns: cancelled, statuses: []),
                       .success)
    }

    func testStatusesDedupeByContext() throws {
        let old = try status(id: 1, context: "ci", state: "pending",
                             updated: "2026-12-28T00:00:00Z")
        let new = try status(id: 2, context: "ci", state: "failure",
                             updated: "2026-12-28T01:00:00Z")
        let sorted = ChecksSummary.sortedStatuses([old, new])
        XCTAssertEqual(sorted.map(\.id), [2])
        XCTAssertTrue(sorted[0].isFailure)
    }

    func testCombinedStatusDecodes() throws {
        let combined = try decoder().decode(
            CombinedStatusResponse.self, from: Data("""
            {"state":"failure","total_count":1,"statuses":[
              {"id":5,"context":"ci/legacy","state":"failure",
               "description":"Build failed",
               "target_url":"https://ci.example.com/5"}]}
            """.utf8))
        XCTAssertEqual(combined.state, "failure")
        XCTAssertEqual(combined.statuses[0].context, "ci/legacy")
        XCTAssertTrue(combined.statuses[0].isFailure)
    }
}

final class LockTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testIssueLockedFieldsDecode() throws {
        let issue = try decoder().decode(Issue.self, from: Data("""
        {"id":1,"number":2,"title":"t","body":null,"state":"open",
         "labels":[],"user":null,"comments":0,
         "created_at":"2026-12-28T00:00:00Z",
         "updated_at":"2026-12-28T00:00:00Z",
         "locked":true,"active_lock_reason":"too heated"}
        """.utf8))
        XCTAssertTrue(issue.isLocked)
        XCTAssertNotNil(issue.lockReasonText)
    }

    func testIssueWithoutLockFieldsIsUnlocked() throws {
        let issue = try decoder().decode(Issue.self, from: Data("""
        {"id":1,"number":2,"title":"t","body":null,"state":"open",
         "labels":[],"user":null,"comments":0,
         "created_at":"2026-12-28T00:00:00Z",
         "updated_at":"2026-12-28T00:00:00Z"}
        """.utf8))
        XCTAssertFalse(issue.isLocked)
        XCTAssertNil(issue.lockReasonText)
    }

    func testLockReasonRawValuesMatchGitHub() {
        XCTAssertEqual(LockReason.allCases.map(\.rawValue),
                       ["off-topic", "too heated", "resolved", "spam"])
        XCTAssertNil(LockReason(rawValue: ""))
        XCTAssertNil(LockReason(rawValue: "unknown"))
    }
}
