import CryptoKit
import Foundation
import SwiftUI
import UIKit

// MARK: - 分页纯逻辑

/// 列表分页的纯逻辑：是否还有下一页、翻页拼接去重。
/// 仓库 / Issue / PR / 提交共用，避免每页各写一份还写出重复行。
enum PaginationLogic {
    /// 本页条数达到每页上限才可能还有下一页；少于上限就是到底了。
    static func hasMore(receivedCount: Int, perPage: Int) -> Bool {
        perPage > 0 && receivedCount >= perPage
    }

    /// 把新一页拼到已有列表后面，按 id 去重（翻页期间远程有新数据时
    /// 同一条可能在两页都出现），保持原顺序。
    static func merged<T, ID: Hashable>(_ existing: [T], _ newPage: [T],
                                        id: (T) -> ID) -> [T] {
        var seen = Set(existing.map(id))
        var result = existing
        for item in newPage where seen.insert(id(item)).inserted {
            result.append(item)
        }
        return result
    }
}

// MARK: - 重试与限流纯逻辑

/// 网络重试策略：只重试幂等请求（GET/HEAD）的瞬时失败，
/// 写请求绝不自动重发，避免重复提交/重复评论。
enum RetryPolicy {
    static let maxAttempts = 3   // 含首次，最多重试 2 次

    static func isIdempotent(method: String?) -> Bool {
        let m = (method ?? "GET").uppercased()
        return m == "GET" || m == "HEAD"
    }

    /// HTTP 状态是否值得重试：网关类 5xx 与限流（等得起时）。
    static func shouldRetryHTTP(method: String?, statusCode: Int,
                                attempt: Int) -> Bool {
        guard isIdempotent(method: method), attempt < maxAttempts else { return false }
        return [429, 502, 503, 504].contains(statusCode)
    }

