import XCTest
@testable import PocketCommit

final class CommitMessageTests: XCTestCase {
    func testBuildTemplate() {
        XCTAssertEqual(
            CommitMessageLogic.build(type: .feat, scope: "editor",
                                     breaking: false, subject: "加跳转到行"),
            "feat(editor): 加跳转到行")
        XCTAssertEqual(
            CommitMessageLogic.build(type: .fix, scope: "", breaking: true,
                                     subject: "改接口", body: "旧字段删了",
                                     footer: "BREAKING CHANGE: 字段改名"),
            "fix!: 改接口\n\n旧字段删了\n\nBREAKING CHANGE: 字段改名")
        XCTAssertNil(CommitMessageLogic.build(
            type: .feat, scope: "", breaking: false, subject: "  "))
        XCTAssertNil(CommitMessageLogic.build(
            type: .feat, scope: "a:b", breaking: false, subject: "x"))
    }

    func testScopeValidation() {
        XCTAssertTrue(CommitMessageLogic.isValidScope(""))
        XCTAssertTrue(CommitMessageLogic.isValidScope("editor"))
        XCTAssertFalse(CommitMessageLogic.isValidScope("a(b)"))
        XCTAssertFalse(CommitMessageLogic.isValidScope(String(repeating: "a", count: 31)))
    }

    func testParseHeader() {
        let parsed = CommitMessageLogic.parseHeader("feat(editor)!: 加功能\n\n正文")
        XCTAssertEqual(parsed?.type, "feat")
        XCTAssertEqual(parsed?.scope, "editor")
        XCTAssertEqual(parsed?.breaking, true)
        XCTAssertEqual(parsed?.subject, "加功能")
        XCTAssertNil(CommitMessageLogic.parseHeader("普通一句话: 带冒号也行"))
        XCTAssertNil(CommitMessageLogic.parseHeader("没有冒号"))
    }

    func testLintCleanAndPlain() {
        XCTAssertTrue(CommitMessageLogic.lint("feat: 加跳转到行").isEmpty)
        XCTAssertTrue(CommitMessageLogic.lint("更新了编辑器").isEmpty)
        XCTAssertEqual(CommitMessageLogic.lint("  ").first?.kind, .emptySubject)
    }

    func testLintIssues() {
        let long = String(repeating: "字", count: 80)
        XCTAssertTrue(CommitMessageLogic.lint(long).contains {
            if case .subjectTooLong = $0.kind { return true }; return false
        })
        XCTAssertTrue(CommitMessageLogic.lint("修好了。").contains {
            $0.kind == .subjectEndsWithPeriod
        })
        XCTAssertTrue(CommitMessageLogic.lint("unknown: x").contains {
            $0.kind == .unknownType("unknown")
        })
        XCTAssertTrue(CommitMessageLogic.lint("feat!: 改接口").contains {
            $0.kind == .breakingWithoutFooter
        })
        XCTAssertTrue(CommitMessageLogic.lint("标题\n正文没空行").contains {
            $0.kind == .missingBlankLineAfterSubject
        })
        XCTAssertTrue(CommitMessageLogic.lint("WIP").contains {
            $0.kind == .wipSubject
        })
    }

    func testSuggestType() {
        XCTAssertEqual(CommitMessageLogic.suggestType(
            paths: ["README.md", "docs/guide.md"]), .docs)
        XCTAssertEqual(CommitMessageLogic.suggestType(
            paths: ["Tests/FooTests.swift"]), .test)
        XCTAssertEqual(CommitMessageLogic.suggestType(
            paths: [".github/workflows/build.yml"]), .ci)
        XCTAssertEqual(CommitMessageLogic.suggestType(
            paths: ["Package.swift"]), .build)
        XCTAssertNil(CommitMessageLogic.suggestType(
            paths: ["README.md", "Sources/App.swift"]))
        XCTAssertNil(CommitMessageLogic.suggestType(paths: []))
        // 子串误判回归：latest 含 test、special 含 spec 都不是测试文件
        XCTAssertNil(CommitMessageLogic.suggestType(
            paths: ["Sources/latest.swift"]))
        XCTAssertNil(CommitMessageLogic.suggestType(
            paths: ["Sources/special.swift"]))
        XCTAssertEqual(CommitMessageLogic.suggestType(
            paths: ["Sources/FooTests.swift", "tests/bar.py"]), .test)
        XCTAssertEqual(CommitMessageLogic.suggestType(
            paths: ["src/foo.test.ts"]), .test)
        // 空 scope / scope 带括号不是合法头行
        XCTAssertNil(CommitMessageLogic.parseHeader("feat(): x"))
        XCTAssertNil(CommitMessageLogic.parseHeader("feat(a(b)): x"))
        XCTAssertFalse(CommitMessageLogic.isValidScope("a!b"))
    }
}
