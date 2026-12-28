import XCTest
@testable import PocketCommit

final class RepoSlimmingTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       sha: String? = nil,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type,
                  sha: sha ?? "sha-\(path)", size: size)
    }

    func testGeneratedAndDuplicatesDirectDelete() {
        let summary = RepoSlimmingLogic.summarize(entries: [
            entry("src/main.swift", 2_000),
            entry(".DS_Store", 6_000),
            entry("a/logo.png", 10_000, sha: "same"),
            entry("b/logo.png", 10_000, sha: "same"),
            entry("c/logo.png", 10_000, sha: "same"),
        ])
        XCTAssertEqual(summary.totalBytes, 38_000)
        // 生成物 6000 + 重复多余副本 2×10000
        XCTAssertEqual(summary.directBytes, 26_000)
        XCTAssertEqual(summary.processBytes, 0)
        XCTAssertEqual(summary.projectedBytes, 12_000)
        let codes = summary.actions.map(\.code)
        XCTAssertEqual(codes.first, .removeDuplicateCopies)
        let dup = summary.actions.first { $0.code == .removeDuplicateCopies }
        XCTAssertEqual(dup?.files, 2)
        XCTAssertEqual(dup?.reclaimableBytes, 20_000)
        XCTAssertEqual(summary.gradeCode, "veryHeavy")
    }

    func testOverlapClaimedOnce() {
        // .pyc 既是生成物又是可执行文件，只算一次；
        // 超大 zip 既超 50 MB 又是压缩包，只算一次
        let big = 60 * 1_024 * 1_024
        let summary = RepoSlimmingLogic.summarize(entries: [
            entry("src/main.swift", 2_000),
            entry("__pycache__/mod.pyc", 5_000),
            entry("release.zip", big),
        ])
        XCTAssertEqual(summary.directBytes, 5_000)
        XCTAssertEqual(summary.processBytes, Int64(big))
        XCTAssertEqual(summary.potentialBytes, Int64(big) + 5_000)
        let archives = summary.actions.first {
            $0.code == .moveArchivesPackages
        }
        XCTAssertEqual(archives?.files, 1)
        XCTAssertEqual(archives?.reclaimableBytes, 0)
    }

    func testOversizeOverLimitGradeBlocked() {
        let huge = 101 * 1_024 * 1_024
        let summary = RepoSlimmingLogic.summarize(entries: [
            entry("video.mp4", huge),
            entry("src/main.swift", 2_000),
        ])
        XCTAssertEqual(summary.overLimitCount, 1)
        XCTAssertEqual(summary.gradeCode, "blocked")
        let move = summary.actions.first { $0.code == .moveOversizeToLFS }
        XCTAssertEqual(move?.reclaimableBytes, Int64(huge))
    }

    func testImageAndFontOnlyExcessOver1MB() {
        let mb = 1_024 * 1_024
        let summary = RepoSlimmingLogic.summarize(entries: [
            entry("img/hero.png", 3 * mb),
            entry("img/small.png", mb / 2),
            entry("fonts/Inter.ttf", 2 * mb),
            entry("src/main.swift", 2_000),
        ])
        let images = summary.actions.first { $0.code == .compressImages }
        XCTAssertEqual(images?.files, 1)
        XCTAssertEqual(images?.bytes, Int64(3 * mb))
        XCTAssertEqual(images?.reclaimableBytes, Int64(2 * mb))
        let fonts = summary.actions.first { $0.code == .subsetFonts }
        XCTAssertEqual(fonts?.reclaimableBytes, Int64(mb))
        XCTAssertEqual(summary.directBytes, 0)
        XCTAssertEqual(summary.processBytes, Int64(3 * mb))
    }

    func testEmptyNoiseLastAndNoBytes() {
        let summary = RepoSlimmingLogic.summarize(entries: [
            entry("assets/.gitkeep", 0),
            entry("assets/logo.png", 2_000),
            entry("README.md", 0),
            entry(".DS_Store", 1_000),
        ])
        XCTAssertEqual(summary.emptyNoiseCount, 2)
        XCTAssertEqual(summary.actions.last?.code, .cleanEmptyNoise)
        XCTAssertEqual(summary.actions.last?.reclaimableBytes, 0)
        XCTAssertEqual(summary.directBytes, 1_000)
    }

    func testCleanRepoAndUnknownSizes() {
        let clean = RepoSlimmingLogic.summarize(entries: [
            entry("src/main.swift", 2_000),
            entry("README.md", 500),
            entry("pkg/__init__.py", 0),
        ])
        XCTAssertTrue(clean.clean)
        XCTAssertEqual(clean.gradeCode, "lean")
        XCTAssertEqual(clean.potentialBytes, 0)

        let unknown = RepoSlimmingLogic.summarize(entries: [
            entry("src/main.swift", nil),
            entry("vendor", nil, type: "commit"),
            entry("src/main.swift", nil),
        ])
        XCTAssertEqual(unknown.fileCount, 1)
        XCTAssertEqual(unknown.unknownSizeCount, 1)
        XCTAssertEqual(unknown.submoduleCount, 1)
        XCTAssertEqual(unknown.totalBytes, 0)
        XCTAssertNil(unknown.potentialShare)
        XCTAssertEqual(unknown.projectedBytes, 0)
    }

    func testDuplicateKeeperPrefersUnclaimed() {
        // 一份副本是生成物（.log），留另一份，
        // 生成物与重复副本各算一份不重复
        let summary = RepoSlimmingLogic.summarize(entries: [
            entry("a/data.log", 4_000, sha: "same"),
            entry("b/data.txt", 4_000, sha: "same"),
            entry("src/main.swift", 2_000),
        ])
        XCTAssertEqual(summary.directBytes, 4_000)
        XCTAssertEqual(summary.projectedBytes, 6_000)
    }
}
