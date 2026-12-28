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

    func testScriptNameGuessAudit() {
        XCTAssertEqual(
            RepoModeFilesLogic.guess(path: "Makefile"), .script)
        XCTAssertEqual(
            RepoModeFilesLogic.guess(path: "tools/Justfile"), .script)
        XCTAssertEqual(
            RepoModeFilesLogic.guess(path: "bin/tool"), .binary)
    }
}
