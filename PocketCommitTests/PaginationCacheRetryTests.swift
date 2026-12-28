import XCTest
@testable import PocketCommit

final class PaginationCacheRetryTests: XCTestCase {

    // MARK: 分页

    func testHasMore() {
        XCTAssertTrue(PaginationLogic.hasMore(receivedCount: 50, perPage: 50))
        XCTAssertFalse(PaginationLogic.hasMore(receivedCount: 49, perPage: 50))
        XCTAssertFalse(PaginationLogic.hasMore(receivedCount: 0, perPage: 50))
        XCTAssertFalse(PaginationLogic.hasMore(receivedCount: 10, perPage: 0))
    }

    func testMergedDeduplicatesKeepingOrder() {
        let merged = PaginationLogic.merged([1, 2, 3], [3, 4, 2, 5]) { $0 }
        XCTAssertEqual(merged, [1, 2, 3, 4, 5])
        XCTAssertEqual(PaginationLogic.merged([Int](), [1, 1, 2]) { $0 }, [1, 2])
    }

    // MARK: 重试策略

    func testRetryOnlyIdempotent() {
        XCTAssertTrue(RetryPolicy.shouldRetryHTTP(
            method: "GET", statusCode: 503, attempt: 1))
        XCTAssertFalse(RetryPolicy.shouldRetryHTTP(
            method: "POST", statusCode: 503, attempt: 1))
        XCTAssertFalse(RetryPolicy.shouldRetryHTTP(
            method: "PATCH", statusCode: 429, attempt: 1))
        XCTAssertFalse(RetryPolicy.shouldRetryHTTP(
            method: "GET", statusCode: 404, attempt: 1))
        XCTAssertFalse(RetryPolicy.shouldRetryHTTP(
            method: "GET", statusCode: 503, attempt: RetryPolicy.maxAttempts))
    }

    func testRetryURLError() {
        XCTAssertTrue(RetryPolicy.shouldRetryURLError(
            method: "GET", code: .timedOut, attempt: 1))
        XCTAssertTrue(RetryPolicy.shouldRetryURLError(
            method: "GET", code: .networkConnectionLost, attempt: 2))
        // 断网不重试，立刻走离线缓存
        XCTAssertFalse(RetryPolicy.shouldRetryURLError(
            method: "GET", code: .notConnectedToInternet, attempt: 1))
        XCTAssertFalse(RetryPolicy.shouldRetryURLError(
            method: "GET", code: .cancelled, attempt: 1))
        XCTAssertFalse(RetryPolicy.shouldRetryURLError(
            method: "DELETE", code: .timedOut, attempt: 1))
    }

    func testRetryDelay() {
        XCTAssertEqual(RetryPolicy.delay(attempt: 1, retryAfter: nil), 0.6)
        XCTAssertEqual(RetryPolicy.delay(attempt: 2, retryAfter: nil), 1.5)
        XCTAssertEqual(RetryPolicy.delay(attempt: 1, retryAfter: 3), 3)
        // 等太久就不等了，把恢复时间告诉用户
        XCTAssertNil(RetryPolicy.delay(attempt: 1, retryAfter: 600))
    }

    // MARK: 限流判定

    func testRateLimitDetection() {
        XCTAssertTrue(RetryPolicy.isRateLimited(
            statusCode: 429, remaining: nil, message: ""))
        XCTAssertTrue(RetryPolicy.isRateLimited(
            statusCode: 403, remaining: 0, message: "Forbidden"))
        XCTAssertTrue(RetryPolicy.isRateLimited(
            statusCode: 403, remaining: 12,
            message: "API rate limit exceeded"))
        XCTAssertTrue(RetryPolicy.isRateLimited(
            statusCode: 403, remaining: nil,
            message: "You have exceeded a secondary rate limit"))
        // 普通没权限的 403 不能误报限流
        XCTAssertFalse(RetryPolicy.isRateLimited(
            statusCode: 403, remaining: 4999, message: "Resource not accessible"))
        XCTAssertFalse(RetryPolicy.isRateLimited(
            statusCode: 404, remaining: 0, message: "Not Found"))
    }

