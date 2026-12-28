import SwiftUI

/// 仓库洞察：近 14 天流量（浏览/克隆，需 push 权限）、协作者、贡献者。
/// 三块各自独立加载：一块失败（尤其流量 403）不拖垮其他块。
struct RepoInsightsView: View {
    let repo: Repository

    @State private var views: TrafficViews?
    @State private var clones: TrafficClones?
    @State private var trafficError: String?
    @State private var trafficForbidden = false
    @State private var collaborators: [Collaborator] = []
    @State private var collaboratorsError: String?
    @State private var contributors: [Contributor] = []
    @State private var contributorsError: String?
    @State private var referrers: [TrafficReferrer] = []
    @State private var paths: [TrafficPath] = []
    @State private var sourcesError: String?
    @State private var sourcesForbidden = false
    @State private var sourcesLoaded = false
    @State private var loading = true
    @State private var activity: [ContributorActivity] = []
    @State private var activityComputing = false
    @State private var activityError: String?
    @State private var activityLoaded = false
    @State private var commitWeeks: [CommitActivityWeek] = []
    @State private var codeWeeks: [CodeFrequencyWeek] = []
    @State private var participation: ParticipationStats?
    @State private var statsComputing = false
    @State private var statsError: String?
    @State private var statsLoaded = false
    @State private var languageBytes: [String: Int] = [:]
    @State private var languagesError: String?
    @State private var languagesLoaded = false
    @State private var authorSort: AuthorStatsLogic.Sort = .commits

