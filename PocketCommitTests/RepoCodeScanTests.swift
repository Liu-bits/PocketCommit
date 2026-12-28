import XCTest
@testable import PocketCommit

final class RepoCodeScanTests: XCTestCase {

    private func entry(_ path: String, size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "abc", size: size)
    }

    func testSelectionSkipsAndCaps() {
        let entries = [
            entry("Sources/App.swift"),
            entry("big.swift", size: RepoCodeScanLogic.maxFileBytes + 1),
            entry("logo.png"),
            entry("node_modules/lib/index.js"),
            entry("package-lock.json"),
            entry("app.min.js"),
            entry("Sources", type: "tree"),
        ]
        let selection = RepoCodeScanLogic.select(from: entries)
        XCTAssertEqual(selection.candidates.map(\.path), ["Sources/App.swift"])
        XCTAssertEqual(selection.skipped[.tooLarge], 1)
        XCTAssertEqual(selection.skipped[.binary], 1)
        XCTAssertEqual(selection.skipped[.vendored], 1)
        XCTAssertEqual(selection.skipped[.lockFile], 1)
        XCTAssertEqual(selection.skipped[.minified], 1)
        XCTAssertEqual(selection.totalBlobs, 6)

        let many = (0..<(RepoCodeScanLogic.maxFiles + 5)).map {
            entry(String(format: "f%04d.swift", $0))
        }
        let capped = RepoCodeScanLogic.select(from: many)
        XCTAssertEqual(capped.candidates.count, RepoCodeScanLogic.maxFiles)
        XCTAssertEqual(capped.overLimit, 5)
    }

    func testLineStatsSwiftAndPython() {
        let swift = """
        // 头注释
        import Foundation

        let a = 1 // 行尾注释算代码
           /* 块注释行 */
        """
        let stats = RepoCodeScanLogic.stats(path: "A.swift", text: swift)
        XCTAssertEqual(stats.totalLines, 5)
        XCTAssertEqual(stats.blankLines, 1)
        XCTAssertEqual(stats.commentLines, 2)
        XCTAssertEqual(stats.codeLines, 2)

        let python = "# 注释\nx = 1\n\n# TODO: later\n"
        let py = RepoCodeScanLogic.stats(path: "a.py", text: python)
        XCTAssertEqual(py.totalLines, 4) // 末尾换行不额外算一行
        XCTAssertEqual(py.commentLines, 2)
        XCTAssertEqual(py.codeLines, 1)

        XCTAssertEqual(RepoCodeScanLogic.stats(path: "e.swift", text: "").totalLines, 0)
    }

    func testLanguageTotalsAndLargest() {
        let files = [
            RepoCodeScanLogic.stats(path: "a.swift", text: "let a = 1\nlet b = 2"),
            RepoCodeScanLogic.stats(path: "b.swift", text: "// c\nlet c = 3"),
            RepoCodeScanLogic.stats(path: "c.py", text: "x = 1"),
        ]
        let totals = RepoCodeScanLogic.languageTotals(files)
        XCTAssertEqual(totals.first?.language, "swift")
        XCTAssertEqual(totals.first?.files, 2)
        XCTAssertEqual(totals.first?.codeLines, 3)
        XCTAssertEqual(totals.first?.commentLines, 1)
        XCTAssertEqual(RepoCodeScanLogic.largestFiles(files, limit: 1).first?.path, "a.swift")
    }

    func testMarkerHitsWordBoundaries() {
        let text = """
        // TODO: 修这里
        let todolist = 1
        // myTODO 不算
        // FIXME 紧急 TODO 同行也有
        let s = "XXX"
        // todo 小写不算
        """
        let hits = RepoCodeScanLogic.markerHits(path: "A.swift", text: text)
        XCTAssertEqual(hits.map { "\($0.marker.rawValue)@\($0.line)" },
                       ["TODO@1", "FIXME@4", "TODO@4", "XXX@5"])
        let counts = RepoCodeScanLogic.markerCounts(hits)
        XCTAssertEqual(counts[.todo], 2)
        XCTAssertEqual(counts[.fixme], 1)
        XCTAssertNil(counts[.hack])
    }

    func testFilteredHits() {
        let hits = RepoCodeScanLogic.markerHits(
            path: "Sources/A.swift", text: "// TODO: 登录\n// FIXME: 崩溃")
        XCTAssertEqual(RepoCodeScanLogic.filteredHits(hits, marker: .fixme, query: "").count, 1)
        XCTAssertEqual(RepoCodeScanLogic.filteredHits(hits, marker: nil, query: "登录").count, 1)
        XCTAssertEqual(RepoCodeScanLogic.filteredHits(hits, marker: nil, query: "sources").count, 2)
        XCTAssertEqual(RepoCodeScanLogic.filteredHits(hits, marker: .todo, query: "崩溃").count, 0)
    }
}
