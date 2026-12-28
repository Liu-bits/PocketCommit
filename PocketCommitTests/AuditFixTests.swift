import XCTest
@testable import PocketCommit

/// 全项目审计修复的纯逻辑回归测试。
final class AuditFixTests: XCTestCase {

    // MARK: - 草稿合并（改名不丢源路径）

    private func draft(kind: DraftChange.Kind, path: String = "new.txt",
                       originalPath: String? = nil,
                       content: String? = "x") -> DraftChange {
        DraftChange(repoFullName: "o/r", branch: "main", baseHeadSHA: "abc",
                    kind: kind, path: path, originalPath: originalPath,
                    content: kind == .delete ? nil : content,
                    originalContent: "old")
    }

    func testRenameThenEditStaysRename() {
        let merged = DraftStore.merged(
            existing: draft(kind: .rename, originalPath: "old.txt"),
            incoming: draft(kind: .modify, content: "edited"))
        XCTAssertEqual(merged?.kind, .rename)
        XCTAssertEqual(merged?.originalPath, "old.txt")
        XCTAssertEqual(merged?.content, "edited")
    }

    func testRenameThenDeleteDeletesOriginal() {
        let merged = DraftStore.merged(
            existing: draft(kind: .rename, originalPath: "old.txt"),
            incoming: draft(kind: .delete))
        XCTAssertEqual(merged?.kind, .delete)
        XCTAssertEqual(merged?.path, "old.txt")
        XCTAssertNil(merged?.originalPath)
    }

    func testCopyThenEditStaysCopyAndCreateDeleteCancels() {
        let copy = DraftStore.merged(
            existing: draft(kind: .copy, originalPath: "src.txt"),
            incoming: draft(kind: .modify))
        XCTAssertEqual(copy?.kind, .copy)
        XCTAssertEqual(copy?.originalPath, "src.txt")
        XCTAssertNil(DraftStore.merged(existing: draft(kind: .create),
                                       incoming: draft(kind: .delete)))
    }

    func testDeleteThenRecreateBecomesModify() {
        let merged = DraftStore.merged(existing: draft(kind: .delete),
                                       incoming: draft(kind: .create))
        XCTAssertEqual(merged?.kind, .modify)
    }

    // MARK: - 路径与名字校验

    func testRepoFilePathValidation() {
        XCTAssertTrue(InputValidation.isValidRepoFilePath("a/b.txt"))
        XCTAssertTrue(InputValidation.isValidRepoFilePath("notes.md"))
        XCTAssertFalse(InputValidation.isValidRepoFilePath("../evil"))
        XCTAssertFalse(InputValidation.isValidRepoFilePath("a/../b"))
        XCTAssertFalse(InputValidation.isValidRepoFilePath("a//b"))
        XCTAssertFalse(InputValidation.isValidRepoFilePath("/abs.txt"))
        XCTAssertFalse(InputValidation.isValidRepoFilePath("dir/"))
        XCTAssertFalse(InputValidation.isValidRepoFilePath(""))
        XCTAssertFalse(InputValidation.isValidRepoFilePath("./a.txt"))
    }

    func testBranchNameComponentRules() {
        XCTAssertTrue(InputValidation.isValidBranchName("feature/x-1"))
        XCTAssertFalse(InputValidation.isValidBranchName("feature/.hidden"))
        XCTAssertFalse(InputValidation.isValidBranchName("feature/x.lock"))
        XCTAssertFalse(InputValidation.isValidBranchName("HEAD"))
        XCTAssertFalse(InputValidation.isValidBranchName("@"))
        XCTAssertFalse(InputValidation.isValidBranchName("-bad start"))
    }

    func testVariableAndTopicRules() {
        XCTAssertFalse(InputValidation.isValidVariableName("_"))
        XCTAssertTrue(InputValidation.isValidVariableName("_OK1"))
        XCTAssertFalse(InputValidation.isValidTopic("swift-"))
        XCTAssertFalse(InputValidation.isValidTopic("a--b"))
        XCTAssertTrue(InputValidation.isValidTopic("swift-ios"))
    }

    // MARK: - Diff 空文件

    func testDiffEmptyFileIsZeroLines() {
        XCTAssertTrue(DiffEngine.diff(original: nil, new: "").isEmpty)
        XCTAssertEqual(DiffEngine.stats(original: nil, new: "").added, 0)
        XCTAssertEqual(DiffEngine.diff(original: "a", new: "").map(\.kind),
                       [.removed])
        XCTAssertEqual(DiffEngine.diff(original: nil, new: "a\n").count, 2)
        // "" 与 nil 等价：两边都空无 diff，一边空整段增/删、无 context 行
        XCTAssertTrue(DiffEngine.diff(original: "", new: "").isEmpty)
        XCTAssertTrue(DiffEngine.diff(original: "", new: nil).isEmpty)
        XCTAssertEqual(DiffEngine.diff(original: "", new: "a").map(\.kind), [.added])
        XCTAssertEqual(DiffEngine.diff(original: "a", new: nil).map(\.kind), [.removed])
        XCTAssertEqual(DiffEngine.stats(original: "", new: "").removed, 0)
    }

    // MARK: - 语言占比

