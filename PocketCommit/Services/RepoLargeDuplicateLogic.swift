import Foundation

/// 大文件清单 + 重复文件检测纯逻辑，只用文件树条目，不下载内容。
/// 重复判定口径：Git blob SHA 相同 = 内容逐字节相同，这是精确判定不是猜测；
/// 大小相同但 SHA 不同只是巧合，不算重复。
/// 空文件 SHA 全都相同但不占体积，单独计数不进重复组，免得刷屏。
enum RepoLargeDuplicateLogic {

    /// GitHub 对单文件大小的两个界限：超过 50 MB 推送时警告，超过 100 MB 直接拒绝。
    static let gitHubWarningBytes: Int64 = 50 * 1_024 * 1_024
    static let gitHubLimitBytes: Int64 = 100 * 1_024 * 1_024

    static let thresholdOptions: [Int64] = [
        100 * 1_024, 1_024 * 1_024, 10 * 1_024 * 1_024, gitHubWarningBytes,
    ]

    struct LargeFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let bytes: Int64
        var overGitHubLimit: Bool { bytes > gitHubLimitBytes }
        var overGitHubWarning: Bool { bytes > gitHubWarningBytes }
    }

    struct LargeSummary: Hashable {
        var files: [LargeFile] = []
        var totalBytes: Int64 = 0
        var overWarningCount = 0
        var overLimitCount = 0
    }

    /// 严格大于阈值才算大文件；大小缺失的条目无法判定，不冒充。
    static func largeFiles(entries: [TreeEntry], threshold: Int64) -> LargeSummary {
        var summary = LargeSummary()
        for entry in entries where entry.type == "blob" {
            guard let size = entry.size else { continue }
            let bytes = Int64(max(size, 0))
            guard bytes > threshold else { continue }
            let file = LargeFile(path: entry.path, bytes: bytes)
            summary.files.append(file)
            summary.totalBytes += bytes
            if file.overGitHubWarning { summary.overWarningCount += 1 }
            if file.overGitHubLimit { summary.overLimitCount += 1 }
        }
        summary.files.sort {
            $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path
        }
        return summary
    }

    struct DuplicateGroup: Identifiable, Hashable {
        var id: String { sha }
        let sha: String
        let bytesEach: Int64
        /// 同内容文件路径，按路径排序
        let paths: [String]
        var count: Int { paths.count }
        /// 只留一份能省下的体积
        var wastedBytes: Int64 { bytesEach * Int64(max(paths.count - 1, 0)) }
    }

    struct DuplicateSummary: Hashable {
        var groups: [DuplicateGroup] = []
        var duplicateFileCount = 0
        var wastedBytes: Int64 = 0
        /// 空文件个数（SHA 相同但不占体积，不进组）
        var emptyFileCount = 0
        /// 大小缺失、无法判定是否重复的条目数
        var unknownSizeCount = 0
    }

    static func duplicates(entries: [TreeEntry]) -> DuplicateSummary {
        var summary = DuplicateSummary()
        var bySHA: [String: (bytes: Int64, paths: [String])] = [:]
        // 子模块（type=commit）不是文件，不算大小缺失
        for entry in entries where entry.type == "blob" {
            guard let size = entry.size else {
                summary.unknownSizeCount += 1
                continue
            }
            let bytes = Int64(max(size, 0))
            if bytes == 0 {
                summary.emptyFileCount += 1
                continue
            }
            guard !entry.sha.isEmpty else { continue }
            var group = bySHA[entry.sha] ?? (bytes: bytes, paths: [])
            // 同 SHA 大小必然一致；防御性取大，不让坏数据算出负数
            group.bytes = max(group.bytes, bytes)
            if !group.paths.contains(entry.path) {
                group.paths.append(entry.path)
            }
            bySHA[entry.sha] = group
        }
        summary.groups = bySHA
            .filter { $0.value.paths.count > 1 }
            .map { sha, group in
                DuplicateGroup(sha: sha, bytesEach: group.bytes,
                               paths: group.paths.sorted())
            }
            .sorted {
                $0.wastedBytes != $1.wastedBytes
                    ? $0.wastedBytes > $1.wastedBytes
                    : $0.sha < $1.sha
            }
        summary.duplicateFileCount = summary.groups.reduce(0) { $0 + $1.count }
        summary.wastedBytes = summary.groups.reduce(Int64(0)) { $0 + $1.wastedBytes }
        return summary
    }
}
