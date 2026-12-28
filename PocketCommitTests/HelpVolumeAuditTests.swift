import XCTest
@testable import PocketCommit

/// 切片74：二十四次审计（72-73）回归 + 帮助扩体积分析主题。
final class HelpVolumeAuditTests: XCTestCase {
    private let identity: (String) -> String = { $0 }

    private func entry(_ path: String, _ size: Int? = 100) -> TreeEntry {
        TreeEntry(path: path, type: "blob",
                  sha: "sha-\(path)", size: size)
    }

    func testHelpCatalogHasRepoSizeTopic() {
        XCTAssertEqual(HelpCatalog.topics.count, 22)
        XCTAssertEqual(Set(HelpCatalog.topics.map(\.id)).count, 22)
        let topic = HelpCatalog.topic(id: "repo-size")
        XCTAssertNotNil(topic)
        XCTAssertEqual(topic?.category, .management)
        // 中英文关键词都能搜到
        for query in ["瘦身", "体检报告", "slimming", "lfs"] {
            let hits = HelpSearch.filter(
                HelpCatalog.topics, query: query, resolve: identity)
            XCTAssertTrue(hits.contains { $0.id == "repo-size" },
                          "搜「\(query)」应命中体积分析主题")
        }
        let groups = HelpSearch.grouped(
            HelpCatalog.topics, query: "瘦身", resolve: identity)
        XCTAssertEqual(groups.map(\.category), [.management])
    }

    func testRedundantPlaceholderCountsUnknownSizeSibling() {
        // 兄弟文件大小未知时 .gitkeep 同样多余，不能漏算
        let summary = RepoTinyFilesLogic.analyze(entries: [
            entry("assets/.gitkeep", 0),
            entry("assets/logo.png", nil),
            entry("only/.gitkeep", 0),
        ])
        XCTAssertEqual(summary.redundantPlaceholders, 1)
        XCTAssertEqual(summary.unknownSizeCount, 1)
    }

    func testEmptyImportantDocVariants() {
        let summary = RepoTinyFilesLogic.analyze(entries: [
            entry("README.zh-CN.md", 0),
            entry("LICENSE-MIT", 0),
            entry("CHANGELOG.rst", 0),
            // 源码/工具名不算重要文档
            entry("readme.py", 0),
            entry("license-checker", 0),
        ])
        XCTAssertEqual(summary.emptyImportantDocs, 3)
        let other = summary.groups.first { $0.kind == .other }
        XCTAssertEqual(other?.files, 2)
    }

    func testGroupPathsSortedBeforeCap() {
        // 25 个空文件逆序给入，展示应是路径序前 20 个
        let entries = (0..<25).reversed().map {
            entry(String(format: "d/f%02d.txt", $0), 0)
        }
        let summary = RepoTinyFilesLogic.analyze(entries: entries)
        let other = summary.groups.first { $0.kind == .other }
        XCTAssertEqual(other?.files, 25)
        XCTAssertEqual(other?.paths.count, 20)
        XCTAssertEqual(other?.paths.first, "d/f00.txt")
        XCTAssertEqual(other?.paths.last, "d/f19.txt")
    }

    func testSlimmingGradeWhenTotalBytesZero() {
        // 全是空文件噪音：总量 0 但分级已知，不能报无法判断
        let noisy = RepoSlimmingLogic.summarize(entries: [
            entry("a/.gitkeep", 0),
            entry("a/file.txt", 0),
        ])
        XCTAssertEqual(noisy.totalBytes, 0)
        XCTAssertEqual(noisy.emptyNoiseCount, 1)
        XCTAssertEqual(noisy.gradeCode, "light")
        // 什么都没有：很精简
        let clean = RepoSlimmingLogic.summarize(entries: [])
        XCTAssertEqual(clean.gradeCode, "lean")
        XCTAssertTrue(clean.clean)
    }
}