    func testRateLimitHeaderParsing() {
        XCTAssertEqual(RetryPolicy.parseRetryAfter("30"), 30)
        XCTAssertEqual(RetryPolicy.parseRetryAfter(" 5 "), 5)
        XCTAssertNil(RetryPolicy.parseRetryAfter(nil))
        XCTAssertNil(RetryPolicy.parseRetryAfter("abc"))
        XCTAssertNil(RetryPolicy.parseRetryAfter("-1"))
        let reset = RetryPolicy.parseRateLimitReset("1798416000")
        XCTAssertEqual(reset?.timeIntervalSince1970, 1798416000)
        XCTAssertNil(RetryPolicy.parseRateLimitReset(nil))
        XCTAssertNil(RetryPolicy.parseRateLimitReset("0"))
    }

    func testRateLimitedErrorDescription() {
        let reset = Date(timeIntervalSince1970: 1798416000)
        let withReset = GitHubError.rateLimited(reset: reset).errorDescription ?? ""
        XCTAssertFalse(withReset.isEmpty)
        XCTAssertNotEqual(withReset,
                          GitHubError.rateLimited(reset: nil).errorDescription)
    }

    // MARK: 离线缓存

    private func tempStore(maxEntryBytes: Int = 1024 * 1024,
                           maxEntries: Int = 200) -> (OfflineCacheStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pc-cache-test-\(UUID().uuidString)",
                                    isDirectory: true)
        return (OfflineCacheStore(directory: dir,
                                  maxEntryBytes: maxEntryBytes,
                                  maxEntries: maxEntries), dir)
    }

    func testOfflineCacheRoundTrip() {
        let (store, dir) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSince1970: 1798416000)
        store.save(["a", "b"], forKey: "repos/list", now: now)
        let loaded = store.load([String].self, forKey: "repos/list")
        XCTAssertEqual(loaded?.value, ["a", "b"])
        XCTAssertEqual(loaded?.savedAt.timeIntervalSince1970 ?? -1,
                       now.timeIntervalSince1970, accuracy: 1)
        XCTAssertNil(store.load([String].self, forKey: "不存在"))
        store.remove(forKey: "repos/list")
        XCTAssertNil(store.load([String].self, forKey: "repos/list"))
    }

    func testOfflineCacheRejectsOversizedAndCorrupt() throws {
        let (store, dir) = tempStore(maxEntryBytes: 64)
        defer { try? FileManager.default.removeItem(at: dir) }
        store.save(String(repeating: "x", count: 500), forKey: "big")
        XCTAssertNil(store.load(String.self, forKey: "big"))
        // 损坏文件读出来是 nil，不崩
        store.save("ok", forKey: "small")
        let files = try FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)
        for file in files {
            try Data("不是JSON".utf8).write(to: file)
        }
        XCTAssertNil(store.load(String.self, forKey: "small"))
    }

    func testOfflineCachePrunesOldest() throws {
        let (store, dir) = tempStore(maxEntries: 3)
        defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<6 {
            store.save(i, forKey: "k\(i)")
            // 拉开修改时间，保证淘汰顺序可判
            Thread.sleep(forTimeInterval: 0.02)
        }
        let files = try FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertLessThanOrEqual(files.count, 3)
        XCTAssertEqual(store.load(Int.self, forKey: "k5")?.value, 5)
    }

    func testCacheKeysDistinct() {
        XCTAssertNotEqual(
            OfflineCacheStore.fileKey(repoFullName: "a/b", branch: "main",
                                      path: "x.swift"),
            OfflineCacheStore.fileKey(repoFullName: "a/b", branch: "dev",
                                      path: "x.swift"))
        XCTAssertNotEqual(OfflineCacheStore.repoListKey(),
                          OfflineCacheStore.starredIDsKey())
    }
}
