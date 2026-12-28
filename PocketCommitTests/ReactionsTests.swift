import XCTest
@testable import PocketCommit

final class ReactionsTests: XCTestCase {
    private func reaction(id: Int, content: String,
                          login: String?,
                          at seconds: TimeInterval = 0) -> GitHubReaction {
        GitHubReaction(
            id: id, content: content,
            user: login.map {
                GitHubUser(id: id, login: $0, name: nil, avatarUrl: nil,
                           htmlUrl: nil, bio: nil, company: nil,
                           location: nil, blog: nil, followers: nil,
                           following: nil, publicRepos: nil,
                           createdAt: nil)
            },
            createdAt: Date(timeIntervalSince1970: seconds))
    }

    func testKindsMatchGitHubEight() {
        XCTAssertEqual(ReactionKind.allCases.map(\.rawValue),
                       ["+1", "-1", "laugh", "confused",
                        "heart", "hooray", "rocket", "eyes"])
        // emoji 与文案 key 都不为空且互不重复
        XCTAssertEqual(Set(ReactionKind.allCases.map(\.emoji)).count, 8)
        XCTAssertEqual(Set(ReactionKind.allCases.map(\.labelKey)).count, 8)
    }

    func testDecodeWithDeletedUser() throws {
        let json = """
        [{"id": 7, "content": "heart", "user": null,
          "created_at": "2026-12-28T00:00:00Z"},
         {"id": 8, "content": "rocket",
          "user": {"id": 1, "login": "octocat"},
          "created_at": "2026-12-28T00:01:00Z"}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let items = try decoder.decode([GitHubReaction].self,
                                       from: Data(json.utf8))
        XCTAssertEqual(items.count, 2)
        XCTAssertNil(items[0].user)
        XCTAssertEqual(items[0].kind, .heart)
        XCTAssertEqual(items[1].user?.login, "octocat")
    }

    func testGroupsOrderCountAndMine() {
        let items = [
            reaction(id: 1, content: "heart", login: "alice", at: 10),
            reaction(id: 2, content: "+1", login: "bob", at: 20),
            reaction(id: 3, content: "heart", login: "Me", at: 5),
            reaction(id: 4, content: "heart", login: nil, at: 30)
        ]
        let groups = ReactionsLogic.groups(from: items, myLogin: "me")
        // 网页顺序：+1 在 heart 前；没人点的种类不出现
        XCTAssertEqual(groups.map(\.kind), [.thumbsUp, .heart])
        XCTAssertEqual(groups[1].count, 3)
        // 大小写不敏感认出我的那条；注销用户只计数没名字
        XCTAssertEqual(groups[1].myReactionID, 3)
        XCTAssertTrue(groups[1].isMine)
        XCTAssertEqual(groups[1].userLogins, ["Me", "alice"])
        XCTAssertNil(groups[0].myReactionID)
    }

    func testGroupsEmptyAndNoLogin() {
        XCTAssertTrue(ReactionsLogic.groups(from: [], myLogin: "me")
            .isEmpty)
        let items = [reaction(id: 1, content: "eyes", login: "alice")]
        // 没登录名时不把别人的反应认成我的
        XCTAssertNil(ReactionsLogic.groups(from: items, myLogin: nil)
            .first?.myReactionID)
        XCTAssertNil(ReactionsLogic.myReactionID(in: items, myLogin: ""))
    }

    func testUnknownContentNotGroupedButUnusedKindsWork() {
        let items = [
            reaction(id: 1, content: "future-emoji", login: "alice"),
            reaction(id: 2, content: "laugh", login: "bob")
        ]
        XCTAssertEqual(ReactionsLogic.groups(from: items, myLogin: nil)
            .map(\.kind), [.laugh])
        XCTAssertEqual(ReactionsLogic.unusedKinds(from: items).count, 7)
        XCTAssertFalse(ReactionsLogic.unusedKinds(from: items)
            .contains(.laugh))
    }

    func testApplyingAddRemove() {
        let a = reaction(id: 1, content: "+1", login: "alice")
        let b = reaction(id: 2, content: "heart", login: "me")
        // 重复添加（GitHub 回 200 原记录）不重复计数
        XCTAssertEqual(ReactionsLogic.applyingAdd(a, to: [a]).count, 1)
        XCTAssertEqual(ReactionsLogic.applyingAdd(b, to: [a]).count, 2)
        XCTAssertEqual(
            ReactionsLogic.applyingRemove(reactionID: 1, from: [a, b])
                .map(\.id), [2])
        // 删不存在的 id 不动列表
        XCTAssertEqual(
            ReactionsLogic.applyingRemove(reactionID: 99, from: [a])
                .count, 1)
    }

    func testTargetPaths() {
        XCTAssertEqual(ReactionTarget.issue(number: 42).pathSuffix,
                       "issues/42/reactions")
        XCTAssertEqual(
            ReactionTarget.issueComment(commentID: 123).pathSuffix,
            "issues/comments/123/reactions")
    }

    func testWhoText() {
        XCTAssertNil(ReactionsLogic.whoText(logins: []))
        XCTAssertEqual(ReactionsLogic.whoText(logins: ["alice"]), "alice")
        let many = ReactionsLogic.whoText(
            logins: ["a", "b", "c", "d", "e"])
        XCTAssertNotNil(many)
        XCTAssertTrue(many?.contains("a") == true)
        XCTAssertTrue(many?.contains("5") == true)
    }
}
