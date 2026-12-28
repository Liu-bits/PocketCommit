import XCTest
@testable import PocketCommit

final class TemplateCodeOwnersTests: XCTestCase {

    // MARK: - 模板目录

    func testCatalogValuesValid() {
        XCTAssertTrue(RepoTemplateCatalog.isValidGitignore(""))
        XCTAssertTrue(RepoTemplateCatalog.isValidGitignore("Swift"))
        XCTAssertFalse(RepoTemplateCatalog.isValidGitignore("swift"))
        XCTAssertTrue(RepoTemplateCatalog.isValidLicense("agpl-3.0"))
        XCTAssertFalse(RepoTemplateCatalog.isValidLicense("AGPL-3.0"))
        let gitignoreValues = RepoTemplateCatalog.gitignoreOptions.map(\.value)
        XCTAssertEqual(Set(gitignoreValues).count, gitignoreValues.count)
        let licenseValues = RepoTemplateCatalog.licenseOptions.map(\.value)
        XCTAssertEqual(Set(licenseValues).count, licenseValues.count)
    }

    // MARK: - Issue 模板

    func testMarkdownTemplateFrontmatter() {
        let content = """
        ---
        name: Bug 报告
        about: 报告一个问题
        title: "[Bug] "
        labels: bug, help wanted
        assignees: alice, bob
        ---

        ## 复现步骤

        1.
        """
        let template = IssueTemplateParser.parse(
            path: ".github/ISSUE_TEMPLATE/bug.md", content: content)
        XCTAssertEqual(template.name, "Bug 报告")
        XCTAssertEqual(template.about, "报告一个问题")
        XCTAssertEqual(template.titlePrefix, "[Bug] ")
        XCTAssertEqual(template.labels, ["bug", "help wanted"])
        XCTAssertEqual(template.assignees, ["alice", "bob"])
        XCTAssertTrue(template.body.hasPrefix("## 复现步骤"))
        XCTAssertFalse(template.isForm)
    }

    func testMarkdownTemplateNoFrontmatter() {
        let template = IssueTemplateParser.parse(
            path: ".github/ISSUE_TEMPLATE/feature-request.md",
            content: "想要什么功能？")
        XCTAssertEqual(template.name, "feature request")
        XCTAssertEqual(template.body, "想要什么功能？")
        XCTAssertTrue(template.labels.isEmpty)
    }

    func testFormTemplateTopLevelOnly() {
        let content = """
        name: 功能建议
        description: 提一个新功能
        title: "[Feature] "
        labels: [enhancement, "good first issue"]
        body:
          - type: textarea
            attributes:
              label: 描述
              description: 这是嵌套字段不该被当成模板说明
        """
        let template = IssueTemplateParser.parse(
            path: ".github/ISSUE_TEMPLATE/feature.yml", content: content)
        XCTAssertEqual(template.name, "功能建议")
        XCTAssertEqual(template.about, "提一个新功能")
        XCTAssertEqual(template.labels, ["enhancement", "good first issue"])
        XCTAssertTrue(template.isForm)
        XCTAssertTrue(template.body.isEmpty)
    }

    func testBlankIssuesConfig() {
        XCTAssertTrue(IssueTemplateParser.blankIssuesEnabled(
            configContent: "blank_issues_enabled: true"))
        XCTAssertFalse(IssueTemplateParser.blankIssuesEnabled(
            configContent: "blank_issues_enabled: false\ncontact_links: []"))
        XCTAssertTrue(IssueTemplateParser.blankIssuesEnabled(
            configContent: "contact_links: []"))
    }

    func testIsTemplateFile() {
        XCTAssertTrue(IssueTemplateParser.isTemplateFile(path: "a/bug.md"))
        XCTAssertTrue(IssueTemplateParser.isTemplateFile(path: "a/form.yml"))
        XCTAssertFalse(IssueTemplateParser.isTemplateFile(path: "a/config.yml"))
        XCTAssertFalse(IssueTemplateParser.isTemplateFile(path: "a/readme.txt"))
    }

