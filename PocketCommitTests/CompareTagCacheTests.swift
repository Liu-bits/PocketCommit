import XCTest
@testable import PocketCommit

final class CompareTagCacheTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private func compareJSON(ahead: Int, behind: Int, total: Int) -> Data {
        Data("""
        {"status":"diverged","ahead_by":\(ahead),"behind_by":\(behind),
         "total_commits":\(total),
         "commits":[{"sha":"abc1234def","commit":{"message":"feat: x",
           "author":{"name":"Mike","email":"m@e.com","date":"2026-12-28T00:00:00Z"}},
           "author":{"id":1,"login":"octocat"},"html_url":"https://github.com/a/b"},
          {"sha":"def5678abc","commit":{"message":"fix: y",
           "author":{"name":"Mike","email":"m@e.com","date":"2026-12-28T01:00:00Z"}},
           "author":{"id":1,"login":"octocat"},"html_url":"https://github.com/a/b"}],
         "files":[{"filename":"Sources/App.swift","status":"modified",
           "additions":10,"deletions":3,"changes":13,"patch":"@@ -1 +1 @@"},
          {"filename":"old.txt","status":"removed",
           "additions":0,"deletions":5,"changes":5}]}
        """.utf8)
    }

    func testCompareDecodes() throws {
        let r = try decoder().decode(CompareResult.self,
                                     from: compareJSON(ahead: 2, behind: 1, total: 2))
        XCTAssertEqual(r.aheadBy, 2)
        XCTAssertEqual(r.behindBy, 1)
        XCTAssertEqual(r.commitTotal, 2)
        XCTAssertFalse(r.commitsTruncated)
        XCTAssertEqual(r.commits.first?.title, "feat: x")
        XCTAssertEqual(r.files?.count, 2)
        XCTAssertEqual(r.files?.last?.status, "removed")
    }

    func testCompareTruncatedCommits() throws {
        let r = try decoder().decode(CompareResult.self,
                                     from: compareJSON(ahead: 300, behind: 0, total: 300))
        XCTAssertEqual(r.commitTotal, 300)
        XCTAssertTrue(r.commitsTruncated)
    }

    func testCompareWithoutFilesAndTotal() throws {
        let r = try decoder().decode(CompareResult.self, from: Data("""
        {"status":"identical","ahead_by":0,"behind_by":0,"commits":[]}
        """.utf8))
        XCTAssertNil(r.files)
        XCTAssertEqual(r.commitTotal, 0)
        XCTAssertFalse(r.commitsTruncated)
    }

    func testRelationFromNumbers() {
        XCTAssertEqual(CompareLogic.relation(aheadBy: 0, behindBy: 0), .identical)
        XCTAssertEqual(CompareLogic.relation(aheadBy: 3, behindBy: 0), .ahead)
        XCTAssertEqual(CompareLogic.relation(aheadBy: 0, behindBy: 2), .behind)
        XCTAssertEqual(CompareLogic.relation(aheadBy: 3, behindBy: 2), .diverged)
    }

    func testCanCompare() {
        XCTAssertTrue(CompareLogic.canCompare(base: "main", head: "feature/x"))
        XCTAssertFalse(CompareLogic.canCompare(base: "main", head: "main"))
        XCTAssertFalse(CompareLogic.canCompare(base: "", head: "main"))
        XCTAssertFalse(CompareLogic.canCompare(base: "main", head: ""))
    }

    func testCompareTotals() throws {
        let r = try decoder().decode(CompareResult.self,
                                     from: compareJSON(ahead: 1, behind: 0, total: 1))
        let totals = CompareLogic.totals(files: r.files ?? [])
        XCTAssertEqual(totals.additions, 10)
        XCTAssertEqual(totals.deletions, 8)
        XCTAssertEqual(CompareLogic.totals(files: []).additions, 0)
    }

    func testTagNameValidation() {
        XCTAssertTrue(InputValidation.isValidTagName("v1.0.0"))
        XCTAssertTrue(InputValidation.isValidTagName("release/2026-12"))
        XCTAssertFalse(InputValidation.isValidTagName(""))
        XCTAssertFalse(InputValidation.isValidTagName("v 1"))
        XCTAssertFalse(InputValidation.isValidTagName(".v1"))
        XCTAssertFalse(InputValidation.isValidTagName("v1."))
        XCTAssertFalse(InputValidation.isValidTagName("/v1"))
        XCTAssertFalse(InputValidation.isValidTagName("v1..2"))
        XCTAssertFalse(InputValidation.isValidTagName("v1.lock"))
        XCTAssertFalse(InputValidation.isValidTagName("v~1"))
        XCTAssertFalse(InputValidation.isValidTagName("HEAD"))
    }

    func testRepoTagDecodes() throws {
        let tags = try decoder().decode([RepoTag].self, from: Data("""
        [{"name":"v0.0.1-beta",
          "commit":{"sha":"0123456789abcdef","url":"https://api.github.com/x"},
          "zipball_url":"https://api.github.com/z","tarball_url":"https://api.github.com/t"},
         {"name":"release/1","commit":{"sha":"fedcba9876543210"}}]
        """.utf8))
        XCTAssertEqual(tags.count, 2)
        XCTAssertEqual(tags[0].shortSHA, "0123456")
        XCTAssertEqual(tags[1].name, "release/1")
        XCTAssertEqual(tags[1].id, "release/1")
    }

    private func cachesJSON() -> Data {
        Data("""
        {"total_count":3,"actions_caches":[
          {"id":1,"key":"macos-spm-abc","ref":"refs/heads/main",
           "size_in_bytes":1048576,
           "created_at":"2026-12-27T00:00:00Z",
           "last_accessed_at":"2026-12-28T00:00:00Z"},
          {"id":2,"key":"macos-spm-def","ref":"refs/heads/feature/x",
           "size_in_bytes":2097152,
           "created_at":"2026-12-26T00:00:00Z",
           "last_accessed_at":"2026-12-27T12:00:00Z"},
          {"id":3,"key":"node-modules","ref":null,"size_in_bytes":0}]}
        """.utf8)
    }

    func testActionsCachesDecode() throws {
        let r = try decoder().decode(ActionsCachesResponse.self, from: cachesJSON())
        XCTAssertEqual(r.totalCount, 3)
        XCTAssertEqual(r.actionsCaches.count, 3)
        XCTAssertEqual(r.actionsCaches[0].key, "macos-spm-abc")
        XCTAssertEqual(r.actionsCaches[0].sizeInBytes, 1_048_576)
        XCTAssertNil(r.actionsCaches[2].ref)
        XCTAssertNil(r.actionsCaches[2].lastAccessedAt)
    }

    func testCacheTotalSize() throws {
        let r = try decoder().decode(ActionsCachesResponse.self, from: cachesJSON())
        XCTAssertEqual(CacheLogic.totalSize(r.actionsCaches), 3_145_728)
        XCTAssertEqual(CacheLogic.totalSize([]), 0)
    }

    func testCacheSortedByLastUsed() throws {
        let r = try decoder().decode(ActionsCachesResponse.self, from: cachesJSON())
        let sorted = CacheLogic.sortedByLastUsed(r.actionsCaches.reversed())
        XCTAssertEqual(sorted.map(\.id), [1, 2, 3])
    }

    func testCacheBranchDisplay() {
        XCTAssertEqual(CacheLogic.branchDisplay(ref: "refs/heads/main"), "main")
        XCTAssertEqual(CacheLogic.branchDisplay(ref: "refs/heads/feature/x"), "feature/x")
        XCTAssertEqual(CacheLogic.branchDisplay(ref: "refs/tags/v1"), "v1")
        XCTAssertEqual(CacheLogic.branchDisplay(ref: "refs/pull/1/merge"),
                       "refs/pull/1/merge")
        XCTAssertNil(CacheLogic.branchDisplay(ref: nil))
        XCTAssertNil(CacheLogic.branchDisplay(ref: ""))
    }

    func testCacheSizeFormatting() {
        XCTAssertFalse(CacheLogic.formatSize(0).isEmpty)
        XCTAssertFalse(CacheLogic.formatSize(1_048_576).isEmpty)
        // 负数按 0 显示，不崩
        XCTAssertEqual(CacheLogic.formatSize(-5), CacheLogic.formatSize(0))
    }
}