    /// URLError 是否值得重试：超时/连接中断/DNS 抖动。
    /// 取消、证书错误、断网（notConnected）不重试——断网重试只会
    /// 让用户多等，界面应立刻走离线缓存。
    static func shouldRetryURLError(method: String?, code: URLError.Code,
                                    attempt: Int) -> Bool {
        guard isIdempotent(method: method), attempt < maxAttempts else { return false }
        switch code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost,
             .dnsLookupFailed, .cannotFindHost:
            return true
        default:
            return false
        }
    }

    /// 第 attempt 次失败后的等待秒数：优先听服务器的 Retry-After，
    /// 否则指数退避 0.6 / 1.5 秒。等待封顶 8 秒，
    /// 限流重置太远就不等了，直接把重置时间告诉用户。
    static func delay(attempt: Int, retryAfter: TimeInterval?) -> TimeInterval? {
        if let retryAfter {
            guard retryAfter <= 8 else { return nil }
            return max(retryAfter, 0.2)
        }
        return attempt <= 1 ? 0.6 : 1.5
    }

    /// 是否限流：429 一律算；403 要看剩余配额为 0 或文案提到 rate limit
    /// （普通 403 是没权限，不能误报限流）。
    static func isRateLimited(statusCode: Int, remaining: Int?,
                              message: String) -> Bool {
        if statusCode == 429 { return true }
        guard statusCode == 403 else { return false }
        if remaining == 0 { return true }
        let lower = message.lowercased()
        return lower.contains("rate limit") || lower.contains("secondary rate")
            || lower.contains("abuse detection")
    }

    /// 解析 Retry-After 头（秒数形式；GitHub 用秒数）。
    static func parseRetryAfter(_ header: String?) -> TimeInterval? {
        guard let header, let seconds = TimeInterval(
            header.trimmingCharacters(in: .whitespaces)) else { return nil }
        return seconds >= 0 ? seconds : nil
    }

    /// 解析 x-ratelimit-reset（Unix 秒）为 Date。
    static func parseRateLimitReset(_ header: String?) -> Date? {
        guard let header, let seconds = TimeInterval(
            header.trimmingCharacters(in: .whitespaces)), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

// MARK: - 离线缓存（JSON 落盘）

/// 离线缓存条目：值 + 保存时间，界面据此提示「离线缓存 · X 前」。
struct CachedValue<T: Codable>: Codable {
    let value: T
    let savedAt: Date
}

/// 文件型 JSON 缓存：仓库列表、文件内容等断网可看。
/// key 做 SHA256 后当文件名，不把仓库名/路径明文写进文件名；
/// 单条上限 5MB、总条目上限 200，超了按最旧淘汰。
/// 注意：这是缓存不是草稿——草稿仍在 DraftStore，两者不混。
final class OfflineCacheStore {
    static let shared = OfflineCacheStore()

    private let directory: URL
    private let maxEntryBytes: Int
    private let maxEntries: Int
    private let lock = NSLock()

    init(directory: URL? = nil, maxEntryBytes: Int = 5 * 1024 * 1024,
         maxEntries: Int = 200) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = base.appendingPathComponent(
                "PocketCommitCache", isDirectory: true)
        }
        self.maxEntryBytes = maxEntryBytes
        self.maxEntries = maxEntries
        try? FileManager.default.createDirectory(
            at: self.directory, withIntermediateDirectories: true)
    }

    private func fileURL(forKey key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".json")
    }

    func save<T: Codable>(_ value: T, forKey key: String, now: Date = Date()) {
        let envelope = CachedValue(value: value, savedAt: now)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(envelope),
              data.count <= maxEntryBytes else { return }
        lock.lock()
        defer { lock.unlock() }
        try? data.write(to: fileURL(forKey: key), options: .atomic)
        pruneLocked()
    }

    func load<T: Codable>(_ type: T.Type, forKey key: String) -> CachedValue<T>? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL(forKey: key)) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CachedValue<T>.self, from: data)
    }

    func remove(forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL(forKey: key))
    }

    /// 缓存清理页用：条目数与占用字节。
    func usage() -> CacheUsage {
        lock.lock()
        defer { lock.unlock() }
        return DirectoryCacheLogic.usage(of: directory)
    }

    /// 清空全部离线缓存（只删缓存文件，不动草稿），返回删掉的统计。
    @discardableResult
    func clearAll() -> CacheUsage {
        lock.lock()
        defer { lock.unlock() }
        return DirectoryCacheLogic.clear(directory)
    }

    /// 超过条目上限时删最旧的（按文件修改时间）。
    private func pruneLocked() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        let jsonFiles = files.filter { $0.pathExtension == "json" }
        guard jsonFiles.count > maxEntries else { return }
        let sorted = jsonFiles.sorted {
            let a = (try? $0.resourceValues(
                forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? .distantPast
            let b = (try? $1.resourceValues(
                forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? .distantPast
            return a < b
        }
        for file in sorted.prefix(jsonFiles.count - maxEntries) {
            try? fm.removeItem(at: file)
        }
    }

    // 常用 key 统一拼，避免各页拼法不一致读不到
    static func repoListKey() -> String { "repos/list" }
    static func starredIDsKey() -> String { "repos/starred-ids" }
    static func fileKey(repoFullName: String, branch: String, path: String) -> String {
        "file/\(repoFullName)/\(branch)/\(path)"
    }
}

// MARK: - 图片缓存

/// 头像等图片的内存+磁盘缓存。AsyncImage 每次列表滚动重建都会
/// 重新走网络（URLCache 只缓存 HTTP 层且头像响应头不一定可缓存），
/// 这里显式缓存解码后的图，滚动不闪、断网也能显示看过的头像。
final class ImageCacheStore {
    static let shared = ImageCacheStore()

    private let memory = NSCache<NSURL, UIImage>()
    private let directory: URL
    private let session: URLSession

    init(directory: URL? = nil) {
        memory.countLimit = 200
        memory.totalCostLimit = 50 * 1024 * 1024
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(
                for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = base.appendingPathComponent("PocketCommitImages",
                                                         isDirectory: true)
        }
        try? FileManager.default.createDirectory(
            at: self.directory, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    private func diskURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name)
    }

    /// 同步查内存缓存（列表首帧直接出图，不闪占位）。
    func cachedImage(for url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let hit = cachedImage(for: url) { return hit }
        let file = diskURL(for: url)
        if let data = try? Data(contentsOf: file),
           let image = UIImage(data: data) {
            memory.setObject(image, forKey: url as NSURL, cost: data.count)
            return image
        }
        guard let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: url as NSURL, cost: data.count)
        try? data.write(to: file, options: .atomic)
        return image
    }

    /// 缓存清理页用：磁盘图片数与占用字节（内存缓存不计字节）。
    func diskUsage() -> CacheUsage {
        DirectoryCacheLogic.usage(of: directory)
    }

    /// 清空内存+磁盘图片缓存，返回磁盘删掉的统计。
    @discardableResult
    func clearAll() -> CacheUsage {
        memory.removeAllObjects()
        return DirectoryCacheLogic.clear(directory)
    }
}

/// 带缓存的图片视图：用法与 AsyncImage 的 content/placeholder 一致，
/// 现有头像处把 AsyncImage 换成它即可，frame/clip 仍由外层决定。
struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    let url: URL?
    @ViewBuilder var content: (Image) -> Content
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                content(Image(uiImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = ImageCacheStore.shared.cachedImage(for: url) {
                image = hit
                return
            }
            image = await ImageCacheStore.shared.image(for: url)
        }
    }
}
