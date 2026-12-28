import XCTest
@testable import PocketCommit

final class RepoDirectoryTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testSubtreeAndDirectCounts() {
        let summary = RepoDirectoryLogic.summarize(entries: [
            entry("README.md", 100),
            entry("src/App.swift", 1_000),
            entry("src/util/Helper.swift", 500),
            entry("src/util/Deep.swift", nil),
            entry("assets/logo.png", 20_000),
        ])
        XCTAssertEqual(summary.fileCount, 5)
        XCTAssertEqual(summary.totalBytes, 21_600)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        XCTAssertEqual(summary.directoryCount, 3)
        XCTAssertEqual(summary.maxDepth, 2)
        let root = summary.root
        XCTAssertEqual(root?.directFiles, 1)
        XCTAssertEqual(root?.directBytes, 100)
        XCTAssertEqual(root?.subtreeFiles, 5)
        XCTAssertEqual(root?.childDirectoryCount, 2)
        let src = summary.directories.first { $0.path == "src" }
        XCTAssertEqual(src?.directFiles, 1)
        XCTAssertEqual(src?.directBytes, 1_000)
        XCTAssertEqual(src?.subtreeFiles, 3)
        XCTAssertEqual(src?.subtreeBytes, 1_500)
        XCTAssertEqual(src?.subtreeUnknownSizeCount, 1)
        XCTAssertEqual(src?.childDirectoryCount, 1)
        XCTAssertEqual(src?.largestPath, "src/App.swift")
        // 非根目录按子树体积降序，assets 最重
        XCTAssertEqual(summary.largestDirectory?.path, "assets")
        XCTAssertEqual(summary.topLevel.map(\.path), ["assets", "src"])
        let assets = summary.directories.first { $0.path == "assets" }
        XCTAssertEqual(assets.flatMap { summary.percent(of: $0) }, 92)
    }

    func testVendoredEmptyDedupAndSubmodule() {
        let summary = RepoDirectoryLogic.summarize(entries: [
            entry("src/A.swift", 1_000),
            entry("src/A.swift", 1_000), // 同路径重复不双计
            entry("node_modules/x/index.js", 9_000),
            entry("node_modules/x/package.json", -50), // 负大小钳 0
            entry("empty", nil, type: "tree"),
            entry("empty/nested", nil, type: "tree"),
            entry("sub", nil, type: "commit"), // 子模块不算文件
        ])
        XCTAssertEqual(summary.fileCount, 3)
        XCTAssertEqual(summary.totalBytes, 10_000)
        XCTAssertEqual(summary.submoduleCount, 1)
        XCTAssertEqual(summary.vendoredFiles, 2)
        XCTAssertEqual(summary.vendoredBytes, 9_000)
        XCTAssertEqual(summary.emptyDirectoryCount, 2)
        let vendored = summary.directories.first {
            $0.path == "node_modules"
        }
        XCTAssertEqual(vendored?.isVendored, true)
        XCTAssertEqual(vendored?.subtreeFiles, 2)
        // 第三方目录不排除，目录分布里能看到它最重
        XCTAssertEqual(summary.largestDirectory?.path, "node_modules")
    }

    func testEmptyAndAllUnknown() {
        let empty = RepoDirectoryLogic.summarize(entries: [])
        XCTAssertEqual(empty.directoryCount, 0)
        XCTAssertEqual(empty.fileCount, 0)
        XCTAssertEqual(empty.maxDepth, 0)
        XCTAssertNil(empty.largestDirectory)

        let unknown = RepoDirectoryLogic.summarize(entries: [
            entry("src/A.swift", nil),
            entry("src/B.swift", nil),
        ])
        XCTAssertEqual(unknown.fileCount, 2)
        XCTAssertEqual(unknown.totalBytes, 0)
        XCTAssertEqual(unknown.unknownSizeCount, 2)
        // 全部大小未知不编造最大目录与占比
        XCTAssertNil(unknown.largestDirectory)
        let src = unknown.directories.first { $0.path == "src" }
        XCTAssertNil(src.flatMap { unknown.percent(of: $0) })
        XCTAssertNil(src?.largestPath)
    }

    func testDeepNestingAncestors() {
        let summary = RepoDirectoryLogic.summarize(entries: [
            entry("a/b/c/d/File.swift", 400),
        ])
        XCTAssertEqual(summary.directoryCount, 4)
        XCTAssertEqual(summary.maxDepth, 4)
        for path in ["a", "a/b", "a/b/c", "a/b/c/d"] {
            let dir = summary.directories.first { $0.path == path }
            XCTAssertEqual(dir?.subtreeFiles, 1, path)
            XCTAssertEqual(dir?.subtreeBytes, 400, path)
            XCTAssertEqual(dir?.largestPath, "a/b/c/d/File.swift", path)
        }
        XCTAssertEqual(
            summary.directories.first { $0.path == "a/b/c" }?
                .directFiles, 0)
        XCTAssertEqual(
            summary.directories.first { $0.path == "a/b/c/d" }?
                .directFiles, 1)
    }

    func testAuditHealthUnknownAndFileTypeNames() {
        // 体检报告分类清单的大小未知不能报 0
        let report = RepoHealthReportLogic.makeReport(
            repository: "a/b", branch: "main",
            entries: [
                entry("package.json", nil),
                entry(".github/workflows/ci.yml", nil),
                entry(".gitignore", nil),
                entry("README.md", nil),
                entry("Tests/MainTests.swift", nil),
            ],
            treeTruncated: false)
        for code in ["dependencies", "ci", "config", "docs", "tests"] {
            XCTAssertEqual(
                report.sections.first { $0.code == code }?
                    .unknownSizeCount, 1, code)
        }
        let markdown = RepoHealthReportLogic.markdown(report: report)
        XCTAssertTrue(markdown.contains("| --- | ---: | ---: | ---: | ---: |"))
        // 约定文件名优先于扩展名
        XCTAssertEqual(
            RepoFileTypeLogic.classify(path: "CMakeLists.txt").0, .source)
        XCTAssertEqual(
            RepoFileTypeLogic.classify(path: "Dockerfile.dev").0, .source)
        XCTAssertEqual(
            RepoFileTypeLogic.classify(path: "Jenkinsfile.prod").0,
            .source)
        XCTAssertEqual(
            RepoFileTypeLogic.classify(path: "LICENSE-MIT").0, .docs)
        // 二进制办公文档归媒体与二进制文档，不算纯文本档
        XCTAssertEqual(
            RepoFileTypeLogic.classify(path: "docs/spec.odt").0, .media)
        XCTAssertEqual(
            RepoFileTypeLogic.classify(path: "slides.key").0, .media)
    }

    func testAuditLocaleFalsePositives() {
        // 普通词 stem 不是语言代码
        XCTAssertNil(
            RepoLocaleFilesLogic.classify(path: "po/app.po")?.locale)
        XCTAssertNil(
            RepoLocaleFilesLogic.classify(path: "po/api.po")?.locale)
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(path: "po/zh.po")?.locale, "zh")
        XCTAssertNil(
            RepoLocaleFilesLogic.classify(
                path: "locales/app.json")?.locale)
        // 语言在目录段里也能提取，数据清单不重复计
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(
                path: "locales/en/common.json")?.locale, "en")
        XCTAssertNil(
            RepoDataFilesLogic.classify(
                path: "locales/en/common.json"))
        // Android BCP47 目录与三段语言代码
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(
                path: "res/values-b+zh+Hans+CN/strings.xml")?.locale,
            "zh-hans-cn")
        XCTAssertTrue(RepoLocaleFilesLogic.isLocaleCode("zh-Hans-CN"))
        XCTAssertFalse(RepoLocaleFilesLogic.isLocaleCode("en-us-x"))
    }
}
