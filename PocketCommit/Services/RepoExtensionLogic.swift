import Foundation

/// 扩展名体积分布纯逻辑：只用文件树路径与 blob 大小，不下载内容。
/// 与旧「按扩展名」简单分组的区别：大小未知的文件也计数（不冒充
/// 0 字节）、同路径重复条目去重、子模块不算文件、每种扩展名报
/// 平均大小与最大文件、第三方目录不排除但单独标记（分布要看
/// 全仓，node_modules 的 .js 占多少正是信息）。
/// 口径如实：扩展名大小写不敏感合并（JPG 与 jpg 同组，另报
/// 大写写法文件数）；tar.gz 等复合压缩包按双扩展名整组，
/// 与媒体清单同口径；.gitignore 这类点文件没有扩展名，归
/// 无扩展名并单独计数；文件树被截断时只覆盖返回部分；
/// Git LFS 在树里只是指针，真实体积不在内。
enum RepoExtensionLogic {

    struct ExtensionTotal: Identifiable, Hashable {
        /// 小写扩展名（不带点）；空串表示无扩展名
        let ext: String
        var id: String { ext.isEmpty ? "\u{0}none" : ext }
        var files = 0
        var bytes: Int64 = 0
        var unknownSizeCount = 0
        var emptyFileCount = 0
        /// 原始扩展名不是全小写的文件数（JPG、PNG 等）
        var uppercaseCount = 0
        /// 第三方目录里的文件数与已知体积（已含在 files/bytes 里）
        var vendoredFiles = 0
        var vendoredBytes: Int64 = 0
        /// 出现的不同目录数（根目录算一个）
        var directoryCount = 0
        var largestPath: String?
        var largestBytes: Int64 = 0

        var knownSizeFiles: Int { files - unknownSizeCount }
        /// 已知大小文件的平均大小；一个都没有时为 nil 不编造
        var meanBytes: Int64? {
            guard knownSizeFiles > 0 else { return nil }
            return bytes / Int64(knownSizeFiles)
        }
        var isSingleton: Bool { files == 1 }
    }

    struct Summary: Hashable {
        /// 全部扩展名（含无扩展名组），按体积降序；
        /// 同体积按文件数、再按扩展名稳定排序
        var extensions: [ExtensionTotal] = []
        var fileCount = 0
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        var emptyFileCount = 0
        var submoduleCount = 0
        /// 点文件数（.gitignore/.env 等，含带扩展名的 .eslintrc.json）
        var dotfileCount = 0
        var vendoredFiles = 0
        var vendoredBytes: Int64 = 0

        /// 扩展名种类数（含无扩展名组）
        var extensionCount: Int { extensions.count }
        var noExtension: ExtensionTotal? {
            extensions.first { $0.ext.isEmpty }
        }
        /// 只有 1 个文件的扩展名种类数
        var singletonCount: Int {
            extensions.filter(\.isSingleton).count
        }
        /// 体积最大的扩展名；全部大小未知/为 0 时为 nil 不编造
        var dominantByBytes: ExtensionTotal? {
            guard totalBytes > 0 else { return nil }
            return extensions.first { $0.bytes > 0 }
        }
        /// 文件数最多的扩展名；并列时取体积序靠前的
        var dominantByFiles: ExtensionTotal? {
            extensions.max {
                if $0.files != $1.files { return $0.files < $1.files }
                if $0.bytes != $1.bytes { return $0.bytes < $1.bytes }
                // 并列再按扩展名定序，结果不随字典序漂移
                return $0.ext > $1.ext
            }
        }

        func percent(of total: ExtensionTotal) -> Int? {
            guard totalBytes > 0 else { return nil }
            return Int(total.bytes * 100 / totalBytes)
        }

        /// 体积前 N 种扩展名占总量的比例 0...1；
        /// 总量为 0 时为 nil 不编造
        func topShare(_ count: Int) -> Double? {
            guard totalBytes > 0, count > 0 else { return nil }
            let part = extensions.prefix(count)
                .reduce(Int64(0)) { $0 + $1.bytes }
            return min(1, Double(part) / Double(totalBytes))
        }

