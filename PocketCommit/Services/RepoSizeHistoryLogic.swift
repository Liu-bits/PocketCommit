import Foundation

/// 仓库大小历史快照：每次体积分析成功后在本机记一条，
/// 下次打开能看到与上次同分支分析相比涨了/瘦了多少。
/// 只存仓库全名/分支/提交 SHA/合计等统计，不存账号与令牌，
/// 不下载内容。口径如实：快照是分析那一刻文件树大小合计，
/// 不含 Git 历史，LFS 只算指针；文件树被截断的快照单独标记，
/// 与完整快照比大小会失真，界面明说；同分支同 SHA 同合计
/// 重复分析不重复记，避免历史被同一次状态刷满。
enum RepoSizeHistoryLogic {

    struct Snapshot: Codable, Identifiable, Hashable {
        let id: UUID
        let repository: String
        let branch: String
        /// 分析时的分支头提交；拿不到时为空串
        let headSHA: String
        let recordedAt: Date
        let totalBytes: Int64
        let fileCount: Int
        let directoryCount: Int
        let submoduleCount: Int
        let unknownSizeCount: Int
        let emptyFileCount: Int
        let largestPath: String?
        let largestBytes: Int64
        /// 文件树被 GitHub 截断时合计只覆盖返回部分
        let treeTruncated: Bool
    }

    static let maxPerRepository = 30
    /// 全部仓库合计上限，防很多仓库各记 30 条撑大 UserDefaults
    static let maxTotal = 300

    static func makeSnapshot(
        repository: String, branch: String, headSHA: String,
        entries: [TreeEntry], treeTruncated: Bool,
        now: Date = Date(), id: UUID = UUID()) -> Snapshot {
        let analysis = RepoSizeLogic.analyze(entries: entries)
        return Snapshot(
            id: id, repository: repository, branch: branch,
            headSHA: headSHA, recordedAt: now,
            totalBytes: analysis.totalBytes,
            fileCount: analysis.fileCount,
            directoryCount: analysis.directoryCount,
            submoduleCount: analysis.submoduleCount,
            unknownSizeCount: analysis.unknownSizeCount,
            emptyFileCount: analysis.emptyFileCount,
            largestPath: analysis.largestFiles.first?.path,
            largestBytes: analysis.largestFiles.first?.bytes ?? 0,
            treeTruncated: treeTruncated)
    }

    /// 两条快照是不是同一次状态（同仓库同分支同 SHA 同合计同截断标记）。
    /// SHA 为空时不靠 SHA 判重，只比合计与文件数。
    static func isSameState(_ a: Snapshot, _ b: Snapshot) -> Bool {
        a.repository.lowercased() == b.repository.lowercased()
            && a.branch == b.branch
            && a.headSHA == b.headSHA
            && a.totalBytes == b.totalBytes
            && a.fileCount == b.fileCount
            && a.directoryCount == b.directoryCount
            && a.submoduleCount == b.submoduleCount
            && a.unknownSizeCount == b.unknownSizeCount
            && a.emptyFileCount == b.emptyFileCount
            && a.treeTruncated == b.treeTruncated
    }

    /// 追加一条：与同仓库同分支最新一条同状态则不重复记
    /// （原样返回，保留首次记录时间）；否则最新在前插入，
    /// 按仓库与总量裁剪。不假设传入数组有序。
    static func appending(_ snapshot: Snapshot,
                          to snapshots: [Snapshot]) -> [Snapshot] {
        let sorted = snapshots.sorted { $0.recordedAt > $1.recordedAt }
        if let latest = sorted.first(where: {
            $0.repository.lowercased()
                == snapshot.repository.lowercased()
                && $0.branch == snapshot.branch
        }), isSameState(latest, snapshot) {
            return sorted
        }
        var counts: [String: Int] = [:]
        // 按记录时间排序再裁剪：新快照时间不一定最新
        //（时钟回拨/并发写入），不能让它顶掉更新的记录
        let merged = ([snapshot] + sorted)
            .sorted { $0.recordedAt > $1.recordedAt }
        let trimmed = merged.filter { item in
            let key = item.repository.lowercased()
            let count = (counts[key] ?? 0) + 1
            counts[key] = count
            return count <= maxPerRepository
        }
        return Array(trimmed.prefix(maxTotal))
    }

