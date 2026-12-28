import XCTest
@testable import PocketCommit

final class DeepLinkQuickSearchTests: XCTestCase {

    private func parse(_ string: String) -> DeepLinkTarget? {
        guard let url = URL(string: string) else { return nil }
        return DeepLinkParser.parse(url)
    }

    // MARK: - pocketcommit:// 深链接

    func testPocketCommitRepoAndShorthand() {
        XCTAssertEqual(parse("pocketcommit://repo/Liu-bits/PocketCommit"),
                       .repository(fullName: "Liu-bits/PocketCommit"))
        XCTAssertEqual(parse("pocketcommit://Liu-bits/PocketCommit"),
                       .repository(fullName: "Liu-bits/PocketCommit"))
    }

    func testPocketCommitFileIssuePullUser() {
        XCTAssertEqual(
            parse("pocketcommit://file/owner/repo/Sources/App.swift?branch=main&line=10"),
            .file(fullName: "owner/repo", branch: "main",
                  branchPathSegments: ["Sources", "App.swift"], line: 10))
        XCTAssertEqual(parse("pocketcommit://issue/owner/repo/42"),
                       .issue(fullName: "owner/repo", number: 42,
                              isPullRequest: false))
        XCTAssertEqual(parse("pocketcommit://pull/owner/repo/7"),
                       .issue(fullName: "owner/repo", number: 7,
                              isPullRequest: true))
        XCTAssertEqual(parse("pocketcommit://user/octocat"),
                       .user(login: "octocat"))
    }

    func testPocketCommitRejectsBadLinks() {
        XCTAssertNil(parse("pocketcommit://repo/onlyowner"))
        XCTAssertNil(parse("pocketcommit://issue/owner/repo/abc"))
        XCTAssertNil(parse("pocketcommit://issue/owner/repo/0"))
        XCTAssertNil(parse("pocketcommit://unknown/a/b/c"))
        XCTAssertNil(parse("otherapp://repo/owner/repo"))
    }

    func testDeepLinkURLRoundTrip() {
        let targets: [DeepLinkTarget] = [
            .repository(fullName: "owner/repo"),
            .file(fullName: "owner/repo", branch: "feature/x",
                  branchPathSegments: ["a b", "c.swift"], line: 3),
            .issue(fullName: "owner/repo", number: 9, isPullRequest: true),
            .issue(fullName: "owner/repo", number: 9, isPullRequest: false),
            .user(login: "octocat")
        ]
        for target in targets {
            let url = DeepLinkParser.url(for: target)
            XCTAssertNotNil(url, "\(target)")
            XCTAssertEqual(url.flatMap(DeepLinkParser.parse), target)
        }
    }

    // MARK: - GitHub 网页链接

    func testGitHubWebRepoIssuePullUser() {
        XCTAssertEqual(parse("https://github.com/owner/repo"),
                       .repository(fullName: "owner/repo"))
        XCTAssertEqual(parse("https://github.com/owner/repo.git"),
                       .repository(fullName: "owner/repo"))
        XCTAssertEqual(parse("https://github.com/owner/repo/issues/12"),
                       .issue(fullName: "owner/repo", number: 12,
                              isPullRequest: false))
        XCTAssertEqual(parse("https://github.com/owner/repo/pull/12/files"),
                       .issue(fullName: "owner/repo", number: 12,
                              isPullRequest: true))
        XCTAssertEqual(parse("https://github.com/octocat"),
                       .user(login: "octocat"))
        // 仓库子页先打开仓库本身
        XCTAssertEqual(parse("https://github.com/owner/repo/actions"),
                       .repository(fullName: "owner/repo"))
        // tree 只带分支没路径：打开仓库
        XCTAssertEqual(parse("https://github.com/owner/repo/tree/main"),
                       .repository(fullName: "owner/repo"))
    }

