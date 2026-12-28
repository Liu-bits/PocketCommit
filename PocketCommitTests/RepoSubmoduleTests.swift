import XCTest
@testable import PocketCommit

final class RepoSubmoduleTests: XCTestCase {

    private func entry(_ path: String, type: String = "blob",
                       mode: String? = "100644",
                       sha: String = "abcdef1234567890") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: sha,
                  size: nil, mode: mode)
    }

    func testSubmoduleListAndDepth() {
        let summary = RepoSubmoduleLogic.analyze(entries: [
            entry(".gitmodules"),
            entry("libs/foo", type: "commit", mode: "160000"),
            entry("a/b/bar", type: "commit", mode: "160000",
                  sha: "1234567abcdef"),
            entry("main.swift"),
        ])
        XCTAssertEqual(summary.submodules.count, 2)
        XCTAssertTrue(summary.hasGitmodules)
        XCTAssertFalse(summary.missingGitmodules)
        XCTAssertEqual(summary.maxDepth, 3)
        XCTAssertEqual(summary.submodules.first?.shortSHA, "1234567")
    }

    func testMissingAndStaleGitmodules() {
        let missing = RepoSubmoduleLogic.analyze(entries: [
            entry("sub", type: "commit", mode: "160000"),
        ])
        XCTAssertTrue(missing.missingGitmodules)
        let stale = RepoSubmoduleLogic.analyze(entries: [
            entry(".gitmodules"), entry("main.swift"),
        ])
        XCTAssertTrue(stale.staleGitmodules)
        XCTAssertTrue(stale.submodules.isEmpty)
    }

    func testStrayGitmodulesAndDuplicates() {
        let summary = RepoSubmoduleLogic.analyze(entries: [
            entry(".gitmodules"),
            entry("docs/.gitmodules"),
            entry("x", type: "commit", mode: "160000"),
            entry("y", type: "commit", mode: "160000"),
            entry("x", type: "commit", mode: "160000"),
        ])
        XCTAssertEqual(summary.submodules.count, 2)
        XCTAssertEqual(summary.strayGitmodules, ["docs/.gitmodules"])
        XCTAssertEqual(summary.duplicatePins.count, 1)
    }

    func testModeOnlyAndVendored() {
        let summary = RepoSubmoduleLogic.analyze(entries: [
            entry("vendor/dep", type: "tree", mode: "160000"),
        ])
        XCTAssertEqual(summary.submodules.count, 1)
        XCTAssertEqual(summary.vendoredCount, 1)
    }

    func testAuditRegressions() {
        // .gitmodules 是符号链接时 Git 不认，不能算有
        let symlinked = RepoSubmoduleLogic.analyze(entries: [
            entry(".gitmodules", mode: "120000"),
            entry("sub", type: "commit", mode: "160000"),
        ])
        XCTAssertTrue(symlinked.missingGitmodules)
        // SHA 大小写/空白不同仍是同一提交，重复钉住要报
        let pins = RepoSubmoduleLogic.analyze(entries: [
            entry("x", type: "commit", mode: "160000",
                  sha: "ABCDEF1234567890"),
            entry("y", type: "commit", mode: "160000",
                  sha: " abcdef1234567890 "),
        ])
        XCTAssertEqual(pins.duplicatePins.count, 1)
        XCTAssertEqual(pins.submodules.last?.sha,
                       "abcdef1234567890")
        // 路径尾斜杠与无斜杠是同一处，不重复计数
        let dup = RepoSubmoduleLogic.analyze(entries: [
            entry("libs/foo", type: "commit", mode: "160000"),
            entry("libs/foo/", type: "commit", mode: "160000"),
        ])
        XCTAssertEqual(dup.submodules.count, 1)
        XCTAssertEqual(dup.submodules.first?.depth, 2)
        // mode 带前导零也认子模块
        let leadingZero = RepoSubmoduleLogic.analyze(entries: [
            entry("sub", type: "tree", mode: "0160000"),
        ])
        XCTAssertEqual(leadingZero.submodules.count, 1)
    }

    func testScriptNameGuessAudit() {
        XCTAssertEqual(
            RepoModeFilesLogic.guess(path: "Makefile"), .script)
        XCTAssertEqual(
            RepoModeFilesLogic.guess(path: "tools/Justfile"), .script)
        XCTAssertEqual(
            RepoModeFilesLogic.guess(path: "bin/tool"), .binary)
    }
}
