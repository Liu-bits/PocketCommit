import XCTest
@testable import PocketCommit

final class OrgMembersHistoryTests: XCTestCase {
    private func user(_ id: Int, _ login: String, name: String? = nil) -> GitHubUser {
        GitHubUser(id: id, login: login, name: name, avatarUrl: nil,
                   htmlUrl: nil, bio: nil, company: nil, location: nil,
                   blog: nil, followers: nil, following: nil,
                   publicRepos: nil, createdAt: nil)
    }

    func testMergedDedupKeepsOrder() {
        let merged = OrgMemberLogic.merged(
            [user(1, "a"), user(2, "b")],
            [user(2, "b"), user(3, "c")])
        XCTAssertEqual(merged.map(\.login), ["a", "b", "c"])
    }

    func testFilterAdminsMembersAndQuery() {
        let users = [user(1, "Alice", name: "爱丽丝"), user(2, "bob"),
                     user(3, "carol")]
        let admins: Set<String> = ["alice"]
        XCTAssertEqual(OrgMemberLogic.filtered(
            users, filter: .admins, adminLogins: admins, query: "")
            .map(\.login), ["Alice"])
        XCTAssertEqual(OrgMemberLogic.filtered(
            users, filter: .members, adminLogins: admins, query: "")
            .map(\.login), ["bob", "carol"])
        XCTAssertEqual(OrgMemberLogic.filtered(
            users, filter: .all, adminLogins: admins, query: "爱丽")
            .map(\.login), ["Alice"])
        XCTAssertTrue(OrgMemberLogic.filtered(
            users, filter: .admins, adminLogins: [], query: "").isEmpty)
    }

    func testRoleAndStateKeys() {
        XCTAssertEqual(OrgMemberLogic.roleTitleKey("admin"), "组织管理员")
        XCTAssertEqual(OrgMemberLogic.roleTitleKey("member"), "组织成员")
        XCTAssertNil(OrgMemberLogic.roleTitleKey("billing_manager"))
        XCTAssertNil(OrgMemberLogic.roleTitleKey(nil))
        XCTAssertEqual(OrgMemberLogic.stateTitleKey("active"), "已加入")
        XCTAssertEqual(OrgMemberLogic.stateTitleKey("pending"), "邀请待接受")
        XCTAssertNil(OrgMemberLogic.stateTitleKey("unknown"))
    }

    func testMembershipDecoding() throws {
        let json = #"{"state":"active","role":"admin","organization":{"id":7,"login":"acme"}}"#
        let decoded = try JSONDecoder().decode(
            OrgMembership.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.role, "admin")
        XCTAssertEqual(decoded.state, "active")
        XCTAssertEqual(decoded.organization?.login, "acme")
    }

    func testHistoryAppendPrunesPerRepo() {
        var entries: [RepoStateHistoryEntry] = []
        for index in 0..<25 {
            entries = RepoStateHistoryLogic.appending(
                RepoStateHistoryEntry(
                    id: UUID(), repoFullName: "a/b", kind: .archived,
                    date: Date(timeIntervalSince1970: TimeInterval(index))),
                to: entries)
        }
        entries = RepoStateHistoryLogic.appending(
            RepoStateHistoryEntry(
                id: UUID(), repoFullName: "c/d", kind: .madePublic,
                date: Date()),
            to: entries)
        XCTAssertEqual(RepoStateHistoryLogic.entries(
            for: "A/B", in: entries).count, 20)
        XCTAssertEqual(RepoStateHistoryLogic.entries(
            for: "c/d", in: entries).count, 1)
        // 最新在前
        XCTAssertEqual(entries.first?.repoFullName, "c/d")
    }

    func testObservedOnlyWhenRecordedStateDiffers() {
        let recorded = [RepoStateHistoryEntry(
            id: UUID(), repoFullName: "a/b", kind: .madePrivate,
            date: Date(timeIntervalSince1970: 0))]
        // 无记录不生成发现型记录
        XCTAssertTrue(RepoStateHistoryLogic.observedEntries(
            repoFullName: "a/b", isPrivate: false, archived: true,
            entries: []).isEmpty)
        // 与记录一致不生成
        XCTAssertTrue(RepoStateHistoryLogic.observedEntries(
            repoFullName: "a/b", isPrivate: true, archived: false,
            entries: recorded).isEmpty)
        // 可见性变了生成发现型；归档无记录不猜
        let observed = RepoStateHistoryLogic.observedEntries(
            repoFullName: "a/b", isPrivate: false, archived: true,
            entries: recorded)
        XCTAssertEqual(observed.map(\.kind), [.observedPublic])
        XCTAssertTrue(observed[0].kind.isObserved)
    }

    func testHistoryStoreRoundTripAndClear() {
        let defaults = UserDefaults(suiteName: "org-members-history-tests")!
        defaults.removePersistentDomain(forName: "org-members-history-tests")
        _ = RepoStateHistoryStore.record(
            repoFullName: "a/b", kind: .archived, defaults: defaults)
        _ = RepoStateHistoryStore.record(
            repoFullName: "c/d", kind: .madePublic, defaults: defaults)
        XCTAssertEqual(RepoStateHistoryStore.load(defaults: defaults).count, 2)
        let afterClear = RepoStateHistoryStore.clear(
            repoFullName: "A/B", defaults: defaults)
        XCTAssertEqual(afterClear.map(\.repoFullName), ["c/d"])
        defaults.removePersistentDomain(forName: "org-members-history-tests")
    }
}
