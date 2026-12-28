import XCTest
@testable import PocketCommit

final class RepoFileTypeTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testClassifyCategories() {
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "src/App.swift").0,
                       .source)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "src/App.swift").1,
                       "swift")
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "web/index.html").0,
                       .markup)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "web/style.scss").0,
                       .markup)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "data/config.json").0,
                       .data)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "docs/guide.md").0,
                       .docs)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "script/run.sh").0,
                       .source)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "db/schema.sql").0,
                       .source)
        // 认不出的扩展名归其它，不硬塞进某一类
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "a/b.xyz123").0,
                       .other)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "a/b.xyz123").1,
                       "xyz123")
    }

    func testClassifyReusesSpecialistLists() {
        // 图片/字体/媒体与专项清单同口径，svg 算图片不算标记
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "a/logo.svg").0,
                       .image)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "a/logo.png").0,
                       .image)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "f/Inter.ttf").0,
                       .font)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "v/demo.mp4").0,
                       .media)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "d/manual.pdf").0,
                       .media)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "r/backup.zip").0,
                       .archive)
        // 双扩展名按 tar.gz 报，与媒体清单一致
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "r/src.tar.gz").0,
                       .archive)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "r/src.tar.gz").1,
                       "tar.gz")
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "bin/tool.exe").0,
                       .binary)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "bin/app.ipa").0,
                       .binary)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "db/app.sqlite").0,
                       .binary)
    }

    func testClassifyNoExtension() {
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "Makefile").0,
                       .source)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "Dockerfile").0,
                       .source)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "LICENSE").0, .docs)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "LICENSE").1, "")
        // 无扩展名的普通文件不猜是脚本还是二进制
        XCTAssertEqual(RepoFileTypeLogic.classify(path: "bin/run").0,
                       .noExtension)
        XCTAssertEqual(RepoFileTypeLogic.classify(path: ".gitignore").0,
                       .noExtension)
    }

    func testSummaryDistributionAndDominant() {
        let summary = RepoFileTypeLogic.summarize(entries: [
            entry("src/A.swift", 1_000),
            entry("src/B.swift", 3_000),
            entry("src/C.py", 500),
            entry("web/index.html", 500),
            entry("assets/logo.png", 20_000),
            entry("README.md", 200),
        ])
        XCTAssertEqual(summary.fileCount, 6)
        XCTAssertEqual(summary.totalBytes, 25_200)
        // 按体积降序：图片最重
        XCTAssertEqual(summary.categories.first?.category, .image)
        XCTAssertEqual(summary.dominantByBytes, .image)
        // 按文件数：源码最多
        XCTAssertEqual(summary.dominantByFiles, .source)
        let source = summary.categories.first { $0.category == .source }
        XCTAssertEqual(source?.files, 3)
        XCTAssertEqual(source?.bytes, 4_500)
        XCTAssertEqual(source?.largestPath, "src/B.swift")
        XCTAssertEqual(source?.largestBytes, 3_000)
        // 类内扩展名按体积降序
        XCTAssertEqual(source?.extensions.map(\.ext), ["swift", "py"])
        XCTAssertEqual(source?.extensions.first?.files, 2)
        // 源码+标记占 4/6
        XCTAssertEqual(summary.codeFileShare, 4.0 / 6.0, accuracy: 0.0001)
        let image = summary.categories.first { $0.category == .image }
        XCTAssertEqual(image.flatMap { summary.percent(of: $0) }, 79)
    }

    func testSummaryVendoredUnknownDedupAndNegative() {
        let summary = RepoFileTypeLogic.summarize(entries: [
            entry("src/A.swift", 1_000),
            entry("src/A.swift", 1_000),          // 同路径重复不双计
            entry("node_modules/x/index.js", 9_000), // 第三方排除
            entry("Pods/Y/Y.m", 8_000),
            entry("data/big.json", nil),           // 大小未知不按 0
            entry("data/neg.json", -50),           // 负大小钳 0
            entry("sub", nil, type: "commit"),     // 子模块不算文件
            entry("src", nil, type: "tree"),       // 目录不算文件
        ])
        XCTAssertEqual(summary.fileCount, 3)
        XCTAssertEqual(summary.totalBytes, 1_000)
        XCTAssertEqual(summary.vendoredExcluded, 2)
        XCTAssertEqual(summary.vendoredBytes, 17_000)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        let data = summary.categories.first { $0.category == .data }
        XCTAssertEqual(data?.files, 2)
        XCTAssertEqual(data?.bytes, 0)
        XCTAssertEqual(data?.unknownSizeCount, 1)
    }

    func testSummaryEmptyAndAllUnknown() {
        let empty = RepoFileTypeLogic.summarize(entries: [])
        XCTAssertTrue(empty.categories.isEmpty)
        XCTAssertNil(empty.dominantByFiles)
        XCTAssertNil(empty.dominantByBytes)
        XCTAssertEqual(empty.codeFileShare, 0)

        // 全部大小未知：不编造体积最大的类别，占比返回 nil
        let unknown = RepoFileTypeLogic.summarize(entries: [
            entry("src/A.swift", nil),
            entry("src/B.swift", nil),
        ])
        XCTAssertEqual(unknown.fileCount, 2)
        XCTAssertEqual(unknown.totalBytes, 0)
        XCTAssertNil(unknown.dominantByBytes)
        XCTAssertEqual(unknown.dominantByFiles, .source)
        XCTAssertNil(unknown.categories.first
            .flatMap { unknown.percent(of: $0) })
    }
}
