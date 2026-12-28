import XCTest
@testable import PocketCommit

final class RepoHealthReportTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       sha: String? = nil) -> TreeEntry {
        TreeEntry(path: path, type: "blob",
                  sha: sha ?? "sha-\(path)", size: size)
    }

    func testReportFindingsAndSections() {
        let report = RepoHealthReportLogic.makeReport(
            repository: "Liu-bits/PocketCommit", branch: "main",
            entries: [
                entry("src/main.swift", 2_000),
                entry("assets/logo.png", 6_000_000),
                entry(".env", 50),
                entry("copy/a.txt", 300, sha: "same"),
                entry("copy/b.txt", 300, sha: "same"),
                entry("unknown.bin", nil),
            ],
            treeTruncated: true,
            date: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(report.format, "pocketcommit-repo-health")
        XCTAssertEqual(report.fileCount, 6)
        XCTAssertEqual(report.unknownSizeCount, 1)
        let codes = report.findings.map(\.code)
        XCTAssertTrue(codes.contains("treeTruncated"))
        XCTAssertTrue(codes.contains("missingRootLicense"))
        XCTAssertTrue(codes.contains("missingRootReadme"))
        XCTAssertTrue(codes.contains("noTests"))
        XCTAssertTrue(codes.contains("envSecretRisk"))
        XCTAssertTrue(codes.contains("duplicateFiles"))
        XCTAssertTrue(codes.contains("oversizedImages"))
        XCTAssertEqual(
            report.findings.first { $0.code == "duplicateFiles" }?.bytes,
            300)
        XCTAssertEqual(report.sections.count, 9)
        XCTAssertEqual(
            report.sections.first { $0.code == "images" }?.fileCount, 1)
        XCTAssertEqual(report.largestFiles.first?.path, "assets/logo.png")
    }

    func testHealthyRepoHasNoFindings() {
        let report = RepoHealthReportLogic.makeReport(
            repository: "a/b", branch: "main",
            entries: [
                entry("README.md"),
                entry("LICENSE"),
                entry("src/main.swift"),
                entry("Tests/MainTests.swift"),
            ],
            treeTruncated: false)
        XCTAssertTrue(report.findings.isEmpty)
    }

    func testMarkdownEscapesAndJSON() throws {
        let report = RepoHealthReportLogic.makeReport(
            repository: "a/b|c", branch: "feat|x",
            entries: [entry("dir/a|b`c.swift", 10)],
            treeTruncated: false,
            date: Date(timeIntervalSince1970: 0))
        let markdown = RepoHealthReportLogic.markdown(report: report)
        XCTAssertTrue(markdown.contains("a/b\\|c"))
        XCTAssertTrue(markdown.contains("dir/a\\|b\\`c.swift"))
        XCTAssertTrue(markdown.contains(
            "| --- | ---: | ---: | ---: | ---: |"))
        let data = try XCTUnwrap(RepoHealthReportLogic.json(report: report))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(
            RepoHealthReportLogic.Report.self, from: data)
        // ISO8601 编解码后日期保留到秒
        XCTAssertEqual(decoded.repository, "a/b|c")
        XCTAssertEqual(decoded.sections.count, 9)
    }

    func testFileName() {
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(
            RepoHealthReportLogic.fileName(
                repository: "Liu-bits/PocketCommit",
                fileExtension: "md", date: date),
            "liu-bits-pocketcommit-health-19700101-000000.md")
        XCTAssertEqual(
            RepoHealthReportLogic.fileName(
                repository: "///", fileExtension: "json!", date: date),
            "repository-health-19700101-000000.json")
    }

    func testAuditRegressions() {
        // 截图只认独立词段
        XCTAssertTrue(RepoImageFilesLogic.isScreenshotPath(
            "docs/screenshots/home.png"))
        XCTAssertTrue(RepoImageFilesLogic.isScreenshotPath(
            "docs/screen-shot-1.png"))
        XCTAssertFalse(RepoImageFilesLogic.isScreenshotPath(
            "assets/screenshotter.png"))
        // 可变字体只认独立词段/已知轴，族名含 Variable 不误认
        XCTAssertTrue(RepoFontFilesLogic.isVariableHint(
            path: "fonts/Inter[wght].ttf"))
        XCTAssertTrue(RepoFontFilesLogic.isVariableHint(
            path: "fonts/Inter-Variable.ttf"))
        XCTAssertFalse(RepoFontFilesLogic.isVariableHint(
            path: "fonts/VariableSans-Regular.ttf"))
        XCTAssertFalse(RepoFontFilesLogic.isVariableHint(
            path: "fonts/Inter[old].ttf"))
    }
}
