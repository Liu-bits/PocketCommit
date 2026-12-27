import XCTest
@testable import PocketCommit

final class DiscussionDecodingTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testDiscussionSummaryDecodes() throws {
        let json = """
        {"id":"D_1","number":12,"title":"怎么用","url":"https://github.com/a/b/discussions/12",
         "createdAt":"2026-12-28T00:00:00Z","updatedAt":"2026-12-28T01:00:00Z",
         "locked":false,"closed":false,"answerChosenAt":"2026-12-28T02:00:00Z",
         "upvoteCount":3,
         "author":{"login":"octocat","avatarUrl":"https://github.com/octocat.png"},
         "category":{"id":"DIC_1","name":"Q&A","emoji":"🙏","isAnswerable":true},
         "comments":{"totalCount":5}}
        """
        let d = try decoder().decode(DiscussionSummary.self,
                                     from: Data(json.utf8))
        XCTAssertEqual(d.number, 12)
        XCTAssertTrue(d.hasAnswer)
        XCTAssertFalse(d.isLocked)
        XCTAssertEqual(d.commentCount, 5)
        XCTAssertEqual(d.category?.name, "Q&A")
        XCTAssertEqual(d.author?.login, "octocat")
    }

    func testDiscussionSummaryMissingOptionals() throws {
        // 已删除用户 author 为 null、老数据缺字段都不能解码失败
        let json = """
        {"id":"D_2","number":1,"title":"t",
         "createdAt":"2026-12-28T00:00:00Z","updatedAt":"2026-12-28T00:00:00Z",
         "author":null,"category":null,"comments":null}
        """
        let d = try decoder().decode(DiscussionSummary.self,
                                     from: Data(json.utf8))
        XCTAssertNil(d.author)
        XCTAssertEqual(d.commentCount, 0)
        XCTAssertFalse(d.hasAnswer)
    }

    func testCommentRepliesAndHasMore() throws {
        let json = """
        {"id":"DC_1","body":"答案在这里","createdAt":"2026-12-28T00:00:00Z",
         "isAnswer":true,"upvoteCount":2,
         "author":{"login":"octocat","avatarUrl":null},
         "replies":{"totalCount":25,"nodes":[
           {"id":"DC_2","body":"谢谢","createdAt":"2026-12-28T01:00:00Z",
            "isAnswer":false,"author":{"login":"hubot","avatarUrl":null}}]}}
        """
        let c = try decoder().decode(DiscussionCommentItem.self,
                                     from: Data(json.utf8))
        XCTAssertEqual(c.isAnswer, true)
        XCTAssertEqual(c.replyList.count, 1)
        XCTAssertEqual(c.replyTotal, 25)
        XCTAssertTrue(c.hasMoreReplies)
    }
}

final class RepoEventLogicTests: XCTestCase {

    private func event(_ json: String) throws -> RepoEvent {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(RepoEvent.self, from: Data(json.utf8))
    }

