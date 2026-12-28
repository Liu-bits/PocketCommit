import XCTest
@testable import PocketCommit

final class RepoModeFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob",
                       mode: String? = "100644") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)",
                  size: size, mode: mode)
    }

    func testModeClassification() {
        let summary = RepoModeFilesLogic.analyze(entries: [
            entry("run.sh", 200, mode: "100755"),
            entry("link", 12, mode: "120000"),
            entry("main.swift", 500),
            entry("old.txt", 10, mode: "100664"),
            entry("src", nil, type: "tree", mode: "040000"),
            entry("sub", nil, type: "commit", mode: "160000"),
        ])
        XCTAssertEqual(summary.totalFiles, 4)
        XCTAssertEqual(summary.executables.map(\.path), ["run.sh"])
        XCTAssertEqual(summary.symlinks.map(\.path), ["link"])
        XCTAssertEqual(summary.regularCount, 2)
        XCTAssertEqual(summary.directoryCount, 1)
        XCTAssertEqual(summary.submoduleCount, 1)
        XCTAssertEqual(summary.missingModeCount, 0)
        XCTAssertEqual(summary.unknownModeCount, 0)
    }

    func testMissingAndUnknownModeNotGuessed() {
        let summary = RepoModeFilesLogic.analyze(entries: [
            entry("a.sh", 10, mode: nil),
            entry("b", 10, mode: ""),
            entry("c", 10, mode: "100700"),
            entry("d", 10, mode: "999999"),
            entry("e", 10, mode: "999999"),
        ])
        XCTAssertEqual(summary.missingModeCount, 2)
        XCTAssertEqual(summary.unknownModeCount, 3)
        XCTAssertEqual(summary.unknownModes, ["100700", "999999"])
        XCTAssertTrue(summary.executables.isEmpty)
        XCTAssertTrue(summary.symlinks.isEmpty)
        XCTAssertEqual(summary.regularCount, 0)
    }

    func testScriptBinaryGuessByNameOnly() {
        let summary = RepoModeFilesLogic.analyze(entries: [
            entry("a.sh", 10, mode: "100755"),
            entry("b.py", 10, mode: "100755"),
            entry("tool", 10, mode: "100755"),
            entry("c.exe", 10, mode: "100755"),
            entry("d.bin", 10, mode: "100755"),
            entry("e.dat", 10, mode: "100755"),
        ])
        XCTAssertEqual(summary.scriptCount, 2)
        XCTAssertEqual(summary.binaryCount, 3)
        XCTAssertEqual(summary.otherExecCount, 1)
    }

    func testDedupeAndVendored() {
        let summary = RepoModeFilesLogic.analyze(entries: [
            entry("node_modules/.bin/cli", 10, mode: "100755"),
            entry("node_modules/.bin/cli", 999, mode: "100755"),
            entry("vendor/link", 5, mode: "120000"),
            entry("scripts/run.rb", 10, mode: "100755"),
        ])
        XCTAssertEqual(summary.executables.count, 2)
        XCTAssertEqual(summary.executableBytes, 20)
        XCTAssertEqual(summary.vendoredExecutables, 1)
        XCTAssertEqual(summary.vendoredSymlinks, 1)
    }

    func testUnknownAndNegativeSizes() {
        let summary = RepoModeFilesLogic.analyze(entries: [
            entry("big", 300, mode: "100755"),
            entry("unknown.sh", nil, mode: "100755"),
            entry("neg.sh", -50, mode: "100755"),
            entry("link", nil, mode: "120000"),
        ])
        XCTAssertEqual(summary.executableBytes, 300)
        XCTAssertEqual(summary.executableUnknownSize, 1)
        XCTAssertEqual(summary.symlinkBytes, 0)
        XCTAssertEqual(summary.symlinkUnknownSize, 1)
        // 大小未知排最后，负数钳 0
        XCTAssertEqual(summary.executables.map(\.path),
                       ["big", "neg.sh", "unknown.sh"])
        XCTAssertEqual(summary.executables[1].bytes, 0)
    }

    func testSymlinkBytesAreTargetPathLength() {
        let summary = RepoModeFilesLogic.analyze(entries: [
            entry("latest", 13, mode: "120000"),
            entry("docs-link", 7, mode: "120000"),
            entry("real.md", 10_000),
        ])
        XCTAssertEqual(summary.symlinks.count, 2)
        XCTAssertEqual(summary.symlinkBytes, 20)
        XCTAssertNil(summary.symlinks[0].guess)
    }

    func testTreeEntryDecodesModeAndOldJSONWithoutMode() throws {
        let withMode = Data("""
        {"path":"run.sh","type":"blob","sha":"abc","size":10,\
        "mode":"100755"}
        """.utf8)
        let decoded = try JSONDecoder().decode(
            TreeEntry.self, from: withMode)
        XCTAssertEqual(decoded.mode, "100755")
        let withoutMode = Data("""
        {"path":"a.txt","type":"blob","sha":"abc","size":10}
        """.utf8)
        let old = try JSONDecoder().decode(
            TreeEntry.self, from: withoutMode)
        XCTAssertNil(old.mode)
        // 旧构造点不传 mode 仍可构造
        let built = TreeEntry(path: "x", type: "blob",
                              sha: "s", size: nil)
        XCTAssertNil(built.mode)
        // 回归：mode 必须是 var 带默认值，let 带默认值不进
        // 成员初始化器，传 mode: 会编译失败（切片77）
        let withModeBuilt = TreeEntry(
            path: "y.sh", type: "blob", sha: "s", size: 1,
            mode: "100755")
        XCTAssertEqual(withModeBuilt.mode, "100755")
    }
}
