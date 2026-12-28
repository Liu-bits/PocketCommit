import Foundation

/// 仓库体积分析纯逻辑：只用文件树里已有的 blob 大小，不下载文件内容。
/// 口径如实：这是所选分支当前快照的文件大小合计，不含 Git 历史；
/// Git LFS 文件在树里只是指针文件（约百字节），真实体积不在内；
/// 大小缺失的条目单独计数，不按 0 冒充。
enum RepoSizeLogic {

    struct FileSize: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let bytes: Int64
    }

    struct GroupTotal: Identifiable, Hashable {
        var id: String { key }
        /// 目录名或扩展名；空串表示根目录 / 无扩展名，界面负责翻译显示
        let key: String
        var files = 0
        var bytes: Int64 = 0
    }

    struct Bucket: Identifiable, Hashable {
        var id: Int64 { lowerBound }
        let lowerBound: Int64
        var files = 0
        var bytes: Int64 = 0
    }

    struct Analysis: Hashable {
        var fileCount = 0
        var directoryCount = 0
        /// 子模块（type=commit）不是文件，单独计数不混入文件数/未知大小
        var submoduleCount = 0
        var unknownSizeCount = 0
        var emptyFileCount = 0
        var totalBytes: Int64 = 0
        var largestFiles: [FileSize] = []
        var topDirectories: [GroupTotal] = []
        var extensions: [GroupTotal] = []
        var buckets: [Bucket] = []
        var binaryBytes: Int64 = 0
        var vendoredBytes: Int64 = 0
        var medianBytes: Int64 = 0
        var meanBytes: Int64 = 0
        /// 体积最大的 10 个文件占总量的比例 0...1，无文件为 0
        var top10Share: Double = 0
    }

    static let bucketLowerBounds: [Int64] = [
        0, 1_024, 10_240, 102_400, 1_048_576, 10_485_760,
    ]

    static func share(part: Int64, total: Int64) -> Double {
        guard total > 0, part > 0 else { return 0 }
        return min(1, Double(part) / Double(total))
    }

    static func analyze(entries: [TreeEntry], largestLimit: Int = 20) -> Analysis {
        var result = Analysis()
        var files: [FileSize] = []
        var dirs: [String: GroupTotal] = [:]
        var exts: [String: GroupTotal] = [:]
        var buckets = bucketLowerBounds.map { Bucket(lowerBound: $0) }
        var seenPaths: Set<String> = []

        for entry in entries {
            // 同路径重复条目（文件/目录/子模块）只算一次，
            // 与目录/扩展名分布同口径，快照合计才不虚高
            guard seenPaths.insert(entry.path).inserted else { continue }
            if entry.isDirectory {
                result.directoryCount += 1
                continue
            }
            guard entry.type == "blob" else {
                result.submoduleCount += 1
                continue
            }
            result.fileCount += 1
            guard let size = entry.size else {
                result.unknownSizeCount += 1
                continue
            }
            let bytes = Int64(max(size, 0))
            if bytes == 0 { result.emptyFileCount += 1 }
            result.totalBytes += bytes
            files.append(FileSize(path: entry.path, bytes: bytes))

            let components = entry.path.split(separator: "/")
            let topDir = components.count > 1 ? String(components[0]) : ""
            var dir = dirs[topDir] ?? GroupTotal(key: topDir)
            dir.files += 1; dir.bytes += bytes
            dirs[topDir] = dir

            let ext = (entry.path as NSString).pathExtension.lowercased()
            var extTotal = exts[ext] ?? GroupTotal(key: ext)
            extTotal.files += 1; extTotal.bytes += bytes
            exts[ext] = extTotal

            if RepoCodeScanLogic.binaryExtensions.contains(ext) {
                result.binaryBytes += bytes
            }
            let dirNames = components.dropLast().map { $0.lowercased() }
            if dirNames.contains(where: { RepoCodeScanLogic.vendoredDirs.contains($0) }) {
                result.vendoredBytes += bytes
            }
            if let index = bucketLowerBounds.lastIndex(where: { bytes >= $0 }) {
                buckets[index].files += 1
                buckets[index].bytes += bytes
            }
        }

        let sorted = files.sorted {
            $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path
        }
        result.largestFiles = Array(sorted.prefix(max(largestLimit, 0)))
        result.topDirectories = dirs.values.sorted(by: groupOrder)
        result.extensions = exts.values.sorted(by: groupOrder)
        result.buckets = buckets
        if !files.isEmpty {
            let sizes = files.map(\.bytes).sorted()
            result.medianBytes = sizes[sizes.count / 2]
            result.meanBytes = result.totalBytes / Int64(files.count)
            let top10 = sorted.prefix(10).reduce(Int64(0)) { $0 + $1.bytes }
            result.top10Share = share(part: top10, total: result.totalBytes)
        }
        return result
    }

    private static func groupOrder(_ a: GroupTotal, _ b: GroupTotal) -> Bool {
        a.bytes != b.bytes ? a.bytes > b.bytes : a.key < b.key
    }
}
