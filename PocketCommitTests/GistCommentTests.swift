import XCTest
@testable import PocketCommit

final class GistCommentTests: XCTestCase {
    private func decodeComment(_ json: String) throws -> GistComment {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GistComment.self, from: Data(json.utf8))
    }

    func testCommentDecoding() throws {
        let comment = try decodeComment("""
        {"id": 42, "body": "写得好",
         "user": {"id": 7, "login": "octocat"},
         "created_at": "2026-12-28T00:00:00Z",
         "updated_at": "2026-12-28T01:00:00Z",
         "html_url": "https://gist.github.com/abc#gistcomment-42"}
        """)
        XCTAssertEqual(comment.id, 42)
        XCTAssertEqual(comment.user?.login, "octocat")
        XCTAssertTrue(comment.isEdited)
    }

    func testCommentDecodingDeletedUser() throws {
        let comment = try decodeComment("""
        {"id": 1, "body": "hi", "user": null,
         "created_at": "2026-12-28T00:00:00Z",
         "updated_at": "2026-12-28T00:00:00Z"}
        """)
        XCTAssertNil(comment.user)
        XCTAssertFalse(comment.isEdited)
        XCTAssertFalse(GistLogic.canModify(comment: comment, myLogin: "me"))
    }

    func testValidCommentBody() {
        XCTAssertFalse(GistLogic.isValidCommentBody(""))
        XCTAssertFalse(GistLogic.isValidCommentBody("  \n\t "))
        XCTAssertTrue(GistLogic.isValidCommentBody(" 好 "))
        XCTAssertEqual(GistLogic.trimmedBody("  好\n"), "好")
    }

    func testCanModifyOnlyOwnCaseInsensitive() throws {
        let mine = try decodeComment("""
        {"id": 2, "body": "x", "user": {"id": 7, "login": "Liu-Bits"},
         "created_at": "2026-12-28T00:00:00Z",
         "updated_at": "2026-12-28T00:00:00Z"}
        """)
        XCTAssertTrue(GistLogic.canModify(comment: mine, myLogin: "liu-bits"))
        XCTAssertFalse(GistLogic.canModify(comment: mine, myLogin: "someone"))
        XCTAssertFalse(GistLogic.canModify(comment: mine, myLogin: nil))
        XCTAssertFalse(GistLogic.canModify(comment: mine, myLogin: ""))
    }

    func testIsOwnGist() {
        XCTAssertTrue(GistLogic.isOwnGist(ownerLogin: "Liu-Bits",
                                          myLogin: "liu-bits"))
        XCTAssertFalse(GistLogic.isOwnGist(ownerLogin: "octocat",
                                           myLogin: "liu-bits"))
        XCTAssertFalse(GistLogic.isOwnGist(ownerLogin: nil, myLogin: "liu-bits"))
        XCTAssertFalse(GistLogic.isOwnGist(ownerLogin: "octocat", myLogin: nil))
    }

    func testSortedCommentsByTimeThenID() throws {
        let later = try decodeComment("""
        {"id": 3, "body": "c", "user": null,
         "created_at": "2026-12-28T02:00:00Z",
         "updated_at": "2026-12-28T02:00:00Z"}
        """)
        let sameTimeHighID = try decodeComment("""
        {"id": 9, "body": "b", "user": null,
         "created_at": "2026-12-28T01:00:00Z",
         "updated_at": "2026-12-28T01:00:00Z"}
        """)
        let sameTimeLowID = try decodeComment("""
        {"id": 5, "body": "a", "user": null,
         "created_at": "2026-12-28T01:00:00Z",
         "updated_at": "2026-12-28T01:00:00Z"}
        """)
        let sorted = GistLogic.sortedComments([later, sameTimeHighID, sameTimeLowID])
        XCTAssertEqual(sorted.map(\.id), [5, 9, 3])
    }
}
