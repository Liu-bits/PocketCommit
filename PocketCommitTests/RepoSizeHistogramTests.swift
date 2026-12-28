import XCTest
@testable import PocketCommit

final class RepoSizeHistogramTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testBucketIndexBoundaries() {
        XCTAssertEqual(RepoSizeHistogramLogic.bucketIndex(forBytes: 0), 0)
        XCTAssertEqual(RepoSizeHistogramLogic.bucketIndex(forBytes: -5), 0)
        XCTAssertEqual(RepoSizeHistogramLogic.bucketIndex(forBytes: 1), 1)
        XCTAssertEqual(RepoSizeHistogramLogic.bucketIndex(forBytes: 99), 1)
        XCTAssertEqual(RepoSizeHistogramLogic.bucketIndex(forBytes: 100), 2)
        XCTAssertEqual(RepoSizeHistogramLogic.bucketIndex(forBytes: 1_023), 2)
        XCTAssertEqual(RepoSizeHistogramLogic.bucketIndex(forBytes: 1_024), 3)
        XCTAssertEqual(
            RepoSizeHistogramLogic.bucketIndex(forBytes: 511_999), 5)
        XCTAssertEqual(
            RepoSizeHistogramLogic.bucketIndex(forBytes: 512_000), 6)
        XCTAssertEqual(
            RepoSizeHistogramLogic.bucketIndex(forBytes: 1_048_576), 7)
        XCTAssertEqual(
            RepoSizeHistogramLogic.bucketIndex(forBytes: 104_857_600), 11)
        XCTAssertEqual(
            RepoSizeHistogramLogic.bucketIndex(forBytes: 999_999_999), 11)
    }

    func testPercentileNearestRank() {
        let sizes: [Int64] = [10, 20, 30, 40, 50, 60, 70, 80, 90, 100]
        XCTAssertEqual(
            RepoSizeHistogramLogic.percentile(50, ofSorted: sizes), 50)
        XCTAssertEqual(
            RepoSizeHistogramLogic.percentile(90, ofSorted: sizes), 90)
        XCTAssertEqual(
            RepoSizeHistogramLogic.percentile(95, ofSorted: sizes), 100)
        XCTAssertEqual(
            RepoSizeHistogramLogic.percentile(99, ofSorted: sizes), 100)
        XCTAssertEqual(
            RepoSizeHistogramLogic.percentile(100, ofSorted: sizes), 100)
        XCTAssertEqual(
            RepoSizeHistogramLogic.percentile(1, ofSorted: sizes), 10)
        XCTAssertEqual(
            RepoSizeHistogramLogic.percentile(0, ofSorted: sizes), 10)
        XCTAssertNil(RepoSizeHistogramLogic.percentile(50, ofSorted: []))
        XCTAssertEqual(
            RepoSizeHistogramLogic.percentile(50, ofSorted: [42]), 42)
    }

    func testHistogramBucketsSharesAndCumulative() {
        let histogram = RepoSizeHistogramLogic.histogram(entries: [
            entry("empty.txt", 0),
            entry("a.txt", 50),
            entry("b.txt", 500),
            entry("c.txt", 2_000),
            entry("d.bin", 2_000_000),
            entry("e.bin", 200_000_000),
        ])
        XCTAssertEqual(histogram.knownFiles, 6)
        XCTAssertEqual(histogram.emptyFiles, 1)
        XCTAssertEqual(histogram.totalBytes, 202_002_550)
        XCTAssertEqual(histogram.buckets.count, 12)
        XCTAssertEqual(histogram.buckets[0].files, 1)   // 空文件
        XCTAssertEqual(histogram.buckets[1].files, 1)   // 50
        XCTAssertEqual(histogram.buckets[2].files, 1)   // 500
        XCTAssertEqual(histogram.buckets[3].files, 1)   // 2_000
        XCTAssertEqual(histogram.buckets[7].files, 1)   // 2 MB
        XCTAssertEqual(histogram.buckets[11].files, 1)  // 200 MB
        XCTAssertEqual(histogram.buckets[11].bytes, 200_000_000)
        // 累计文件占比到最后一档为 1，单调不减
        XCTAssertEqual(histogram.buckets[11].cumulativeFileShare, 1)
        XCTAssertEqual(histogram.buckets[11].cumulativeByteShare, 1)
        let cumulative = histogram.buckets.compactMap(\.cumulativeFileShare)
        XCTAssertEqual(cumulative, cumulative.sorted())
        // 文件占比合计为 1
        let fileShares = histogram.buckets.compactMap(\.fileShare)
        XCTAssertEqual(fileShares.reduce(0, +), 1, accuracy: 0.000_1)
        XCTAssertEqual(histogram.smallestNonEmpty, 50)
        XCTAssertEqual(histogram.largest, 200_000_000)
        XCTAssertEqual(histogram.p50, 500)
        XCTAssertEqual(histogram.p90, 200_000_000)
        XCTAssertEqual(histogram.largeFiles, 2)
        // 体积最重档是 100 MB 以上；文件数各档并列取较小档（空文件档）
        XCTAssertEqual(histogram.heaviestLowerBound, 104_857_600)
        XCTAssertEqual(histogram.modalLowerBound, 0)
    }

    func testConcentrationAndSmallShare() {
        var entries = (0..<99).map { entry("f\($0).txt", 100) }
        entries.append(entry("big.bin", 990_100))
        let histogram = RepoSizeHistogramLogic.histogram(entries: entries)
        XCTAssertEqual(histogram.knownFiles, 100)
        XCTAssertEqual(histogram.totalBytes, 1_000_000)
        // 最大的 1%（1 个）占 99.01%
        XCTAssertEqual(histogram.topOnePercentShare ?? 0, 0.9901,
                       accuracy: 0.000_1)
        // 最大 10 个 = 大文件 + 9 个小文件
        XCTAssertEqual(histogram.top10Share ?? 0, 0.991, accuracy: 0.000_1)
        XCTAssertEqual(histogram.smallFileShare ?? 0, 0.99, accuracy: 0.000_1)
        XCTAssertEqual(histogram.modalLowerBound, 100)
        XCTAssertEqual(histogram.heaviestLowerBound, 512_000)
        XCTAssertEqual(histogram.p99, 100)
        XCTAssertEqual(histogram.meanBytes, 10_000)
    }

    func testUnknownSubmoduleDuplicateAndNegative() {
        let histogram = RepoSizeHistogramLogic.histogram(entries: [
            entry("src", nil, type: "tree"),
            entry("a.txt", 100),
            entry("a.txt", 100),          // 重复条目只算一次
            entry("unknown.bin", nil),    // 大小未知不计入
            entry("sub", nil, type: "commit"),
            entry("sub", nil, type: "commit"),
            entry("neg.txt", -50),        // 负大小钳 0 算空文件
        ])
        XCTAssertEqual(histogram.knownFiles, 2)
        XCTAssertEqual(histogram.unknownSizeCount, 1)
        XCTAssertEqual(histogram.submoduleCount, 1)
        XCTAssertEqual(histogram.emptyFiles, 1)
        XCTAssertEqual(histogram.totalBytes, 100)
    }

    func testEmptyAndAllZeroDoNotFabricate() {
        let empty = RepoSizeHistogramLogic.histogram(entries: [])
        XCTAssertEqual(empty.knownFiles, 0)
        XCTAssertNil(empty.p50)
        XCTAssertNil(empty.meanBytes)
        XCTAssertNil(empty.modalLowerBound)
        XCTAssertNil(empty.heaviestLowerBound)
        XCTAssertNil(empty.topOnePercentShare)
        XCTAssertTrue(empty.buckets.allSatisfy { $0.fileShare == nil })
        XCTAssertTrue(empty.buckets.allSatisfy { $0.byteShare == nil })

        let zeros = RepoSizeHistogramLogic.histogram(entries: [
            entry("a.txt", 0), entry("b.txt", 0),
        ])
        XCTAssertEqual(zeros.knownFiles, 2)
        XCTAssertEqual(zeros.totalBytes, 0)
        XCTAssertEqual(zeros.p50, 0)
        XCTAssertNil(zeros.smallestNonEmpty)
        XCTAssertNil(zeros.heaviestLowerBound)   // 总量 0 不编造
        XCTAssertNil(zeros.top10Share)
        XCTAssertNil(zeros.largeByteShare)
        XCTAssertEqual(zeros.buckets[0].fileShare, 1)
        XCTAssertNil(zeros.buckets[0].byteShare)
        XCTAssertEqual(zeros.smallFileShare, 1)
    }
}
