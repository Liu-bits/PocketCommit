import XCTest
@testable import PocketCommit

final class ShareDraftTests: XCTestCase {
    func testPermalinkWithRange() {
        let url = ShareTools.filePermalink(repoFullName: "Liu-bits/PocketCommit",
                                           branch: "main",
                                           path: "PocketCommit/Views/FileView.swift",
                                           startLine: 10, endLine: 25)
        XCTAssertEqual(url?.absoluteString,
                       "https://github.com/Liu-bits/PocketCommit/blob/main/PocketCommit/Views/FileView.swift#L10-L25")
    }

    func testPermalinkSingleLineAndEncoding() {
        let url = ShareTools.filePermalink(repoFullName: "a/b", branch: "feat/中文",
                                           path: "docs/说明 file.md",
                                           startLine: 3, endLine: 3)
        XCTAssertTrue(url?.absoluteString.hasSuffix("#L3") ?? false)
        XCTAssertFalse(url?.absoluteString.contains(" ") ?? true)
        XCTAssertFalse(url?.absoluteString.contains("中文") ?? true)
    }

    func testPermalinkRejectsEmpty() {
        XCTAssertNil(ShareTools.filePermalink(repoFullName: "", branch: "main", path: "a.swift"))
        XCTAssertNil(ShareTools.repoWebURL(repoFullName: "noslash"))
    }

    func testCloneURLs() {
        XCTAssertEqual(ShareTools.httpsCloneURL(repoFullName: "Liu-bits/PocketCommit"),
                       "https://github.com/Liu-bits/PocketCommit.git")
        XCTAssertEqual(ShareTools.sshCloneURL(repoFullName: "Liu-bits/PocketCommit"),
                       "git@github.com:Liu-bits/PocketCommit.git")
    }

    func testClampAndSnippet() {
        XCTAssertEqual(ShareTools.clampLineRange(start: 0, end: 99, lineCount: 5).0, 1)
        XCTAssertEqual(ShareTools.clampLineRange(start: 0, end: 99, lineCount: 5).1, 5)
        XCTAssertEqual(ShareTools.clampLineRange(start: 4, end: 2, lineCount: 5).0, 2)
        XCTAssertEqual(ShareTools.snippet(source: "a\nb\nc\nd", start: 2, end: 3), "b\nc")
        XCTAssertEqual(ShareTools.snippet(source: "only", start: 5, end: 9), "only")
    }

    func testShareCard() {
        let card = ShareTools.shareCardText(
            repoFullName: "a/b", path: "x.swift", branch: "main",
            start: 1, end: 2, code: "let a = 1",
            link: URL(string: "https://github.com/a/b/blob/main/x.swift#L1-L2"))
        XCTAssertTrue(card.contains("a/b · x.swift (main) L1-L2"))
        XCTAssertTrue(card.contains("```\nlet a = 1\n```"))
        XCTAssertTrue(card.hasSuffix("#L1-L2"))
    }

    func testDraftGrouping() {
        let old = DraftChange(repoFullName: "a/b", branch: "main", baseHeadSHA: "s",
                              kind: .modify, path: "z.swift",
                              updatedAt: Date(timeIntervalSince1970: 100))
        let newer = DraftChange(repoFullName: "a/b", branch: "main", baseHeadSHA: "s",
                                kind: .create, path: "a.swift",
                                updatedAt: Date(timeIntervalSince1970: 200))
        let other = DraftChange(repoFullName: "c/d", branch: "dev", baseHeadSHA: "s",
                                kind: .delete, path: "x.swift",
                                updatedAt: Date(timeIntervalSince1970: 300))
        let groups = DraftGrouping.groups(from: [old, newer, other])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.first?.repoFullName, "c/d") // 最近更新在前
        XCTAssertEqual(groups.last?.changes.map(\.path), ["a.swift", "z.swift"]) // 组内按路径
        XCTAssertTrue(DraftGrouping.groups(from: []).isEmpty)
    }
}
