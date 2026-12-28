import XCTest
@testable import PocketCommit

final class ReviewRequestRunTimingTests: XCTestCase {
    private func collaborator(_ login: String, id: Int) -> Collaborator {
        Collaborator(id: id, login: login, avatarUrl: nil, htmlUrl: nil,
                     permissions: nil, roleName: nil)
    }

    func testCanRequestExcludesAuthorAndAlreadyRequested() {
        XCTAssertTrue(ReviewRequestLogic.canRequest(
            login: "alice", authorLogin: "bob", alreadyRequested: []))
        XCTAssertFalse(ReviewRequestLogic.canRequest(
            login: "Bob", authorLogin: "bob", alreadyRequested: []))
        XCTAssertFalse(ReviewRequestLogic.canRequest(
            login: "alice", authorLogin: nil, alreadyRequested: ["ALICE"]))
        XCTAssertFalse(ReviewRequestLogic.canRequest(
            login: "  ", authorLogin: nil, alreadyRequested: []))
        XCTAssertTrue(ReviewRequestLogic.canRequest(
            login: "alice", authorLogin: nil, alreadyRequested: []))
    }

    func testCandidatesFilterDedupeSort() {
        let people = [collaborator("carol", id: 3), collaborator("Alice", id: 1),
                      collaborator("alice", id: 2), collaborator("bob", id: 4),
                      collaborator("dave", id: 5)]
        let result = ReviewRequestLogic.candidates(
            collaborators: people, authorLogin: "bob",
            alreadyRequested: ["dave"])
        XCTAssertEqual(result.map(\.login), ["Alice", "carol"])
    }

    func testUsernameAndTeamSlugValidation() {
        XCTAssertTrue(ReviewRequestLogic.isValidUsername("Liu-bits"))
        XCTAssertTrue(ReviewRequestLogic.isValidUsername("a"))
        XCTAssertFalse(ReviewRequestLogic.isValidUsername("-abc"))
        XCTAssertFalse(ReviewRequestLogic.isValidUsername("abc-"))
        XCTAssertFalse(ReviewRequestLogic.isValidUsername("a--b"))
        XCTAssertFalse(ReviewRequestLogic.isValidUsername("a b"))
        XCTAssertFalse(ReviewRequestLogic.isValidUsername("用户"))
        XCTAssertFalse(ReviewRequestLogic.isValidUsername(
            String(repeating: "a", count: 40)))
        XCTAssertTrue(ReviewRequestLogic.isValidTeamSlug("ios-team2"))
        XCTAssertFalse(ReviewRequestLogic.isValidTeamSlug("iOSTeam"))
        XCTAssertFalse(ReviewRequestLogic.isValidTeamSlug("-team"))
        XCTAssertFalse(ReviewRequestLogic.isValidTeamSlug(""))
    }

    func testRequestedReviewersDecoding() throws {
        let json = """
        {"users":[{"id":1,"login":"alice","avatar_url":null}],
         "teams":[{"id":2,"name":"iOS Team","slug":"ios-team",
                   "description":null,"privacy":"closed"}]}
        """
        let decoded = try JSONDecoder().decode(
            RequestedReviewers.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.users.map(\.login), ["alice"])
        XCTAssertEqual(decoded.teams.first?.slug, "ios-team")
    }

    private func run(created: Date, updated: Date, status: String = "completed") -> WorkflowRun {
        WorkflowRun(id: 1, name: "CI", displayTitle: "t", runNumber: 1,
                    event: "push", status: status,
                    conclusion: status == "completed" ? "success" : nil,
                    headBranch: "main", headSha: "abc", workflowId: 9,
                    createdAt: created, updatedAt: updated, htmlUrl: nil)
    }

    private func job(_ name: String, start: Date?, end: Date?,
                     steps: [JobStep] = []) -> WorkflowJob {
        WorkflowJob(id: name.count, name: name, status: "completed",
                    conclusion: "success", steps: steps,
                    startedAt: start, completedAt: end, runnerName: nil)
    }

