import XCTest
@testable import PocketCommit

final class SubscriptionTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type,
                                      _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    private func repo(id: Int, fullName: String, updated: TimeInterval,
                      description: String? = nil) -> Repository {
        Repository(id: id, name: fullName.split(separator: "/").last
                       .map(String.init) ?? fullName,
                   fullName: fullName,
                   owner: Repository.Owner(login: "octocat", avatarUrl: nil),
                   isPrivate: false, description: description,
                   language: "Swift", stargazersCount: 1, forksCount: 0,
                   defaultBranch: "main",
                   updatedAt: Date(timeIntervalSince1970: updated),
                   htmlUrl: nil, homepage: nil, topics: nil,
                   archived: false, isFork: false, isTemplate: false)
    }

    // MARK: - 仓库订阅三档

    func testWatchStateFromSubscription() {
        XCTAssertEqual(WatchLogic.state(from: nil), .participating)
        XCTAssertEqual(WatchLogic.state(from: WatchSubscription(
            subscribed: true, ignored: false, reason: nil, createdAt: nil)),
                       .watching)
        XCTAssertEqual(WatchLogic.state(from: WatchSubscription(
            subscribed: false, ignored: true, reason: nil, createdAt: nil)),
                       .ignored)
        // 两者同时 true 以忽略为准，不假装在 Watch
        XCTAssertEqual(WatchLogic.state(from: WatchSubscription(
            subscribed: true, ignored: true, reason: nil, createdAt: nil)),
                       .ignored)
        XCTAssertEqual(WatchLogic.state(from: WatchSubscription(
            subscribed: false, ignored: false, reason: nil, createdAt: nil)),
                       .participating)
    }

    func testWatchPayloadAndNeedsChange() {
        XCTAssertEqual(RepoWatchState.watching.payload?.subscribed, true)
        XCTAssertEqual(RepoWatchState.watching.payload?.ignored, false)
        XCTAssertEqual(RepoWatchState.ignored.payload?.subscribed, false)
        XCTAssertEqual(RepoWatchState.ignored.payload?.ignored, true)
        // 默认档走 DELETE，没有 payload
        XCTAssertNil(RepoWatchState.participating.payload)
        XCTAssertFalse(WatchLogic.needsChange(current: .watching,
                                              target: .watching))
        XCTAssertTrue(WatchLogic.needsChange(current: .watching,
                                             target: .ignored))
        XCTAssertEqual(Set(RepoWatchState.allCases.map(\.titleStringKey)).count, 3)
    }

    func testWatchSubscriptionDecode() throws {
        let sub = try decode(WatchSubscription.self, """
        {"subscribed":true,"ignored":false,"reason":"subscribed",
         "created_at":"2026-12-01T08:00:00Z"}
        """)
        XCTAssertTrue(sub.isWatching)
        XCTAssertEqual(sub.reason, "subscribed")
        XCTAssertNotNil(sub.createdAt)
    }

    func testReasonTitleKeys() {
        XCTAssertNotNil(WatchLogic.reasonTitleKey("mention"))
        XCTAssertNotNil(WatchLogic.reasonTitleKey("REVIEW_REQUESTED"))
        XCTAssertNotNil(WatchLogic.reasonTitleKey("subscribed"))
        // 未知原因不猜，界面原样显示
        XCTAssertNil(WatchLogic.reasonTitleKey("something_new"))
        XCTAssertNil(WatchLogic.reasonTitleKey(nil))
        XCTAssertNil(WatchLogic.reasonTitleKey(""))
    }

    // MARK: - 话题订阅

    func testThreadSubscriptionDecode() throws {
        let thread = try decode(ThreadSubscription.self, """
        {"subscribed":false,"ignored":true,"reason":"manual",
         "created_at":"2026-12-02T08:00:00Z"}
        """)
        XCTAssertTrue(thread.isIgnored)
        XCTAssertFalse(thread.subscribed)
        // 字段缺失兜底：只有 subscribed/ignored 也能解
        let minimal = try decode(ThreadSubscription.self,
                                 #"{"subscribed":true,"ignored":false}"#)
        XCTAssertFalse(minimal.isIgnored)
        XCTAssertNil(minimal.reason)
    }

    // MARK: - 我 Watch 的仓库

    func testWatchedReposMergeFilterSort() {
        let a = repo(id: 1, fullName: "octocat/alpha", updated: 100)
        let b = repo(id: 2, fullName: "octocat/beta", updated: 300,
                     description: "Pocket 工具")
        let c = repo(id: 3, fullName: "octocat/gamma", updated: 200)
        // 分页去重保序
        let merged = WatchedReposLogic.merged(existing: [a, b], page: [b, c])
        XCTAssertEqual(merged.map(\.id), [1, 2, 3])
        // 搜索匹配全名（大小写不敏感）与描述
        XCTAssertEqual(WatchedReposLogic.filtered(merged, query: "ALPHA")
            .map(\.id), [1])
        XCTAssertEqual(WatchedReposLogic.filtered(merged, query: "pocket")
            .map(\.id), [2])
        XCTAssertEqual(WatchedReposLogic.filtered(merged, query: "  ").count, 3)
        XCTAssertTrue(WatchedReposLogic.filtered(merged, query: "不存在").isEmpty)
        // 最近更新在前
        XCTAssertEqual(WatchedReposLogic.sorted(merged).map(\.id), [2, 3, 1])
    }

    // MARK: - 五次审计回归：自定义角色能力清单不全打叉

    func testUnknownRoleCapabilitiesEmpty() {
        XCTAssertTrue(PermissionLogic.capabilities(
            for: .unknown("custom-x")).isEmpty)
        // 已知档位不受影响
        XCTAssertEqual(PermissionLogic.capabilities(for: .admin).count, 8)
        XCTAssertTrue(PermissionLogic.capabilities(for: .none)
            .allSatisfy { !$0.allowed })
    }
}
