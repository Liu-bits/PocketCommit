import XCTest
@testable import PocketCommit

final class RepoDependencyFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testClassifyCatalogAndSuffixAndRequirements() {
        XCTAssertEqual(RepoDependencyFilesLogic.classify(path: "package.json")?.ecosystem, "npm")
        XCTAssertEqual(RepoDependencyFilesLogic.classify(path: "ios/Podfile.lock")?.kind, .lock)
        XCTAssertEqual(RepoDependencyFilesLogic.classify(path: "Package.swift")?.ecosystem, "SwiftPM")
        XCTAssertEqual(RepoDependencyFilesLogic.classify(path: "requirements-dev.txt")?.ecosystem, "pip")
        XCTAssertEqual(RepoDependencyFilesLogic.classify(path: "App/App.csproj")?.ecosystem, ".NET")
        XCTAssertEqual(RepoDependencyFilesLogic.classify(path: "foo.gemspec")?.kind, .manifest)
        XCTAssertNil(RepoDependencyFilesLogic.classify(path: "README.md"))
        XCTAssertNil(RepoDependencyFilesLogic.classify(path: "src/package.json.bak"))
    }

    func testSummarizeGroupsVendoredExcludedAndMissingLock() {
        let s = RepoDependencyFilesLogic.summarize(entries: [
            entry("package.json", 200),
            entry("package-lock.json", 5000),
            entry("web/package.json", 100),
            entry("node_modules/foo/package.json", 100),
            entry("Pods/Alamofire/Package.swift", 100),
            entry("go.mod", 300),
            entry("src/main.swift", 100),
            entry("sub", nil, type: "commit"),
        ])
        XCTAssertEqual(s.fileCount, 4)
        XCTAssertEqual(s.manifestCount, 3)
        XCTAssertEqual(s.lockCount, 1)
        XCTAssertEqual(s.vendoredExcluded, 2)
        // npm 文件最多排第一；Go 有清单无锁文件如实列出
        XCTAssertEqual(s.groups.first?.ecosystem, "npm")
        XCTAssertEqual(s.ecosystemsWithoutLock, ["Go Modules"])
        let npm = s.groups.first { $0.ecosystem == "npm" }
        XCTAssertEqual(npm?.totalBytes, 5300)
        // 组内清单在锁文件之前
        XCTAssertEqual(npm?.files.map(\.kind), [.manifest, .manifest, .lock])
    }

    func testUnknownSizeNotZeroAndEmpty() {
        let s = RepoDependencyFilesLogic.summarize(entries: [
            entry("Cargo.toml", nil),
            entry("Cargo.lock", -5),
        ])
        let cargo = s.groups.first
        XCTAssertNil(cargo?.files.first { $0.kind == .manifest }?.bytes)
        XCTAssertEqual(cargo?.files.first { $0.kind == .lock }?.bytes, 0)
        XCTAssertEqual(RepoDependencyFilesLogic.summarize(entries: []).fileCount, 0)
    }

    // 十七次审计回归：子模块不是文件，不混入文件数/未知大小
    func testSubmoduleNotCountedAsFile() {
        let a = RepoSizeLogic.analyze(entries: [
            entry("a.txt", 10),
            entry("sub", nil, type: "commit"),
            entry("dir", nil, type: "tree"),
        ])
        XCTAssertEqual(a.fileCount, 1)
        XCTAssertEqual(a.directoryCount, 1)
        XCTAssertEqual(a.submoduleCount, 1)
        XCTAssertEqual(a.unknownSizeCount, 0)

        let d = RepoLargeDuplicateLogic.duplicates(entries: [
            entry("a.txt", 10),
            entry("sub", nil, type: "commit"),
        ])
        XCTAssertEqual(d.unknownSizeCount, 0)
        XCTAssertTrue(d.groups.isEmpty)
    }

    // 十七次审计回归：PHP 指针解引用行不是注释
    func testPHPPointerDerefNotComment() {
        let stats = RepoCodeScanLogic.stats(
            path: "a.php",
            text: "<?php\n$a = 1;\n*ptr = 2;\n// comment\n/* block\n* middle\n*/\n")
        XCTAssertEqual(stats.commentLines, 4)
        XCTAssertEqual(stats.codeLines, 3)
    }
}
