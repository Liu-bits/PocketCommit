import Foundation

// MARK: - GitHub Pages

/// GET /repos/{owner}/{repo}/pages。仓库没启用 Pages 时 GitHub 返回 404。
struct RepoPages: Codable, Hashable {
    struct Source: Codable, Hashable {
        let branch: String?
        let path: String?
    }
    let status: String?          // built / building / errored / null
    let cname: String?
    let custom404: Bool?
    let htmlUrl: String?
    let buildType: String?       // legacy（分支）/ workflow（Actions）
    let source: Source?
    let isPublic: Bool?
    let httpsEnforced: Bool?
    let protectedDomainState: String?

    enum CodingKeys: String, CodingKey {
        case status, cname, source
        case custom404 = "custom_404"
        case htmlUrl = "html_url"
        case buildType = "build_type"
        case isPublic = "public"
        case httpsEnforced = "https_enforced"
        case protectedDomainState = "protected_domain_state"
    }

    var siteURL: URL? {
        guard let htmlUrl, !htmlUrl.isEmpty else { return nil }
        return URL(string: htmlUrl)
    }
    var isWorkflowBuild: Bool { buildType == "workflow" }
}

/// GET /repos/{owner}/{repo}/pages/builds/latest
struct PagesBuild: Codable, Hashable {
    struct ErrorInfo: Codable, Hashable { let message: String? }
    let status: String?          // built / building / errored
    let commit: String?
    let duration: Int?
    let createdAt: Date?
    let updatedAt: Date?
    let error: ErrorInfo?
    enum CodingKeys: String, CodingKey {
        case status, commit, duration, error
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

enum PagesLogic {
    /// Pages 可选的发布目录（GitHub 只认这两个）。
    static let paths = ["/", "/docs"]

    static func isValidPath(_ path: String) -> Bool { paths.contains(path) }

    /// 状态文案 key：未知状态原样显示，不吞。
    static func statusText(_ status: String?) -> String {
        switch status {
        case "built": return NSLocalizedString("已发布", comment: "")
        case "building": return NSLocalizedString("构建中", comment: "")
        case "errored": return NSLocalizedString("构建失败", comment: "")
        case nil, "": return NSLocalizedString("未知状态", comment: "")
        case let other?: return other
        }
    }

    /// 默认站点地址（未启用时预览用）：用户站仓库 <owner>.github.io 本身，
    /// 项目站是 <owner>.github.io/<repo>/。
    static func defaultSiteURL(owner: String, repoName: String) -> URL? {
        let ownerLower = owner.lowercased()
        if repoName.lowercased() == "\(ownerLower).github.io" {
            return URL(string: "https://\(ownerLower).github.io/")
        }
        return URL(string: "https://\(ownerLower).github.io/\(repoName)/")
    }
}

// MARK: - 下载统计

struct ReleaseDownloadStat: Identifiable, Hashable {
    var id: Int { releaseID }
    let releaseID: Int
    let tagName: String
    let name: String?
    let totalDownloads: Int
    let assetCount: Int
    let topAssetName: String?
    let topAssetDownloads: Int
}

struct AssetDownloadStat: Identifiable, Hashable {
    var id: Int { assetID }
    let assetID: Int
    let assetName: String
    let tagName: String
    let downloads: Int
}

enum DownloadStatsLogic {
    /// 全部 Release 附件下载量总和（只算已加载的 Release）。
    static func totalDownloads(_ releases: [Release]) -> Int {
        var total = 0
        for release in releases {
            for asset in release.assets {
                total += max(0, asset.downloadCount)
            }
        }
        return total
    }

    /// 按下载量从高到低的 Release 排行（无附件的也保留，下载量 0）。
    static func releaseStats(_ releases: [Release]) -> [ReleaseDownloadStat] {
        var stats: [ReleaseDownloadStat] = []
        stats.reserveCapacity(releases.count)
        for release in releases {
            var top: ReleaseAsset?
            var total = 0
            for asset in release.assets {
                total += max(0, asset.downloadCount)
                if let current = top {
                    if asset.downloadCount > current.downloadCount { top = asset }
                } else {
                    top = asset
                }
            }
            let stat = ReleaseDownloadStat(
                releaseID: release.id,
                tagName: release.tagName,
                name: release.name,
                totalDownloads: total,
                assetCount: release.assets.count,
                topAssetName: top?.name,
                topAssetDownloads: top.map { max(0, $0.downloadCount) } ?? 0)
            stats.append(stat)
        }
        stats.sort(by: Self.releaseStatOrder)
        return stats
    }

    private static func releaseStatOrder(_ a: ReleaseDownloadStat, _ b: ReleaseDownloadStat) -> Bool {
        if a.totalDownloads != b.totalDownloads { return a.totalDownloads > b.totalDownloads }
        return a.tagName < b.tagName
    }

    /// 跨 Release 的附件下载排行，取前 limit 个。
    static func topAssets(_ releases: [Release], limit: Int = 10) -> [AssetDownloadStat] {
        var stats: [AssetDownloadStat] = []
        for release in releases {
            for asset in release.assets {
                let stat = AssetDownloadStat(
                    assetID: asset.id, assetName: asset.name,
                    tagName: release.tagName,
                    downloads: max(0, asset.downloadCount))
                stats.append(stat)
            }
        }
        stats.sort { (a: AssetDownloadStat, b: AssetDownloadStat) -> Bool in
            if a.downloads != b.downloads { return a.downloads > b.downloads }
            return a.assetName < b.assetName
        }
        return Array(stats.prefix(max(0, limit)))
    }

