import XCTest
@testable import PocketCommit

final class RepoMediaFontFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testMediaClassify() {
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "v/intro.MP4")?.0,
                       .video)
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "a/song.flac")?.0,
                       .audio)
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "dist/app.zip")?.0,
                       .archive)
        // 双扩展名按 tar.gz 报
        XCTAssertEqual(
            RepoMediaFilesLogic.classify(path: "dist/src.tar.gz")?.1,
            "tar.gz")
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "bin/tool.exe")?.0,
                       .executable)
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "lib/libx.dylib")?.0,
                       .executable)
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "out/app.ipa")?.0,
                       .package)
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "model/hero.glb")?.0,
                       .model3d)
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "data/app.sqlite")?.0,
                       .database)
        XCTAssertEqual(RepoMediaFilesLogic.classify(path: "docs/manual.pdf")?.0,
                       .document)
        // 图片/字体/源码/备份不冒充媒体
        XCTAssertNil(RepoMediaFilesLogic.classify(path: "assets/logo.png"))
        XCTAssertNil(RepoMediaFilesLogic.classify(path: "fonts/Inter.ttf"))
        XCTAssertNil(RepoMediaFilesLogic.classify(path: "src/main.swift"))
        XCTAssertNil(RepoMediaFilesLogic.classify(path: "movie.mp4.bak"))
    }

    func testMediaSummary() {
        let summary = RepoMediaFilesLogic.summarize(entries: [
            entry("video/intro.mp4", 60_000_000),
            entry("video/clip.mp4", 2_000_000),
            entry("audio/theme.mp3", 3_000_000),
            entry("bin/tool.exe", 500_000),
            entry("dist/bundle.zip", 20_000_000),
            entry("src/main.swift", 1_000_000),
        ])
        XCTAssertEqual(summary.fileCount, 5)
        XCTAssertEqual(summary.groups.first?.format, "mp4")
        XCTAssertEqual(summary.largest.first?.path, "video/intro.mp4")
        XCTAssertEqual(summary.executableCount, 1)
        XCTAssertEqual(summary.archiveCount, 1)
        XCTAssertEqual(summary.over10MBCount, 2)
        XCTAssertEqual(summary.over50MBCount, 1)
        // 媒体 85,500,000 / 全部已知 86,500,000 ≈ 98%
        XCTAssertEqual(summary.percentOfProject, 98)
    }

    func testMediaVendoredUnknownDuplicatesNegative() {
        let summary = RepoMediaFilesLogic.summarize(entries: [
            entry("node_modules/pkg/movie.mp4", 999),
            entry("video/a.mp4", nil),
            entry("video/b.mp4", -50),
            entry("video/b.mp4", 10),
            entry("video", 10, type: "tree"),
        ])
        XCTAssertEqual(summary.vendoredExcluded, 1)
        XCTAssertEqual(summary.fileCount, 2)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        XCTAssertEqual(summary.totalBytes, 0)
    }

    func testFontClassifyAndFamily() {
        XCTAssertEqual(RepoFontFilesLogic.classify(path: "f/Inter.TTF"),
                       "ttf")
        XCTAssertEqual(RepoFontFilesLogic.classify(path: "f/Inter.woff2"),
                       "woff2")
        XCTAssertNil(RepoFontFilesLogic.classify(path: "f/Inter.ttf.bak"))
        XCTAssertNil(RepoFontFilesLogic.classify(path: "src/main.swift"))

        XCTAssertEqual(RepoFontFilesLogic.familyHint(path: "Inter-Bold.ttf"),
                       "Inter")
        XCTAssertEqual(
            RepoFontFilesLogic.familyHint(path: "NotoSansSC-Regular.otf"),
            "NotoSansSC")
        XCTAssertEqual(
            RepoFontFilesLogic.familyHint(path: "Inter-BoldItalic.ttf"),
            "Inter")
        XCTAssertEqual(
            RepoFontFilesLogic.familyHint(path: "Inter[wght].ttf"),
            "Inter")
        XCTAssertEqual(
            RepoFontFilesLogic.familyHint(path: "SourceHanSansCN-Heavy.otf"),
            "SourceHanSansCN")
        // 族名尾巴不误剥；只剩后缀不剥
        XCTAssertEqual(RepoFontFilesLogic.familyHint(path: "Interlight.ttf"),
                       "Interlight")
        XCTAssertEqual(RepoFontFilesLogic.familyHint(path: "Bold.ttf"),
                       "Bold")

        XCTAssertTrue(RepoFontFilesLogic.isVariableHint(
            path: "Inter[wght].ttf"))
        XCTAssertTrue(RepoFontFilesLogic.isVariableHint(
            path: "InterVariable.ttf"))
        XCTAssertFalse(RepoFontFilesLogic.isVariableHint(
            path: "Inter-Bold.ttf"))
    }

    func testFontSummary() {
        let summary = RepoFontFilesLogic.summarize(entries: [
            entry("fonts/Inter-Regular.ttf", 800_000),
            entry("fonts/Inter-Bold.ttf", 820_000),
            entry("fonts/Inter[wght].woff2", 300_000),
            entry("fonts/NotoSansSC-Regular.otf", 8_000_000),
            entry("node_modules/pkg/Icon.ttf", 999),
            entry("fonts/Unknown.ttf", nil),
            entry("src/main.swift", 1_000_000),
        ])
        XCTAssertEqual(summary.fileCount, 5)
        XCTAssertEqual(summary.familyCount, 3)
        XCTAssertEqual(summary.variableCount, 1)
        XCTAssertEqual(summary.webFontCount, 1)
        XCTAssertEqual(summary.over1MBCount, 1)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        XCTAssertEqual(summary.vendoredExcluded, 1)
        XCTAssertEqual(summary.largest.first?.path,
                       "fonts/NotoSansSC-Regular.otf")
        XCTAssertEqual(summary.groups.first?.format, "otf")
    }
}
