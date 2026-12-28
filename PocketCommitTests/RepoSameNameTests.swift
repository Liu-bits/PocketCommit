import XCTest
@testable import PocketCommit

final class RepoSameNameTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob",
                       mode: String? = "100644") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)",
                  size: size, mode: mode)
    }

    func testExactGroupsOnlyRepeatedNames() {
        let summary = RepoSameNameLogic.analyze(entries: [
            entry("a/util.swift", 300),
            entry("b/util.swift", 100),
            entry("c/util.swift", 200),
            entry("a/only.swift", 999),
            entry("README.md", 50),
            entry("docs/README.md", 60),
        ])
        XCTAssertEqual(summary.totalFiles, 6)
        XCTAssertEqual(summary.groups.map(\.name),
                       ["util.swift", "README.md"])
        XCTAssertEqual(summary.groupedFileCount, 5)
        let util = summary.groups[0]
        XCTAssertEqual(util.count, 3)
        XCTAssertEqual(util.totalBytes, 600)
        XCTAssertEqual(util.directoryCount, 3)
        XCTAssertEqual(util.largestPath, "a/util.swift")
        XCTAssertEqual(util.files.map(\.path),
                       ["a/util.swift", "c/util.swift",
                        "b/util.swift"])
        XCTAssertTrue(summary.caseConflicts.isEmpty)
        XCTAssertFalse(util.hasCaseVariant)
    }

    func testCaseFoldedConflictSeparateFromExact() {
        let summary = RepoSameNameLogic.analyze(entries: [
            entry("Readme.md", 10),
            entry("docs/README.md", 20),
            entry("docs/readme.md", 30),
            entry("src/main.swift", 10),
            entry("lib/main.swift", 10),
        ])
        // 三种拼写各一份：敏感口径无组，折叠口径一组冲突
        XCTAssertEqual(summary.groups.map(\.name), ["main.swift"])
        XCTAssertEqual(summary.caseConflicts.count, 1)
        let conflict = summary.caseConflicts[0]
        XCTAssertEqual(conflict.name, "readme.md")
        XCTAssertEqual(conflict.variantNames,
                       ["README.md", "Readme.md", "readme.md"])
        XCTAssertEqual(conflict.count, 3)
        XCTAssertEqual(summary.conflictFileCount, 3)
        XCTAssertTrue(conflict.hasCaseVariant)
    }

    func testExactGroupMarkedWhenVariantExists() {
        let summary = RepoSameNameLogic.analyze(entries: [
            entry("a/Config.json", 10),
            entry("b/Config.json", 10),
            entry("c/config.json", 10),
        ])
        XCTAssertEqual(summary.groups.map(\.name), ["Config.json"])
        XCTAssertTrue(summary.groups[0].hasCaseVariant)
        XCTAssertEqual(summary.caseConflicts.count, 1)
        XCTAssertEqual(summary.caseConflicts[0].count, 3)
    }

    func testDedupeBlobOnlyAndVendored() {
        let summary = RepoSameNameLogic.analyze(entries: [
            entry("node_modules/x/index.js", 10),
            entry("node_modules/x/index.js", 999),
            entry("src/index.js", 20),
            entry("vendor/index.js", 30),
            entry("src", nil, type: "tree", mode: "040000"),
            entry("sub/index.js", nil, type: "commit",
                  mode: "160000"),
            entry("weird/index.js", 40, type: "tree"),
        ])
        XCTAssertEqual(summary.groups.count, 1)
        let group = summary.groups[0]
        XCTAssertEqual(group.count, 3)
        XCTAssertEqual(group.totalBytes, 60)
        XCTAssertEqual(group.vendoredCount, 2)
        XCTAssertEqual(summary.vendoredInGroups, 2)
        XCTAssertEqual(summary.submoduleCount, 1)
        XCTAssertEqual(summary.directoryCount, 2)
    }

    func testUnknownAndNegativeSizes() {
        let summary = RepoSameNameLogic.analyze(entries: [
            entry("a/data.bin", nil),
            entry("b/data.bin", -50),
            entry("c/data.bin", 70),
            entry("a/mystery", nil),
            entry("b/mystery", nil),
        ])
        let data = summary.groups.first { $0.name == "data.bin" }
        XCTAssertEqual(data?.totalBytes, 70)
        XCTAssertEqual(data?.unknownSizeCount, 1)
        XCTAssertEqual(data?.largestPath, "c/data.bin")
        XCTAssertEqual(data?.files.map(\.path),
                       ["c/data.bin", "b/data.bin", "a/data.bin"])
        XCTAssertEqual(data?.files[1].bytes, 0)
        let mystery = summary.groups.first { $0.name == "mystery" }
        XCTAssertEqual(mystery?.unknownSizeCount, 2)
        XCTAssertNil(mystery?.largestPath)
    }

    func testCommonNamesMarkedNotExemptAndSorting() {
        let summary = RepoSameNameLogic.analyze(entries: [
            entry("pkg/__init__.py", 1),
            entry("pkg/sub/__init__.py", 1),
            entry("a/index.html", 5),
            entry("b/index.html", 5),
            entry("c/index.html", 5),
            entry("a/zzz.txt", 10_000),
            entry("b/zzz.txt", 10_000),
            entry("a/aaa.txt", 1),
            entry("b/aaa.txt", 1),
        ])
        // 份数优先，其次总大小
        XCTAssertEqual(summary.groups.map(\.name),
                       ["index.html", "zzz.txt", "__init__.py",
                        "aaa.txt"])
        XCTAssertEqual(summary.commonGroupCount, 2)
        XCTAssertTrue(summary.groups[0].isCommonName)
        XCTAssertTrue(summary.groups[2].isCommonName)
        XCTAssertFalse(summary.groups[1].isCommonName)
        XCTAssertTrue(RepoSameNameLogic.isCommonName("README.md"))
        XCTAssertTrue(RepoSameNameLogic.isCommonName("utils.ts"))
        XCTAssertFalse(RepoSameNameLogic.isCommonName("util.swift"))
    }

    func testRootDirectoryCountsAndEmptyInput() {
        let summary = RepoSameNameLogic.analyze(entries: [
            entry("notes.txt", 10),
            entry("docs/notes.txt", 10),
        ])
        XCTAssertEqual(summary.groups[0].directoryCount, 2)
        let empty = RepoSameNameLogic.analyze(entries: [])
        XCTAssertTrue(empty.groups.isEmpty)
        XCTAssertTrue(empty.caseConflicts.isEmpty)
        XCTAssertEqual(empty.totalFiles, 0)
    }
}
