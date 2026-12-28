import XCTest
@testable import PocketCommit

final class RepoConfigFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testClassifyCommonConfigs() {
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".gitignore"),
                       .versionControl)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: "sub/.gitattributes"),
                       .versionControl)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".editorconfig"),
                       .editor)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".vscode/settings.json"),
                       .editor)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".swiftlint.yml"),
                       .formatLint)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".prettierrc.json"),
                       .formatLint)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: "eslint.config.mjs"),
                       .formatLint)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: "Dockerfile"),
                       .buildContainer)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: "Dockerfile.dev"),
                       .buildContainer)
        XCTAssertEqual(RepoConfigFilesLogic.classify(
            path: "docker-compose.override.yml"), .buildContainer)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: "Makefile"),
                       .buildContainer)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".nvmrc"),
                       .versionPin)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".tool-versions"),
                       .versionPin)
        XCTAssertEqual(RepoConfigFilesLogic.classify(
            path: ".github/dependabot.yml"), .github)
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".github/CODEOWNERS"),
                       .github)
    }

    func testClassifyRejectsGenericAndMisplaced() {
        // 通用名与错位文件不猜
        XCTAssertNil(RepoConfigFilesLogic.classify(path: "settings.json"))
        XCTAssertNil(RepoConfigFilesLogic.classify(path: "config.yml"))
        XCTAssertNil(RepoConfigFilesLogic.classify(path: "dependabot.yml"))
        XCTAssertNil(RepoConfigFilesLogic.classify(
            path: ".github/workflows/build.yml"))
        XCTAssertNil(RepoConfigFilesLogic.classify(path: "src/main.swift"))
        XCTAssertNil(RepoConfigFilesLogic.classify(
            path: "docker-compose.txt"))
    }

    func testEnvSecretRisk() {
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".env"),
                       .environment)
        XCTAssertTrue(RepoConfigFilesLogic.mayContainSecrets(path: ".env"))
        XCTAssertTrue(RepoConfigFilesLogic.mayContainSecrets(
            path: ".env.production"))
        XCTAssertFalse(RepoConfigFilesLogic.mayContainSecrets(
            path: ".env.example"))
        XCTAssertFalse(RepoConfigFilesLogic.mayContainSecrets(
            path: ".env.template"))
        XCTAssertFalse(RepoConfigFilesLogic.mayContainSecrets(path: ".gitignore"))
    }

    func testSummarizeGroupsVendoredAndDuplicates() {
        let summary = RepoConfigFilesLogic.summarize(entries: [
            entry(".gitignore"),
            entry(".gitignore"),                 // 同路径重复只算一次
            entry("app/.editorconfig"),
            entry(".env"),
            entry(".env.example"),
            entry("node_modules/pkg/.gitignore"), // 第三方排除
            entry("Pods/Lib/.swiftlint.yml"),     // 第三方排除
            entry("src/main.swift"),
            entry(".gitignore", type: "tree"),    // 目录不算
        ])
        XCTAssertEqual(summary.fileCount, 4)
        XCTAssertEqual(summary.rootCount, 3)
        XCTAssertEqual(summary.secretRiskCount, 1)
        XCTAssertEqual(summary.vendoredExcluded, 2)
        XCTAssertEqual(summary.groups.map(\.category),
                       [.versionControl, .editor, .environment])
    }

    func testUnknownSizeNotZero() {
        let summary = RepoConfigFilesLogic.summarize(entries: [
            entry(".gitignore", nil),
            entry(".editorconfig", -5),
        ])
        let files = summary.groups.flatMap(\.files)
        XCTAssertNil(files.first { $0.path == ".gitignore" }?.bytes)
        XCTAssertEqual(files.first { $0.path == ".editorconfig" }?.bytes, 0)
    }

    // MARK: 十八次审计回归

    func testSiblingLockSatisfiesManifest() {
        // package.json 配 yarn.lock：npm 不再误报未发现锁文件
        let js = RepoDependencyFilesLogic.summarize(entries: [
            entry("package.json"), entry("yarn.lock"),
        ])
        XCTAssertEqual(js.ecosystemsWithoutLock, [])
        // pyproject.toml 配 poetry.lock 同理
        let py = RepoDependencyFilesLogic.summarize(entries: [
            entry("pyproject.toml"), entry("poetry.lock"),
        ])
        XCTAssertEqual(py.ecosystemsWithoutLock, [])
        // 真的没锁仍要报
        let bare = RepoDependencyFilesLogic.summarize(entries: [
            entry("package.json"),
        ])
        XCTAssertEqual(bare.ecosystemsWithoutLock, ["npm"])
    }

    func testAuditMisclassifications() {
        // requirements-notes.txt 是文档不是 pip 清单
        XCTAssertNil(RepoDependencyFilesLogic.classify(
            path: "requirements-notes.txt"))
        XCTAssertEqual(RepoDependencyFilesLogic.classify(
            path: "requirements-dev.txt")?.ecosystem, "pip")
        // Jenkinsfile 备份不冒充流水线
        XCTAssertNil(RepoCIConfigLogic.classify(path: "Jenkinsfile.bak"))
        XCTAssertEqual(RepoCIConfigLogic.classify(
            path: "Jenkinsfile.release")?.provider, "Jenkins")
        // LICENSES 目录里的源码不冒充许可证，文本才算
        XCTAssertNil(RepoLicenseFilesLogic.classify(path: "LICENSES/bar.py"))
        XCTAssertEqual(RepoLicenseFilesLogic.classify(
            path: "LICENSES/MIT.txt")?.hint, "MIT")
        XCTAssertNil(RepoLicenseFilesLogic.classify(
            path: "LICENSES/LICENSE")?.hint)
    }
}
