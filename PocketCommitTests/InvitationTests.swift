import XCTest
@testable import PocketCommit

final class InvitationTests: XCTestCase {
    private func invitation(id: Int, expired: Bool?, daysAgo: Double,
                            permissions: String? = "write") -> RepoInvitation {
        RepoInvitation(
            id: id, invitee: nil, inviter: nil, permissions: permissions,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86400),
            expired: expired)
    }

    func testSortedPendingNewestFirstExpiredLast() {
        let sorted = InvitationLogic.sorted([
            invitation(id: 1, expired: true, daysAgo: 1),
            invitation(id: 2, expired: false, daysAgo: 3),
            invitation(id: 3, expired: nil, daysAgo: 1),
            invitation(id: 4, expired: true, daysAgo: 5)
        ])
        XCTAssertEqual(sorted.map(\.id), [3, 2, 1, 4])
    }

    func testPermissionMapping() {
        XCTAssertEqual(InvitationLogic.collaboratorPermission(
            fromPermissions: "read"), .pull)
        XCTAssertEqual(InvitationLogic.collaboratorPermission(
            fromPermissions: "write"), .push)
        XCTAssertEqual(InvitationLogic.collaboratorPermission(
            fromPermissions: "ADMIN"), .admin)
        XCTAssertNil(InvitationLogic.collaboratorPermission(
            fromPermissions: "custom-role"))
        XCTAssertNil(InvitationLogic.collaboratorPermission(
            fromPermissions: nil))
    }

    func testShareTextWithAndWithoutLink() {
        let url = URL(string: "https://github.com/a/b/invitations")
        let with = InvitationLogic.shareText(
            repoFullName: "a/b", inviteeLogin: "bob",
            permissionText: "可推送", htmlURL: url)
        XCTAssertTrue(with.contains("@bob"))
        XCTAssertTrue(with.contains("a/b"))
        XCTAssertTrue(with.contains("https://github.com/a/b/invitations"))
        let without = InvitationLogic.shareText(
            repoFullName: "a/b", inviteeLogin: nil,
            permissionText: "只读", htmlURL: nil)
        XCTAssertFalse(without.contains("http"))
    }

    func testSummary() {
        let sum = InvitationLogic.summary([
            invitation(id: 1, expired: false, daysAgo: 1),
            invitation(id: 2, expired: true, daysAgo: 9),
            invitation(id: 3, expired: nil, daysAgo: 2)
        ])
        XCTAssertEqual(sum.pending, 2)
        XCTAssertEqual(sum.expired, 1)
    }

    func testInvitationDecodeWithRepositoryAndLink() throws {
        let json = """
        {"id": 7, "permissions": "write", "expired": false,
         "created_at": "2026-12-27T00:00:00Z",
         "html_url": "https://github.com/a/b/invitations",
         "invitee": {"id": 1, "login": "bob"},
         "inviter": {"id": 2, "login": "alice"},
         "repository": {"id": 3, "name": "b", "full_name": "a/b",
           "owner": {"login": "a"}, "private": false,
           "stargazers_count": 0, "default_branch": "main",
           "updated_at": "2026-12-27T00:00:00Z"}}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let inv = try decoder.decode(RepoInvitation.self,
                                     from: Data(json.utf8))
        XCTAssertEqual(inv.htmlUrl?.absoluteString,
                       "https://github.com/a/b/invitations")
        XCTAssertEqual(inv.repository?.fullName, "a/b")
        XCTAssertEqual(inv.invitee?.login, "bob")
    }

    func testReactionsTruncationFlag() {
        XCTAssertFalse(ReactionsLogic.mayBeTruncated(loadedCount: 99))
        XCTAssertTrue(ReactionsLogic.mayBeTruncated(loadedCount: 100))
    }
}
