import XCTest
@testable import PocketCommit

final class RepoPathTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testDepthHiddenSpaceAndNonASCII() {
        let s = RepoPathLogic.summarize(entries: [
            entry("README.md"),
            entry("a/b/c/deep.swift"),
            entry(".github/workflows/ci.yml"),
            entry("docs/my file.md"),
            entry("文档/说明.md"),
            entry("src", type: "tree"),
            entry("vendor/lib", type: "commit"),
        ])
        XCTAssertEqual(s.fileCount, 5)
        XCTAssertEqual(s.maxDepth, 3)
        XCTAssertEqual(s.deepestFiles.first?.path, "a/b/c/deep.swift")
        XCTAssertEqual(s.deepestFiles.first?.depth, 3)
        XCTAssertEqual(s.hiddenCount, 1)
        XCTAssertEqual(s.spaceCount, 1)
        XCTAssertEqual(s.nonASCIICount, 1)
        XCTAssertEqual(s.problemCount, 0)
    }

    func testCaseCollisions() {
        let s = RepoPathLogic.summarize(entries: [
            entry("Src/Main.swift"),
            entry("src/main.swift"),
            entry("src/Other.swift"),
            entry("README.md"),
            entry("readme.md"),
            entry("unique.txt"),
        ])
        XCTAssertEqual(s.caseCollisionGroups.count, 2)
        XCTAssertEqual(s.caseCollisionFileCount, 4)
        XCTAssertEqual(s.caseCollisionGroups.first,
                       ["README.md", "readme.md"])
        XCTAssertEqual(s.problemCount, 4)
    }

    func testWindowsReservedNames() {
        XCTAssertTrue(RepoPathLogic.isReservedComponent("CON"))
        XCTAssertTrue(RepoPathLogic.isReservedComponent("con.txt"))
        XCTAssertTrue(RepoPathLogic.isReservedComponent("aux.tar.gz"))
        XCTAssertTrue(RepoPathLogic.isReservedComponent("COM1"))
        XCTAssertTrue(RepoPathLogic.isReservedComponent("lpt9.log"))
        XCTAssertFalse(RepoPathLogic.isReservedComponent("console.txt"))
        XCTAssertFalse(RepoPathLogic.isReservedComponent("COM10"))
        XCTAssertFalse(RepoPathLogic.isReservedComponent("contact.md"))
        let s = RepoPathLogic.summarize(entries: [
            entry("docs/nul.md"),
            entry("ok.txt"),
        ])
        XCTAssertEqual(s.reservedNameFiles, ["docs/nul.md"])
    }

    func testTrailingDotOrSpaceAndVeryLong() {
        XCTAssertTrue(RepoPathLogic.hasTrailingDotOrSpace("a/name."))
        XCTAssertTrue(RepoPathLogic.hasTrailingDotOrSpace("a /b.txt"))
        XCTAssertFalse(RepoPathLogic.hasTrailingDotOrSpace("a/b.txt"))
        XCTAssertFalse(RepoPathLogic.hasTrailingDotOrSpace(".hidden/file"))
        let longComponent = String(repeating: "x", count: 101) + ".txt"
        let s = RepoPathLogic.summarize(entries: [
            entry("dir/\(longComponent)"),
            entry("short.txt"),
        ])
        XCTAssertEqual(s.veryLongPaths, ["dir/\(longComponent)"])
        XCTAssertEqual(s.longestPaths.first?.path, "dir/\(longComponent)")
    }

    func testEmptyAndNegativeSize() {
        let empty = RepoPathLogic.summarize(entries: [])
        XCTAssertEqual(empty.fileCount, 0)
        XCTAssertEqual(empty.maxDepth, 0)
        XCTAssertTrue(empty.deepestFiles.isEmpty)
        let s = RepoPathLogic.summarize(entries: [entry("a.txt", -5)])
        XCTAssertEqual(s.deepestFiles.first?.bytes, 0)
    }
}