        /// 某种扩展名在体积序里的累计占比（含它自己）；
        /// 不在清单里或总量为 0 时为 nil
        func cumulativeShare(of ext: String) -> Double? {
            guard totalBytes > 0,
                  let index = extensions.firstIndex(where: {
                      $0.ext == ext
                  }) else { return nil }
            let part = extensions.prefix(index + 1)
                .reduce(Int64(0)) { $0 + $1.bytes }
            return min(1, Double(part) / Double(totalBytes))
        }
    }

    /// 复合压缩包双扩展名，与媒体清单同口径整组
    static let compoundExtensions: Set<String> = [
        "tar.gz", "tar.bz2", "tar.xz", "tar.zst", "tar.lz4",
    ]

    /// 文件的扩展名键（小写、不带点）与原始写法。
    /// 点文件（.gitignore）无扩展名；.eslintrc.json 是 json；
    /// 结尾点（foo.）无扩展名；archive.tar.gz 是 tar.gz。
    static func extensionKey(
        path: String) -> (key: String, raw: String) {
        let name = (path as NSString).lastPathComponent
        let lower = name.lowercased()
        for compound in compoundExtensions
        where lower.hasSuffix("." + compound)
            && name.count >= compound.count + 1 {
            let raw = String(name.suffix(compound.count))
            return (compound, raw)
        }
        guard let dot = name.lastIndex(of: "."),
              dot != name.startIndex,
              name.index(after: dot) < name.endIndex else {
            return ("", "")
        }
        let raw = String(name[name.index(after: dot)...])
        // 扩展名里带空格多半是文件名里的点（如 "my file. v2"），
        // 不当扩展名，归无扩展名不猜
        guard !raw.contains(" ") else { return ("", "") }
        return (raw.lowercased(), raw)
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        var byExt: [String: ExtensionTotal] = [:]
        var directories: [String: Set<String>] = [:]
        var seenFiles: Set<String> = []
        var seenSubmodules: Set<String> = []

        for entry in entries {
            if entry.isDirectory { continue }
            guard entry.type == "blob" else {
                if seenSubmodules.insert(entry.path).inserted {
                    summary.submoduleCount += 1
                }
                continue
            }
            guard seenFiles.insert(entry.path).inserted else { continue }
            summary.fileCount += 1
            let name = (entry.path as NSString).lastPathComponent
            if name.hasPrefix(".") { summary.dotfileCount += 1 }
            let (key, raw) = extensionKey(path: entry.path)
            var total = byExt[key] ?? ExtensionTotal(ext: key)
            total.files += 1
            if !raw.isEmpty, raw != raw.lowercased() {
                total.uppercaseCount += 1
            }
            let parent = entry.path.split(separator: "/")
                .dropLast().joined(separator: "/")
            directories[key, default: []].insert(parent)
            let vendored = entry.path.split(separator: "/")
                .dropLast().contains {
                    RepoCodeScanLogic.vendoredDirs
                        .contains($0.lowercased())
                }
            if vendored {
                total.vendoredFiles += 1
                summary.vendoredFiles += 1
            }
            if let size = entry.size {
                let bytes = Int64(max(size, 0))
                total.bytes += bytes
                summary.totalBytes += bytes
                // 负大小是无效数据钳 0 计体积，不冒充空文件
                if size == 0 {
                    total.emptyFileCount += 1
                    summary.emptyFileCount += 1
                }
                if vendored {
                    total.vendoredBytes += bytes
                    summary.vendoredBytes += bytes
                }
                if total.largestPath == nil
                    || bytes > total.largestBytes {
                    total.largestPath = entry.path
                    total.largestBytes = bytes
                }
            } else {
                total.unknownSizeCount += 1
                summary.unknownSizeCount += 1
            }
            byExt[key] = total
        }

        summary.extensions = byExt.values.map { total in
            var total = total
            total.directoryCount = directories[total.ext]?.count ?? 0
            return total
        }.sorted {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            if $0.files != $1.files { return $0.files > $1.files }
            return $0.ext < $1.ext
        }
        return summary
    }
}
