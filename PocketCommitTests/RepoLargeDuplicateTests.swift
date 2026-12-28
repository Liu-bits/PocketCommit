import XCTest
@testable import PocketCommit

final class RepoLargeDuplicateTests: XCTestCase {

    private func entry(_ path: String, _ size: Int?, sha: String,
                       dir: Bool = false) -> TreeEntry {
        TreeEntry(path: path, type: dir ? "tree" : "blob", sha: sha, size: size)
    }

    func testLargeFilesThresholdStrictAndSorted() {
        let mb = 1_024 * 1_024
        let s = RepoLargeDuplicateLogic.largeFiles(entries: [
            entry("exact.bin", mb, sha: "a"),
            entry("big.bin", 5 * mb, sha: "b"),
            entry("bigger.bin", 9 * mb, sha: "c"),
            entry("small.txt", 10, sha: "d"),
            entry("mystery", nil, sha: "e"),
            entry("dir", nil, sha: "f", dir: true),
        ], threshold: Int64(mb))
        // 等于阈值不算、大小缺失不冒充、目录不算
        XCTAssertEqual(s.files.map(\.path), ["bigger.bin", "big.bin"])
        XCTAssertEqual(s.totalBytes, Int64(14 * mb))
        XCTAssertEqual(s.overWarningCount, 0)
        XCTAssertEqual(s.overLimitCount, 0)
    }

    func testLargeFilesGitHubWarningAndLimit() {
        let mb = 1_024 * 1_024
        let s = RepoLargeDuplicateLogic.largeFiles(entries: [
            entry("warn.bin", 51 * mb, sha: "a"),
            entry("limit.bin", 101 * mb, sha: "b"),
            entry("edge.bin", 50 * mb, sha: "c"),
        ], threshold: 0)
        XCTAssertEqual(s.files.count, 3)
        // 超 100 MB 的同时也超 50 MB，两个计数都算
        XCTAssertEqual(s.overWarningCount, 2)
        XCTAssertEqual(s.overLimitCount, 1)
        XCTAssertTrue(s.files[0].overGitHubLimit)
        XCTAssertFalse(s.files[2].overGitHubWarning)
    }

    func testDuplicatesBySHAAndWasted() {
        let s = RepoLargeDuplicateLogic.duplicates(entries: [
            entry("a/logo.png", 3000, sha: "same"),
            entry("b/logo.png", 3000, sha: "same"),
            entry("c/logo.png", 3000, sha: "same"),
            entry("unique.txt", 3000, sha: "other"),
            entry("pair1.dat", 100, sha: "pair"),
            entry("pair2.dat", 100, sha: "pair"),
        ])
        XCTAssertEqual(s.groups.count, 2)
        // 按可省体积排序：3 份省 6000 在前
        XCTAssertEqual(s.groups[0].paths, ["a/logo.png", "b/logo.png", "c/logo.png"])
        XCTAssertEqual(s.groups[0].wastedBytes, 6000)
        XCTAssertEqual(s.groups[1].wastedBytes, 100)
        XCTAssertEqual(s.duplicateFileCount, 5)
        XCTAssertEqual(s.wastedBytes, 6100)
    }

    func testDuplicatesEmptyUnknownAndSamePath() {
        let s = RepoLargeDuplicateLogic.duplicates(entries: [
            entry("empty1.txt", 0, sha: "empty"),
            entry("empty2.txt", 0, sha: "empty"),
            entry("mystery", nil, sha: "x"),
            entry("dup.txt", 10, sha: "d"),
            entry("dup.txt", 10, sha: "d"),
            entry("nosha.txt", 10, sha: ""),
            entry("dir", nil, sha: "d", dir: true),
        ])
        // 空文件不进组、同路径重复条目不自成一组、空 SHA 不判定
        XCTAssertTrue(s.groups.isEmpty)
        XCTAssertEqual(s.emptyFileCount, 2)
        XCTAssertEqual(s.unknownSizeCount, 1)
        XCTAssertEqual(s.wastedBytes, 0)
    }

    func testDuplicatesNegativeSizeClamped() {
        let s = RepoLargeDuplicateLogic.duplicates(entries: [
            entry("a.bin", -5, sha: "n"),
            entry("b.bin", -5, sha: "n"),
        ])
        // 负大小钳到 0 后按空文件处理，不算出负的可省体积
        XCTAssertTrue(s.groups.isEmpty)
        XCTAssertEqual(s.emptyFileCount, 2)
    }
}
