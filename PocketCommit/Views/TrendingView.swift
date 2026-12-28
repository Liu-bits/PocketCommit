import SwiftUI

/// 趋势仓库：GitHub 没有公开 Trending 接口，用搜索接口近似
/// （近 N 天新建、按总星标排序），口径在页脚如实说明。
struct TrendingView: View {
    @State private var period: TrendingPeriod = .week
    @State private var language: String?
    @State private var repos: [Repository] = []
    @State private var page = 1
    @State private var loading = false
    @State private var loadingMore = false
    @State private var loadedOnce = false
    @State private var errorMessage: String?
    /// 切周期/语言后旧请求不覆盖新列表
    @State private var requestSerial = 0

    private var mayHaveMore: Bool { repos.count >= page * 30 }

    var body: some View {
        VStack(spacing: 0) {
            Picker("时间范围", selection: $period) {
                ForEach(TrendingPeriod.allCases) { item in
                    Text(item.titleKey).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 10)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    languageChip(title: NSLocalizedString("全部语言", comment: ""),
                                 value: nil)
                    ForEach(TrendingLogic.languages, id: \.self) { name in
                        languageChip(title: name, value: name)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            content
        }
        .appBackground()
        .navigationTitle("趋势仓库")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: period) { _, _ in Task { await load() } }
        .onChange(of: language) { _, _ in Task { await load() } }
    }

    @ViewBuilder
    private var content: some View {
        if loading && repos.isEmpty {
            SkeletonListView()
        } else if repos.isEmpty, let errorMessage {
            ErrorRetryView(message: errorMessage) {
                Task { await load() }
            }
        } else if repos.isEmpty && loadedOnce {
            EmptyStateView(
                icon: "flame",
                title: "这个范围暂时没有趋势仓库",
                message: "换个时间范围或语言看看。")
        } else {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(Theme.red)
                            .font(.subheadline)
                    }
                }
                ForEach(Array(repos.enumerated()), id: \.element.id) { index, repo in
                    NavigationLink {
                        RepoDetailView(repo: repo)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(index < 3 ? Theme.orange
                                                 : Theme.textSecondary)
                                .frame(width: 30, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 4) {
                                RepoRow(repo: repo)
                                if let perDay = TrendingLogic.starsPerDay(
                                    stars: repo.stargazersCount,
                                    createdAt: repo.createdAt) {
                                    Label(TrendingLogic.starsPerDayText(perDay),
                                          systemImage: "flame.fill")
                                        .font(.caption)
                                        .foregroundStyle(Theme.orange)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                if mayHaveMore {
                    Section {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            HStack {
                                Spacer()
                                if loadingMore {
                                    ProgressView().controlSize(.small)
                                }
                                Text("加载更多")
                                Spacer()
                            }
                        }
                        .disabled(loadingMore)
                    }
                }
                Section {
                } footer: {
                    Text("GitHub 没有公开的趋势榜单接口，这里按「近 N 天新建、总星标从高到低」近似，星标下限随范围调整；和 github.com/trending 的口径不完全一样。")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable { await load() }
        }
    }

    private func languageChip(title: String, value: String?) -> some View {
        Button {
            language = value
        } label: {
            Text(title)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: Capsule())
                .foregroundStyle(language == value ? Theme.accent
                                 : Theme.textPrimary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(language == value ? .isSelected : [])
    }

    private func load() async {
        requestSerial += 1
        let serial = requestSerial
        loading = true
        defer { if serial == requestSerial { loading = false } }
        do {
            let first = try await GitHubAPI.shared.trendingRepositories(
                period: period, language: language, page: 1)
            guard serial == requestSerial else { return }
            repos = PaginationLogic.merged([], first, id: \.id)
            page = 1
            loadedOnce = true
            errorMessage = nil
        } catch {
            guard serial == requestSerial, !error.isCancellationError else { return }
            loadedOnce = true
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !loadingMore, mayHaveMore else { return }
        let serial = requestSerial
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await GitHubAPI.shared.trendingRepositories(
                period: period, language: language, page: page + 1)
            guard serial == requestSerial else { return }
            repos = PaginationLogic.merged(repos, next, id: \.id)
            page += 1
            errorMessage = nil
        } catch {
            guard serial == requestSerial, !error.isCancellationError else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
