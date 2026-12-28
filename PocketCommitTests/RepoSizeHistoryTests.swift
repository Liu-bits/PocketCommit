import XCTest
@testable import PocketCommit

final class RepoSizeHistoryTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    private func snapshot(
        repo: String = "owner/repo", branch: String = "main",
        sha: String = "abc", bytes: Int64 = 1_000, files: Int = 10,
        truncated: Bool = false, at offset: TimeInterval = 0)
        -> RepoSizeHistoryLogic.Snapshot {
        RepoSizeHistoryLogic.Snapshot(
            id: UUID(), repository: repo, branch: branch,
            headSHA: sha,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000 + offset),
            totalBytes: bytes, fileCount: files, directoryCount: 2,
            submoduleCount: 0, unknownSizeCount: 0, emptyFileCount: 0,
            largestPath: "a.bin", largestBytes: bytes,
            treeTruncated: truncated)
    }

    func testMakeSnapshotFromEntries() {
        let snap = RepoSizeHistoryLogic.makeSnapshot(
            repository: "owner/repo", branch: "main", headSHA: "abc",
            entries: [
                entry("src", nil, type: "tree"),
                entry("src/a.swift", 300),
                entry("b.bin", 700),
                entry("b.bin", 700), // 重复条目不虚高
                entry("sub", nil, type: "commit"),
                entry("sub", nil, type: "commit"),
            ],
            treeTruncated: true,
            now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(snap.totalBytes, 1_000)
        XCTAssertEqual(snap.fileCount, 2)
        XCTAssertEqual(snap.directoryCount, 1)
        XCTAssertEqual(snap.submoduleCount, 1)
        XCTAssertEqual(snap.largestPath, "b.bin")
        XCTAssertEqual(snap.largestBytes, 700)
        XCTAssertTrue(snap.treeTruncated)
    }

    func testAppendDedupSameStateAndBranchSeparation() {
        let first = snapshot(at: 0)
        var history = RepoSizeHistoryLogic.appending(first, to: [])
        // 同分支同 SHA 同合计重复分析不重复记，保留首次时间
        history = RepoSizeHistoryLogic.appending(
            snapshot(at: 3_600), to: history)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history[0].recordedAt, first.recordedAt)
        // 合计变了记新条，最新在前
        history = RepoSizeHistoryLogic.appending(
            snapshot(bytes: 1_500, at: 7_200), to: history)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history[0].totalBytes, 1_500)
        // 别的分支同状态照记，不与 main 混
        history = RepoSizeHistoryLogic.appending(
            snapshot(branch: "dev", at: 10_800), to: history)
        XCTAssertEqual(history.count, 3)
        XCTAssertEqual(
            RepoSizeHistoryLogic.snapshots(
                repository: "OWNER/REPO", branch: "main",
                in: history).count, 2)
        // 截断标记不同算不同状态
        history = RepoSizeHistoryLogic.appending(
            snapshot(bytes: 1_500, truncated: true, at: 14_400),
            to: history)
        XCTAssertEqual(
            RepoSizeHistoryLogic.snapshots(
                repository: "owner/repo", branch: "main",
                in: history).count, 3)
    }

    func testAppendCapsPerRepositoryAndTotal() {
        var history: [RepoSizeHistoryLogic.Snapshot] = []
        for index in 0..<40 {
            history = RepoSizeHistoryLogic.appending(
                snapshot(sha: "sha\(index)", bytes: Int64(index),
                         at: TimeInterval(index)),
                to: history)
        }
        XCTAssertEqual(history.count,
                       RepoSizeHistoryLogic.maxPerRepository)
        XCTAssertEqual(history.first?.totalBytes, 39)
        // 很多仓库时总量封顶
        var many: [RepoSizeHistoryLogic.Snapshot] = []
        for repoIndex in 0..<20 {
            for index in 0..<30 {
                many = RepoSizeHistoryLogic.appending(
                    snapshot(repo: "owner/repo\(repoIndex)",
                             sha: "s\(index)", bytes: Int64(index),
                             at: TimeInterval(repoIndex * 100 + index)),
                    to: many)
            }
        }
        XCTAssertEqual(many.count, RepoSizeHistoryLogic.maxTotal)
    }

    func testDeltaAndTrend() {
        let old = snapshot(bytes: 1_000, files: 10, at: 0)
        let mid = snapshot(sha: "def", bytes: 800, files: 9, at: 100)
        let new = snapshot(sha: "ghi", bytes: 1_200, files: 12, at: 200)
        let delta = RepoSizeHistoryLogic.delta(of: new, from: mid)
        XCTAssertEqual(delta.bytes, 400)
        XCTAssertEqual(delta.files, 3)
        XCTAssertEqual(delta.share ?? 0, 0.5, accuracy: 0.0001)
        // 上次合计为 0 时比例为 nil 不编造
        let zero = snapshot(bytes: 0, files: 0, at: 0)
        XCTAssertNil(RepoSizeHistoryLogic.delta(of: new, from: zero).share)
        let trend = RepoSizeHistoryLogic.trend(
            repository: "owner/repo", branch: "main",
            in: [mid, new, old])
        XCTAssertEqual(trend?.count, 3)
        XCTAssertEqual(trend?.netBytes, 200)
        XCTAssertEqual(trend?.minBytes, 800)
        XCTAssertEqual(trend?.maxBytes, 1_200)
        XCTAssertNil(RepoSizeHistoryLogic.trend(
            repository: "owner/repo", branch: "dev", in: [old]))
    }

    func testStoreRoundTripAndClear() {
        let suite = "repo-size-history-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        RepoSizeHistoryStore.record(snapshot(at: 0), defaults: defaults)
        RepoSizeHistoryStore.record(
            snapshot(repo: "owner/other", at: 100), defaults: defaults)
        XCTAssertEqual(
            RepoSizeHistoryStore.load(defaults: defaults).count, 2)
        let remaining = RepoSizeHistoryStore.clear(
            repository: "OWNER/REPO", defaults: defaults)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[0].repository, "owner/other")
        // 损坏数据读空不崩
        defaults.set(Data("not json".utf8),
                     forKey: "repo-size-history-v1")
        XCTAssertTrue(RepoSizeHistoryStore.load(defaults: defaults).isEmpty)
    }

    /// 二十二次审计回归：重复子模块条目、.tar.gz 点文件、
    /// dominant 并列定序、体积分析重复条目去重。
    func testAuditRegressions() {
        let entries = [
            entry("a.swift", 100),
            entry("sub", nil, type: "commit"),
            entry("sub", nil, type: "commit"),
        ]
        XCTAssertEqual(
            RepoDirectoryLogic.summarize(entries: entries)
                .submoduleCount, 1)
        XCTAssertEqual(
            RepoExtensionLogic.summarize(entries: entries)
                .submoduleCount, 1)
        XCTAssertEqual(
            RepoSizeLogic.analyze(entries: entries).submoduleCount, 1)
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(path: ".tar.gz").key,
            "tar.gz")
        // 文件数与体积都并列时 dominant 按扩展名定序
        let tied = RepoExtensionLogic.summarize(entries: [
            entry("a.zzz", 100), entry("b.aaa", 100),
        ])
        XCTAssertEqual(tied.dominantByFiles?.ext, "aaa")
    }
}