    /// 某仓库某分支的快照，最新在前
    static func snapshots(repository: String, branch: String,
                          in snapshots: [Snapshot]) -> [Snapshot] {
        snapshots.filter {
            $0.repository.lowercased() == repository.lowercased()
                && $0.branch == branch
        }.sorted { $0.recordedAt > $1.recordedAt }
    }

    /// 某仓库全部快照（不分分支），最新在前
    static func snapshots(repository: String,
                          in snapshots: [Snapshot]) -> [Snapshot] {
        snapshots.filter {
            $0.repository.lowercased() == repository.lowercased()
        }.sorted { $0.recordedAt > $1.recordedAt }
    }

    struct Delta: Hashable {
        let bytes: Int64
        let files: Int
        /// 相对上次的涨跌比例；上次合计为 0 时为 nil 不编造
        let share: Double?
    }

    static func delta(of current: Snapshot,
                      from previous: Snapshot) -> Delta {
        let bytes = current.totalBytes - previous.totalBytes
        return Delta(
            bytes: bytes,
            files: current.fileCount - previous.fileCount,
            share: previous.totalBytes > 0
                ? Double(bytes) / Double(previous.totalBytes) : nil)
    }

    struct Trend: Hashable {
        let count: Int
        let first: Snapshot
        let latest: Snapshot
        let minBytes: Int64
        let maxBytes: Int64
        /// 最新减最早；只有一条时为 0
        var netBytes: Int64 { latest.totalBytes - first.totalBytes }
    }

    /// 同分支快照的趋势汇总；没有快照为 nil。
    /// 截断快照也算在内（调用方界面明说），不悄悄剔除。
    static func trend(repository: String, branch: String,
                      in snapshots: [Snapshot]) -> Trend? {
        let mine = self.snapshots(
            repository: repository, branch: branch, in: snapshots)
        guard let latest = mine.first, let first = mine.last
        else { return nil }
        return Trend(
            count: mine.count, first: first, latest: latest,
            minBytes: mine.map(\.totalBytes).min() ?? latest.totalBytes,
            maxBytes: mine.map(\.totalBytes).max() ?? latest.totalBytes)
    }
}

/// 本机快照落盘（UserDefaults JSON）。损坏数据读空不崩。
enum RepoSizeHistoryStore {
    private static let key = "repo-size-history-v1"

    static func load(
        defaults: UserDefaults = .standard) -> [RepoSizeHistoryLogic.Snapshot] {
        guard let data = defaults.data(forKey: key),
              let snapshots = try? JSONDecoder().decode(
                [RepoSizeHistoryLogic.Snapshot].self, from: data)
        else { return [] }
        return snapshots
    }

    static func save(_ snapshots: [RepoSizeHistoryLogic.Snapshot],
                     defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(snapshots)
        else { return }
        defaults.set(data, forKey: key)
    }

    /// 记一条并返回更新后的全部快照（同状态不重复记）
    @discardableResult
    static func record(
        _ snapshot: RepoSizeHistoryLogic.Snapshot,
        defaults: UserDefaults = .standard)
        -> [RepoSizeHistoryLogic.Snapshot] {
        let updated = RepoSizeHistoryLogic.appending(
            snapshot, to: load(defaults: defaults))
        save(updated, defaults: defaults)
        return updated
    }

    /// 清掉某仓库全部快照（不分分支），返回剩余
    @discardableResult
    static func clear(
        repository: String,
        defaults: UserDefaults = .standard)
        -> [RepoSizeHistoryLogic.Snapshot] {
        let updated = load(defaults: defaults).filter {
            $0.repository.lowercased() != repository.lowercased()
        }
        save(updated, defaults: defaults)
        return updated
    }
}