    func testPushEventSummary() throws {
        let e = try event("""
        {"id":"1","type":"PushEvent","public":true,
         "actor":{"login":"octocat","avatar_url":"https://github.com/octocat.png"},
         "payload":{"ref":"refs/heads/main","size":3,"distinct_size":2},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        let summary = RepoEventLogic.summary(for: e)
        XCTAssertTrue(summary.contains("octocat"))
        XCTAssertTrue(summary.contains("main"))
        XCTAssertTrue(summary.contains("2"))
        XCTAssertEqual(RepoEventLogic.icon(for: e), "arrow.up.circle")
        XCTAssertNil(e.webURL)
    }

    func testMergedPullRequestSummary() throws {
        let e = try event("""
        {"id":"2","type":"PullRequestEvent","public":true,
         "actor":{"login":"octocat"},
         "payload":{"action":"closed",
           "pull_request":{"number":42,"title":"修登录","merged":true,
             "html_url":"https://github.com/a/b/pull/42"}},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        let summary = RepoEventLogic.summary(for: e)
        XCTAssertTrue(summary.contains("42"))
        XCTAssertEqual(RepoEventLogic.detail(for: e), "修登录")
        XCTAssertEqual(e.webURL?.absoluteString,
                       "https://github.com/a/b/pull/42")
    }

    func testIssueCommentPrefersCommentURL() throws {
        let e = try event("""
        {"id":"3","type":"IssueCommentEvent","public":true,
         "actor":{"login":"hubot"},
         "payload":{"action":"created",
           "issue":{"number":7,"title":"bug",
             "html_url":"https://github.com/a/b/issues/7"},
           "comment":{"html_url":"https://github.com/a/b/issues/7#issuecomment-1"}},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        XCTAssertTrue(RepoEventLogic.summary(for: e).contains("7"))
        XCTAssertEqual(e.webURL?.absoluteString,
                       "https://github.com/a/b/issues/7#issuecomment-1")
    }

    func testForkAndStarAndRelease() throws {
        let fork = try event("""
        {"id":"4","type":"ForkEvent","actor":{"login":"octocat"},
         "payload":{"forkee":{"full_name":"octocat/b",
           "html_url":"https://github.com/octocat/b"}},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        XCTAssertTrue(RepoEventLogic.summary(for: fork)
            .contains("octocat/b"))

        let star = try event("""
        {"id":"5","type":"WatchEvent","actor":{"login":"hubot"},
         "payload":{"action":"started"},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        XCTAssertEqual(RepoEventLogic.icon(for: star), "star")

        let release = try event("""
        {"id":"6","type":"ReleaseEvent","actor":{"login":"octocat"},
         "payload":{"action":"published",
           "release":{"tag_name":"v0.0.1-beta","name":"beta",
             "html_url":"https://github.com/a/b/releases/tag/v0.0.1-beta"}},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        XCTAssertTrue(RepoEventLogic.summary(for: release)
            .contains("v0.0.1-beta"))
    }

    func testUnknownEventNotSwallowed() throws {
        let e = try event("""
        {"id":"7","type":"SponsorshipEvent","actor":{"login":"octocat"},
         "payload":{"action":"created"},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        let summary = RepoEventLogic.summary(for: e)
        XCTAssertTrue(summary.contains("SponsorshipEvent"))
        XCTAssertEqual(RepoEventLogic.icon(for: e), "bolt")
    }

    func testCreateBranchAndDeleteTag() throws {
        let create = try event("""
        {"id":"8","type":"CreateEvent","actor":{"login":"octocat"},
         "payload":{"ref":"feature/x","ref_type":"branch"},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        XCTAssertTrue(RepoEventLogic.summary(for: create)
            .contains("feature/x"))
        let delete = try event("""
        {"id":"9","type":"DeleteEvent","actor":{"login":"octocat"},
         "payload":{"ref":"v1","ref_type":"tag"},
         "created_at":"2026-12-28T00:00:00Z"}
        """)
        XCTAssertTrue(RepoEventLogic.summary(for: delete).contains("v1"))
        XCTAssertEqual(RepoEventLogic.icon(for: delete), "trash")
    }
}

final class ContributionLogicTests: XCTestCase {

    private func calendar(counts: [Int]) -> ContributionCalendar {
        let days = counts.enumerated().map { index, count in
            ContributionDay(date: "2026-12-\(index + 1)", weekday: index % 7,
                            contributionCount: count,
                            contributionLevel: nil, color: nil)
        }
        return ContributionCalendar(
            totalContributions: counts.reduce(0, +),
            weeks: [ContributionWeek(firstDay: days.first?.date,
                                     contributionDays: days)])
    }

    func testLevelMapping() {
        XCTAssertEqual(ContributionLogic.level(levelName: "NONE", count: 0), 0)
        XCTAssertEqual(ContributionLogic.level(
            levelName: "FIRST_QUARTILE", count: 1), 1)
        XCTAssertEqual(ContributionLogic.level(
            levelName: "FOURTH_QUARTILE", count: 20), 4)
        // level 缺失按次数兜底
        XCTAssertEqual(ContributionLogic.level(levelName: nil, count: 0), 0)
        XCTAssertEqual(ContributionLogic.level(levelName: nil, count: 3), 2)
        XCTAssertEqual(ContributionLogic.level(levelName: nil, count: 30), 4)
    }

    func testStatsAndStreaks() {
        // 活跃 1,2 / 断 / 4,5,6 / 今天 0（不算断）
        let stats = ContributionLogic.stats(
            calendar: calendar(counts: [1, 2, 0, 4, 5, 6, 0]))
        XCTAssertEqual(stats.total, 18)
        XCTAssertEqual(stats.activeDays, 5)
        XCTAssertEqual(stats.maxDayCount, 6)
        XCTAssertEqual(stats.currentStreak, 3)
        XCTAssertEqual(stats.longestStreak, 3)
    }

    func testStreakBrokenByTwoZeroDays() {
        let stats = ContributionLogic.stats(
            calendar: calendar(counts: [3, 3, 0, 0]))
        XCTAssertEqual(stats.currentStreak, 0)
        XCTAssertEqual(stats.longestStreak, 2)
    }

    func testCalendarDecodesGraphQLShape() throws {
        let json = """
        {"totalContributions":9,"weeks":[
          {"firstDay":"2026-12-27","contributionDays":[
            {"date":"2026-12-27","weekday":0,"contributionCount":4,
             "contributionLevel":"SECOND_QUARTILE","color":"#40c463"},
            {"date":"2026-12-28","weekday":1,"contributionCount":5,
             "contributionLevel":"THIRD_QUARTILE","color":"#30a14e"}]}]}
        """
        let cal = try JSONDecoder().decode(
            ContributionCalendar.self, from: Data(json.utf8))
        XCTAssertEqual(cal.totalContributions, 9)
        XCTAssertEqual(cal.allDays.count, 2)
        XCTAssertEqual(cal.allDays[0].level, 2)
        XCTAssertEqual(cal.allDays[1].level, 3)
    }
}