    /// 占比 0...1，total 为 0 时返回 0 不除零。
    static func share(part: Int, total: Int) -> Double {
        guard total > 0, part > 0 else { return 0 }
        return min(1, Double(part) / Double(total))
    }
}

// MARK: - Actions 用量（本仓库运行统计）

struct ActionsUsage: Hashable {
    let sampledRuns: Int
    let totalRuns: Int
    let successCount: Int
    let failureCount: Int
    let cancelledCount: Int
    let otherCompletedCount: Int
    let runningCount: Int
    let last7DaysCount: Int
    let last30DaysCount: Int
    /// 已完成运行的平均墙钟时长（秒，updated-created 近似，含排队）。
    let averageDurationSeconds: Double?
    let longestDurationSeconds: Double?
    /// (工作流名, 次数)，次数多在前。
    let byWorkflow: [(name: String, count: Int)]

    static func == (lhs: ActionsUsage, rhs: ActionsUsage) -> Bool {
        lhs.sampledRuns == rhs.sampledRuns && lhs.totalRuns == rhs.totalRuns
            && lhs.successCount == rhs.successCount
            && lhs.failureCount == rhs.failureCount
            && lhs.cancelledCount == rhs.cancelledCount
            && lhs.otherCompletedCount == rhs.otherCompletedCount
            && lhs.runningCount == rhs.runningCount
            && lhs.last7DaysCount == rhs.last7DaysCount
            && lhs.last30DaysCount == rhs.last30DaysCount
            && lhs.averageDurationSeconds == rhs.averageDurationSeconds
            && lhs.longestDurationSeconds == rhs.longestDurationSeconds
            && lhs.byWorkflow.count == rhs.byWorkflow.count
            && zip(lhs.byWorkflow, rhs.byWorkflow).allSatisfy {
                $0.name == $1.name && $0.count == $1.count
            }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(sampledRuns)
        hasher.combine(totalRuns)
        hasher.combine(successCount)
        hasher.combine(failureCount)
    }

    /// 成功率只看成功/失败，取消不算失败；没有成功也没有失败时 nil。
    var successRate: Double? {
        let decided = successCount + failureCount
        guard decided > 0 else { return nil }
        return Double(successCount) / Double(decided)
    }

    var isSampled: Bool { totalRuns > sampledRuns }
}

enum ActionsUsageLogic {
    static func summarize(runs: [WorkflowRun], totalRuns: Int,
                          now: Date = Date()) -> ActionsUsage {
        var success = 0, failure = 0, cancelled = 0, other = 0, running = 0
        var last7 = 0, last30 = 0
        var durations: [Double] = []
        var workflowCounts: [String: Int] = [:]
        for run in runs {
            if run.status != "completed" {
                running += 1
            } else {
                switch run.conclusion {
                case "success": success += 1
                case "failure", "timed_out", "startup_failure": failure += 1
                case "cancelled": cancelled += 1
                default: other += 1
                }
                let duration = run.updatedAt.timeIntervalSince(run.createdAt)
                if duration >= 0 { durations.append(duration) }
            }
            let age = now.timeIntervalSince(run.createdAt)
            if age >= 0, age <= 7 * 24 * 3600 { last7 += 1 }
            if age >= 0, age <= 30 * 24 * 3600 { last30 += 1 }
            let name = (run.name?.isEmpty == false) ? run.name! : "#\(run.workflowId)"
            workflowCounts[name, default: 0] += 1
        }
        var byWorkflow: [(name: String, count: Int)] = []
        for (name, count) in workflowCounts {
            byWorkflow.append((name: name, count: count))
        }
        byWorkflow.sort { (a: (name: String, count: Int), b: (name: String, count: Int)) -> Bool in
            if a.count != b.count { return a.count > b.count }
            return a.name < b.name
        }
        return ActionsUsage(
            sampledRuns: runs.count,
            totalRuns: max(totalRuns, runs.count),
            successCount: success,
            failureCount: failure,
            cancelledCount: cancelled,
            otherCompletedCount: other,
            runningCount: running,
            last7DaysCount: last7,
            last30DaysCount: last30,
            averageDurationSeconds: durations.isEmpty
                ? nil : durations.reduce(0, +) / Double(durations.count),
            longestDurationSeconds: durations.max(),
            byWorkflow: byWorkflow)
    }

    /// 秒数翻成人话：45 秒 / 3 分 20 秒 / 1 小时 5 分。
    static func durationText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 {
            return String(format: NSLocalizedString("%lld 秒", comment: ""), total)
        }
        if total < 3600 {
            return String(format: NSLocalizedString("%lld 分 %lld 秒", comment: ""),
                          total / 60, total % 60)
        }
        return String(format: NSLocalizedString("%lld 小时 %lld 分", comment: ""),
                      total / 3600, (total % 3600) / 60)
    }
}