    func testLanguageStatsIgnoresNonPositiveAndClamps() {
        let slices = LanguageStats.slices(from: ["Swift": 100, "Bad": -50])
        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices.first?.fraction, 1)
        XCTAssertEqual(LanguageSlice(name: "X", bytes: 1, fraction: 2).percentText,
                       "100.0%")
        XCTAssertEqual(LanguageSlice(name: "X", bytes: 1, fraction: .nan).percentText,
                       "<0.1%")
    }

    func testLanguageBarWidthsFitContainer() {
        let widths = LanguageStats.barWidths(
            fractions: [0.98, 0.01, 0.01], totalWidth: 300, spacing: 2)
        XCTAssertEqual(widths.count, 3)
        XCTAssertLessThanOrEqual(widths.reduce(0, +) + 4, 300.01)
        XCTAssertTrue(widths.allSatisfy { $0 >= 2 })
        XCTAssertEqual(LanguageStats.barWidths(fractions: [], totalWidth: 100,
                                               spacing: 2), [])
        XCTAssertEqual(LanguageStats.barWidths(fractions: [0, 0], totalWidth: 100,
                                               spacing: 2), [0, 0])
    }

    // MARK: - 分享链接

    func testRepoWebURLValidation() {
        XCTAssertEqual(ShareTools.repoWebURL(repoFullName: "o/r")?.absoluteString,
                       "https://github.com/o/r")
        XCTAssertNil(ShareTools.repoWebURL(repoFullName: "onlyone"))
        XCTAssertNil(ShareTools.repoWebURL(repoFullName: "a/b/c"))
        XCTAssertNil(ShareTools.repoWebURL(repoFullName: "/r"))
        XCTAssertNil(ShareTools.filePermalink(repoFullName: "bad",
                                              branch: "main", path: "a.txt"))
    }

    // MARK: - Workflow 参数解析与表单

    func testYAMLParserFourSpaceIndentAndInlineOptions() {
        let yaml = """
        on:
            workflow_dispatch:
                inputs:
                    flavor:
                        description: "Pick one"
                        required: true
                        type: choice
                        options: [vanilla, 'choco']
                    count:
                        type: number
                        default: "3"
                    flag:
                        type: boolean
        jobs: {}
        """
        let inputs = WorkflowYAMLParser.parseDispatchInputs(yaml)
        XCTAssertEqual(inputs.map(\.name), ["flavor", "count", "flag"])
        XCTAssertEqual(inputs[0].options, ["vanilla", "choco"])
        XCTAssertTrue(inputs[0].required)
        XCTAssertEqual(inputs[1].defaultValue, "3")
    }

    func testDispatchInitialValuesAndValidation() {
        var choice = DispatchInput(name: "flavor")
        choice.type = "choice"
        choice.options = ["a", "b"]
        var flag = DispatchInput(name: "flag")
        flag.type = "boolean"
        flag.required = true
        var count = DispatchInput(name: "count")
        count.type = "number"
        let inputs = [choice, flag, count]
        let values = DispatchFormLogic.initialValues(for: inputs)
        XCTAssertEqual(values["flavor"], "a")
        XCTAssertEqual(values["flag"], "false")
        XCTAssertNil(DispatchFormLogic.firstInvalid(inputs: inputs, values: values))
        XCTAssertEqual(
            DispatchFormLogic.firstInvalid(
                inputs: inputs,
                values: ["flavor": "a", "flag": "false", "count": "abc"])?.reason,
            "number")
        XCTAssertEqual(
            DispatchFormLogic.firstInvalid(
                inputs: inputs, values: ["flavor": "zzz"])?.reason,
            "choice")
    }

    // MARK: - ZIP 显示名与错误分类

    func testZipDisplayNamesOnlyStripSharedTopFolder() {
        let shared = ZipBrowse.displayNames(for: ["repo-main/a.txt",
                                                  "repo-main/dir/b.txt"])
        XCTAssertEqual(shared["repo-main/a.txt"], "a.txt")
        XCTAssertEqual(shared["repo-main/dir/b.txt"], "dir/b.txt")
        let mixed = ZipBrowse.displayNames(for: ["a/b.txt", "c.txt"])
        XCTAssertEqual(mixed["a/b.txt"], "a/b.txt")
        XCTAssertEqual(mixed["c.txt"], "c.txt")
    }

    func testZipRejectsEncryptedAndZip64Sentinel() {
        // 最小构造：EOCD 指向一个条目数哨兵 0xFFFF 的包
        var bytes = [UInt8](repeating: 0, count: 23)
        bytes[0] = 0x50; bytes[1] = 0x4B; bytes[2] = 0x05; bytes[3] = 0x06
        bytes[10] = 0xFF; bytes[11] = 0xFF
        bytes[20] = 1   // 1 字节注释，EOCD 位置校验才对得上
        XCTAssertThrowsError(try ZipExtractor.extractAll(from: Data(bytes))) {
            guard case ZipExtractor.ZipError.tooLarge = $0 else {
                return XCTFail("expected tooLarge, got \($0)")
            }
        }
    }

    // MARK: - 设置与取消错误

    func testClampedFontSize() {
        XCTAssertEqual(AppSettings.clampedFontSize(.nan),
                       AppSettings.defaultEditorFontSize)
        XCTAssertEqual(AppSettings.clampedFontSize(.infinity),
                       AppSettings.defaultEditorFontSize)
        XCTAssertEqual(AppSettings.clampedFontSize(5), 11)
        XCTAssertEqual(AppSettings.clampedFontSize(99), 20)
        XCTAssertEqual(AppSettings.clampedFontSize(14), 14)
    }

    func testCancellationErrorDetection() {
        XCTAssertTrue(CancellationError().isCancellationError)
        XCTAssertTrue(NSError(domain: NSURLErrorDomain,
                              code: NSURLErrorCancelled).isCancellationError)
        XCTAssertFalse(NSError(domain: NSURLErrorDomain,
                               code: NSURLErrorTimedOut).isCancellationError)
        XCTAssertTrue(GitHubError.http(404, "x").isNotFound)
        XCTAssertFalse(GitHubError.http(403, "x").isNotFound)
    }

    func testFormatBytesClampsNegative() {
        XCTAssertEqual(formatBytes(-100), formatBytes(0))
    }
}