    func testTimingSplitsQueueAndExecution() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let jobs = [
            job("build", start: t0.addingTimeInterval(600),
                end: t0.addingTimeInterval(1500),
                steps: [
                    JobStep(name: "checkout", status: "completed",
                            conclusion: "success", number: 1,
                            startedAt: t0.addingTimeInterval(600),
                            completedAt: t0.addingTimeInterval(660)),
                    JobStep(name: "compile", status: "completed",
                            conclusion: "success", number: 2,
                            startedAt: t0.addingTimeInterval(660),
                            completedAt: t0.addingTimeInterval(1500))
                ]),
            job("test", start: t0.addingTimeInterval(700),
                end: t0.addingTimeInterval(1000))
        ]
        let timing = RunTimingLogic.timing(
            run: run(created: t0, updated: t0.addingTimeInterval(1600)),
            jobs: jobs, now: t0.addingTimeInterval(1600))
        XCTAssertEqual(timing.queueSeconds, 600)
        XCTAssertEqual(timing.executionSeconds, 900)
        XCTAssertEqual(timing.totalSeconds, 1600)
        XCTAssertEqual(timing.slowestJobName, "build")
        XCTAssertEqual(timing.slowestJobSeconds, 900)
        XCTAssertEqual(timing.slowestStepName, "build · compile")
        XCTAssertEqual(timing.slowestStepSeconds, 840)
        XCTAssertEqual(timing.summedJobSeconds, 1200)
        XCTAssertEqual(RunTimingLogic.queueFraction(timing) ?? 0,
                       0.375, accuracy: 0.0001)
    }

    func testTimingWithoutJobTimesDoesNotFabricate() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let timing = RunTimingLogic.timing(
            run: run(created: t0, updated: t0.addingTimeInterval(60)),
            jobs: [job("queued", start: nil, end: nil)],
            now: t0.addingTimeInterval(60))
        XCTAssertNil(timing.queueSeconds)
        XCTAssertNil(timing.executionSeconds)
        XCTAssertEqual(timing.totalSeconds, 60)
        XCTAssertNil(timing.slowestJobName)
        XCTAssertNil(RunTimingLogic.queueFraction(timing))
    }

    func testRunningJobUsesNowAndBadDatesRejected() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let running = WorkflowJob(
            id: 1, name: "build", status: "in_progress", conclusion: nil,
            steps: [], startedAt: t0, completedAt: nil, runnerName: "mac")
        XCTAssertEqual(RunTimingLogic.jobSeconds(
            running, now: t0.addingTimeInterval(120)), 120)
        XCTAssertNil(RunTimingLogic.duration(
            start: t0.addingTimeInterval(10), end: t0, now: t0))
        XCTAssertNil(RunTimingLogic.duration(start: nil, end: t0, now: t0))
    }

    func testFormatSeconds() {
        // 只断言数字部分，文案随语言变化
        XCTAssertTrue(RunTimingLogic.formatSeconds(45).contains("45"))
        XCTAssertTrue(RunTimingLogic.formatSeconds(200).contains("3"))
        XCTAssertTrue(RunTimingLogic.formatSeconds(200).contains("20"))
        XCTAssertTrue(RunTimingLogic.formatSeconds(3900).contains("1"))
        XCTAssertTrue(RunTimingLogic.formatSeconds(3900).contains("05"))
        XCTAssertTrue(RunTimingLogic.formatSeconds(-5).contains("0"))
        XCTAssertTrue(RunTimingLogic.formatSeconds(.nan).contains("0"))
    }

    func testJobStepTimeDecoding() throws {
        let json = """
        {"id":7,"name":"build","status":"completed","conclusion":"success",
         "started_at":"2026-12-28T01:00:00Z","completed_at":"2026-12-28T01:10:00Z",
         "runner_name":"GitHub Actions 1",
         "steps":[{"name":"compile","status":"completed","conclusion":"success",
                   "number":2,"started_at":"2026-12-28T01:01:00Z",
                   "completed_at":"2026-12-28T01:09:00Z"}]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(WorkflowJob.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.runnerName, "GitHub Actions 1")
        XCTAssertEqual(RunTimingLogic.jobSeconds(decoded), 600)
        XCTAssertEqual(decoded.steps?.first.map {
            RunTimingLogic.stepSeconds($0) ?? -1
        }, 480)
        // 旧数据没有时间字段也能解码
        let legacy = """
        {"id":8,"name":"old","status":"queued","conclusion":null,"steps":null}
        """
        let old = try decoder.decode(WorkflowJob.self, from: Data(legacy.utf8))
        XCTAssertNil(old.startedAt)
        XCTAssertNil(RunTimingLogic.jobSeconds(old))
    }
}
