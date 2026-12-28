import XCTest
@testable import PocketCommit

final class TransferForkSyncTests: XCTestCase {
    private func repoJSON(fullName: String, owner: String,
                          extra: String = "") -> Data {
        Data("""
        {"id":1,"name":"demo","full_name":"\(fullName)",
         "owner":{"login":"\(owner)"},"private":false,
         "description":null,"language":null,"stargazers_count":0,
         "default_branch":"main","updated_at":"2026-12-28T00:00:00Z"\(extra)}
        """.utf8)
    }

    private func decodeRepo(_ data: Data) throws -> Repository {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Repository.self, from: data)
    }

    private var pending: PendingTransfer {
        PendingTransfer(oldFullName: "alice/demo", repoName: "demo",
                        newOwner: "bob",
                        initiatedAt: Date(timeIntervalSince1970: 1000))
    }

    func testTransferStatusCompletedCaseInsensitive() throws {
        let fetched = try decodeRepo(repoJSON(fullName: "Bob/demo",
                                              owner: "Bob"))
        XCTAssertEqual(TransferLogic.status(pending: pending,
                                            fetched: fetched),
                       .completed(currentFullName: "Bob/demo"))
    }

    func testTransferStatusStillOldOwnerAndElsewhereAndNil() throws {
        let old = try decodeRepo(repoJSON(fullName: "alice/demo",
                                          owner: "alice"))
        XCTAssertEqual(TransferLogic.status(pending: pending, fetched: old),
                       .stillOldOwner)
        let other = try decodeRepo(repoJSON(fullName: "carol/demo",
                                            owner: "carol"))
        XCTAssertEqual(TransferLogic.status(pending: pending, fetched: other),
                       .movedElsewhere(currentFullName: "carol/demo"))
        XCTAssertEqual(TransferLogic.status(pending: pending, fetched: nil),
                       .notVisible)
    }

    func testFullNameValidation() {
        XCTAssertTrue(TransferLogic.isValidFullName("bob/demo"))
        XCTAssertTrue(TransferLogic.isValidFullName(" bob/demo "))
        XCTAssertFalse(TransferLogic.isValidFullName("demo"))
        XCTAssertFalse(TransferLogic.isValidFullName("bob/"))
        XCTAssertFalse(TransferLogic.isValidFullName("/demo"))
        XCTAssertFalse(TransferLogic.isValidFullName("a/b/c"))
        XCTAssertFalse(TransferLogic.isValidFullName("bob /demo"))
        XCTAssertEqual(TransferLogic.splitFullName("bob/demo")?.owner, "bob")
        XCTAssertEqual(TransferLogic.splitFullName("bob/demo")?.name, "demo")
        XCTAssertNil(TransferLogic.splitFullName("demo"))
    }

    func testPendingStoreRoundTripAndDedupe() {
        let suite = "TransferForkSyncTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PendingTransferStore(defaults: defaults)
        store.record(oldFullName: "alice/demo", repoName: "demo",
                     newOwner: "bob",
                     now: Date(timeIntervalSince1970: 1000))
        store.record(oldFullName: "alice/demo", repoName: "demo",
                     newOwner: "bob",
                     now: Date(timeIntervalSince1970: 2000))
        store.record(oldFullName: "alice/other", repoName: "other",
                     newOwner: "carol",
                     now: Date(timeIntervalSince1970: 1500))
        let loaded = store.load()
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded.first?.expectedFullName, "bob/demo")
        XCTAssertEqual(loaded.first?.initiatedAt,
                       Date(timeIntervalSince1970: 2000))
        XCTAssertEqual(loaded.first?.acceptWebURL?.absoluteString,
                       "https://github.com/bob/demo")
        let afterRemove = store.remove(id: loaded[0].id)
        XCTAssertEqual(afterRemove.count, 1)
        XCTAssertEqual(store.load().count, 1)
    }

    func testParentDecodingAndMissing() throws {
        let extra = """
        ,"fork":true,
         "parent":{"full_name":"upstream/demo","default_branch":"main",
                   "html_url":"https://github.com/upstream/demo",
                   "owner":{"login":"upstream"}},
         "source":{"full_name":"root/demo","default_branch":"main",
                   "owner":{"login":"root"}}
        """
        let repo = try decodeRepo(repoJSON(fullName: "alice/demo",
                                           owner: "alice", extra: extra))
        XCTAssertEqual(repo.parent?.fullName, "upstream/demo")
        XCTAssertEqual(repo.parent?.ownerLogin, "upstream")
        XCTAssertEqual(repo.source?.fullName, "root/demo")
        let plain = try decodeRepo(repoJSON(fullName: "alice/demo",
                                            owner: "alice"))
        XCTAssertNil(plain.parent)
        XCTAssertNil(plain.source)
    }

    func testForkSyncStateAndCanSync() {
        XCTAssertEqual(ForkSyncLogic.state(aheadBy: 0, behindBy: 0),
                       .upToDate)
        XCTAssertEqual(ForkSyncLogic.state(aheadBy: 0, behindBy: 3),
                       .behind(3))
        XCTAssertEqual(ForkSyncLogic.state(aheadBy: 2, behindBy: 0),
                       .aheadOnly(2))
        XCTAssertEqual(ForkSyncLogic.state(aheadBy: 2, behindBy: 3),
                       .diverged(ahead: 2, behind: 3))
        XCTAssertFalse(ForkSyncLogic.canSync(aheadBy: 0, behindBy: 0))
        XCTAssertFalse(ForkSyncLogic.canSync(aheadBy: 2, behindBy: 0))
        XCTAssertTrue(ForkSyncLogic.canSync(aheadBy: 0, behindBy: 1))
        XCTAssertTrue(ForkSyncLogic.canSync(aheadBy: 2, behindBy: 1))
        XCTAssertEqual(ForkSyncLogic.upstreamRef(parentOwner: "upstream",
                                                 branch: "feature/x"),
                       "upstream:feature/x")
    }

    func testMergeUpstreamResultDecoding() throws {
        let json = Data("""
        {"message":"Successfully fetched and fast-forwarded from upstream.",
         "merge_type":"fast-forward","base_branch":"main"}
        """.utf8)
        let result = try JSONDecoder().decode(
            MergeUpstreamResult.self, from: json)
        XCTAssertEqual(result.mergeType, "fast-forward")
        XCTAssertEqual(result.baseBranch, "main")
        XCTAssertNotNil(ForkSyncLogic.mergeTypeTextKey("fast-forward"))
        XCTAssertNotNil(ForkSyncLogic.mergeTypeTextKey("merge"))
        XCTAssertNotNil(ForkSyncLogic.mergeTypeTextKey("none"))
        XCTAssertNil(ForkSyncLogic.mergeTypeTextKey("something-new"))
        XCTAssertNil(ForkSyncLogic.mergeTypeTextKey(nil))
        XCTAssertTrue(ForkSyncLogic.isConflict(statusCode: 409))
        XCTAssertFalse(ForkSyncLogic.isConflict(statusCode: 422))
        XCTAssertFalse(ForkSyncLogic.isConflict(statusCode: nil))
    }
}
