import XCTest
@testable import PocketCommit

final class BadgeTests: XCTestCase {

    func testBadgeURLs() {
        XCTAssertEqual(
            BadgeLogic.badgeURL(kind: .stars, fullName: "octocat/hello",
                                branch: "main", style: .flatSquare),
            "https://img.shields.io/github/stars/octocat/hello"
                + "?style=flat-square")
        XCTAssertEqual(
            BadgeLogic.badgeURL(kind: .release, fullName: "octocat/hello",
                                branch: "main", style: .flat),
            "https://img.shields.io/github/v/release/octocat/hello"
                + "?style=flat")
        // 分支名带斜杠要编码，不能把路径撑开
        XCTAssertEqual(
            BadgeLogic.badgeURL(kind: .lastCommit,
                                fullName: "octocat/hello",
                                branch: "feat/x", style: .social),
            "https://img.shields.io/github/last-commit/octocat/hello"
                + "/feat%2Fx?style=social")
        // 分支为空不带分支段
        XCTAssertEqual(
            BadgeLogic.badgeURL(kind: .lastCommit,
                                fullName: "octocat/hello",
                                branch: " ", style: .flat),
            "https://img.shields.io/github/last-commit/octocat/hello"
                + "?style=flat")
        // 全名不合法拼不出
        XCTAssertNil(BadgeLogic.badgeURL(kind: .stars, fullName: "hello",
                                         branch: "main", style: .flat))
    }

    func testWorkflowBadge() {
        XCTAssertTrue(BadgeLogic.isValidWorkflowFile("build.yml"))
        XCTAssertTrue(BadgeLogic.isValidWorkflowFile("ci.yaml"))
        XCTAssertFalse(BadgeLogic.isValidWorkflowFile("build"))
        XCTAssertFalse(BadgeLogic.isValidWorkflowFile("a/b.yml"))
        XCTAssertFalse(BadgeLogic.isValidWorkflowFile("my build.yml"))
        XCTAssertFalse(BadgeLogic.isValidWorkflowFile(""))
        XCTAssertFalse(BadgeLogic.isValidWorkflowFile(".yml"))
        XCTAssertFalse(BadgeLogic.isValidWorkflowFile("..yaml"))
        // 非 ASCII 分支名必须百分号编码，不能原样进链接
        XCTAssertEqual(BadgeLogic.encodeSegment("功能/登录"),
                       "%E5%8A%9F%E8%83%BD%2F%E7%99%BB%E5%BD%95")
        XCTAssertEqual(
            BadgeLogic.badgeURL(kind: .workflow,
                                fullName: "octocat/hello", branch: "main",
                                workflowFile: "build.yml",
                                style: .flatSquare),
            "https://github.com/octocat/hello/actions/workflows/"
                + "build.yml/badge.svg?branch=main")
        XCTAssertNil(BadgeLogic.badgeURL(
            kind: .workflow, fullName: "octocat/hello", branch: "main",
            workflowFile: "nope", style: .flat))
    }

    func testSnippets() {
        XCTAssertEqual(
            BadgeLogic.snippet(kind: .stars, fullName: "octocat/hello",
                               branch: "main", style: .flatSquare,
                               format: .markdown),
            "[![GitHub stars](https://img.shields.io/github/stars"
                + "/octocat/hello?style=flat-square)]"
                + "(https://github.com/octocat/hello)")
        XCTAssertEqual(
            BadgeLogic.snippet(kind: .issues, fullName: "octocat/hello",
                               branch: "main", style: .flat,
                               format: .html),
            "<a href=\"https://github.com/octocat/hello/issues\">"
                + "<img src=\"https://img.shields.io/github/issues"
                + "/octocat/hello?style=flat\" alt=\"GitHub issues\"></a>")
        // 工作流文件名不合法时 snippet 为 nil，不拼假代码
        XCTAssertNil(BadgeLogic.snippet(
            kind: .workflow, fullName: "octocat/hello", branch: "main",
            workflowFile: "", style: .flat, format: .markdown))
    }

    func testCombinedAndDefaults() {
        let combined = BadgeLogic.combinedSnippet(
            kinds: [.stars, .license], fullName: "octocat/hello",
            branch: "main", style: .flatSquare, format: .markdown)
        XCTAssertTrue(combined.contains("github/stars/octocat/hello"))
        XCTAssertTrue(combined.contains("github/license/octocat/hello"))
        XCTAssertTrue(combined.contains(") ["))
        // 拼不出的跳过，其余照常
        let partial = BadgeLogic.combinedSnippet(
            kinds: [.workflow, .stars], fullName: "octocat/hello",
            branch: "main", workflowFile: "bad", style: .flat,
            format: .markdown)
        XCTAssertFalse(partial.contains("badge.svg"))
        XCTAssertTrue(partial.contains("github/stars"))
        // 默认勾选只有常用四个
        XCTAssertEqual(BadgeKind.allCases.filter(\.defaultSelected),
                       [.stars, .forks, .lastCommit, .license])
    }

    func testLinkURLs() {
        XCTAssertEqual(
            BadgeLogic.linkURL(kind: .pullRequests,
                               fullName: "octocat/hello"),
            "https://github.com/octocat/hello/pulls")
        XCTAssertEqual(
            BadgeLogic.linkURL(kind: .workflow,
                               fullName: "octocat/hello",
                               workflowFile: "build.yml"),
            "https://github.com/octocat/hello/actions/workflows/build.yml")
        XCTAssertEqual(
            BadgeLogic.linkURL(kind: .workflow,
                               fullName: "octocat/hello",
                               workflowFile: "bad"),
            "https://github.com/octocat/hello/actions")
    }
}
