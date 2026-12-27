import XCTest
@testable import PocketCommit

final class InsightReviewDecodingTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(json.utf8))
    }

    func testPullRequestReviewDecoding() throws {
        let reviews = try decode([PullRequestReview].self, """
        [{"id": 80, "user": {"id": 1, "login": "octocat",
                              "avatar_url": "https://github.com/images/error/octocat_happy.gif"},
          "body": "Looks good", "state": "APPROVED",
          "submitted_at": "2026-12-28T01:00:00Z",
          "html_url": "https://github.com/a/b/pull/1#pullrequestreview-80",
          "commit_id": "abc123"},
         {"id": 81, "user": null, "body": null, "state": "CHANGES_REQUESTED",
          "submitted_at": null, "html_url": null, "commit_id": null}]
        """)
        XCTAssertEqual(reviews.count, 2)
        XCTAssertEqual(reviews[0].user?.login, "octocat")
        XCTAssertEqual(reviews[0].state, "APPROVED")
        XCTAssertNotNil(reviews[0].submittedAt)
        XCTAssertNil(reviews[1].user)
        XCTAssertNil(reviews[1].body)
    }

    func testReviewEventBodyRules() {
        XCTAssertEqual(ReviewEvent.approve.rawValue, "APPROVE")
        XCTAssertEqual(ReviewEvent.requestChanges.rawValue, "REQUEST_CHANGES")
        XCTAssertEqual(ReviewEvent.comment.rawValue, "COMMENT")
        XCTAssertFalse(ReviewEvent.approve.requiresBody)
        XCTAssertTrue(ReviewEvent.requestChanges.requiresBody)
        XCTAssertTrue(ReviewEvent.comment.requiresBody)
    }

    func testSecretsDecoding() throws {
        let resp = try decode(ActionsSecretsResponse.self, """
        {"total_count": 2, "secrets": [
          {"name": "API_KEY", "created_at": "2026-12-01T00:00:00Z",
           "updated_at": "2026-12-02T00:00:00Z"},
          {"name": "TOKEN", "created_at": "2026-12-03T00:00:00Z",
           "updated_at": "2026-12-03T00:00:00Z"}]}
        """)
        XCTAssertEqual(resp.totalCount, 2)
        XCTAssertEqual(resp.secrets.map(\.name), ["API_KEY", "TOKEN"])
        XCTAssertNotNil(resp.secrets.first?.updatedAt)
    }

    func testCollaboratorDecodingAndPermission() throws {
        let people = try decode([Collaborator].self, """
        [{"id": 1, "login": "admin-user", "avatar_url": null,
          "html_url": "https://github.com/admin-user",
          "permissions": {"pull": true, "triage": true, "push": true,
                          "maintain": true, "admin": true},
          "role_name": "admin"},
         {"id": 2, "login": "reader", "avatar_url": null, "html_url": null,
          "permissions": {"pull": true, "triage": false, "push": false,
                          "maintain": false, "admin": false},
          "role_name": "read"}]
        """)
        XCTAssertEqual(people.count, 2)
        XCTAssertEqual(people[0].permissions?.admin, true)
        XCTAssertNotEqual(people[0].permissionText, people[1].permissionText)
    }

    func testContributorDecoding() throws {
        let people = try decode([Contributor].self, """
        [{"login": "octocat", "avatar_url": null, "html_url": null,
          "contributions": 42, "type": "User"},
         {"login": null, "avatar_url": null, "html_url": null,
          "contributions": 3, "type": "Anonymous",
          "name": "Anon Dev", "email": "anon@example.com"}]
        """)
        XCTAssertEqual(people[0].displayName, "octocat")
        XCTAssertEqual(people[0].contributions, 42)
        XCTAssertEqual(people[1].displayName, "Anon Dev")
        XCTAssertNotEqual(people[0].id, people[1].id)
    }

    func testTrafficDecoding() throws {
        let views = try decode(TrafficViews.self, """
        {"count": 148, "uniques": 87, "views": [
          {"timestamp": "2026-12-15T00:00:00Z", "count": 12, "uniques": 8},
          {"timestamp": "2026-12-16T00:00:00Z", "count": 0, "uniques": 0}]}
        """)
        XCTAssertEqual(views.count, 148)
        XCTAssertEqual(views.uniques, 87)
        XCTAssertEqual(views.views.count, 2)
        XCTAssertEqual(views.views[1].count, 0)

        let clones = try decode(TrafficClones.self, """
        {"count": 9, "uniques": 4, "clones": [
          {"timestamp": "2026-12-15T00:00:00Z", "count": 9, "uniques": 4}]}
        """)
        XCTAssertEqual(clones.clones.first?.uniques, 4)
    }
}

