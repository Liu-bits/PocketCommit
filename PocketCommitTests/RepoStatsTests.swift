import XCTest
@testable import PocketCommit

final class RepoStatsTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(json.utf8))
    }

    private func release(id: Int, tag: String,
                         assets: [(Int, String, Int)]) -> Release {
        Release(id: id, tagName: tag, name: nil, draft: false, prerelease: false,
                publishedAt: nil, body: nil, targetCommitish: nil,
                assets: assets.map {
                    ReleaseAsset(id: $0.0, name: $0.1, size: 1,
                                 downloadCount: $0.2,
                                 updatedAt: Date(timeIntervalSince1970: 0))
                })
    }

    private func run(id: Int, name: String?, status: String, conclusion: String?,
                     created: TimeInterval, duration: TimeInterval) -> WorkflowRun {
        WorkflowRun(id: id, name: name, displayTitle: "t", runNumber: id,
                    event: "push", status: status, conclusion: conclusion,
                    headBranch: "main", headSha: "abc", workflowId: 1,
                    createdAt: Date(timeIntervalSince1970: created),
                    updatedAt: Date(timeIntervalSince1970: created + duration),
                    htmlUrl: nil)
    }

    func testPagesDecode() throws {
        let pages = try decode(RepoPages.self, """
        {"status":"built","cname":null,"custom_404":false,
         "html_url":"https://liu-bits.github.io/PocketCommit/",
         "build_type":"legacy","source":{"branch":"main","path":"/docs"},
         "public":true,"https_enforced":true}
        """)
        XCTAssertEqual(pages.status, "built")
        XCTAssertEqual(pages.source?.branch, "main")
        XCTAssertEqual(pages.source?.path, "/docs")
        XCTAssertFalse(pages.isWorkflowBuild)
        XCTAssertEqual(pages.siteURL?.absoluteString,
                       "https://liu-bits.github.io/PocketCommit/")
    }

    func testPagesWorkflowAndMissingFields() throws {
        let pages = try decode(RepoPages.self, #"{"build_type":"workflow"}"#)
        XCTAssertTrue(pages.isWorkflowBuild)
        XCTAssertNil(pages.siteURL)
        XCTAssertNil(pages.source)
    }

    func testPagesLogic() {
        XCTAssertTrue(PagesLogic.isValidPath("/"))
        XCTAssertTrue(PagesLogic.isValidPath("/docs"))
        XCTAssertFalse(PagesLogic.isValidPath("/dist"))
        XCTAssertEqual(PagesLogic.defaultSiteURL(owner: "Liu-bits",
                                                 repoName: "PocketCommit")?
            .absoluteString, "https://liu-bits.github.io/PocketCommit/")
        XCTAssertEqual(PagesLogic.defaultSiteURL(owner: "Liu-bits",
                                                 repoName: "liu-bits.github.io")?
            .absoluteString, "https://liu-bits.github.io/")
        // 未知状态原样显示，不吞
        XCTAssertEqual(PagesLogic.statusText("queued_custom"), "queued_custom")
    }

    func testPagesBuildDecode() throws {
        let build = try decode(PagesBuild.self, """
        {"status":"errored","commit":"abcdef123456","duration":42,
         "created_at":"2026-12-28T00:00:00Z","updated_at":"2026-12-28T00:01:00Z",
         "error":{"message":"build failed"}}
        """)
        XCTAssertEqual(build.status, "errored")
        XCTAssertEqual(build.error?.message, "build failed")
        XCTAssertEqual(build.duration, 42)
    }

    func testDownloadTotalsAndRanking() {
        let releases = [
            release(id: 1, tag: "v1", assets: [(11, "a.ipa", 10), (12, "b.zip", 5)]),
            release(id: 2, tag: "v2", assets: [(21, "a.ipa", 100)]),
            release(id: 3, tag: "v3", assets: []),
        ]
        XCTAssertEqual(DownloadStatsLogic.totalDownloads(releases), 115)
        let stats = DownloadStatsLogic.releaseStats(releases)
        XCTAssertEqual(stats.map(\.tagName), ["v2", "v1", "v3"])
        XCTAssertEqual(stats[1].topAssetName, "a.ipa")
        XCTAssertEqual(stats[1].topAssetDownloads, 10)
        XCTAssertEqual(stats[2].totalDownloads, 0)
        let top = DownloadStatsLogic.topAssets(releases, limit: 2)
        XCTAssertEqual(top.map(\.assetID), [21, 11])
        XCTAssertEqual(top[0].tagName, "v2")
    }

    func testDownloadShare() {
        XCTAssertEqual(DownloadStatsLogic.share(part: 1, total: 4), 0.25)
        XCTAssertEqual(DownloadStatsLogic.share(part: 5, total: 0), 0)
        XCTAssertEqual(DownloadStatsLogic.share(part: 9, total: 4), 1)
        XCTAssertEqual(DownloadStatsLogic.share(part: 0, total: 4), 0)
    }

    func testActionsUsageSummary() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let runs = [
            run(id: 1, name: "Build", status: "completed", conclusion: "success",
                created: 1_000_000 - 3600, duration: 600),
            run(id: 2, name: "Build", status: "completed", conclusion: "failure",
                created: 1_000_000 - 2 * 24 * 3600, duration: 300),
            run(id: 3, name: "Test", status: "completed", conclusion: "cancelled",
                created: 1_000_000 - 10 * 24 * 3600, duration: 900),
            run(id: 4, name: nil, status: "in_progress", conclusion: nil,
                created: 1_000_000 - 60, duration: 60),
        ]
        let usage = ActionsUsageLogic.summarize(runs: runs, totalRuns: 250, now: now)
        XCTAssertEqual(usage.sampledRuns, 4)
        XCTAssertEqual(usage.totalRuns, 250)
        XCTAssertTrue(usage.isSampled)
        XCTAssertEqual(usage.successCount, 1)
        XCTAssertEqual(usage.failureCount, 1)
        XCTAssertEqual(usage.cancelledCount, 1)
        XCTAssertEqual(usage.runningCount, 1)
        XCTAssertEqual(usage.successRate, 0.5)
        XCTAssertEqual(usage.last7DaysCount, 3)
        XCTAssertEqual(usage.last30DaysCount, 4)
        XCTAssertEqual(usage.averageDurationSeconds, 600)
        XCTAssertEqual(usage.longestDurationSeconds, 900)
        XCTAssertEqual(usage.byWorkflow.first?.name, "Build")
        XCTAssertEqual(usage.byWorkflow.first?.count, 2)
    }

    func testActionsUsageEmpty() {
        let usage = ActionsUsageLogic.summarize(runs: [], totalRuns: 0)
        XCTAssertEqual(usage.sampledRuns, 0)
        XCTAssertNil(usage.successRate)
        XCTAssertNil(usage.averageDurationSeconds)
        XCTAssertFalse(usage.isSampled)
    }

    func testDurationText() {
        // 语言无关：只验数字部分出现
        XCTAssertTrue(ActionsUsageLogic.durationText(45).contains("45"))
        XCTAssertTrue(ActionsUsageLogic.durationText(200).contains("3"))
        XCTAssertTrue(ActionsUsageLogic.durationText(200).contains("20"))
        XCTAssertTrue(ActionsUsageLogic.durationText(3900).contains("1"))
        XCTAssertTrue(ActionsUsageLogic.durationText(-5).contains("0"))
    }
}
