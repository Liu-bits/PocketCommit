import XCTest
@testable import PocketCommit

final class RepoDocTestFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testClassifyDocs() {
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "README.md"),
                       .readme)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "README.zh-CN.md"),
                       .readme)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "docs/README.md"),
                       .readme)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "CONTRIBUTING.md"),
                       .guide)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: ".github/SECURITY.md"),
                       .guide)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "CHANGELOG.md"),
                       .changelog)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "docs/guide/intro.md"),
                       .docsDir)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "docs/notes.txt"),
                       .docsDir)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "mkdocs.yml"),
                       .site)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "notes/design.rst"),
                       .other)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyDoc(path: "openapi.yaml"),
                       .other)
    }

    func testClassifyDocsRejectsSourceAndGeneric() {
        // README 源码、普通 txt、任意 yaml 不冒充文档
        XCTAssertNil(RepoDocTestFilesLogic.classifyDoc(path: "readme.py"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyDoc(path: "requirements.txt"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyDoc(path: "config.yaml"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyDoc(path: "src/main.swift"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyDoc(path: "changelog.py"))
    }

    func testReadmeLocaleHint() {
        XCTAssertEqual(RepoDocTestFilesLogic.readmeLocaleHint(
            name: "readme.zh-cn.md"), "zh-cn")
        XCTAssertEqual(RepoDocTestFilesLogic.readmeLocaleHint(
            name: "readme_cn.md"), "cn")
        XCTAssertEqual(RepoDocTestFilesLogic.readmeLocaleHint(
            name: "readme.en.md"), "en")
        XCTAssertNil(RepoDocTestFilesLogic.readmeLocaleHint(name: "readme.md"))
        XCTAssertNil(RepoDocTestFilesLogic.readmeLocaleHint(
            name: "readme.backup.md"))
    }

    func testDocSummaryGroupingAndVendored() {
        let summary = RepoDocTestFilesLogic.summarizeDocs(entries: [
            entry("README.md", 500),
            entry("README.en.md", 400),
            entry("docs/intro.md", 300),
            entry("node_modules/pkg/README.md", 999),
            entry("README.md", 500), // 同路径重复只算一次
            entry("src/main.swift", 100),
            entry("docs", nil, type: "tree"),
        ])
        XCTAssertEqual(summary.fileCount, 3)
        XCTAssertEqual(summary.rootReadmeCount, 2)
        XCTAssertTrue(summary.hasRootReadme)
        XCTAssertEqual(summary.vendoredExcluded, 1)
        XCTAssertEqual(summary.groups.first?.category, .readme)
        XCTAssertEqual(summary.groups.first?.totalBytes, 900)
        XCTAssertEqual(summary.groups.first?.files.last?.localeHint, "en")
    }

    func testDocSummaryMissingRootReadmeAndUnknownSize() {
        let summary = RepoDocTestFilesLogic.summarizeDocs(entries: [
            entry("docs/intro.md", nil),
        ])
        XCTAssertFalse(summary.hasRootReadme)
        XCTAssertEqual(summary.groups.first?.totalBytes, 0)
        XCTAssertNil(summary.groups.first?.files.first?.bytes)
    }

    func testClassifyTests() {
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "PocketCommitTests/FooTests.swift")?.0, .unit)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "PocketCommitTests/FooTests.swift")?.1, "XCTest")
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "tests/test_api.py")?.1, "pytest")
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "pkg/api_test.go")?.1, "Go test")
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "src/app.test.ts")?.0, .unit)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "e2e/login.spec.ts")?.0, .e2e)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "src/__snapshots__/app.snap")?.0, .snapshot)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "tests/fixtures/user.json")?.0, .fixture)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "conftest.py")?.0, .helper)
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "spec/user_spec.rb")?.1, "RSpec")
        XCTAssertEqual(RepoDocTestFilesLogic.classifyTest(
            path: "src/test/java/FooTest.java")?.1, "JUnit")
    }

    func testClassifyTestsRejectsLookalikes() {
        // 含 test 字样但不是测试的源码不误认
        XCTAssertNil(RepoDocTestFilesLogic.classifyTest(path: "src/latest.swift"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyTest(path: "contest.py"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyTest(path: "protest.go"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyTest(path: "src/main.swift"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyTest(path: "docs/testing.md"))
    }

    func testTestSummaryPercentAndVendored() {
        let summary = RepoDocTestFilesLogic.summarizeTests(entries: [
            entry("src/main.swift"),
            entry("src/util.swift"),
            entry("Tests/FooTests.swift"),
            entry("node_modules/pkg/index.test.js"),
            entry("Tests/FooTests.swift"), // 重复只算一次
        ])
        XCTAssertEqual(summary.fileCount, 1)
        XCTAssertEqual(summary.projectFileCount, 3)
        XCTAssertEqual(summary.percent, 33)
        XCTAssertEqual(summary.vendoredExcluded, 1)
        XCTAssertTrue(summary.hasTests)

        let empty = RepoDocTestFilesLogic.summarizeTests(entries: [])
        XCTAssertNil(empty.percent)
        XCTAssertFalse(empty.hasTests)
    }
}
