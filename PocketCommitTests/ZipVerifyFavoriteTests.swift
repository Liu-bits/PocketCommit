import XCTest
@testable import PocketCommit

final class ZipVerifyFavoriteTests: XCTestCase {
    func testZipDisplayNameStripsTopFolder() {
        XCTAssertEqual(ZipBrowse.displayName("PocketCommit-main/README.md"), "README.md")
        XCTAssertEqual(ZipBrowse.displayName("a-b/src/x.swift"), "src/x.swift")
        XCTAssertEqual(ZipBrowse.displayName("README.md"), "README.md")
    }

    func testIsProbablyText() {
        XCTAssertTrue(ZipBrowse.isProbablyText(Data("hello\nworld".utf8)))
        XCTAssertFalse(ZipBrowse.isProbablyText(Data([0x50, 0x4B, 0x00, 0x01])))
    }

    func testVerificationDecodingAndLabel() throws {
        let json = """
        {"sha":"abc1234","commit":{"message":"fix","author":{"name":"Mike","email":"m@x.com","date":"2026-12-28T00:00:00Z"},"committer":null,
        "verification":{"verified":true,"reason":"valid","signature":"sig","payload":"pay","verified_at":"2026-12-28T00:00:01Z"}},
        "author":{"id":1,"login":"Liu-bits","avatar_url":"https://example.com/a.png"},"html_url":"https://github.com/x"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let commit = try decoder.decode(CommitSummary.self, from: Data(json.utf8))
        XCTAssertEqual(commit.commit.verification?.verified, true)
        XCTAssertEqual(commit.author?.avatarUrl?.absoluteString, "https://example.com/a.png")
        XCTAssertFalse(commit.commit.verification?.label.isEmpty ?? true)
    }

    func testUnsignedLabel() throws {
        let json = """
        {"sha":"abc","commit":{"message":"x","author":null,"committer":null,
        "verification":{"verified":false,"reason":"unsigned","signature":null,"payload":null,"verified_at":null}},
        "author":null,"html_url":null}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let commit = try decoder.decode(CommitSummary.self, from: Data(json.utf8))
        XCTAssertEqual(commit.commit.verification?.verified, false)
        XCTAssertFalse(commit.commit.verification?.label.isEmpty ?? true)
    }

    func testWorkflowFavoritesSortedPinsFirst() {
        let workflows = [
            Workflow(id: 1, name: "A", path: "a.yml", state: "active"),
            Workflow(id: 2, name: "B", path: "b.yml", state: "active"),
            Workflow(id: 3, name: "C", path: "c.yml", state: "disabled_manually")
        ]
        let sorted = WorkflowFavorites.sorted(workflows, favorites: [3])
        XCTAssertEqual(sorted.map(\.id), [3, 1, 2])
        XCTAssertEqual(WorkflowFavorites.sorted(workflows, favorites: []).map(\.id), [1, 2, 3])
    }

    func testWorkflowFavoritesTogglePersists() {
        let repo = "test/favorites-\(UUID().uuidString)"
        XCTAssertTrue(WorkflowFavorites.ids(repoFullName: repo).isEmpty)
        XCTAssertEqual(WorkflowFavorites.toggle(repoFullName: repo, workflowID: 7), [7])
        XCTAssertEqual(WorkflowFavorites.ids(repoFullName: repo), [7])
        XCTAssertTrue(WorkflowFavorites.toggle(repoFullName: repo, workflowID: 7).isEmpty)
    }
}
