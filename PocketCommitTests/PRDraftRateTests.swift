import XCTest
@testable import PocketCommit

final class PRDraftRateTests: XCTestCase {

    private func resource(limit: Int, remaining: Int,
                          used: Int? = nil,
                          reset: TimeInterval = 1_800_000_000)
        -> RateLimitResource {
        RateLimitResource(limit: limit, remaining: remaining,
                          used: used, reset: reset)
    }

    func testEntriesKnownOrderFirstUnknownLast() {
        let overview = RateLimitOverview(resources: [
            "zzz_custom": resource(limit: 10, remaining: 10),
            "search": resource(limit: 30, remaining: 30),
            "core": resource(limit: 5000, remaining: 4999),
            "graphql": resource(limit: 5000, remaining: 5000)
        ], rate: nil)
        XCTAssertEqual(RateLimitLogic.entries(overview).map(\.name),
                       ["core", "search", "graphql", "zzz_custom"])
    }

    func testEntriesFallsBackToLegacyRate() {
        let overview = RateLimitOverview(
            resources: nil, rate: resource(limit: 60, remaining: 59))
        let entries = RateLimitLogic.entries(overview)
        XCTAssertEqual(entries.map(\.name), ["core"])
        XCTAssertEqual(entries.first?.resource.remaining, 59)
        XCTAssertTrue(RateLimitLogic.entries(
            RateLimitOverview(resources: nil, rate: nil)).isEmpty)
    }

    func testLevelThresholds() {
        XCTAssertEqual(RateLimitLogic.level(
            resource(limit: 100, remaining: 26)), .ok)
        XCTAssertEqual(RateLimitLogic.level(
            resource(limit: 100, remaining: 25)), .low)
        XCTAssertEqual(RateLimitLogic.level(
            resource(limit: 100, remaining: 11)), .low)
        XCTAssertEqual(RateLimitLogic.level(
            resource(limit: 100, remaining: 10)), .critical)
        XCTAssertEqual(RateLimitLogic.level(
            resource(limit: 100, remaining: 1)), .critical)
        XCTAssertEqual(RateLimitLogic.level(
            resource(limit: 100, remaining: 0)), .exhausted)
        // limit 为 0 的不可用资源不除零、按已用完处理
        XCTAssertEqual(RateLimitLogic.level(
            resource(limit: 0, remaining: 0)), .exhausted)
        XCTAssertEqual(RateLimitLogic.remainingFraction(
            resource(limit: 0, remaining: 0)), 0)
    }

    func testUsedCountPrefersUsedAndClamps() {
        XCTAssertEqual(resource(limit: 100, remaining: 30, used: 65)
            .usedCount, 65)
        XCTAssertEqual(resource(limit: 100, remaining: 30).usedCount, 70)
        // 配额中途上调时 remaining 可能大于 limit，不显示负已用
        XCTAssertEqual(resource(limit: 100, remaining: 120).usedCount, 0)
        XCTAssertEqual(RateLimitLogic.remainingFraction(
            resource(limit: 100, remaining: 120)), 1)
    }

