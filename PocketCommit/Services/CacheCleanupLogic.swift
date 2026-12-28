import Foundation

/// 缓存清理纯逻辑：统计/清空已知缓存目录、数工作流收藏。
///
/// 只碰明确的缓存与历史记录（离线缓存、图片缓存、HTTP 缓存、
/// 最近仓库/文件、搜索历史、工作流收藏）。草稿、下载文件、
/// 登录凭据、设置都不在这里，清缓存不会动它们。
/// 目录清理只删顶层普通文件：不递归进子目录、不跟符号链接，
/// 传错目录也不会把别的东西连锅端。

struct CacheUsage: Equatable {
    var count: Int = 0
    var bytes: Int64 = 0

    static let empty = CacheUsage()

    static func + (lhs: CacheUsage, rhs: CacheUsage) -> CacheUsage {
        CacheUsage(count: lhs.count + rhs.count, bytes: lhs.bytes + rhs.bytes)
    }
}

enum DirectoryCacheLogic {
    /// 顶层普通文件的文件数与总字节；目录不存在按空算。
    static func usage(of directory: URL) -> CacheUsage {
        var result = CacheUsage.empty
        for file in regularFiles(in: directory) {
            result.count += 1
            result.bytes += fileSize(file)
        }
        return result
    }

    /// 删除顶层普通文件，返回实际删掉的统计（删失败的不算）。
    @discardableResult
    static func clear(_ directory: URL) -> CacheUsage {
        var removed = CacheUsage.empty
        for file in regularFiles(in: directory) {
            let size = fileSize(file)
            if (try? FileManager.default.removeItem(at: file)) != nil {
                removed.count += 1
                removed.bytes += size
            }
        }
        return removed
    }

    private static func regularFiles(in directory: URL) -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        else { return [] }
        return entries.filter { url in
            let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return values?.isRegularFile == true
                && values?.isSymbolicLink != true
        }
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }
}

/// 工作流收藏存在 UserDefaults 里，key 形如 workflow-favorites-owner/repo。
enum WorkflowFavoritesCacheLogic {
    static let keyPrefix = "workflow-favorites-"

    static func keys(in defaults: UserDefaults) -> [String] {
        defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(keyPrefix) }
            .sorted()
    }

    /// 收藏的仓库数与工作流总数。
    static func usage(in defaults: UserDefaults) -> CacheUsage {
        var workflows = 0
        for key in keys(in: defaults) {
            workflows += (defaults.array(forKey: key) as? [Int])?.count ?? 0
        }
        return CacheUsage(count: workflows, bytes: 0)
    }

    @discardableResult
    static func clear(in defaults: UserDefaults) -> Int {
        let all = keys(in: defaults)
        for key in all { defaults.removeObject(forKey: key) }
        return all.count
    }
}
