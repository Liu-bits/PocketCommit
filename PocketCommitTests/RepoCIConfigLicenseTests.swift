import XCTest
@testable import PocketCommit

final class RepoCIConfigLicenseTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testClassifyCIProviders() {
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: ".github/workflows/build.yml")?.provider, "GitHub Actions")
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: ".github/workflows/build.yml")?.kind, .workflow)
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: ".github/actions/setup/action.yaml")?.kind, .config)
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: ".gitlab-ci.yml")?.provider, "GitLab CI")
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: ".gitlab/ci/test.yml")?.kind, .config)
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: ".circleci/config.yml")?.provider, "CircleCI")
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: "Jenkinsfile")?.provider, "Jenkins")
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: "Jenkinsfile.release")?.kind, .pipeline)
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: "azure-pipelines.yaml")?.provider, "Azure Pipelines")
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: "ci_scripts/ci_post_clone.sh")?.kind, .script)
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: ".woodpecker/test.yml")?.provider, "Woodpecker CI")
    }

    func testClassifyCIRejectsGuesses() {
        // 嵌套在 workflows 子目录里 GitHub 不会运行，不冒充工作流
        XCTAssertNil(RepoCIConfigLogic.classify(
            path: ".github/workflows/nested/build.yml"))
        // 通用文件名不猜是哪家 CI
        XCTAssertNil(RepoCIConfigLogic.classify(path: "pipeline.yml"))
        XCTAssertNil(RepoCIConfigLogic.classify(path: "ci/config.yml"))
        XCTAssertNil(RepoCIConfigLogic.classify(path: ".github/dependabot.yml"))
        XCTAssertNil(RepoCIConfigLogic.classify(path: "scripts/ci_build.sh"))
    }

    func testSummarizeCIGroupsAndVendored() {
        let s = RepoCIConfigLogic.summarize(entries: [
            entry(".github/workflows/build.yml", 200),
            entry(".github/workflows/release.yaml", 300),
            entry(".gitlab-ci.yml", 100),
            entry("node_modules/foo/.github/workflows/x.yml", 100),
            entry("src/main.swift", 100),
            entry("sub", nil, type: "commit"),
        ])
        XCTAssertEqual(s.fileCount, 3)
        XCTAssertEqual(s.workflowCount, 2)
        XCTAssertEqual(s.vendoredExcluded, 1)
        XCTAssertEqual(s.groups.first?.provider, "GitHub Actions")
        XCTAssertEqual(s.groups.first?.totalBytes, 500)
    }

    func testClassifyLicenseFiles() {
        XCTAssertEqual(RepoLicenseFilesLogic.classify(path: "LICENSE")?.kind,
                       .license)
        XCTAssertNil(RepoLicenseFilesLogic.classify(path: "LICENSE")?.hint)
        XCTAssertEqual(RepoLicenseFilesLogic.classify(
            path: "LICENSE-MIT")?.hint, "MIT")
        XCTAssertEqual(RepoLicenseFilesLogic.classify(
            path: "LICENSE.Apache-2.0.txt")?.hint, "Apache-2.0")
        XCTAssertEqual(RepoLicenseFilesLogic.classify(
            path: "MIT-LICENSE.md")?.hint, "MIT")
        XCTAssertEqual(RepoLicenseFilesLogic.classify(
            path: "COPYING.GPL-3.0")?.hint, "GPL-3.0")
        XCTAssertEqual(RepoLicenseFilesLogic.classify(path: "NOTICE")?.kind,
                       .notice)
        XCTAssertEqual(RepoLicenseFilesLogic.classify(
            path: "LICENSES/Apache-2.0.txt")?.hint, "Apache-2.0")
        XCTAssertEqual(RepoLicenseFilesLogic.classify(
            path: "docs/licence.rst")?.kind, .license)
    }

    func testClassifyLicenseRejectsSourceFiles() {
        XCTAssertNil(RepoLicenseFilesLogic.classify(path: "src/license.py"))
        XCTAssertNil(RepoLicenseFilesLogic.classify(path: "license_test.go"))
        XCTAssertNil(RepoLicenseFilesLogic.classify(
            path: "license-checker.json"))
        XCTAssertNil(RepoLicenseFilesLogic.classify(
            path: "LICENSES/README.md"))
        XCTAssertNil(RepoLicenseFilesLogic.classify(path: "NOTICE.md.bak"))
    }

    func testSummarizeLicenseRootSubdirAndVendored() {
        let s = RepoLicenseFilesLogic.summarize(entries: [
            entry("LICENSE-MIT", 100),
            entry("LICENSE-APACHE-2.0", 200),
            entry("NOTICE", 50),
            entry("vendor-lib/LICENSE", 100),
            entry("node_modules/foo/LICENSE", 100),
        ])
        XCTAssertEqual(s.rootLicenseCount, 2)
        XCTAssertTrue(s.multipleRootLicenses)
        XCTAssertFalse(s.missingRootLicense)
        XCTAssertEqual(s.subdirectoryCount, 1)
        XCTAssertEqual(s.noticeCount, 1)
        XCTAssertEqual(s.vendoredExcluded, 1)
        XCTAssertEqual(s.hints, ["Apache-2.0", "MIT"])
        // 根目录排在子目录前
        XCTAssertEqual(s.files.last?.path, "vendor-lib/LICENSE")
    }

    func testSummarizeLicenseMissingRootAndReuseDir() {
        let onlyNotice = RepoLicenseFilesLogic.summarize(entries: [
            entry("NOTICE", 50),
            entry("sub/LICENSE", 100),
        ])
        XCTAssertTrue(onlyNotice.missingRootLicense)
        XCTAssertEqual(onlyNotice.rootLicenseCount, 0)

        // REUSE 风格根目录 LICENSES/ 不误报缺许可证
        let reuse = RepoLicenseFilesLogic.summarize(entries: [
            entry("LICENSES/MIT.txt", 100),
        ])
        XCTAssertEqual(reuse.rootLicenseCount, 1)
        XCTAssertFalse(reuse.missingRootLicense)
        XCTAssertEqual(reuse.files.first?.scope, .root)
    }
}
