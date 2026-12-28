import XCTest
@testable import PocketCommit

/// 切片52：下载记录导出 + 十三次审计回归（切片50-51）。
final class DownloadExportAuditTests: XCTestCase {

    private func record(_ name: String, size: Int64 = 1024,
                        path: String = "/tmp/a.ipa") -> DownloadRecord {
        DownloadRecord(fileName: name, sourceDescription: "Release v1",
                       sizeBytes: size, savedPath: path,
                       finishedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testItemsAndSummary() {
        let items = DownloadExportLogic.items(
            records: [record("a.ipa", size: 100, path: "/tmp/a.ipa"),
                      record("b.zip", size: -5, path: "/tmp/b.zip")]) {
            $0.hasSuffix("a.ipa")
        }
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].fileExists)
        XCTAssertFalse(items[1].fileExists)
        XCTAssertEqual(items[1].sizeBytes, 0)
        let summary = DownloadExportLogic.summary(items)
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.totalBytes, 100)
        XCTAssertEqual(summary.missingCount, 1)
        XCTAssertEqual(DownloadExportLogic.summary([]).totalBytes, 0)
    }

    func testMarkdownEscapesAndMissing() {
        let items = DownloadExportLogic.items(
            records: [record("a[b].ipa", path: "/tmp/x`y\na.ipa")]) { _ in false }
        let md = DownloadExportLogic.markdown(
            title: "下载记录", countLabel: "共 1 条",
            missingLabel: "文件已移动", items: items,
            date: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(md.contains("# 下载记录"))
        XCTAssertTrue(md.contains("a\\[b\\].ipa"))
        XCTAssertTrue(md.contains("文件已移动"))
        XCTAssertFalse(md.contains("`y"))
    }

    func testJSONRoundTripShape() throws {
        let items = DownloadExportLogic.items(records: [record("a.ipa")]) { _ in true }
        let data = try XCTUnwrap(DownloadExportLogic.json(
            items: items, date: Date(timeIntervalSince1970: 1_700_000_000)))
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["format"] as? String,
                       "pocketcommit-download-records")
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual((object["items"] as? [Any])?.count, 1)
    }

    func testCSVQuoting() {
        var item = DownloadExportLogic.items(
            records: [record("a,b.ipa", path: "/tmp/\"q\".ipa")]) { _ in true }[0]
        item = DownloadExportItem(
            fileName: item.fileName, source: "Actions, build \"12\"",
            sizeBytes: item.sizeBytes, savedPath: item.savedPath,
            finishedAt: item.finishedAt, fileExists: true)
        let csv = DownloadExportLogic.csv(items: [item])
        XCTAssertTrue(csv.hasPrefix(
            "file_name,source,size_bytes,saved_path,finished_at,file_exists\r\n"))
        XCTAssertTrue(csv.contains("\"a,b.ipa\""))
        XCTAssertTrue(csv.contains("\"Actions, build \"\"12\"\"\""))
        XCTAssertTrue(csv.contains(",true\r\n"))
        XCTAssertEqual(DownloadExportLogic.csvField("plain"), "plain")
        XCTAssertEqual(DownloadExportLogic.csvField("a\nb"), "\"a\nb\"")
    }

    func testFileNameTimestamp() {
        let name = DownloadExportLogic.fileName(
            fileExtension: "csv",
            date: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(name, "pocketcommit-downloads-19700101-000000.csv")
    }

    // MARK: - 十三次审计回归

    func testCommitStatsDuplicateWeeksNotDoubleCounted() {
        let week = CommitActivityWeek(days: [1, 0, 0, 0, 0, 0, 0],
                                      total: 3, week: 100)
        let weeks = [week, week]
        XCTAssertEqual(RepoCommitStatsLogic.totalCommits(weeks), 3)
        XCTAssertEqual(RepoCommitStatsLogic.activeWeekCount(weeks), 1)
        XCTAssertEqual(RepoCommitStatsLogic.weekdayTotals(weeks),
                       [1, 0, 0, 0, 0, 0, 0])
        let code = CodeFrequencyWeek(week: 100, additions: 10, deletions: -4)
        XCTAssertEqual(RepoCommitStatsLogic.totalAdditions([code, code]), 10)
        XCTAssertEqual(RepoCommitStatsLogic.totalDeletions([code, code]), 4)
        XCTAssertEqual(RepoCommitStatsLogic.netLines([code, code]), 6)
    }

    func testBatchPlansDeduplicateTargets() {
        let target = BatchTarget(number: 2, isOpen: true, labelNames: ["bug"])
        let targets = [target, target,
                       BatchTarget(number: 1, isOpen: true, labelNames: [])]
        XCTAssertEqual(BatchIssueLogic.statePlan(
            targets: targets, selected: [1, 2], action: .close), [1, 2])
        XCTAssertEqual(BatchIssueLogic.stateSkippedCount(
            targets: targets, selected: [1, 2], action: .close), 0)
        XCTAssertEqual(BatchIssueLogic.addLabelPlan(
            targets: targets, selected: [1, 2], label: "bug"), [1])
        XCTAssertEqual(BatchIssueLogic.removeLabelPlan(
            targets: targets, selected: [1, 2], label: "BUG"), [2])
    }

    func testSearchMarkdownURLEscaped() {
        let md = SearchExportLogic.markdown(
            scopeTitle: "仓库", query: "x",
            items: [SearchExportItem(
                title: "a", subtitle: nil,
                url: "https://github.com/o/r (1)")],
            date: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(md.contains("(https://github.com/o/r%20%281%29)"))
        XCTAssertEqual(SearchExportLogic.escapeLinkURL("https://x/y"),
                       "https://x/y")
    }
}
