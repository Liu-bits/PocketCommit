import XCTest
@testable import PocketCommit

final class RepoSizeAuditTests: XCTestCase {

    private func entry(_ path: String, _ size: Int?, dir: Bool = false) -> TreeEntry {
        TreeEntry(path: path, type: dir ? "tree" : "blob", sha: "s", size: size)
    }

    func testAnalyzeTotalsGroupsAndUnknown() {
        let a = RepoSizeLogic.analyze(entries: [
            entry("src", nil, dir: true),
            entry("src/main.swift", 1000),
            entry("src/util.swift", 500),
            entry("README.md", 200),
            entry("assets/logo.png", 3000),
            entry("empty.txt", 0),
            entry("mystery", nil),
        ])
        XCTAssertEqual(a.fileCount, 6)
        XCTAssertEqual(a.directoryCount, 1)
        XCTAssertEqual(a.unknownSizeCount, 1)
        XCTAssertEqual(a.emptyFileCount, 1)
        XCTAssertEqual(a.totalBytes, 4700)
        XCTAssertEqual(a.largestFiles.first?.path, "assets/logo.png")
        XCTAssertEqual(a.topDirectories.first?.key, "assets")
        XCTAssertEqual(a.topDirectories.last?.key, "")
        XCTAssertEqual(a.extensions.first?.key, "png")
        XCTAssertEqual(a.binaryBytes, 3000)
        XCTAssertEqual(a.medianBytes, 500)
        XCTAssertEqual(a.top10Share, 1)
    }

    func testBucketsVendoredAndShare() {
        let a = RepoSizeLogic.analyze(entries: [
            entry("node_modules/x/index.js", 2_000_000),
            entry("a.swift", 100),
            entry("b.swift", 50_000),
        ])
        XCTAssertEqual(a.vendoredBytes, 2_000_000)
        XCTAssertEqual(a.buckets[0].files, 1)
        XCTAssertEqual(a.buckets[2].files, 1)
        XCTAssertEqual(a.buckets[4].files, 1)
        XCTAssertEqual(RepoSizeLogic.share(part: 1, total: 4), 0.25)
        XCTAssertEqual(RepoSizeLogic.share(part: 5, total: 0), 0)
        XCTAssertEqual(RepoSizeLogic.share(part: -1, total: 4), 0)
    }

    func testEmptyAndNegativeSize() {
        let empty = RepoSizeLogic.analyze(entries: [])
        XCTAssertEqual(empty.totalBytes, 0)
        XCTAssertEqual(empty.top10Share, 0)
        let negative = RepoSizeLogic.analyze(entries: [entry("a.txt", -5)])
        XCTAssertEqual(negative.totalBytes, 0)
        XCTAssertEqual(negative.emptyFileCount, 1)
    }

    func testCRLFBlankAndCommentLines() {
        let stats = RepoCodeScanLogic.stats(
            path: "a.swift", text: "let a = 1\r\n\r\n// note\r\n")
        XCTAssertEqual(stats.totalLines, 3)
        XCTAssertEqual(stats.blankLines, 1)
        XCTAssertEqual(stats.commentLines, 1)
        XCTAssertEqual(stats.codeLines, 1)
        let hits = RepoCodeScanLogic.markerHits(
            path: "a.swift", text: "// TODO: fix\r\n")
        XCTAssertEqual(hits.first?.text, "// TODO: fix")
    }

    func testPointerDerefNotComment() {
        let stats = RepoCodeScanLogic.stats(
            path: "a.c", text: "*ptr = 1;\n * block\n*/\n")
        XCTAssertEqual(stats.commentLines, 2)
        XCTAssertEqual(stats.codeLines, 1)
    }
}
