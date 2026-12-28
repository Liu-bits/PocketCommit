import XCTest
@testable import PocketCommit

final class ProfileTrafficTests: XCTestCase {
    private func decodeHighlights(_ json: String) throws -> ProfileHighlights {
        try JSONDecoder().decode(ProfileHighlights.self, from: Data(json.utf8))
    }

    func testBadgesOnlyTrueFlagsInOrder() throws {
        let highlights = try decodeHighlights("""
        {"isGitHubStar": true, "isCampusExpert": false,
         "isDeveloperProgramMember": true, "isEmployee": null,
         "isHireable": true, "hasSponsorsListing": true,
         "status": {"emoji": "🌙", "message": "忙",
                    "indicatesLimitedAvailability": true}}
        """)
        XCTAssertEqual(ProfileHighlightLogic.badges(from: highlights).map(\.kind),
                       [.gitHubStar, .developerProgram, .sponsors,
                        .hireable, .limitedAvailability])
    }

    func testBadgesEmptyWhenNoFlags() throws {
        let highlights = try decodeHighlights("{}")
        XCTAssertTrue(ProfileHighlightLogic.badges(from: highlights).isEmpty)
        XCTAssertNil(ProfileHighlightLogic.statusText(from: highlights))
    }

    func testStatusTextJoinsEmojiAndMessage() throws {
        let both = try decodeHighlights(
            #"{"status": {"emoji": "🚀", "message": " 发版中 "}}"#)
        XCTAssertEqual(ProfileHighlightLogic.statusText(from: both), "🚀 发版中")
        let blank = try decodeHighlights(
            #"{"status": {"emoji": " ", "message": ""}}"#)
        XCTAssertNil(ProfileHighlightLogic.statusText(from: blank))
    }

    func testAchievementsURL() {
        XCTAssertEqual(
            ProfileHighlightLogic.achievementsURL(login: "Liu-bits")?.absoluteString,
            "https://github.com/Liu-bits?tab=achievements")
        XCTAssertNil(ProfileHighlightLogic.achievementsURL(login: "  "))
    }

    func testReferrerDecodingAndSorting() throws {
        let json = """
        [{"referrer": "google.com", "count": 5, "uniques": 3},
         {"referrer": "github.com", "count": 9, "uniques": 2},
         {"referrer": "bing.com", "count": 5, "uniques": 4}]
        """
        let referrers = try JSONDecoder().decode(
            [TrafficReferrer].self, from: Data(json.utf8))
        XCTAssertEqual(TrafficSourceLogic.sortedReferrers(referrers).map(\.referrer),
                       ["github.com", "bing.com", "google.com"])
    }

    func testPathDecodingSortingAndDisplay() throws {
        let json = """
        [{"path": "/Liu-bits/PocketCommit", "title": "PocketCommit",
          "count": 10, "uniques": 4},
         {"path": "/Liu-bits/PocketCommit/releases", "title": null,
          "count": 10, "uniques": 6},
         {"path": "/other/repo", "title": "x", "count": 1, "uniques": 1}]
        """
        let paths = try JSONDecoder().decode(
            [TrafficPath].self, from: Data(json.utf8))
        let sorted = TrafficSourceLogic.sortedPaths(paths)
        XCTAssertEqual(sorted.first?.path, "/Liu-bits/PocketCommit/releases")
        XCTAssertEqual(TrafficSourceLogic.displayPath(
            "/Liu-bits/PocketCommit", repoFullName: "Liu-bits/PocketCommit"), "/")
        XCTAssertEqual(TrafficSourceLogic.displayPath(
            "/Liu-bits/PocketCommit/releases",
            repoFullName: "Liu-bits/PocketCommit"), "/releases")
        // 前缀相似但不是本仓库（PocketCommit2）不能误剥
        XCTAssertEqual(TrafficSourceLogic.displayPath(
            "/Liu-bits/PocketCommit2", repoFullName: "Liu-bits/PocketCommit"),
            "/Liu-bits/PocketCommit2")
    }

    func testShareAndDisplayReferrer() {
        XCTAssertEqual(TrafficSourceLogic.share(count: 5, total: 20), 0.25)
        XCTAssertEqual(TrafficSourceLogic.share(count: 5, total: 0), 0)
        XCTAssertEqual(TrafficSourceLogic.share(count: 30, total: 20), 1)
        XCTAssertEqual(TrafficSourceLogic.displayReferrer(" google.com "), "google.com")
        XCTAssertFalse(TrafficSourceLogic.displayReferrer("").isEmpty)
    }
}