    func testSplitListForms() {
        XCTAssertEqual(IssueTemplateParser.splitList(nil), [])
        XCTAssertEqual(IssueTemplateParser.splitList("bug"), ["bug"])
        XCTAssertEqual(IssueTemplateParser.splitList("'a', \"b\""), ["a", "b"])
    }

    // MARK: - CODEOWNERS

    func testCodeOwnersParse() {
        let content = """
        # 注释行
        *       @alice

        /docs/  @org/docs-team @bob
        *.swift @carol # 行尾注释
        没有所有者的行
        /bad/   not-an-owner
        """
        let rules = CodeOwnersParser.parse(content)
        XCTAssertEqual(rules.count, 3)
        XCTAssertEqual(rules[0].pattern, "*")
        XCTAssertEqual(rules[1].owners, ["@org/docs-team", "@bob"])
        XCTAssertEqual(rules[2].owners, ["@carol"])
        XCTAssertEqual(rules[2].lineNumber, 5)
    }

    func testCodeOwnersLastMatchWins() {
        let rules = CodeOwnersParser.parse("""
        * @alice
        *.swift @carol
        /Sources/Core/ @dave
        """)
        XCTAssertEqual(CodeOwnersParser.owners(
            forPath: "README.md", rules: rules), ["@alice"])
        XCTAssertEqual(CodeOwnersParser.owners(
            forPath: "Sources/App.swift", rules: rules), ["@carol"])
        XCTAssertEqual(CodeOwnersParser.owners(
            forPath: "Sources/Core/Engine.swift", rules: rules), ["@dave"])
        XCTAssertEqual(CodeOwnersParser.owners(
            forPath: "docs/guide.md", rules: rules), ["@alice"])
    }

    func testCodeOwnersPatternMatching() {
        XCTAssertTrue(CodeOwnersParser.matches(
            pattern: "/docs/", path: "docs/a.md"))
        XCTAssertFalse(CodeOwnersParser.matches(
            pattern: "/docs/", path: "src/docs/a.md"))
        XCTAssertTrue(CodeOwnersParser.matches(
            pattern: "docs/", path: "src/docs/a.md"))
        XCTAssertTrue(CodeOwnersParser.matches(
            pattern: "/README.md", path: "README.md"))
        XCTAssertFalse(CodeOwnersParser.matches(
            pattern: "/README.md", path: "docs/README.md"))
        XCTAssertTrue(CodeOwnersParser.matches(
            pattern: "README.md", path: "docs/README.md"))
        XCTAssertTrue(CodeOwnersParser.matches(
            pattern: "src/**/*.swift", path: "src/a/b.swift"))
        XCTAssertTrue(CodeOwnersParser.matches(
            pattern: "src/**/*.swift", path: "src/b.swift"))
        XCTAssertFalse(CodeOwnersParser.matches(
            pattern: "src/*.swift", path: "src/a/b.swift"))
        XCTAssertFalse(CodeOwnersParser.matches(
            pattern: "*.swift", path: "App.kt"))
    }

    func testCodeOwnersEmailOwner() {
        let rules = CodeOwnersParser.parse("/legal/ legal@example.com")
        XCTAssertEqual(rules.first?.owners, ["legal@example.com"])
        XCTAssertTrue(CodeOwnersParser.isValidOwner("@org/team-name"))
        XCTAssertFalse(CodeOwnersParser.isValidOwner("@"))
        XCTAssertFalse(CodeOwnersParser.isValidOwner("plainword"))
    }

    func testRepoContentEntryDecoding() throws {
        let json = """
        [{"name":"bug.md","path":".github/ISSUE_TEMPLATE/bug.md",
          "type":"file","size":123},
         {"name":"workflows","path":".github/workflows","type":"dir","size":0}]
        """
        let entries = try JSONDecoder().decode(
            [RepoContentEntry].self, from: Data(json.utf8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].size, 123)
        XCTAssertEqual(entries[1].type, "dir")
    }
}
