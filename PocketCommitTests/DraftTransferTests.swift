import XCTest
@testable import PocketCommit

final class DraftTransferTests: XCTestCase {

    private func change(_ kind: DraftChange.Kind, path: String,
                        repo: String = "Liu-bits/PocketCommit",
                        branch: String = "main",
                        originalPath: String? = nil,
                        content: String? = "新内容") -> DraftChange {
        DraftChange(repoFullName: repo, branch: branch, baseHeadSHA: "abc123",
                    kind: kind, path: path, originalPath: originalPath,
                    content: kind == .delete ? nil : content,
                    originalContent: "旧内容",
                    updatedAt: Date(timeIntervalSince1970: 1798416000))
    }

    func testEncodeDecodeRoundTrip() {
        let changes = [change(.modify, path: "Sources/App.swift"),
                       change(.delete, path: "old.txt"),
                       change(.rename, path: "new.txt", originalPath: "old2.txt")]
        let now = Date(timeIntervalSince1970: 1798416000)
        let data = DraftTransferLogic.encode(changes, now: now)
        XCTAssertNotNil(data)
        guard case .success(let bundle) = DraftTransferLogic.decode(data!)
        else { return XCTFail("草稿包应能读回") }
        XCTAssertEqual(bundle.format, DraftTransferLogic.formatName)
        XCTAssertEqual(bundle.version, DraftTransferLogic.currentVersion)
        XCTAssertEqual(bundle.exportedAt, now)
        XCTAssertEqual(bundle.changes.count, 3)
        XCTAssertEqual(bundle.changes[0].path, "Sources/App.swift")
        XCTAssertEqual(bundle.changes[0].content, "新内容")
        XCTAssertEqual(bundle.changes[2].originalPath, "old2.txt")
    }

    func testDecodeRejectsBadFiles() {
        // 不是 JSON / 不是草稿包
        XCTAssertEqual(DraftTransferLogic.decode(Data("hello".utf8)),
                       .failure(.notDraftFile))
        // 版本太新
        let future = DraftBundle(format: DraftTransferLogic.formatName,
                                 version: 99, exportedAt: Date(),
                                 changes: [change(.create, path: "a.txt")])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        XCTAssertEqual(
            DraftTransferLogic.decode(try! encoder.encode(future)),
            .failure(.unsupportedVersion(99)))
        // 空包
        let empty = DraftTransferLogic.encode([])
        XCTAssertEqual(DraftTransferLogic.decode(empty!), .failure(.empty))
        // 路径穿越整包拒绝
        let evil = DraftTransferLogic.encode(
            [change(.modify, path: "../secret.txt")])
        XCTAssertEqual(DraftTransferLogic.decode(evil!),
                       .failure(.invalidChange(0)))
        // 绝对路径 / 坏仓库名 / 删除带内容 / 改名没源路径
        XCTAssertFalse(DraftTransferLogic.isValid(
            change(.modify, path: "/etc/passwd")))
        XCTAssertFalse(DraftTransferLogic.isValid(
            change(.modify, path: "a.txt", repo: "no-slash")))
        var deleteWithContent = change(.delete, path: "a.txt")
        deleteWithContent.content = "不该有"
        XCTAssertFalse(DraftTransferLogic.isValid(deleteWithContent))
        XCTAssertFalse(DraftTransferLogic.isValid(
            change(.rename, path: "b.txt")))
        XCTAssertTrue(DraftTransferLogic.isValid(
            change(.copy, path: "b.txt", originalPath: "a.txt")))
    }

    func testDecodeLegacyBareArray() throws {
        // drafts.json 裸数组（默认日期编码）也能导入
        let data = try JSONEncoder().encode([change(.create, path: "a.txt")])
        guard case .success(let bundle) = DraftTransferLogic.decode(data)
        else { return XCTFail("裸数组应兼容") }
        XCTAssertEqual(bundle.changes.count, 1)
    }

    func testFoldedCancelsCreateDelete() {
        let folded = DraftTransferLogic.folded([
            change(.create, path: "a.txt"),
            change(.delete, path: "a.txt"),
            change(.modify, path: "b.txt"),
            change(.modify, path: "b.txt", content: "第二版"),
        ])
        XCTAssertEqual(folded.count, 1)
        XCTAssertEqual(folded[0].path, "b.txt")
        XCTAssertEqual(folded[0].content, "第二版")
    }

    func testImportStrategies() {
        let existing = [change(.modify, path: "a.txt", content: "本机版"),
                        change(.modify, path: "keep.txt")]
        let incoming = [change(.modify, path: "a.txt", content: "包里版"),
                        change(.create, path: "new.txt")]
        XCTAssertEqual(DraftTransferLogic.conflictCount(
            incoming: incoming, existing: existing), 1)

        let merge = DraftTransferLogic.plan(
            incoming: incoming, existing: existing, strategy: .merge)
        XCTAssertEqual(merge.result.count, 3)
        XCTAssertEqual(merge.addedCount, 1)
        XCTAssertEqual(merge.conflictCount, 1)
        XCTAssertEqual(merge.result.first { $0.path == "a.txt" }?.content,
                       "包里版") // 冲突以草稿包为准
        XCTAssertNotNil(merge.result.first { $0.path == "keep.txt" })

        let skip = DraftTransferLogic.plan(
            incoming: incoming, existing: existing, strategy: .skipConflicts)
        XCTAssertEqual(skip.result.count, 3)
        XCTAssertEqual(skip.addedCount, 1)
        XCTAssertEqual(skip.skippedCount, 1)
        XCTAssertEqual(skip.result.first { $0.path == "a.txt" }?.content,
                       "本机版") // 冲突保持本机

        let replace = DraftTransferLogic.plan(
            incoming: incoming, existing: existing, strategy: .replaceAll)
        XCTAssertEqual(replace.result.count, 2)
        XCTAssertNil(replace.result.first { $0.path == "keep.txt" })
    }

    func testFileName() {
        let now = Date(timeIntervalSince1970: 1798416000)
        let plain = DraftTransferLogic.fileName(now: now)
        XCTAssertTrue(plain.hasPrefix("pocketcommit-drafts-"))
        XCTAssertTrue(plain.hasSuffix(".json"))
        let grouped = DraftTransferLogic.fileName(
            repoFullName: "Liu-bits/PocketCommit", now: now)
        XCTAssertTrue(grouped.contains("Liu-bits-PocketCommit"))
    }
}