    func testGitHubWebBlobWithLineFragment() {
        XCTAssertEqual(
            parse("https://github.com/owner/repo/blob/main/Sources/App.swift#L10-L20"),
            .file(fullName: "owner/repo", branch: nil,
                  branchPathSegments: ["main", "Sources", "App.swift"],
                  line: 10))
        XCTAssertEqual(
            parse("https://raw.githubusercontent.com/owner/repo/main/README.md"),
            .file(fullName: "owner/repo", branch: nil,
                  branchPathSegments: ["main", "README.md"], line: nil))
    }

    func testGitHubWebRejectsReservedAndForeign() {
        XCTAssertNil(parse("https://github.com/settings"))
        XCTAssertNil(parse("https://github.com/notifications"))
        XCTAssertNil(parse("https://example.com/owner/repo"))
        XCTAssertNil(parse("https://github.com/-bad-/repo"))
    }

    // MARK: - 剪贴板文本提取

    func testExtractFromClipboardText() {
        XCTAssertEqual(
            DeepLinkParser.extract(
                fromText: "看看这个 https://github.com/owner/repo/issues/3 很有用"),
            .issue(fullName: "owner/repo", number: 3, isPullRequest: false))
        XCTAssertEqual(
            DeepLinkParser.extract(fromText: "github.com/owner/repo"),
            .repository(fullName: "owner/repo"))
        XCTAssertEqual(
            DeepLinkParser.extract(fromText: "  owner/repo  "),
            .repository(fullName: "owner/repo"))
        XCTAssertEqual(
            DeepLinkParser.extract(fromText: "owner/repo.git"),
            .repository(fullName: "owner/repo"))
        XCTAssertNil(DeepLinkParser.extract(fromText: "没有链接的一段话"))
        XCTAssertNil(DeepLinkParser.extract(fromText: ""))
    }

    // MARK: - 分支/路径切分

    func testSplitBranchPathLongestMatch() {
        // 分支名含斜杠：最长前缀匹配胜出
        let split = DeepLinkParser.splitBranchPath(
            segments: ["feature", "login", "Sources", "App.swift"],
            branches: ["main", "feature", "feature/login"])
        XCTAssertEqual(split?.branch, "feature/login")
        XCTAssertEqual(split?.path, "Sources/App.swift")
    }

    func testSplitBranchPathFallbackAndTooShort() {
        let split = DeepLinkParser.splitBranchPath(
            segments: ["main", "README.md"], branches: ["dev"])
        XCTAssertEqual(split?.branch, "main")
        XCTAssertEqual(split?.path, "README.md")
        XCTAssertNil(DeepLinkParser.splitBranchPath(
            segments: ["main"], branches: ["main"]))
    }

    // MARK: - 模糊匹配与搜索历史

    func testFuzzyMatchRanking() {
        XCTAssertNotNil(FuzzyMatch.score(query: "pc", in: "PocketCommit"))
        XCTAssertNil(FuzzyMatch.score(query: "xyz", in: "PocketCommit"))
        XCTAssertEqual(FuzzyMatch.score(query: "", in: "anything"), 0)
        let ranked = FuzzyMatch.ranked(
            ["Liu-bits/video-view", "Liu-bits/PocketCommit", "other/tool"],
            query: "pocket") { $0 }
        XCTAssertEqual(ranked, ["Liu-bits/PocketCommit"])
        // 前缀命中排在中间命中前面
        let ordered = FuzzyMatch.ranked(
            ["my-commit-tool", "commitly"], query: "commit") { $0 }
        XCTAssertEqual(ordered.first, "commitly")
    }

    func testSearchHistoryRecording() {
        var list: [String] = []
        list = SearchHistoryLogic.recording("swift", into: list)
        list = SearchHistoryLogic.recording("PocketCommit", into: list)
        list = SearchHistoryLogic.recording("SWIFT", into: list)
        XCTAssertEqual(list, ["SWIFT", "PocketCommit"])
        XCTAssertEqual(SearchHistoryLogic.recording("  ", into: list), list)
        let capped = (1...20).reduce([String]()) {
            SearchHistoryLogic.recording("q\($1)", into: $0)
        }
        XCTAssertEqual(capped.count, SearchHistoryLogic.limit)
        XCTAssertEqual(capped.first, "q20")
    }
}