    var body: some View {
        List {
            Section {
                NavigationLink {
                    RepoCodeScanView(repo: repo)
                } label: {
                    Label("行数与待办扫描", systemImage: "text.magnifyingglass")
                }
                NavigationLink {
                    RepoSizeView(repo: repo)
                } label: {
                    Label("仓库体积分析", systemImage: "externaldrive")
                }
            } footer: {
                Text("统计各语言代码行数并扫描 TODO / FIXME 等待办标记；体积分析只用文件树大小，不下载文件。")
            }
            trafficSection
            sourcesSection
            collaboratorsSection
            contributorsSection
            languageSection
            authorStatsSection
            commitStatsSection
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .refreshable { await load() }
        .task { await load() }
    }

    // MARK: - 流量

    @ViewBuilder
    private var trafficSection: some View {
        Section("流量（近 14 天）") {
            if loading && views == nil && clones == nil && trafficError == nil {
                loadingRow("正在加载流量…")
            } else if trafficForbidden {
                VStack(alignment: .leading, spacing: 6) {
                    Label("没有查看流量的权限", systemImage: "lock")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.orange)
                    Text("流量统计需要对这个仓库有 push 权限。没有权限时 GitHub 不返回数据，这不是加载失败。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 4)
            } else if let trafficError {
                Text(trafficError).foregroundStyle(Theme.red).font(.subheadline)
            } else {
                if let views {
                    trafficCard(title: "浏览量", icon: "eye",
                                count: views.count, uniques: views.uniques,
                                days: views.views, color: Theme.accent)
                }
                if let clones {
                    trafficCard(title: "克隆量", icon: "arrow.down.doc",
                                count: clones.count, uniques: clones.uniques,
                                days: clones.clones, color: Theme.green)
                }
                if views == nil && clones == nil {
                    Text("暂时没有流量数据").foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private func trafficCard(title: LocalizedStringKey, icon: String,
                             count: Int, uniques: Int,
                             days: [TrafficDay], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .padding(8)
                    .glassEffect(.regular, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(String(format: NSLocalizedString("共 %lld 次 · %lld 位独立访客", comment: ""),
                                count, uniques))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Text("\(count)")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
            }
            if !days.isEmpty {
                trafficBars(days: days, color: color)
            }
        }
        .padding(.vertical, 6)
    }

    /// 近 14 天迷你柱状图：高度按最大值归一，全零时画一条基线。
    private func trafficBars(days: [TrafficDay], color: Color) -> some View {
        let maxCount = max(days.map(\.count).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(days) { day in
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color.opacity(day.count == 0 ? 0.15 : 0.75))
                        .frame(height: max(3, 44 * CGFloat(day.count) / CGFloat(maxCount)))
                    Text(day.timestamp, format: .dateTime.day())
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 64, alignment: .bottom)
    }

    // MARK: - 流量来源

    /// 来源与热门页面同属流量接口、同样需 push 权限；
    /// 权限不足且上方流量区已说明时整段隐藏，不重复刷锁定提示。
    @ViewBuilder
    private var sourcesSection: some View {
        if sourcesForbidden && trafficForbidden {
            EmptyView()
        } else {
            Section("流量来源（近 14 天）") {
                if loading && !sourcesLoaded && sourcesError == nil {
                    loadingRow("正在加载流量来源…")
                } else if sourcesForbidden {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("没有查看流量的权限", systemImage: "lock")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.orange)
                        Text("流量统计需要对这个仓库有 push 权限。没有权限时 GitHub 不返回数据，这不是加载失败。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 4)
                } else if let sourcesError {
                    Text(sourcesError).foregroundStyle(Theme.red).font(.subheadline)
                } else if referrers.isEmpty && paths.isEmpty {
                    Text("暂时没有来源数据").foregroundStyle(Theme.textSecondary)
                } else {
                    if !referrers.isEmpty {
                        Text("访客来源")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        ForEach(TrafficSourceLogic.sortedReferrers(referrers)) { item in
                            sourceRow(
                                title: TrafficSourceLogic.displayReferrer(item.referrer),
                                subtitle: nil,
                                count: item.count, uniques: item.uniques,
                                total: referrers.reduce(0) { $0 + $1.count },
                                color: Theme.accent)
                        }
                    }
                    if !paths.isEmpty {
                        Text("热门页面")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        ForEach(TrafficSourceLogic.sortedPaths(paths)) { item in
                            sourceRow(
                                title: TrafficSourceLogic.displayPath(
                                    item.path, repoFullName: repo.fullName),
                                subtitle: item.title.flatMap {
                                    $0.isEmpty ? nil : $0
                                },
                                count: item.count, uniques: item.uniques,
                                total: paths.reduce(0) { $0 + $1.count },
                                color: Theme.green)
                        }
                    }
                    Text("GitHub 只提供近 14 天的来源与热门页面 Top 10。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private func sourceRow(title: String, subtitle: String?,
                           count: Int, uniques: Int, total: Int,
                           color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(String(format: NSLocalizedString("%lld 次 · %lld 位独立访客", comment: ""),
                            count, uniques))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            GeometryReader { geometry in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color.opacity(0.65))
                    .frame(width: max(3, geometry.size.width
                        * TrafficSourceLogic.share(count: count, total: total)),
                           height: 6)
            }
            .frame(height: 6)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 协作者

    @ViewBuilder
    private var collaboratorsSection: some View {
        Section("协作者") {
            if loading && collaborators.isEmpty && collaboratorsError == nil {
                loadingRow("正在加载协作者…")
            } else if let collaboratorsError {
                Text(collaboratorsError).foregroundStyle(Theme.red).font(.subheadline)
            } else if collaborators.isEmpty {
                Text("这个仓库没有协作者").foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(collaborators) { person in
                    HStack(spacing: 12) {
                        avatar(url: person.avatarUrl)
                        Text(person.login)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        StatusBadge(text: LocalizedStringKey(person.permissionText),
                                    color: Theme.accent)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - 贡献者

    @ViewBuilder
    private var contributorsSection: some View {
        Section("贡献者") {
            if loading && contributors.isEmpty && contributorsError == nil {
                loadingRow("正在加载贡献者…")
            } else if let contributorsError {
                Text(contributorsError).foregroundStyle(Theme.red).font(.subheadline)
            } else if contributors.isEmpty {
                Text("这个仓库还没有贡献者").foregroundStyle(Theme.textSecondary)
            } else {
                contributorSummary
                ForEach(Array(contributors.enumerated()), id: \.offset) { index, person in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 24)
                            avatar(url: person.avatarUrl)
                            Text(person.displayName)
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Text(String(format: NSLocalizedString(
                                "%lld 次贡献 · %lld%%", comment: ""),
                                person.contributions,
                                Int((ContributorStatsLogic.share(
                                    contributions: person.contributions,
                                    total: ContributorStatsLogic.totalCommits(
                                        contributors)) * 100).rounded())))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        GeometryReader { geometry in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Theme.accent.opacity(0.65))
                                .frame(width: max(3, geometry.size.width
                                    * ContributorStatsLogic.share(
                                        contributions: person.contributions,
                                        total: contributors.first?.contributions ?? 0)),
                                       height: 6)
                        }
                        .frame(height: 6)
                        .padding(.leading, 36)
                    }
                    .padding(.vertical, 2)
                }
                weeklyActivity
            }
        }
    }

    @ViewBuilder
    private var contributorSummary: some View {
        let total = ContributorStatsLogic.totalCommits(contributors)
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: NSLocalizedString(
                "共 %lld 位贡献者 · %lld 次提交", comment: ""),
                contributors.count, total))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            if contributors.count > 1 {
                Text(String(format: NSLocalizedString(
                    "前 3 名占 %lld%%，条形长度按第一名归一", comment: ""),
                    Int((ContributorStatsLogic.topShare(contributors, top: 3)
                         * 100).rounded())))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if contributors.count >= 100 {
                Text("只统计前 100 位贡献者。")
                    .font(.caption)
                    .foregroundStyle(Theme.orange)
            }
        }
        .padding(.vertical, 4)
    }

    /// 近 26 周提交柱状图（stats/contributors 逐周聚合）。
    /// GitHub 首次回 202 计算中时如实说明，不画假图。
    @ViewBuilder
    private var weeklyActivity: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("近 26 周提交")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            if !activityLoaded && activityError == nil {
                loadingRow("正在加载周统计…")
            } else if activityComputing {
                VStack(alignment: .leading, spacing: 6) {
                    Text("GitHub 正在计算这个仓库的周统计，稍后下拉刷新再看。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    Button("重新加载") { Task { await loadActivity() } }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            } else if let activityError {
                VStack(alignment: .leading, spacing: 6) {
                    Text(activityError)
                        .font(.caption)
                        .foregroundStyle(Theme.red)
                    Button("重试") { Task { await loadActivity() } }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            } else {
                let weeks = ContributorStatsLogic.weeklyTotals(activity)
                if weeks.isEmpty || weeks.allSatisfy({ $0.commits == 0 }) {
                    Text("近 26 周没有提交记录")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    let maxCommits = max(weeks.map(\.commits).max() ?? 0, 1)
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(weeks) { week in
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Theme.green.opacity(
                                    week.commits == 0 ? 0.15 : 0.75))
                                .frame(height: max(3, 48 * CGFloat(week.commits)
                                                   / CGFloat(maxCommits)))
                                .frame(maxWidth: .infinity)
                                .accessibilityLabel(Text(String(format:
                                    NSLocalizedString("%@ 当周 %lld 次提交",
                                                      comment: ""),
                                    week.weekStart.formatted(
                                        date: .abbreviated, time: .omitted),
                                    week.commits)))
                        }
                    }
                    .frame(height: 52, alignment: .bottom)
                    HStack {
                        Text(weeks.first?.weekStart ?? Date(),
                             format: .dateTime.month().day())
                        Spacer()
                        Text(String(format: NSLocalizedString(
                            "共 %lld 次 · 最高一周 %lld 次", comment: ""),
                            weeks.reduce(0) { $0 + $1.commits }, maxCommits))
                        Spacer()
                        Text(weeks.last?.weekStart ?? Date(),
                             format: .dateTime.month().day())
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(.vertical, 6)
    }


    // MARK: - 语言构成详情

    @ViewBuilder
    private var languageSection: some View {
        Section("语言构成") {
            if !languagesLoaded && languagesError == nil {
                loadingRow("正在加载语言构成…")
            } else if let languagesError {
                VStack(alignment: .leading, spacing: 6) {
                    Text(languagesError).foregroundStyle(Theme.red).font(.subheadline)
                    Button("重试") { Task { await loadLanguages() } }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            } else {
                let summary = LanguageDetailLogic.summary(from: languageBytes)
                if summary.languageCount == 0 {
                    Text("GitHub 没有识别到这个仓库的语言（空仓库或全是生成文件）。")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: NSLocalizedString(
                            "共 %lld 种语言 · 代码 %@，主语言 %@ 占 %lld%%",
                            comment: ""),
                            summary.languageCount,
                            formatBytes(Int64(summary.totalBytes)),
                            summary.topName ?? "",
                            Int((summary.topFraction * 100).rounded())))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(String(format: NSLocalizedString(
                            "有效语言数 %.1f（1 为单一语言，等于语言数表示完全均分）",
                            comment: ""), summary.effectiveLanguages))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 4)
                    let rows = LanguageDetailLogic.displayRows(
                        from: languageBytes,
                        otherName: NSLocalizedString("其余语言", comment: ""))
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Circle().fill(languageColor(row.name))
                                    .frame(width: 10, height: 10)
                                Text(row.name).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text(String(format: NSLocalizedString(
                                    "%@ · %.1f%% · 累计 %.1f%%", comment: ""),
                                    formatBytes(Int64(row.bytes)),
                                    row.fraction * 100,
                                    row.cumulativeFraction * 100))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            GeometryReader { geometry in
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(languageColor(row.name).opacity(0.7))
                                    .frame(width: max(3, geometry.size.width
                                        * CGFloat(min(max(row.fraction, 0), 1))),
                                           height: 6)
                            }
                            .frame(height: 6)
                        }
                        .padding(.vertical, 2)
                    }
                    let merged = LanguageDetailLogic.mergedCount(from: languageBytes)
                    if merged > 0 {
                        Text(String(format: NSLocalizedString(
                            "占比不足 1%% 的 %lld 种语言已合并为「其余语言」。",
                            comment: ""), merged))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Text("按 GitHub Linguist 的字节数统计，生成文件与第三方 vendored 代码已被排除；字节数不是行数，也不是文件数。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private func languageColor(_ name: String) -> Color {
        let hex = LanguageSlice(name: name, bytes: 0, fraction: 0).colorHex
        guard let value = UInt64(hex, radix: 16) else { return Theme.accent }
        return Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }

    // MARK: - 提交作者统计

    @ViewBuilder
    private var authorStatsSection: some View {
        Section("提交作者统计") {
            if !activityLoaded && activityError == nil {
                loadingRow("正在加载作者统计…")
            } else if activityComputing {
                Text("GitHub 正在计算这个仓库的周统计，稍后下拉刷新再看。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else if let activityError {
                Text(activityError).foregroundStyle(Theme.red).font(.subheadline)
            } else {
                let rows = AuthorStatsLogic.rows(from: activity)
                if rows.isEmpty {
                    Text("近一年没有可统计的提交作者。")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    let total = AuthorStatsLogic.totalCommits(rows)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: NSLocalizedString(
                            "共 %lld 位作者 · %lld 次提交", comment: ""),
                            rows.count, total))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        if let botShare = AuthorStatsLogic.botShare(rows),
                           botShare > 0 {
                            Text(String(format: NSLocalizedString(
                                "其中机器人提交占 %lld%%", comment: ""),
                                Int((botShare * 100).rounded())))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Picker("排序", selection: $authorSort) {
                        Text("按提交").tag(AuthorStatsLogic.Sort.commits)
                        Text("按新增行").tag(AuthorStatsLogic.Sort.additions)
                        Text("按删除行").tag(AuthorStatsLogic.Sort.deletions)
                        Text("按近 26 周").tag(AuthorStatsLogic.Sort.recent)
                    }
                    .pickerStyle(.segmented)
                    ForEach(Array(AuthorStatsLogic.sorted(rows, by: authorSort)
                        .prefix(20))) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 12) {
                                avatar(url: row.avatarUrl)
                                Text(row.name).foregroundStyle(Theme.textPrimary)
                                if row.isBot {
                                    Text("机器人")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .glassEffect(.regular, in: Capsule())
                                        .foregroundStyle(Theme.orange)
                                }
                                Spacer()
                                Text(String(format: NSLocalizedString(
                                    "%lld 次提交 · %lld%%", comment: ""),
                                    row.commits,
                                    Int((AuthorStatsLogic.share(
                                        commits: row.commits, total: total)
                                        * 100).rounded())))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Text(String(format: NSLocalizedString(
                                "+%lld / -%lld 行 · 活跃 %lld 周 · 近 26 周 %lld 次",
                                comment: ""),
                                row.additions, row.deletions,
                                row.activeWeeks, row.recentCommits))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.leading, 44)
                            if let last = row.lastActiveWeek {
                                Text(String(format: NSLocalizedString(
                                    "最近活跃周：%@", comment: ""),
                                    last.formatted(date: .abbreviated,
                                                   time: .omitted)))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .padding(.leading, 44)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    if rows.count > 20 {
                        Text(String(format: NSLocalizedString(
                            "只显示前 20 位，共 %lld 位作者。", comment: ""),
                            rows.count))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Text("按 GitHub stats/contributors 近一年逐周数据聚合到人；增删行是默认分支历史口径，合并提交与改名会影响数字。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    // MARK: - 提交统计（stats 三接口）

    @ViewBuilder
    private var commitStatsSection: some View {
        Section("提交统计（近一年）") {
            if !statsLoaded && statsError == nil {
                loadingRow("正在加载提交统计…")
            } else if statsComputing {
                VStack(alignment: .leading, spacing: 6) {
                    Text("GitHub 正在计算这个仓库的提交统计，稍后下拉刷新再看。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    Button("重新加载") { Task { await loadCommitStats() } }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            } else if let statsError {
                VStack(alignment: .leading, spacing: 6) {
                    Text(statsError)
                        .font(.caption)
                        .foregroundStyle(Theme.red)
                    Button("重试") { Task { await loadCommitStats() } }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            } else if RepoCommitStatsLogic.totalCommits(commitWeeks) == 0
                        && codeWeeks.isEmpty {
                Text("近一年没有提交统计数据")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                commitStatsSummary
                weekdayChart
                codeFrequencyChart
                participationRow
            }
        }
    }

    @ViewBuilder
    private var commitStatsSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: NSLocalizedString(
                "共 %lld 次提交 · %lld 个活跃周", comment: ""),
                RepoCommitStatsLogic.totalCommits(commitWeeks),
                RepoCommitStatsLogic.activeWeekCount(commitWeeks)))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            if let busiest = RepoCommitStatsLogic.busiestWeek(commitWeeks) {
                Text(String(format: NSLocalizedString(
                    "最活跃的一周：%@ 当周 %lld 次", comment: ""),
                    busiest.weekStart.formatted(date: .abbreviated,
                                                time: .omitted),
                    busiest.total))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            let streak = RepoCommitStatsLogic.currentStreak(commitWeeks)
            if streak > 0 {
                Text(String(format: NSLocalizedString(
                    "已连续 %lld 周有提交", comment: ""), streak))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var weekdayChart: some View {
        let totals = RepoCommitStatsLogic.weekdayTotals(commitWeeks)
        let names: [LocalizedStringKey] = ["周日", "周一", "周二", "周三",
                                           "周四", "周五", "周六"]
        let peak = max(totals.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 8) {
            Text("按星期分布")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(totals.enumerated()), id: \.offset) { index, count in
                    VStack(spacing: 4) {
                        Text("\(count)")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Theme.accent.opacity(count == 0 ? 0.15 : 0.8))
                            .frame(height: max(3, 44 * CGFloat(count)
                                               / CGFloat(peak)))
                        Text(names[index])
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(height: 84, alignment: .bottom)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var codeFrequencyChart: some View {
        let recent = RepoCommitStatsLogic.recentCodeWeeks(codeWeeks)
        VStack(alignment: .leading, spacing: 8) {
            Text("代码增删（近 26 周）")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            if recent.isEmpty {
                Text("暂时没有代码增删数据")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text(String(format: NSLocalizedString(
                    "近一年新增 %lld 行 · 删除 %lld 行 · 净增 %lld 行",
                    comment: ""),
                    RepoCommitStatsLogic.totalAdditions(codeWeeks),
                    RepoCommitStatsLogic.totalDeletions(codeWeeks),
                    RepoCommitStatsLogic.netLines(codeWeeks)))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                let scale = RepoCommitStatsLogic.codeScale(recent)
                HStack(alignment: .center, spacing: 2) {
                    ForEach(recent) { week in
                        VStack(spacing: 1) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(Theme.green.opacity(
                                    week.additions == 0 ? 0.15 : 0.8))
                                .frame(height: max(1, 26 * CGFloat(week.additions)
                                                   / CGFloat(scale)))
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(Theme.red.opacity(
                                    week.deletions == 0 ? 0.15 : 0.8))
                                .frame(height: max(1, 26 * CGFloat(week.deletions)
                                                   / CGFloat(scale)))
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text(String(format:
                            NSLocalizedString(
                                "%@ 当周新增 %lld 行、删除 %lld 行",
                                comment: ""),
                            week.weekStart.formatted(date: .abbreviated,
                                                     time: .omitted),
                            week.additions, week.deletions)))
                    }
                }
                .frame(height: 56)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var participationRow: some View {
        if let participation,
           let share = RepoCommitStatsLogic.ownerShare(participation) {
            let totals = RepoCommitStatsLogic.participationTotals(participation)
            VStack(alignment: .leading, spacing: 6) {
                Text("所有者参与")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(String(format: NSLocalizedString(
                    "所有者提交 %lld 次，占全部 %lld 次的 %lld%%",
                    comment: ""),
                    totals.owner, totals.all, Int((share * 100).rounded())))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                ProgressView(value: share)
                    .tint(Theme.accent)
                    .accessibilityLabel(Text("所有者提交占比"))
                    .accessibilityValue(Text(String(format: NSLocalizedString(
                        "%lld%%", comment: ""),
                        Int((share * 100).rounded()))))
            }
            .padding(.vertical, 4)
        }
    }

    private func loadCommitStats() async {
        do {
            async let activityResult = GitHubAPI.shared.commitActivity(repo: repo)
            async let codeResult = GitHubAPI.shared.codeFrequency(repo: repo)
            async let partResult = GitHubAPI.shared.participation(repo: repo)
            let activity = try await activityResult
            let code = try await codeResult
            let part = try await partResult
            commitWeeks = activity.weeks
            codeWeeks = code.weeks
            participation = part.stats
            statsComputing = activity.computing || code.computing
                || part.computing
            statsError = nil
        } catch {
            if error.isCancellationError { return }
            commitWeeks = []
            codeWeeks = []
            participation = nil
            statsComputing = false
            statsError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        statsLoaded = true
    }

    private func avatar(url: URL?) -> some View {
        CachedAsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.circle.fill")
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(width: 32, height: 32)
        .clipShape(Circle())
        .glassEffect(.regular, in: Circle())
    }

    private func loadingRow(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(Theme.textSecondary)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        // 三块并行、各自兜错，互不拖垮
        async let traffic: Void = loadTraffic()
        async let sources: Void = loadSources()
        async let collabs: Void = loadCollaborators()
        async let contribs: Void = loadContributors()
        async let weekly: Void = loadActivity()
        async let stats: Void = loadCommitStats()
        async let langs: Void = loadLanguages()
        _ = await (traffic, sources, collabs, contribs, weekly, stats, langs)
    }

    private func loadTraffic() async {
        do {
            async let fetchedViews = GitHubAPI.shared.trafficViews(repo: repo)
            async let fetchedClones = GitHubAPI.shared.trafficClones(repo: repo)
            views = try await fetchedViews
            clones = try await fetchedClones
            trafficError = nil
            trafficForbidden = false
        } catch {
            if error.isCancellationError { return }
            views = nil
            clones = nil
            if case GitHubError.http(let code, _) = error, code == 403 || code == 404 {
                trafficForbidden = true
                trafficError = nil
            } else {
                trafficForbidden = false
                trafficError = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func loadSources() async {
        do {
            async let fetchedReferrers = GitHubAPI.shared.trafficReferrers(repo: repo)
            async let fetchedPaths = GitHubAPI.shared.trafficPaths(repo: repo)
            referrers = try await fetchedReferrers
            paths = try await fetchedPaths
            sourcesError = nil
            sourcesForbidden = false
        } catch {
            if error.isCancellationError { return }
            referrers = []
            paths = []
            if case GitHubError.http(let code, _) = error, code == 403 || code == 404 {
                sourcesForbidden = true
                sourcesError = nil
            } else {
                sourcesForbidden = false
                sourcesError = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
        sourcesLoaded = true
    }

    private func loadCollaborators() async {
        do {
            collaborators = try await GitHubAPI.shared.collaborators(repo: repo)
            collaboratorsError = nil
        } catch {
            if error.isCancellationError { return }
            collaboratorsError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadActivity() async {
        do {
            let result = try await GitHubAPI.shared.contributorActivity(repo: repo)
            activity = result.activity
            activityComputing = result.computing
            activityError = nil
        } catch {
            if error.isCancellationError { return }
            activity = []
            activityComputing = false
            activityError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        activityLoaded = true
    }

    private func loadLanguages() async {
        do {
            languageBytes = try await GitHubAPI.shared.languages(repo: repo)
            languagesError = nil
        } catch {
            if error.isCancellationError { return }
            languageBytes = [:]
            languagesError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        languagesLoaded = true
    }

    private func loadContributors() async {
        do {
            contributors = try await GitHubAPI.shared.contributors(repo: repo)
            contributorsError = nil
        } catch {
            if error.isCancellationError { return }
            contributorsError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
