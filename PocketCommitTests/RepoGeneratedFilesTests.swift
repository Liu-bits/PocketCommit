import XCTest
@testable import PocketCommit

final class RepoGeneratedFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testCategoryRules() {
        typealias C = RepoGeneratedFilesLogic.Category
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: "a/.DS_Store"),
            C.systemJunk)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: "Thumbs.db"),
            C.systemJunk)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: "x/._Icon"),
            C.systemJunk)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(
                path: "pkg/__pycache__/m.cpython-312.pyc"),
            C.pythonCache)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: "m.pyc"),
            C.pythonCache)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: ".coverage"),
            C.coverage)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: "htmlcov/index.html"),
            C.coverage)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(
                path: ".build/debug/App.o"),
            C.buildOutput)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: "Main.class"),
            C.buildOutput)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: ".vs/state.suo"),
            C.editorState)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: "notes.txt~"),
            C.tempBackup)
        XCTAssertEqual(
            RepoGeneratedFilesLogic.category(path: "debug.log"),
            C.tempBackup)
        // 正常文件不误报：源码、文档、图片、.gitignore
        XCTAssertNil(
            RepoGeneratedFilesLogic.category(path: "src/App.swift"))
        XCTAssertNil(
            RepoGeneratedFilesLogic.category(path: "README.md"))
        XCTAssertNil(
            RepoGeneratedFilesLogic.category(path: ".gitignore"))
        // 名字里含 log/pyc 字样但不是后缀不算
        XCTAssertNil(
            RepoGeneratedFilesLogic.category(path: "src/logger.swift"))
        XCTAssertNil(
            RepoGeneratedFilesLogic.category(path: "docs/pyc-guide.md"))
    }

    func testSummaryCountsAndShare() {
        let summary = RepoGeneratedFilesLogic.summarize(entries: [
            entry("src/App.swift", 1000),
            entry(".DS_Store", 100),
            entry("a/.DS_Store", 300),
            entry("pkg/__pycache__/m.pyc", 200),
            entry("debug.log", nil),
            entry("src/App.swift", 1000), // 同路径去重
            entry("sub", nil, type: "commit"),
            entry("src", nil, type: "tree"),
        ])
        XCTAssertEqual(summary.fileCount, 5)
        XCTAssertEqual(summary.generatedCount, 4)
        XCTAssertEqual(summary.generatedBytes, 600)
        XCTAssertEqual(summary.totalBytes, 1600)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        XCTAssertEqual(summary.submoduleCount, 1)
        XCTAssertFalse(summary.clean)
        XCTAssertEqual(summary.generatedShare ?? -1, 0.375,
                       accuracy: 0.0001)
        // 系统垃圾体积最大排第一，路径按大小降序
        XCTAssertEqual(summary.groups.first?.category, .systemJunk)
        XCTAssertEqual(summary.groups.first?.paths,
                       ["a/.DS_Store", ".DS_Store"])
        XCTAssertEqual(summary.groups.first?.largestPath, "a/.DS_Store")
    }

    func testCleanAndEmpty() {
        let clean = RepoGeneratedFilesLogic.summarize(entries: [
            entry("src/App.swift", 10),
        ])
        XCTAssertTrue(clean.clean)
        XCTAssertTrue(clean.groups.isEmpty)
        XCTAssertEqual(clean.generatedShare, 0)

        let empty = RepoGeneratedFilesLogic.summarize(entries: [])
        XCTAssertTrue(empty.clean)
        XCTAssertEqual(empty.fileCount, 0)
        XCTAssertNil(empty.generatedShare)
    }

    func testVendoredMarkedNotExcluded() {
        let summary = RepoGeneratedFilesLogic.summarize(entries: [
            entry("node_modules/pkg/.DS_Store", 50),
            entry(".DS_Store", 50),
        ])
        XCTAssertEqual(summary.generatedCount, 2)
        XCTAssertEqual(summary.vendoredFiles, 1)
        XCTAssertEqual(summary.vendoredBytes, 50)
        XCTAssertEqual(summary.groups.first?.vendoredFiles, 1)
    }
}
