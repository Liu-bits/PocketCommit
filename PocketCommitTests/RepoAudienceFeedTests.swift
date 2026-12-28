import XCTest
@testable import PocketCommit

final class RepoAudienceFeedTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    // MARK: - 星标者

    func testStargazerEntryDecodesStarredAtAndUser() throws {
        let json = """
        [{"starred_at":"2026-12-20T10:00:00Z",
          "user":{"id":7,"login":"alice","avatar_url":"https://example.com/a.png"}},
         {"user":{"id":8,"login":"bob"}}]
        """
        let entries = try decoder().decode(
            [StargazerEntry].self, from: Data(json.utf8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].user.login, "alice")
        XCTAssertNotNil(entries[0].starredAt)
        // starred_at 缺失不崩，界面就不显示时间
        XCTAssertNil(entries[1].starredAt)
        XCTAssertEqual(entries[1].id, 8)
    }

    func testMergedStargazersDedupesByUserID() throws {
        let json = """
        [{"user":{"id":1,"login":"a"}},{"user":{"id":2,"login":"b"}}]
        """
        let page1 = try decoder().decode(
            [StargazerEntry].self, from: Data(json.utf8))
        let page2 = try decoder().decode(
            [StargazerEntry].self,
            from: Data(#"[{"user":{"id":2,"login":"b"}},{"user":{"id":3,"login":"c"}}]"#.utf8))
        let merged = AudienceLogic.mergedStargazers(page1, page2)
        XCTAssertEqual(merged.map(\.user.login), ["a", "b", "c"])
    }

    func testRemainingCountNeverNegative() {
        XCTAssertEqual(AudienceLogic.remainingCount(loaded: 50, total: 120), 70)
        XCTAssertEqual(AudienceLogic.remainingCount(loaded: 50, total: 50), 0)
        // 仓库计数与列表条数有出入时不显示负数
        XCTAssertEqual(AudienceLogic.remainingCount(loaded: 51, total: 50), 0)
    }

    // MARK: - Fork

    func testForkSortQueryValues() {
        XCTAssertEqual(ForkSort.newest.queryValue, "newest")
        XCTAssertEqual(ForkSort.oldest.queryValue, "oldest")
        XCTAssertEqual(ForkSort.stargazers.queryValue, "stargazers")
        XCTAssertEqual(ForkSort.allCases.count, 3)
    }

    func testForkRepositoryDecodesCreatedAt() throws {
        let json = """
        {"id":9,"name":"PocketCommit","full_name":"bob/PocketCommit",
         "owner":{"login":"bob"},"private":false,"stargazers_count":3,
         "forks_count":1,"default_branch":"main",
         "created_at":"2026-12-25T08:00:00Z",
         "updated_at":"2026-12-27T08:00:00Z","fork":true}
        """
        let fork = try decoder().decode(Repository.self, from: Data(json.utf8))
        XCTAssertEqual(fork.fullName, "bob/PocketCommit")
        XCTAssertNotNil(fork.createdAt)
        XCTAssertEqual(fork.isFork, true)
    }

    func testForkStats() throws {
        let json = """
        [{"id":1,"name":"r","full_name":"a/r","owner":{"login":"a"},
          "private":false,"stargazers_count":5,"default_branch":"main",
          "updated_at":"2026-12-27T08:00:00Z"},
         {"id":2,"name":"r","full_name":"b/r","owner":{"login":"b"},
          "private":false,"stargazers_count":9,"default_branch":"main",
          "updated_at":"2026-12-27T08:00:00Z"}]
        """
        let forks = try decoder().decode([Repository].self, from: Data(json.utf8))
        XCTAssertEqual(AudienceLogic.forksTotalStars(forks), 14)
        XCTAssertEqual(AudienceLogic.mostStarredFork(forks)?.fullName, "b/r")
        XCTAssertNil(AudienceLogic.mostStarredFork([]))
        XCTAssertEqual(AudienceLogic.forksTotalStars([]), 0)
    }

    // MARK: - 关注动态流

    private func event(id: String, type: String, createdAt: String,
                       repoName: String? = "alice/repo") throws -> RepoEvent {
        let repoJSON = repoName.map {
            #""repo":{"id":1,"name":"\#($0)","url":"https://api.github.com/repos/\#($0)"},"#
        } ?? ""
        let json = """
        {"id":"\(id)","type":"\(type)",
         "actor":{"login":"alice"},\(repoJSON)
         "payload":{"action":"opened"},
         "created_at":"\(createdAt)","public":true}
        """
        return try decoder().decode(RepoEvent.self, from: Data(json.utf8))
    }

    func testReceivedEventDecodesRepoAndWebURL() throws {
        let e = try event(id: "1", type: "WatchEvent",
                          createdAt: "2026-12-28T01:00:00Z")
        XCTAssertEqual(e.repoName, "alice/repo")
        XCTAssertEqual(e.repoWebURL?.absoluteString,
                       "https://github.com/alice/repo")
        // 没有 repo 字段（老数据）不崩、没有假链接
        let bare = try event(id: "2", type: "PushEvent",
                             createdAt: "2026-12-28T01:00:00Z", repoName: nil)
        XCTAssertNil(bare.repoName)
        XCTAssertNil(bare.repoWebURL)
    }

    func testFeedFilterMatching() throws {
        let events = try [
            event(id: "1", type: "PushEvent", createdAt: "2026-12-28T01:00:00Z"),
            event(id: "2", type: "PullRequestReviewEvent",
                  createdAt: "2026-12-28T01:00:00Z"),
            event(id: "3", type: "IssueCommentEvent",
                  createdAt: "2026-12-28T01:00:00Z"),
            event(id: "4", type: "ReleaseEvent",
                  createdAt: "2026-12-28T01:00:00Z"),
            event(id: "5", type: "ForkEvent", createdAt: "2026-12-28T01:00:00Z"),
            event(id: "6", type: "SponsorshipEvent",
                  createdAt: "2026-12-28T01:00:00Z")
        ]
        XCTAssertEqual(FeedLogic.filtered(events, by: .all).count, 6)
        XCTAssertEqual(FeedLogic.filtered(events, by: .pushes).map(\.id), ["1"])
        XCTAssertEqual(FeedLogic.filtered(events, by: .pullRequests).map(\.id), ["2"])
        XCTAssertEqual(FeedLogic.filtered(events, by: .issues).map(\.id), ["3"])
        XCTAssertEqual(FeedLogic.filtered(events, by: .releases).map(\.id), ["4"])
        XCTAssertEqual(FeedLogic.filtered(events, by: .starsAndForks).map(\.id), ["5"])
        // 未知类型只在全部里，不被吞
        let counts = FeedLogic.counts(in: events)
        XCTAssertEqual(counts[.all], 6)
        XCTAssertEqual(counts[.pushes], 1)
    }

    func testFeedGroupedByDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = ISO8601DateFormatter().date(from: "2026-12-28T12:00:00Z")!
        let events = try [
            event(id: "today", type: "PushEvent",
                  createdAt: "2026-12-28T00:30:00Z"),
            event(id: "future", type: "PushEvent",
                  createdAt: "2026-12-28T23:00:00Z"),
            event(id: "yesterday", type: "PushEvent",
                  createdAt: "2026-12-27T23:59:00Z"),
            event(id: "earlier", type: "PushEvent",
                  createdAt: "2026-12-20T10:00:00Z")
        ]
        let groups = FeedLogic.groupedByDay(events, now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.day), [.today, .yesterday, .earlier])
        // 组内保持原顺序，未来时间（时钟偏差）算今天不丢
        XCTAssertEqual(groups[0].events.map(\.id), ["today", "future"])
        XCTAssertEqual(groups[1].events.map(\.id), ["yesterday"])
        XCTAssertEqual(groups[2].events.map(\.id), ["earlier"])
        // 空输入没有空组
        XCTAssertTrue(FeedLogic.groupedByDay([], now: now,
                                             calendar: calendar).isEmpty)
    }
}
