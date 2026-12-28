import SwiftUI

/// 仓库活动动态：REST /repos/{owner}/{repo}/events。
/// GitHub 只保留最近 90 天、最多 300 条，界面如实说明。
struct RepoActivityView: View {
    let repo: Repository

    @State private var events: [RepoEvent] = []
    @State private var page = 1
    @State private var mayHaveMore = false
    @State private var loading = true
    @State private var loadingMore = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && events.isEmpty {
                SkeletonListView()
            } else if events.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage, title: "动态加载失败") {
                    Task { await load() }
                }
            } else if events.isEmpty {
                EmptyStateView(
                    icon: "bolt",
                    title: "暂无动态",
                    message: "GitHub 只保留最近 90 天的仓库动态，这个仓库最近没有活动记录。")
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                    Section {
                        ForEach(events) { event in
                            if let url = event.webURL {
                                Link(destination: url) {
                                    RepoEventRow(event: event)
                                }
                            } else {
                                RepoEventRow(event: event)
                            }
                        }
                        if mayHaveMore {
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
                        }
                    } footer: {
                        Text("GitHub 只保留最近 90 天、最多 300 条动态。点一条可在浏览器打开对应页面。")
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("活动动态")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            events = try await GitHubAPI.shared.repoEvents(repo: repo, page: 1)
            page = 1
            mayHaveMore = events.count >= 30
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !loadingMore, mayHaveMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await GitHubAPI.shared.repoEvents(
                repo: repo, page: page + 1)
            let known = Set(events.map(\.id))
            events.append(contentsOf: next.filter { !known.contains($0.id) })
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

struct RepoEventRow: View {
    let event: RepoEvent
    /// 关注动态流里标明事件发生在哪个仓库；仓库自己的动态页不重复显示。
    var showRepo: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                CachedAsyncImage(url: event.actor?.avatarUrl) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Theme.surfaceElevated)
                }
                .frame(width: 36, height: 36)
                .clipShape(Circle())
                Image(systemName: RepoEventLogic.icon(for: event))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(3)
                    .glassEffect(.regular, in: Circle())
                    .offset(x: 4, y: 4)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(RepoEventLogic.summary(for: event))
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                if let detail = RepoEventLogic.detail(for: event) {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
                if showRepo, let repoName = event.repoName {
                    Label(repoName, systemImage: "book.closed")
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                }
                Text(event.createdAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
            if event.webURL != nil || (showRepo && event.repoWebURL != nil) {
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}
