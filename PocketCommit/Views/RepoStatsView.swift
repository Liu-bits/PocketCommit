import SwiftUI
import UIKit

/// 仓库 Pages + 下载统计 + Actions 用量。
/// Pages 没启用时给启用表单（选分支/目录）；统计只用 GitHub 真接口，
/// 克隆量是近 14 天口径、Actions 是最近 100 次运行样本，都在界面明说。
struct RepoStatsView: View {
    let repo: Repository
    let branch: String

    @State private var pages: RepoPages?
    @State private var pagesLoaded = false
    @State private var pagesError: String?
    @State private var latestBuild: PagesBuild?
    @State private var branches: [Branch] = []
    @State private var selectedBranch = ""
    @State private var selectedPath = "/"
    @State private var pagesBusy = false
    @State private var pagesNotice: String?
    @State private var showDisableConfirm = false
    @State private var copiedSite = false

    @State private var clones: TrafficClones?
    @State private var views: TrafficViews?
    @State private var trafficForbidden = false
    @State private var releases: [Release] = []
    @State private var releasesLoaded = false
    @State private var usage: ActionsUsage?
    @State private var usageError: String?
    @State private var loading = true

    var body: some View {
        List {
            pagesSection
            downloadSection
            actionsSection
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("Pages 与统计")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog("停用 GitHub Pages？", isPresented: $showDisableConfirm,
                            titleVisibility: .visible) {
            Button("停用 Pages", role: .destructive) {
                Task { await disablePages() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("停用后站点会下线，仓库里的文件不受影响，之后可以重新启用。")
        }
    }

    // MARK: - Pages

    @ViewBuilder
    private var pagesSection: some View {
        Section("GitHub Pages") {
            if !pagesLoaded {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在查询 Pages 状态…").foregroundStyle(Theme.textSecondary)
                }
            } else if let pagesError {
                ErrorRetryView(message: pagesError) {
                    Task { await loadPages() }
                }
            } else if let pages {
                pagesEnabledRows(pages)
            } else {
                pagesDisabledRows
            }
            if let pagesNotice {
                Text(pagesNotice).font(.subheadline).foregroundStyle(Theme.green)
            }
        }
    }

    @ViewBuilder
    private func pagesEnabledRows(_ pages: RepoPages) -> some View {
        HStack {
            Label("状态", systemImage: "globe")
            Spacer()
            StatusBadge(text: LocalizedStringKey(PagesLogic.statusText(pages.status)),
                        color: pages.status == "built" ? Theme.green
                            : pages.status == "errored" ? Theme.red : Theme.orange)
        }
        if let url = pages.siteURL {
            HStack {
                Text(url.absoluteString)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                Spacer()
                Button {
                    UIPasteboard.general.string = url.absoluteString
                    copiedSite = true
                } label: {
                    Image(systemName: copiedSite ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.plain)
                .iconButtonAccessibility("复制站点地址")
                Link(destination: url) {
                    Image(systemName: "arrow.up.right.square")
                }
                .iconButtonAccessibility("在浏览器打开站点")
            }
        }
        if pages.isWorkflowBuild {
            Text("这个站点由 GitHub Actions 工作流发布，发布来源在工作流里配置，App 内不改。")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        } else {
            HStack {
                Text("发布来源").foregroundStyle(Theme.textSecondary)
                Spacer()
                Text("\(pages.source?.branch ?? "-") · \(pages.source?.path ?? "/")")
                    .font(.subheadline.monospaced())
            }
            sourcePickers
            Button {
                Task { await updateSource() }
            } label: {
                if pagesBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Text("更新发布来源")
                }
            }
            .disabled(pagesBusy || selectedBranch.isEmpty)
        }
        if let cname = pages.cname, !cname.isEmpty {
            HStack {
                Text("自定义域名").foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(cname).font(.subheadline.monospaced())
            }
        }
        HStack {
            Text("HTTPS 强制").foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(pages.httpsEnforced == true ? "已开启" : "未开启")
                .font(.subheadline)
        }
        if let latestBuild {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("最近一次构建").foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(PagesLogic.statusText(latestBuild.status))
                        .font(.subheadline)
                }
                if let commit = latestBuild.commit {
                    Text(String(commit.prefix(7)))
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                }
                if let message = latestBuild.error?.message, !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(Theme.red)
                }
            }
        }
        Button(role: .destructive) {
            showDisableConfirm = true
        } label: {
            Text("停用 Pages")
        }
        .disabled(pagesBusy)
    }

    @ViewBuilder
    private var pagesDisabledRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("这个仓库还没有启用 GitHub Pages。")
                .foregroundStyle(Theme.textPrimary)
            Text("启用后，选定分支的目录会被发布成网站。免费账号的私有仓库不能用 Pages，GitHub 拒绝时会显示原因。")
                .font(.caption).foregroundStyle(Theme.textSecondary)
            if let url = PagesLogic.defaultSiteURL(
                owner: repo.owner.login, repoName: repo.name) {
                Text(url.absoluteString)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        sourcePickers
        Button {
            Task { await enablePages() }
        } label: {
            if pagesBusy {
                ProgressView().controlSize(.small)
            } else {
                Label("启用 Pages", systemImage: "globe")
            }
        }
        .disabled(pagesBusy || selectedBranch.isEmpty)
    }

    @ViewBuilder
    private var sourcePickers: some View {
        Picker("发布分支", selection: $selectedBranch) {
            ForEach(branches) { branch in
                Text(branch.name).tag(branch.name)
            }
        }
        Picker("发布目录", selection: $selectedPath) {
            Text("根目录 /").tag("/")
            Text("/docs 目录").tag("/docs")
        }
    }

    // MARK: - 下载统计

    @ViewBuilder
    private var downloadSection: some View {
        Section("克隆与下载（近 14 天）") {
            if trafficForbidden {
                Label("克隆/浏览统计需要仓库 push 权限，当前账号看不到。",
                      systemImage: "lock")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            } else if let clones, let views {
                statRow(title: "克隆量", icon: "arrow.down.doc",
                        value: clones.count, unique: clones.uniques)
                statRow(title: "浏览量", icon: "eye",
                        value: views.count, unique: views.uniques)
                Text("GitHub 只提供近 14 天的克隆与浏览数据，更早的拿不到。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            } else if loading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载统计…").foregroundStyle(Theme.textSecondary)
                }
            }
        }
        Section("Release 下载量") {
            if !releasesLoaded {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载 Release…").foregroundStyle(Theme.textSecondary)
                }
            } else if releases.isEmpty {
                Text("这个仓库还没有 Release，没有下载量可统计。")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            } else {
                HStack {
                    Label("附件总下载量", systemImage: "arrow.down.circle")
                    Spacer()
                    Text("\(DownloadStatsLogic.totalDownloads(releases))")
                        .font(.headline)
                }
                ForEach(DownloadStatsLogic.releaseStats(releases)) { stat in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(stat.tagName).font(.subheadline.weight(.semibold))
                            if let name = stat.name, !name.isEmpty, name != stat.tagName {
                                Text(name).font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text("\(stat.totalDownloads)")
                                .font(.subheadline.monospacedDigit())
                        }
                        shareBar(part: stat.totalDownloads,
                                 total: DownloadStatsLogic.totalDownloads(releases))
                        if let top = stat.topAssetName {
                            Text("最热附件 \(top) · \(stat.topAssetDownloads) 次")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                let topAssets = DownloadStatsLogic.topAssets(releases)
                if !topAssets.isEmpty {
                    Text("附件排行").font(.subheadline.weight(.semibold))
                    ForEach(topAssets) { asset in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(asset.assetName).font(.subheadline).lineLimit(1)
                                Text(asset.tagName).font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text("\(asset.downloads)")
                                .font(.subheadline.monospacedDigit())
                        }
                    }
                }
                Text("下载量来自 GitHub 的附件 download_count，只统计最近 30 个 Release。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func statRow(title: LocalizedStringKey, icon: String,
                         value: Int, unique: Int) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text("\(value)").font(.headline)
            Text("独立 \(unique)")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    private func shareBar(part: Int, total: Int) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.textSecondary.opacity(0.15))
                Capsule().fill(Theme.accent)
                    .frame(width: geo.size.width
                           * DownloadStatsLogic.share(part: part, total: total))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    // MARK: - Actions 用量

    @ViewBuilder
    private var actionsSection: some View {
        Section("Actions 用量") {
            if let usageError {
                ErrorRetryView(message: usageError) {
                    Task { await loadUsage() }
                }
            } else if let usage {
                if usage.sampledRuns == 0 {
                    Text("这个仓库还没有 Actions 运行记录。")
                        .font(.subheadline).foregroundStyle(Theme.textSecondary)
                } else {
                    HStack {
                        Label("总运行次数", systemImage: "play.circle")
                        Spacer()
                        Text("\(usage.totalRuns)").font(.headline)
                    }
                    HStack(spacing: 16) {
                        countChip(title: "成功", value: usage.successCount,
                                  color: Theme.green)
                        countChip(title: "失败", value: usage.failureCount,
                                  color: Theme.red)
                        countChip(title: "已取消", value: usage.cancelledCount,
                                  color: Theme.orange)
                        if usage.runningCount > 0 {
                            countChip(title: "运行中", value: usage.runningCount,
                                      color: Theme.accent)
                        }
                    }
                    if let rate = usage.successRate {
                        HStack {
                            Text("成功率").foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text(String(format: "%.0f%%", rate * 100))
                                .font(.subheadline.monospacedDigit())
                        }
                    }
                    HStack {
                        Text("近 7 天 / 近 30 天").foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text("\(usage.last7DaysCount) / \(usage.last30DaysCount)")
                            .font(.subheadline.monospacedDigit())
                    }
                    if let average = usage.averageDurationSeconds {
                        HStack {
                            Text("平均时长（含排队）").foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text(ActionsUsageLogic.durationText(average))
                                .font(.subheadline)
                        }
                    }
                    if let longest = usage.longestDurationSeconds {
                        HStack {
                            Text("最长一次").foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text(ActionsUsageLogic.durationText(longest))
                                .font(.subheadline)
                        }
                    }
                    if !usage.byWorkflow.isEmpty {
                        Text("按工作流").font(.subheadline.weight(.semibold))
                        ForEach(Array(usage.byWorkflow.enumerated()), id: \.offset) { _, item in
                            HStack {
                                Text(item.name).font(.subheadline).lineLimit(1)
                                Spacer()
                                Text("\(item.count)")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    Text(usage.isSampled
                         ? "按最近 100 次运行统计，成功率与时长是样本口径；计费分钟数 GitHub 没有仓库级接口，请去网页账单看。"
                         : "计费分钟数 GitHub 没有仓库级接口，请去网页账单看。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在统计运行记录…").foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private func countChip(title: LocalizedStringKey, value: Int,
                           color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.headline).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 加载与操作

    private func load() async {
        loading = true
        async let pagesTask: Void = loadPages()
        async let trafficTask: Void = loadTraffic()
        async let releasesTask: Void = loadReleases()
        async let usageTask: Void = loadUsage()
        _ = await (pagesTask, trafficTask, releasesTask, usageTask)
        loading = false
    }

    private func loadPages() async {
        do {
            async let fetchedPages = GitHubAPI.shared.pages(repo: repo)
            async let fetchedBranches = GitHubAPI.shared.branches(repo: repo)
            let (fetched, branchList) = try await (fetchedPages, fetchedBranches)
            pages = fetched
            branches = branchList
            if selectedBranch.isEmpty {
                selectedBranch = fetched?.source?.branch ?? branch
            }
            if let path = fetched?.source?.path, PagesLogic.isValidPath(path) {
                selectedPath = path
            }
            pagesError = nil
            if fetched != nil {
                latestBuild = try? await GitHubAPI.shared.latestPagesBuild(repo: repo)
            } else {
                latestBuild = nil
            }
        } catch {
            if error.isCancellationError { return }
            pagesError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        pagesLoaded = true
    }

    private func loadTraffic() async {
        do {
            async let fetchedClones = GitHubAPI.shared.trafficClones(repo: repo)
            async let fetchedViews = GitHubAPI.shared.trafficViews(repo: repo)
            let (fetchedC, fetchedV) = try await (fetchedClones, fetchedViews)
            clones = fetchedC
            views = fetchedV
            trafficForbidden = false
        } catch {
            // 流量失败不挡其他段；403/404 多半是没 push 权限，统一按无权限提示，
            // 其他错误下拉刷新重试。
            if error.isCancellationError { return }
            trafficForbidden = true
        }
    }

    private func loadReleases() async {
        releases = (try? await GitHubAPI.shared.releases(repo: repo)) ?? []
        releasesLoaded = true
    }

    private func loadUsage() async {
        do {
            let sample = try await GitHubAPI.shared.runsSample(repo: repo)
            usage = ActionsUsageLogic.summarize(
                runs: sample.runs, totalRuns: sample.total)
            usageError = nil
        } catch {
            if error.isCancellationError { return }
            usageError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func enablePages() async {
        guard !pagesBusy, !selectedBranch.isEmpty else { return }
        pagesBusy = true
        defer { pagesBusy = false }
        do {
            pages = try await GitHubAPI.shared.enablePages(
                repo: repo, branch: selectedBranch, path: selectedPath)
            pagesNotice = NSLocalizedString(
                "Pages 已启用，首次构建需要几分钟。", comment: "")
            pagesError = nil
        } catch {
            pagesError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func updateSource() async {
        guard !pagesBusy, !selectedBranch.isEmpty else { return }
        pagesBusy = true
        defer { pagesBusy = false }
        do {
            try await GitHubAPI.shared.updatePagesSource(
                repo: repo, branch: selectedBranch, path: selectedPath)
            pagesNotice = NSLocalizedString("发布来源已更新。", comment: "")
            await loadPages()
        } catch {
            pagesError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func disablePages() async {
        guard !pagesBusy else { return }
        pagesBusy = true
        defer { pagesBusy = false }
        do {
            try await GitHubAPI.shared.disablePages(repo: repo)
            pages = nil
            latestBuild = nil
            pagesNotice = NSLocalizedString("Pages 已停用。", comment: "")
        } catch {
            pagesError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
