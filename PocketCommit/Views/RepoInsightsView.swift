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
    @State private var loading = true

    var body: some View {
        List {
            trafficSection
            collaboratorsSection
            contributorsSection
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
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
                ForEach(Array(contributors.enumerated()), id: \.offset) { index, person in
                    HStack(spacing: 12) {
                        Text("\(index + 1)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 24)
                        avatar(url: person.avatarUrl)
                        Text(person.displayName)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(String(format: NSLocalizedString("%lld 次贡献", comment: ""),
                                    person.contributions))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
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
        async let collabs: Void = loadCollaborators()
        async let contribs: Void = loadContributors()
        _ = await (traffic, collabs, contribs)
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
