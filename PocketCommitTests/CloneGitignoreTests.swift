import XCTest
@testable import PocketCommit

final class CloneGitignoreTests: XCTestCase {

    // MARK: - 克隆命令

    func testCloneHTTPSDefaultOmitsBranchAndDirectory() {
        XCTAssertEqual(
            CloneCommandLogic.command(
                fullName: "Liu-bits/PocketCommit", method: .https,
                branch: "main", defaultBranch: "main",
                depth: nil, directory: "PocketCommit",
                recurseSubmodules: false),
            "git clone https://github.com/Liu-bits/PocketCommit.git")
    }

    func testCloneSSHWithBranchDepthSubmodulesDirectory() {
        XCTAssertEqual(
            CloneCommandLogic.command(
                fullName: "octo/hello", method: .ssh,
                branch: "feature/x", defaultBranch: "main",
                depth: 5, directory: "my-copy",
                recurseSubmodules: true),
            "git clone --branch feature/x --depth 5 --recurse-submodules "
                + "git@github.com:octo/hello.git my-copy")
    }

    func testCloneGHFlagsAfterDoubleDash() {
        XCTAssertEqual(
            CloneCommandLogic.command(
                fullName: "octo/hello", method: .gh,
                branch: "dev", defaultBranch: "main",
                depth: 1, directory: "hello",
                recurseSubmodules: false),
            "gh repo clone octo/hello -- --branch dev --depth 1")
        // 没额外参数时不带 --
        XCTAssertEqual(
            CloneCommandLogic.command(
                fullName: "octo/hello", method: .gh,
                branch: "main", defaultBranch: "main",
                depth: nil, directory: "",
                recurseSubmodules: false),
            "gh repo clone octo/hello")
    }

    func testCloneRejectsInvalidAndQuotesDirectory() {
        // 仓库名拼不出 / 分支非法 / 目录含斜杠或以 - 开头 → nil
        XCTAssertNil(CloneCommandLogic.command(
            fullName: "noslash", method: .https, branch: "main",
            defaultBranch: "main", depth: nil, directory: "",
            recurseSubmodules: false))
        XCTAssertNil(CloneCommandLogic.command(
            fullName: "octo/hello", method: .https, branch: "bad branch",
            defaultBranch: "main", depth: nil, directory: "",
            recurseSubmodules: false))
        XCTAssertNil(CloneCommandLogic.command(
            fullName: "octo/hello", method: .https, branch: "main",
            defaultBranch: "main", depth: nil, directory: "a/b",
            recurseSubmodules: false))
        XCTAssertNil(CloneCommandLogic.command(
            fullName: "octo/hello", method: .https, branch: "main",
            defaultBranch: "main", depth: nil, directory: "-rf",
            recurseSubmodules: false))
        // 目录名带空格要单引号包裹，内部单引号转义
        XCTAssertEqual(
            CloneCommandLogic.command(
                fullName: "octo/hello", method: .https, branch: "main",
                defaultBranch: "main", depth: nil, directory: "my copy",
                recurseSubmodules: false),
            "git clone https://github.com/octo/hello.git 'my copy'")
        XCTAssertEqual(CloneCommandLogic.shellQuote("a'b"), "'a'\\''b'")
        XCTAssertEqual(CloneCommandLogic.shellQuote("plain-1.2"), "plain-1.2")
        XCTAssertTrue(CloneCommandLogic.isValidDirectory("my-repo"))
        XCTAssertFalse(CloneCommandLogic.isValidDirectory(".."))
        XCTAssertFalse(CloneCommandLogic.isValidDirectory(""))
    }

    // MARK: - .gitignore 生成

    func testGitignoreGenerateDedupesAcrossTemplates() {
        // node 与 python 都有 dist/，只出现一次；顺序按目录
        let text = GitignoreLogic.generate(
            selectedIDs: ["python", "node"], customText: "")
        XCTAssertTrue(text.hasPrefix("# Node.js\n"))
        XCTAssertEqual(text.components(separatedBy: "dist/\n").count - 1, 1)
        XCTAssertTrue(text.contains("# Python\n"))
        XCTAssertTrue(text.hasSuffix("\n"))
        // 什么都没选 → 空串
        XCTAssertEqual(GitignoreLogic.generate(selectedIDs: [],
                                               customText: "  \n"), "")
    }

    func testGitignoreCustomLinesAndDedupe() {
        let text = GitignoreLogic.generate(
            selectedIDs: ["macos"],
            customText: "*.log\n\n  .DS_Store  \n# 我的注释\n")
        XCTAssertTrue(text.contains("# Custom\n*.log\n"))
        // .DS_Store 已在 macOS 模板里，自定义段不再重复
        XCTAssertEqual(text.components(separatedBy: ".DS_Store").count - 1, 1)
        XCTAssertTrue(text.contains("# 我的注释"))
        XCTAssertEqual(GitignoreLogic.parseCustom(" a \n\n# c\n"),
                       ["a", "# c"])
    }

    func testGitignoreMergeOnlyAppendsNewPatterns() {
        let existing = "node_modules/\n*.log\n"
        let generated = GitignoreLogic.generate(
            selectedIDs: ["node"], customText: "*.log")
        let merged = GitignoreLogic.merged(existing: existing,
                                           generated: generated)
        XCTAssertTrue(merged.hasPrefix(existing))
        XCTAssertTrue(merged.contains("# PocketCommit\n"))
        XCTAssertTrue(merged.contains("dist/\n"))
        // 已有规则不重复追加
        XCTAssertEqual(merged.components(separatedBy: "node_modules/")
            .count - 1, 1)
        XCTAssertEqual(merged.components(separatedBy: "*.log").count - 1, 1)
        // 全都有了 → 原样返回，不制造改动
        let all = GitignoreLogic.merged(existing: merged,
                                        generated: generated)
        XCTAssertEqual(all, merged)
        // 空文件合并 = 带头生成
        let fromEmpty = GitignoreLogic.merged(existing: "",
                                              generated: "a/\nb/\n")
        XCTAssertEqual(fromEmpty, "# PocketCommit\na/\nb/\n")
    }

    func testGitignoreCatalogSaneAndCounts() {
        let ids = GitignoreLogic.catalog.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for template in GitignoreLogic.catalog {
            XCTAssertFalse(template.patterns.isEmpty, template.id)
            XCTAssertEqual(Set(template.patterns).count,
                           template.patterns.count, template.id)
        }
        XCTAssertEqual(GitignoreLogic.patternCount(
            in: "# 注释\n\na/\nb/\na/\n"), 2)
        XCTAssertEqual(GitignoreLogic.existingPatterns(
            in: "# c\n*.log\n"), ["*.log"])
    }
}
