import XCTest
@testable import PocketCommit

final class RepoTinyFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testEmptyClassification() {
        let summary = RepoTinyFilesLogic.analyze(entries: [
            entry("empty-dir/.gitkeep", 0),
            entry("pkg/__init__.py", 0),
            entry("pkg/py.typed", 0),
            entry("README.md", 0),
            entry("LICENSE", 0),
            entry("src/placeholder.swift", 0),
            entry("src/main.swift", 500),
        ])
        XCTAssertEqual(summary.emptyFiles, 6)
        XCTAssertEqual(summary.knownFiles, 7)
        let kinds = Dictionary(
            uniqueKeysWithValues: summary.groups.map { ($0.kind, $0.files) })
        XCTAssertEqual(kinds[.placeholder], 1)
        XCTAssertEqual(kinds[.packageMarker], 2)
        XCTAssertEqual(kinds[.emptyImportantDoc], 2)
        XCTAssertEqual(kinds[.other], 1)
        XCTAssertNil(kinds[.redundantPlaceholder])
        XCTAssertEqual(summary.adviceCodes, ["emptyImportantDocs"])
    }

    func testRedundantPlaceholderWhenSiblingsExist() {
        let summary = RepoTinyFilesLogic.analyze(entries: [
            entry("assets/.gitkeep", 0),
            entry("assets/logo.png", 2_000),
            entry("only/.keep", 0),
            // 子目录里的文件不算同目录兄弟
            entry("nested/.gitkeep", 0),
            entry("nested/sub/file.txt", 10),
        ])
        XCTAssertEqual(summary.redundantPlaceholders, 1)
        XCTAssertEqual(
            summary.groups.first { $0.kind == .placeholder }?.files, 2)
        XCTAssertTrue(
            summary.adviceCodes.contains("redundantPlaceholders"))
    }

    func testTinyFilesAndDuplicates() {
        let summary = RepoTinyFilesLogic.analyze(entries: [
            entry("a/.nvmrc", 8),
            entry("b/.nvmrc", 8),
            entry("c/.nvmrc", 8),
            entry("d/.nvmrc", 9),
            entry("version.txt", 64),
            entry("big.txt", 65),
            entry("zero.txt", 0),
        ])
        XCTAssertEqual(summary.tinyFiles, 5)
        XCTAssertEqual(summary.tinyBytes, 8 * 3 + 9 + 64)
        XCTAssertEqual(summary.tinyDuplicates.count, 1)
        XCTAssertEqual(summary.tinyDuplicates.first?.name, ".nvmrc")
        XCTAssertEqual(summary.tinyDuplicates.first?.paths.count, 3)
        XCTAssertTrue(summary.adviceCodes.contains("tinyDuplicates"))
    }

    func testManyEmptyAndBusiestDirectory() {
        var entries = (0..<25).map { entry("gen/f\($0).txt", 0) }
        entries.append(entry("src/main.swift", 100))
        entries.append(entry("README.md", 100))
        let summary = RepoTinyFilesLogic.analyze(entries: entries)
        XCTAssertEqual(summary.emptyFiles, 25)
        XCTAssertEqual(summary.busiestEmptyDirectory, "gen")
        XCTAssertEqual(summary.busiestEmptyCount, 25)
        XCTAssertTrue(summary.adviceCodes.contains("manyEmptyFiles"))
        XCTAssertEqual(
            summary.emptyShare ?? -1, 25.0 / 27.0, accuracy: 0.0001)
    }

    func testUnknownSubmoduleDuplicateNegativeVendored() {
        let summary = RepoTinyFilesLogic.analyze(entries: [
            entry("a.txt", 0),
            entry("a.txt", 0),
            entry("unknown.txt", nil),
            entry("sub", nil, type: "commit"),
            entry("neg.txt", -5),
            entry("node_modules/pkg/index.js", 0),
            entry("dir", nil, type: "tree"),
        ])
        XCTAssertEqual(summary.knownFiles, 3)
        XCTAssertEqual(summary.emptyFiles, 3)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        XCTAssertEqual(summary.submoduleCount, 1)
        XCTAssertEqual(summary.vendoredEmptyFiles, 1)
    }

    func testEmptyInputNoFabrication() {
        let summary = RepoTinyFilesLogic.analyze(entries: [])
        XCTAssertEqual(summary.knownFiles, 0)
        XCTAssertNil(summary.emptyShare)
        XCTAssertNil(summary.busiestEmptyDirectory)
        XCTAssertTrue(summary.groups.isEmpty)
        XCTAssertTrue(summary.adviceCodes.isEmpty)
    }

    /// 二十三次审计回归：快照判重补字段、追加按时间排序
    func testHistoryAuditRegressions() {
        func snapshot(
            at seconds: TimeInterval, unknown: Int = 0,
            total: Int64 = 100) -> RepoSizeHistoryLogic.Snapshot {
            RepoSizeHistoryLogic.Snapshot(
                id: UUID(), repository: "o/r", branch: "main",
                headSHA: "", recordedAt: Date(
                    timeIntervalSince1970: seconds),
                totalBytes: total, fileCount: 2, directoryCount: 1,
                submoduleCount: 0, unknownSizeCount: unknown,
                emptyFileCount: 0, largestPath: "a",
                largestBytes: total, treeTruncated: false)
        }
        // 同合计同文件数但未知大小数不同，不是同一次状态
        XCTAssertFalse(RepoSizeHistoryLogic.isSameState(
            snapshot(at: 10), snapshot(at: 20, unknown: 1)))
        XCTAssertTrue(RepoSizeHistoryLogic.isSameState(
            snapshot(at: 10), snapshot(at: 20)))
        // 新快照时间更早（时钟回拨）不能排到最前顶掉更新的
        let newer = snapshot(at: 100, total: 200)
        let older = snapshot(at: 50, total: 150)
        let merged = RepoSizeHistoryLogic.appending(
            older, to: [newer])
        XCTAssertEqual(merged.map(\.totalBytes), [200, 150])
    }
}
