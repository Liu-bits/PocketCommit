import XCTest
@testable import PocketCommit

final class RepoImageFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testClassifyFormats() {
        XCTAssertEqual(RepoImageFilesLogic.classify(path: "a/logo.PNG")?.0,
                       .raster)
        XCTAssertEqual(RepoImageFilesLogic.classify(path: "a/logo.PNG")?.1,
                       "png")
        XCTAssertEqual(RepoImageFilesLogic.classify(path: "a/icon.svg")?.0,
                       .vector)
        XCTAssertEqual(RepoImageFilesLogic.classify(path: "favicon.ico")?.0,
                       .icon)
        XCTAssertEqual(RepoImageFilesLogic.classify(path: "design/home.psd")?.0,
                       .design)
        // 改名备份、源码、文档不冒充图片
        XCTAssertNil(RepoImageFilesLogic.classify(path: "logo.png.bak"))
        XCTAssertNil(RepoImageFilesLogic.classify(path: "src/main.swift"))
        XCTAssertNil(RepoImageFilesLogic.classify(path: "README.md"))
    }

    func testScaleHint() {
        XCTAssertEqual(RepoImageFilesLogic.scaleHint(path: "icon@2x.png"), 2)
        XCTAssertEqual(RepoImageFilesLogic.scaleHint(path: "icon@3x.png"), 3)
        XCTAssertNil(RepoImageFilesLogic.scaleHint(path: "icon.png"))
        XCTAssertNil(RepoImageFilesLogic.scaleHint(path: "icon@5x.png"))
        XCTAssertNil(RepoImageFilesLogic.scaleHint(path: "photo-2x.jpg"))
    }

    func testSummaryGroupingLargestAndShare() {
        let summary = RepoImageFilesLogic.summarize(entries: [
            entry("assets/logo.png", 2_000_000),
            entry("assets/logo@2x.png", 3_000_000),
            entry("assets/icon.svg", 5_000),
            entry("docs/screenshot-home.png", 6_000_000),
            entry("src/main.swift", 1_000_000),
            entry("Assets.xcassets/AppIcon.appiconset/icon.png", 50_000),
        ])
        XCTAssertEqual(summary.fileCount, 5)
        XCTAssertEqual(summary.groups.first?.format, "png")
        XCTAssertEqual(summary.largest.first?.path,
                       "docs/screenshot-home.png")
        XCTAssertEqual(summary.retinaVariantCount, 1)
        XCTAssertEqual(summary.screenshotCount, 1)
        XCTAssertEqual(summary.assetCatalogCount, 1)
        XCTAssertEqual(summary.over1MBCount, 3)
        XCTAssertEqual(summary.over5MBCount, 1)
        // 图片 11,055,000 / 全部已知 12,055,000 ≈ 91%
        XCTAssertEqual(summary.percentOfProject, 91)
    }

    func testVendoredUnknownAndDuplicates() {
        let summary = RepoImageFilesLogic.summarize(entries: [
            entry("node_modules/pkg/logo.png", 999),
            entry("assets/logo.png", nil),
            entry("assets/logo.png", nil),
            entry("assets/other.jpg", -50),
        ])
        XCTAssertEqual(summary.vendoredExcluded, 1)
        XCTAssertEqual(summary.fileCount, 2)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        // 负大小钳 0，不把体积算成负数
        XCTAssertEqual(summary.totalBytes, 0)
        XCTAssertNil(summary.percentOfProject)
    }

    func testAuditRegressions() {
        // 路径体检：同路径重复条目只算一次，CON .txt 也是保留名
        let path = RepoPathLogic.summarize(entries: [
            entry("CON .txt"), entry("CON .txt"), entry("a/b.swift"),
        ])
        XCTAssertEqual(path.fileCount, 2)
        XCTAssertEqual(path.reservedNameFiles, ["CON .txt"])
        // 配置：.github 里的 .gitignore 仍认，Dockerfile.bak 不冒充，
        // .env.example 仍是环境配置但不算密钥风险
        XCTAssertEqual(RepoConfigFilesLogic.classify(
            path: ".github/.gitignore"), .versionControl)
        XCTAssertNil(RepoConfigFilesLogic.classify(path: "Dockerfile.bak"))
        XCTAssertEqual(RepoConfigFilesLogic.classify(path: ".env.example"),
                       .environment)
        XCTAssertFalse(RepoConfigFilesLogic.mayContainSecrets(
            path: ".env.example"))
        // 文档：zh-Hans / es-419 语言变体认得
        XCTAssertEqual(RepoDocTestFilesLogic.readmeLocaleHint(
            name: "readme.zh-hans.md"), "zh-hans")
        XCTAssertEqual(RepoDocTestFilesLogic.readmeLocaleHint(
            name: "readme.es-419.md"), "es-419")
        // 测试：latesthelper / contests 目录 / e2e 里的 README 不误认
        XCTAssertNil(RepoDocTestFilesLogic.classifyTest(
            path: "src/latesthelper.swift"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyTest(
            path: "contests/solution.swift"))
        XCTAssertNil(RepoDocTestFilesLogic.classifyTest(
            path: "e2e/README.md"))
        XCTAssertNotNil(RepoDocTestFilesLogic.classifyTest(
            path: "PocketCommitTests/Foo.swift"))
        XCTAssertNotNil(RepoDocTestFilesLogic.classifyTest(
            path: "e2e/login.spec.ts"))
    }
}
