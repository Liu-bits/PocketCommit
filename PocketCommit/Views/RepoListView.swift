import SwiftUI

struct RepoListView: View {
    @EnvironmentObject var auth: AuthService
    @State private var repos: [Repository] = []
    @State private var search = ""
    @State private var loading = true
    @State private var errorMessage: String?

    private var filtered: [Repository] {
        guard !search.isEmpty else { return repos }
        return repos.filter {
            $0.fullName.localizedCaseInsensitiveContains(search)
                || ($0.description?.localizedCaseInsensitiveContains(search) ?? false)
        }
    }

    var body: some View {
        Group {
            if loading && repos.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载你的仓库…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, repos.isEmpty {
                EmptyStateView(icon: "wifi.exclamationmark",
                               title: "加载失败", message: LocalizedStringKey(errorMessage))
            } else if filtered.isEmpty {
                EmptyStateView(icon: "folder",
                               title: search.isEmpty ? "还没有仓库" : "没搜到",
                               message: search.isEmpty
                                   ? "这个账号下暂时没有可访问的仓库"
                                   : "换个关键词试试")
            } else {
                List(filtered) { repo in
                    NavigationLink {
                        RepoDetailView(repo: repo)
                    } label: {
                        RepoRow(repo: repo)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("仓库")
        .searchable(text: $search, prompt: "搜索仓库")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            repos = try await GitHubAPI.shared.repositories()
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct RepoRow: View {
    let repo: Repository
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: repo.isPrivate ? "lock.fill" : "book.closed.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text(repo.fullName)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if repo.isPrivate {
                    StatusBadge(text: "私有", color: Theme.orange)
                }
            }
            if let description = repo.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            HStack(spacing: 14) {
                if let language = repo.language {
                    Label(language, systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Label("\(repo.stargazersCount)", systemImage: "star")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text(repo.updatedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }
}