final class RecentFilesLogicTests: XCTestCase {

    private func item(_ path: String, branch: String = "main") -> RecentFile {
        RecentFile(repoFullName: "a/b", branch: branch, path: path)
    }

    func testRecordingPutsNewestFirstAndDedupes() {
        var list: [RecentFile] = []
        list = RecentFilesLogic.recording(item("a.swift"), into: list)
        list = RecentFilesLogic.recording(item("b.swift"), into: list)
        list = RecentFilesLogic.recording(item("a.swift"), into: list)
        XCTAssertEqual(list.map(\.path), ["a.swift", "b.swift"])
    }

    func testRecordingCapsAtLimit() {
        var list: [RecentFile] = []
        for i in 0..<40 {
            list = RecentFilesLogic.recording(item("f\(i).swift"), into: list)
        }
        XCTAssertEqual(list.count, RecentFilesLogic.limit)
        XCTAssertEqual(list.first?.path, "f39.swift")
    }

    func testSamePathDifferentBranchKeptSeparately() {
        var list: [RecentFile] = []
        list = RecentFilesLogic.recording(item("a.swift", branch: "main"), into: list)
        list = RecentFilesLogic.recording(item("a.swift", branch: "dev"), into: list)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(
            RecentFilesLogic.filtered(list, repoFullName: "a/b", branch: "dev").count, 1)
    }

    func testRemoving() {
        let list = [item("a.swift"), item("b.swift")]
        let result = RecentFilesLogic.removing(id: item("a.swift").id, from: list)
        XCTAssertEqual(result.map(\.path), ["b.swift"])
    }

    @MainActor
    func testStorePersistsToDefaults() {
        let suite = "RecentFilesLogicTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RecentFilesStore(defaults: defaults)
        store.record(repoFullName: "a/b", branch: "main", path: "Sources/App.swift")
        store.record(repoFullName: "a/b", branch: "main", path: "README.md")
        XCTAssertEqual(store.items(repoFullName: "a/b", branch: "main").map(\.path),
                       ["README.md", "Sources/App.swift"])
        // 新实例从同一 defaults 读回，证明真持久化
        let reloaded = RecentFilesStore(defaults: defaults)
        XCTAssertEqual(reloaded.items.count, 2)
        reloaded.clear(repoFullName: "a/b", branch: "main")
        XCTAssertTrue(reloaded.items.isEmpty)
    }
}

final class EditorTabsStateTests: XCTestCase {

    func testOpenSelectsAndDedupes() {
        var tabs = EditorTabsState(initialPath: "a.swift")
        tabs.open("b.swift")
        XCTAssertEqual(tabs.paths, ["a.swift", "b.swift"])
        XCTAssertEqual(tabs.selected, "b.swift")
        tabs.open("a.swift")
        XCTAssertEqual(tabs.paths, ["a.swift", "b.swift"])
        XCTAssertEqual(tabs.selected, "a.swift")
    }

    func testCloseSelectedPicksNeighbor() {
        var tabs = EditorTabsState(initialPath: "a.swift")
        tabs.open("b.swift")
        tabs.open("c.swift")
        tabs.select("b.swift")
        XCTAssertFalse(tabs.close("b.swift"))
        XCTAssertEqual(tabs.selected, "c.swift")
        XCTAssertFalse(tabs.close("c.swift"))
        XCTAssertEqual(tabs.selected, "a.swift")
    }

    func testCloseUnselectedKeepsSelection() {
        var tabs = EditorTabsState(initialPath: "a.swift")
        tabs.open("b.swift")
        XCTAssertFalse(tabs.close("a.swift"))
        XCTAssertEqual(tabs.selected, "b.swift")
    }

    func testCloseLastReportsEmpty() {
        var tabs = EditorTabsState(initialPath: "a.swift")
        XCTAssertTrue(tabs.close("a.swift"))
        XCTAssertNil(tabs.selected)
        XCTAssertTrue(tabs.paths.isEmpty)
    }

    func testSelectUnknownIgnored() {
        var tabs = EditorTabsState(initialPath: "a.swift")
        tabs.select("nope.swift")
        XCTAssertEqual(tabs.selected, "a.swift")
    }
}
