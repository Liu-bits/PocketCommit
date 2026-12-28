import XCTest
@testable import PocketCommit

final class RepoExtensionTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testExtensionKeyRules() {
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(path: "src/App.swift").key,
            "swift")
        // 大写合并小写，原始写法保留
        let jpg = RepoExtensionLogic.extensionKey(path: "a/Photo.JPG")
        XCTAssertEqual(jpg.key, "jpg")
        XCTAssertEqual(jpg.raw, "JPG")
        // 复合压缩包双扩展名整组
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(
                path: "dist/app.tar.gz").key,
            "tar.gz")
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(path: "x.gz").key, "gz")
        // 点文件无扩展名，带扩展名的点文件取扩展名
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(path: ".gitignore").key, "")
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(
                path: ".eslintrc.json").key,
            "json")
        // 无扩展名/结尾点/扩展名带空格不猜
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(path: "Makefile").key, "")
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(path: "foo.").key, "")
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(path: "my file. v2").key, "")
        // 目录名里的点不算文件扩展名
        XCTAssertEqual(
            RepoExtensionLogic.extensionKey(
                path: "my.dir/LICENSE").key,
            "")
    }

    func testDistributionSortingAndDominant() {
        let summary = RepoExtensionLogic.summarize(entries: [
            entry("src/A.swift", 1_000),
            entry("src/B.swift", 3_000),
            entry("assets/logo.png", 20_000),
            entry("assets/photo.JPG", 5_000),
            entry("assets/icon.jpg", 1_000),
            entry("README.md", 500),
        ])
        XCTAssertEqual(summary.fileCount, 6)
        XCTAssertEqual(summary.totalBytes, 30_500)
        XCTAssertEqual(summary.extensionCount, 4)
        // 按体积降序：png > jpg(6000) > swift(4000) > md
        XCTAssertEqual(summary.extensions.map(\.ext),
                       ["png", "jpg", "swift", "md"])
        XCTAssertEqual(summary.dominantByBytes?.ext, "png")
        // 文件数并列 2 个时取体积大的 jpg
        XCTAssertEqual(summary.dominantByFiles?.ext, "jpg")
        let jpg = summary.extensions.first { $0.ext == "jpg" }
        XCTAssertEqual(jpg?.files, 2)
        XCTAssertEqual(jpg?.bytes, 6_000)
        XCTAssertEqual(jpg?.uppercaseCount, 1)
        XCTAssertEqual(jpg?.meanBytes, 3_000)
        XCTAssertEqual(jpg?.largestPath, "assets/photo.JPG")
        XCTAssertEqual(jpg?.directoryCount, 1)
        let swift = summary.extensions.first { $0.ext == "swift" }
        XCTAssertEqual(swift.flatMap { summary.percent(of: $0) }, 13)
        // 前 2 种占 26000/30500
        let top2 = summary.topShare(2) ?? -1
        XCTAssertEqual(top2, 26_000.0 / 30_500.0, accuracy: 0.0001)
        let cumulative = summary.cumulativeShare(of: "jpg") ?? -1
        XCTAssertEqual(cumulative, top2, accuracy: 0.0001)
        XCTAssertNil(summary.cumulativeShare(of: "rs"))
        XCTAssertEqual(summary.singletonCount, 2) // png 与 md
    }

    func testUnknownVendoredDedupAndSubmodule() {
        let summary = RepoExtensionLogic.summarize(entries: [
            entry("src/A.swift", 1_000),
            entry("src/A.swift", 1_000), // 同路径重复不双计
            entry("src/B.swift", nil), // 大小未知计数不冒充 0
            entry("node_modules/x/index.js", 9_000),
            entry("node_modules/x/util.js", -50), // 负大小钳 0
            entry("src/empty.swift", 0),
            entry("sub", nil, type: "commit"), // 子模块不算文件
            entry("src", nil, type: "tree"),
        ])
        XCTAssertEqual(summary.fileCount, 5)
        XCTAssertEqual(summary.totalBytes, 10_000)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        XCTAssertEqual(summary.emptyFileCount, 1)
        XCTAssertEqual(summary.submoduleCount, 1)
        XCTAssertEqual(summary.vendoredFiles, 2)
        XCTAssertEqual(summary.vendoredBytes, 9_000)
        let swift = summary.extensions.first { $0.ext == "swift" }
        XCTAssertEqual(swift?.files, 3)
        XCTAssertEqual(swift?.bytes, 1_000)
        XCTAssertEqual(swift?.unknownSizeCount, 1)
        // 平均只算已知大小的 2 个（含 0 字节空文件）
        XCTAssertEqual(swift?.meanBytes, 500)
        let js = summary.extensions.first { $0.ext == "js" }
        XCTAssertEqual(js?.vendoredFiles, 2)
        XCTAssertEqual(js?.vendoredBytes, 9_000)
        XCTAssertEqual(js?.emptyFileCount, 1)
    }

    func testNoExtensionAndDotfiles() {
        let summary = RepoExtensionLogic.summarize(entries: [
            entry(".gitignore", 100),
            entry(".env", 50),
            entry("LICENSE", 1_000),
            entry("Makefile", 200),
            entry(".eslintrc.json", 300),
            entry("src/main.swift", 2_000),
        ])
        XCTAssertEqual(summary.dotfileCount, 3)
        XCTAssertEqual(summary.noExtension?.files, 4)
        XCTAssertEqual(summary.noExtension?.bytes, 1_350)
        XCTAssertEqual(summary.noExtension?.directoryCount, 1)
        XCTAssertEqual(summary.extensionCount, 3)
    }

    func testEmptyAndAllUnknownDoNotFabricate() {
        let empty = RepoExtensionLogic.summarize(entries: [])
        XCTAssertEqual(empty.fileCount, 0)
        XCTAssertTrue(empty.extensions.isEmpty)
        XCTAssertNil(empty.dominantByBytes)
        XCTAssertNil(empty.dominantByFiles)
        XCTAssertNil(empty.topShare(5))

        let unknown = RepoExtensionLogic.summarize(entries: [
            entry("a.swift", nil),
            entry("b.swift", nil),
            entry("c.md", nil),
        ])
        XCTAssertEqual(unknown.fileCount, 3)
        XCTAssertEqual(unknown.totalBytes, 0)
        XCTAssertNil(unknown.dominantByBytes)
        XCTAssertEqual(unknown.dominantByFiles?.ext, "swift")
        XCTAssertNil(unknown.topShare(1))
        let swift = unknown.extensions.first { $0.ext == "swift" }
        XCTAssertNil(swift?.meanBytes)
        XCTAssertNil(swift.flatMap { unknown.percent(of: $0) })
        XCTAssertNil(swift?.largestPath)
    }

    func testDirectoryCountAcrossFolders() {
        let summary = RepoExtensionLogic.summarize(entries: [
            entry("a/x.swift", 100),
            entry("a/y.swift", 100),
            entry("b/z.swift", 100),
            entry("top.swift", 100),
        ])
        let swift = summary.extensions.first { $0.ext == "swift" }
        // a、b、根目录共 3 个目录
        XCTAssertEqual(swift?.directoryCount, 3)
        XCTAssertEqual(swift?.files, 4)
    }
}