    func testMinutesUntilReset() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(RateLimitLogic.minutesUntilReset(
            resource(limit: 10, remaining: 1,
                     reset: 1_800_000_000 + 30 * 60), now: now), 30)
        // 不足一分钟向上取整，不显示 0 分钟后
        XCTAssertEqual(RateLimitLogic.minutesUntilReset(
            resource(limit: 10, remaining: 1,
                     reset: 1_800_000_000 + 20), now: now), 1)
        XCTAssertEqual(RateLimitLogic.minutesUntilReset(
            resource(limit: 10, remaining: 1,
                     reset: 1_800_000_000 - 60), now: now), 0)
    }

    func testMostConstrained() {
        let entries = [
            RateLimitEntry(name: "core",
                           resource: resource(limit: 5000, remaining: 4000)),
            RateLimitEntry(name: "search",
                           resource: resource(limit: 30, remaining: 3)),
            RateLimitEntry(name: "graphql",
                           resource: resource(limit: 5000, remaining: 500))
        ]
        XCTAssertEqual(RateLimitLogic.mostConstrained(entries)?.name,
                       "search")
        XCTAssertNil(RateLimitLogic.mostConstrained([]))
    }

    func testRateLimitDecoding() throws {
        let json = """
        {"resources":{"core":{"limit":5000,"remaining":4990,"used":10,
        "reset":1800000000},"search":{"limit":30,"remaining":29,
        "reset":1800000060}},"rate":{"limit":5000,"remaining":4990,
        "used":10,"reset":1800000000}}
        """
        let overview = try JSONDecoder().decode(
            RateLimitOverview.self, from: Data(json.utf8))
        let entries = RateLimitLogic.entries(overview)
        XCTAssertEqual(entries.map(\.name), ["core", "search"])
        XCTAssertEqual(entries[0].resource.usedCount, 10)
        // search 没给 used 时用 limit - remaining 推
        XCTAssertEqual(entries[1].resource.usedCount, 1)
        XCTAssertEqual(entries[0].resource.resetDate,
                       Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testDisplayNameKeys() {
        XCTAssertNotNil(RateLimitLogic.displayNameKey("core"))
        XCTAssertNotNil(RateLimitLogic.displayNameKey("code_search"))
        XCTAssertNil(RateLimitLogic.displayNameKey("some_new_resource"))
    }

    func testDraftToggleRules() {
        XCTAssertTrue(PRDraftLogic.canToggleDraft(
            isOpen: true, nodeID: "PR_abc"))
        XCTAssertFalse(PRDraftLogic.canToggleDraft(
            isOpen: false, nodeID: "PR_abc"))
        XCTAssertFalse(PRDraftLogic.canToggleDraft(
            isOpen: true, nodeID: nil))
        XCTAssertFalse(PRDraftLogic.canToggleDraft(
            isOpen: true, nodeID: ""))
        XCTAssertNotEqual(PRDraftLogic.toggleTitleKey(isDraft: true),
                          PRDraftLogic.toggleTitleKey(isDraft: false))
        XCTAssertTrue(PRDraftLogic.canUpdateBranch(isOpen: true))
        XCTAssertFalse(PRDraftLogic.canUpdateBranch(isOpen: false))
    }

    func testAlreadyUpToDateDetection() {
        XCTAssertTrue(PRDraftLogic.isAlreadyUpToDate(
            message: "GitHub 返回 422：Head branch is already up-to-date"))
        XCTAssertTrue(PRDraftLogic.isAlreadyUpToDate(
            message: "branch is up to date"))
        XCTAssertFalse(PRDraftLogic.isAlreadyUpToDate(
            message: "GitHub 返回 422：merge conflict"))
        XCTAssertFalse(PRDraftLogic.isAlreadyUpToDate(message: ""))
    }

    func testWithDraftPreservesNodeIDAndFields() {
        let pr = PullRequest(
            id: 1, number: 7, title: "t", body: nil, state: "open",
            draft: true, user: nil,
            head: .init(ref: "feat", sha: "abc", label: nil),
            base: .init(ref: "main", sha: "def", label: nil),
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0),
            htmlUrl: nil, labels: nil, assignees: nil, milestone: nil,
            locked: true, activeLockReason: "resolved",
            nodeId: "PR_node")
        let updated = pr.withDraft(false)
        XCTAssertEqual(updated.draft, false)
        XCTAssertEqual(updated.nodeId, "PR_node")
        XCTAssertEqual(updated.locked, true)
        XCTAssertEqual(updated.activeLockReason, "resolved")
        XCTAssertEqual(updated.head.sha, "abc")
        // 锁定副本同样不能丢 nodeId（草稿转换靠它）
        XCTAssertEqual(pr.withLocked(false, reason: nil).nodeId, "PR_node")
    }
}
