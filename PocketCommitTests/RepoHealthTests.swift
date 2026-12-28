import XCTest
@testable import PocketCommit

final class RepoHealthTests: XCTestCase {

    // MARK: - 健康检查

    func testHealthFullRepoScores100() {
        let paths = [
            "README.md", "LICENSE", ".github/CONTRIBUTING.md",
            "CODE_OF_CONDUCT.md", ".github/SECURITY.md",
            ".github/ISSUE_TEMPLATE/bug.md",
            ".github/pull_request_template.md", ".github/CODEOWNERS",
            "SUPPORT.md", "CHANGELOG.md", ".github/FUNDING.yml",
            ".gitignore", "Sources/App.swift"
        ]
        let items = RepoHealthLogic.evaluate(existingPaths: paths)
        XCTAssertEqual(items.count, 12)
        XCTAssertTrue(items.allSatisfy(\.isPresent))
        XCTAssertEqual(RepoHealthLogic.score(items: items), 100)
        XCTAssertTrue(RepoHealthLogic.missingByPriority(items: items).isEmpty)
    }

    func testHealthEmptyRepoScores0() {
        let items = RepoHealthLogic.evaluate(existingPaths: ["main.swift"])
        XCTAssertTrue(items.allSatisfy { !$0.isPresent })
        XCTAssertEqual(RepoHealthLogic.score(items: items), 0)
        // 必需项排最前
        let missing = RepoHealthLogic.missingByPriority(items: items)
        XCTAssertEqual(missing.first?.id, "readme")
        XCTAssertEqual(missing[1].id, "license")
    }

    func testHealthCaseInsensitiveAndVariants() {
        let items = RepoHealthLogic.evaluate(existingPaths: [
            "readme.rst", "Docs/Licence.txt", ".github/code-of-conduct.md",
            "HISTORY.md", "copying"
        ])
        let byId = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        XCTAssertEqual(byId["readme"]?.foundPath, "readme.rst")
        XCTAssertEqual(byId["license"]?.foundPath, "Docs/Licence.txt")
        XCTAssertTrue(byId["code-of-conduct"]?.isPresent ?? false)
        XCTAssertTrue(byId["changelog"]?.isPresent ?? false)
    }

    func testHealthDirectoryTemplates() {
        let items = RepoHealthLogic.evaluate(existingPaths: [
            ".github/ISSUE_TEMPLATE/config.yml",
            ".github/PULL_REQUEST_TEMPLATE/feature.md"
        ])
        let byId = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        XCTAssertTrue(byId["issue-templates"]?.isPresent ?? false)
        XCTAssertTrue(byId["pr-template"]?.isPresent ?? false)
        // 深层同名文件不算（只认根目录/.github/docs 三处）
        let deep = RepoHealthLogic.evaluate(
            existingPaths: ["sub/README.md", "a/b/LICENSE"])
        XCTAssertTrue(deep.allSatisfy { !$0.isPresent })
    }

    func testHealthScoreWeightsAndGrades() {
        // 只有 README+LICENSE：40 分权重 / 总权重
        let items = RepoHealthLogic.evaluate(
            existingPaths: ["README.md", "LICENSE"])
        let score = RepoHealthLogic.score(items: items)
        let total = items.reduce(0) { $0 + $1.weight }
        XCTAssertEqual(score, Int((40.0 / Double(total) * 100).rounded()))
        XCTAssertEqual(RepoHealthLogic.score(items: []), 0)
        XCTAssertEqual(RepoHealthLogic.gradeKey(score: 100), "很完整")
        XCTAssertEqual(RepoHealthLogic.gradeKey(score: 70), "不错")
        XCTAssertEqual(RepoHealthLogic.gradeKey(score: 40), "还可以补")
        XCTAssertEqual(RepoHealthLogic.gradeKey(score: 0), "缺得比较多")
    }

    // MARK: - 模板预览

    func testIssueTemplateFields() {
        let template = IssueTemplate(
            path: ".github/ISSUE_TEMPLATE/bug.md", name: "Bug",
            about: "报告问题", titlePrefix: "[Bug] ",
            labels: ["bug", "triage"], assignees: ["alice"],
            body: "复现步骤", isForm: false)
        let fields = TemplatePreviewLogic.issueTemplateFields(template)
        XCTAssertEqual(fields.count, 3)
        XCTAssertEqual(fields[0].value, "[Bug] ")
        XCTAssertEqual(fields[1].value, "bug, triage")
        let bare = IssueTemplate(
            path: "x.md", name: "X", about: "", titlePrefix: "",
            labels: [], assignees: [], body: "", isForm: false)
        XCTAssertTrue(TemplatePreviewLogic.issueTemplateFields(bare).isEmpty)
        XCTAssertEqual(TemplatePreviewLogic.bodyCharacterCount("  abc \n"), 3)
        XCTAssertEqual(TemplatePreviewLogic.bodyCharacterCount(""), 0)
    }

    func testPullRequestTemplateDisplayName() {
        let template = PullRequestTemplate(
            path: ".github/PULL_REQUEST_TEMPLATE/feature_request.md",
            body: "内容")
        XCTAssertEqual(template.displayName, "feature request")
        XCTAssertEqual(template.id, template.path)
    }

    // MARK: - 签名验证详情

    func testVerificationCategories() {
        XCTAssertEqual(VerificationDetailLogic.category(
            verified: true, reason: "valid"), .verified)
        XCTAssertEqual(VerificationDetailLogic.category(
            verified: false, reason: "unsigned"), .unsigned)
        XCTAssertEqual(VerificationDetailLogic.category(
            verified: false, reason: "unknown_key"), .problem)
        XCTAssertEqual(VerificationDetailLogic.category(
            verified: false, reason: "expired_key"), .problem)
        XCTAssertEqual(VerificationDetailLogic.category(
            verified: false, reason: "something_new"), .unknown)
    }

    func testVerificationExplanations() {
        for reason in ["valid", "unsigned", "unknown_key", "bad_email",
                       "unverified_email", "expired_key", "revoked_key",
                       "not_signing_key", "malformed_signature", "invalid",
                       "no_user", "unknown_signature_type",
                       "gpgverify_unavailable", "gpgverify_error"] {
            XCTAssertNotNil(
                VerificationDetailLogic.explanationKey(reason: reason),
                reason)
        }
        XCTAssertNil(VerificationDetailLogic.explanationKey(
            reason: "something_new"))
    }

    func testSignatureTypeDetection() {
        XCTAssertEqual(VerificationDetailLogic.signatureType(
            signature: "-----BEGIN PGP SIGNATURE-----\nabc"), "GPG")
        XCTAssertEqual(VerificationDetailLogic.signatureType(
            signature: "-----BEGIN SSH SIGNATURE-----\nabc"), "SSH")
        XCTAssertEqual(VerificationDetailLogic.signatureType(
            signature: "-----BEGIN PKCS7-----\nabc"), "S/MIME")
        XCTAssertNil(VerificationDetailLogic.signatureType(signature: "abc"))
        XCTAssertNil(VerificationDetailLogic.signatureType(signature: nil))
        XCTAssertNil(VerificationDetailLogic.signatureType(signature: ""))
    }

    func testSignatureLineCount() {
        XCTAssertEqual(VerificationDetailLogic.signatureLineCount(
            signature: "a\n\nb\n  \nc"), 3)
        XCTAssertEqual(VerificationDetailLogic.signatureLineCount(
            signature: nil), 0)
        XCTAssertEqual(VerificationDetailLogic.signatureLineCount(
            signature: ""), 0)
    }
}
