import SwiftUI

/// 关注动态流：关注的人与 Watch 的仓库的动态（received_events），
/// 可切到本人发出的动态（events）。分类筛选 + 按天分组，分页加载。
/// GitHub 只保留最近 90 天、最多 300 条，界面如实说明。
struct FollowingFeedView: View {
    let login: String
    var isSelf: Bool = true

    enum Source: String, CaseIterable, Identifiable {
        case received, own
        var id: String { rawValue }
    }

    @State private var source: Source = .received
    @State private var filter: FeedFilter = .all
    @State private var events: [RepoEvent] = []
    @State private var page = 1
    @State private var mayHaveMore = false
    @State private var loading = true
    @State private var loadingMore = false
    @State private var errorMessage: String?

    private var filtered: [RepoEvent] { FeedLogic.filtered(events, by: filter) }
    private var groups: [(day: FeedDay, events: [RepoEvent])] {
        FeedLogic.groupedByDay(filtered)
    }
    private var counts: [FeedFilter: Int] { FeedLogic.counts(in: events) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("动态来源", selection: $source) {
                Text("关注动态").tag(Source.received)
                Text(isSelf ? LocalizedStringKey("我的动态")
                     : LocalizedStringKey("本人动态")).tag(Source.own)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .onChange(of: source) { _, _ in
                Task { await load() }
            }

            filterChips

            if loading && events.isEmpty {
                SkeletonListView()
            } else if events.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage, title: "动态加载失败") {
                    Task { await load() }
                }
            } else if events.isEmpty {
                EmptyStateView(
                    icon: "bolt",
                    title: source == .received ? "暂无关注动态" : "暂无动态",
                    message: source == .received
                        ? "关注的人或 Watch 的仓库有新动态时，会出现在这里。GitHub 只保留最近 90 天的动态。"
                        : "这个账号最近 90 天没有公开动态记录。")
            } else if filtered.isEmpty {
                EmptyStateView(
                    icon: "line.3.horizontal.decrease.circle",
                    title: "这一类暂时没有动态",
                    message: "已加载的动态里没有这一类，加载更多或换个分类看看。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.events) { event in
                                if let url = event.webURL ?? event.repoWebURL {
                                    Link(destination: url) {
                                        RepoEventRow(event: event, showRepo: true)
                                    }
                                } else {
                                    RepoEventRow(event: event, showRepo: true)
                                }
                            }
                        } header: {
                            Text(group.day.titleKey)
                        }
                    }
                    if mayHaveMore {
                        Section {
                            Button {
                                Task { await loadMore() }
                            } label: {
                                if loadingMore {
                                    HStack {
                                        ProgressView().controlSize(.small)
                                        Text("正在加载…")
                                    }
                                } else {
                                    Text("加载更多")
                                }
                            }
                            .disabled(loadingMore)
                        } footer: {
                            Text("GitHub 只保留最近 90 天、最多 300 条动态。点一条可在浏览器打开对应页面。")
                        }
                    } else {
                        Section {
                        } footer: {
                            Text("GitHub 只保留最近 90 天、最多 300 条动态。点一条可在浏览器打开对应页面。")
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .appBackground()
        .navigationTitle("关注动态")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FeedFilter.allCases) { item in
                    Button {
                        filter = item
                    } label: {
                        HStack(spacing: 4) {
                            Text(item.titleKey)
                            if let count = counts[item], count > 0 {
                                Text("\(count)")
                                    .font(.caption2.weight(.semibold))
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .tint(filter == item ? Theme.accent : Theme.textSecondary)
                    .accessibilityLabel(Text(item.titleKey))
                    .accessibilityAddTraits(filter == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private func fetch(page: Int) async throws -> [RepoEvent] {
        source == .received
            ? try await GitHubAPI.shared.receivedEvents(login: login, page: page)
            : try await GitHubAPI.shared.userEvents(login: login, page: page)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let sourceAtStart = source
        do {
            let first = try await fetch(page: 1)
            // 加载期间切了来源，旧结果不覆盖
            guard sourceAtStart == source else { return }
            events = PaginationLogic.merged([], first, id: \.id)
            page = 1
            mayHaveMore = first.count >= 30
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            guard sourceAtStart == source else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !loadingMore, mayHaveMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let sourceAtStart = source
        do {
            let next = try await fetch(page: page + 1)
            guard sourceAtStart == source else { return }
            events = PaginationLogic.merged(events, next, id: \.id)
            page += 1
            // events 接口最多 10 页（300 条），到顶不再给假按钮
            mayHaveMore = next.count >= 30 && page < 10
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
