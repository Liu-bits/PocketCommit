import Foundation

/// 文件大小分布直方图纯逻辑：只用文件树 blob 大小，不下载内容。
/// 对数分档（空文件单列），每档报文件数与体积及累计占比；
/// 百分位用最近秩法，大小缺失单独计数不按 0 冒充，
/// 全部大小未知/总量为 0 时占比返回 nil 不编造。
enum RepoSizeHistogramLogic {

    struct Bucket: Identifiable, Hashable {
        var id: Int64 { lowerBound }
        /// 档下限（含）；0 档只收空文件，1 档收 1...99 字节
        let lowerBound: Int64
        /// 档上限（不含）；nil 表示无上限
        let upperBound: Int64?
        var files = 0
        var bytes: Int64 = 0
        /// 本档文件数占已知大小文件数比例；无已知大小文件为 nil
        var fileShare: Double?
        /// 本档体积占已知总量的比例；总量为 0 为 nil
        var byteShare: Double?
        /// 到本档为止的累计文件占比（含本档）
        var cumulativeFileShare: Double?
        /// 到本档为止的累计体积占比（含本档）
        var cumulativeByteShare: Double?
    }

    struct Histogram: Hashable {
        var buckets: [Bucket] = []
        /// 已知大小文件数（直方图统计口径）
        var knownFiles = 0
        var unknownSizeCount = 0
        var submoduleCount = 0
        var emptyFiles = 0
        var totalBytes: Int64 = 0
        var meanBytes: Int64?
        /// 非空文件里最小的；没有非空文件为 nil
        var smallestNonEmpty: Int64?
        var largest: Int64?
        var p50: Int64?
        var p75: Int64?
        var p90: Int64?
        var p95: Int64?
        var p99: Int64?
        /// 文件数最多的档下限（并列取较小档）；无已知大小文件为 nil
        var modalLowerBound: Int64?
        /// 体积最重的档下限（并列取较小档）；总量为 0 为 nil
        var heaviestLowerBound: Int64?
        /// 不超过 10 KB（含空文件）的文件占比
        var smallFileShare: Double?
        /// 至少 1 MB 的文件数与体积占比
        var largeFiles = 0
        var largeByteShare: Double?
        /// 体积最大的 1% 文件（至少 1 个）占总量比例；总量为 0 为 nil
        var topOnePercentShare: Double?
        /// 体积最大的 10 个文件占总量比例；总量为 0 为 nil
        var top10Share: Double?
    }

    /// 分档下限：0 空文件、1、100B、1KB、10KB、100KB、500KB、
    /// 1MB、5MB、10MB、50MB、100MB 以上（对数刻度，贴 GitHub 界限）
    static let lowerBounds: [Int64] = [
        0, 1, 100, 1_024, 10_240, 102_400, 512_000,
        1_048_576, 5_242_880, 10_485_760, 52_428_800, 104_857_600,
    ]

    static func bucketIndex(forBytes bytes: Int64) -> Int {
        let value = max(bytes, 0)
        if value == 0 { return 0 }
        return lowerBounds.lastIndex(where: { value >= $0 }) ?? 1
    }

    /// 最近秩百分位：排序后取第 ceil(p/100 * n) 个（1 起）。
    /// p 钳到 (0, 100]，空数组返回 nil。
    static func percentile(_ p: Double, ofSorted sizes: [Int64]) -> Int64? {
        guard !sizes.isEmpty else { return nil }
        let clamped = min(max(p, 0.000_1), 100)
        let rank = Int(ceil(clamped / 100 * Double(sizes.count)))
        return sizes[min(max(rank, 1), sizes.count) - 1]
    }

    static func histogram(entries: [TreeEntry]) -> Histogram {
        var result = Histogram()
        var buckets = lowerBounds.enumerated().map { index, lower in
            Bucket(lowerBound: lower,
                   upperBound: index + 1 < lowerBounds.count
                       ? lowerBounds[index + 1] : nil)
        }
        var sizes: [Int64] = []
        var seenPaths: Set<String> = []

        for entry in entries {
            guard seenPaths.insert(entry.path).inserted else { continue }
            if entry.isDirectory { continue }
            guard entry.type == "blob" else {
                result.submoduleCount += 1
                continue
            }
            guard let size = entry.size else {
                result.unknownSizeCount += 1
                continue
            }
            let bytes = Int64(max(size, 0))
            result.knownFiles += 1
            result.totalBytes += bytes
            if bytes == 0 { result.emptyFiles += 1 }
            sizes.append(bytes)
            let index = bucketIndex(forBytes: bytes)
            buckets[index].files += 1
            buckets[index].bytes += bytes
        }

        let sorted = sizes.sorted()
        if result.knownFiles > 0 {
            result.meanBytes = result.totalBytes / Int64(result.knownFiles)
            result.smallestNonEmpty = sorted.first(where: { $0 > 0 })
            result.largest = sorted.last
            result.p50 = percentile(50, ofSorted: sorted)
            result.p75 = percentile(75, ofSorted: sorted)
            result.p90 = percentile(90, ofSorted: sorted)
            result.p95 = percentile(95, ofSorted: sorted)
            result.p99 = percentile(99, ofSorted: sorted)
            let small = sorted.filter { $0 <= 10_240 }.count
            result.smallFileShare =
                Double(small) / Double(result.knownFiles)
            result.largeFiles = sorted.filter { $0 >= 1_048_576 }.count
            result.modalLowerBound = buckets
                .filter { $0.files > 0 }
                .max { a, b in
                    a.files != b.files
                        ? a.files < b.files
                        : a.lowerBound > b.lowerBound
                }?.lowerBound
        }
        if result.totalBytes > 0 {
            result.heaviestLowerBound = buckets
                .filter { $0.bytes > 0 }
                .max { a, b in
                    a.bytes != b.bytes
                        ? a.bytes < b.bytes
                        : a.lowerBound > b.lowerBound
                }?.lowerBound
            let largeBytes = sorted.filter { $0 >= 1_048_576 }
                .reduce(Int64(0), +)
            result.largeByteShare =
                Double(largeBytes) / Double(result.totalBytes)
            let topCount = max(1, Int(ceil(Double(sorted.count) * 0.01)))
            let topBytes = sorted.suffix(topCount).reduce(Int64(0), +)
            result.topOnePercentShare =
                Double(topBytes) / Double(result.totalBytes)
            let top10 = sorted.suffix(10).reduce(Int64(0), +)
            result.top10Share = Double(top10) / Double(result.totalBytes)
        }

        var cumulativeFiles = 0
        var cumulativeBytes: Int64 = 0
        for index in buckets.indices {
            cumulativeFiles += buckets[index].files
            cumulativeBytes += buckets[index].bytes
            if result.knownFiles > 0 {
                buckets[index].fileShare =
                    Double(buckets[index].files) / Double(result.knownFiles)
                buckets[index].cumulativeFileShare =
                    Double(cumulativeFiles) / Double(result.knownFiles)
            }
            if result.totalBytes > 0 {
                buckets[index].byteShare =
                    Double(buckets[index].bytes) / Double(result.totalBytes)
                buckets[index].cumulativeByteShare =
                    Double(cumulativeBytes) / Double(result.totalBytes)
            }
        }
        result.buckets = buckets
        return result
    }
}
