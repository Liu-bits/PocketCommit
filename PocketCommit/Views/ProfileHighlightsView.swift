import SwiftUI

/// 个人主页「徽章与成就」段。
/// 身份徽章走 GraphQL 真数据；成就徽章 GitHub 没有公开接口，
/// 如实说明并给网页直达，不编造。加载失败只在本段报错重试。
struct ProfileHighlightsSection: View {
    let login: String

    @State private var highlights: ProfileHighlights?
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading && highlights == nil {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在加载徽章…").foregroundStyle(Theme.textSecondary)
                }
            } else if let highlights {
                content(highlights)
            } else if let errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Text(errorMessage)
                        .foregroundStyle(Theme.red)
                        .font(.subheadline)
                    Button("重试") { Task { await load() } }
                        .buttonStyle(.glass)
                }
                .padding(.vertical, 4)
            }
        }
        .task(id: login) { await load() }
    }

    @ViewBuilder
    private func content(_ highlights: ProfileHighlights) -> some View {
        let badges = ProfileHighlightLogic.badges(from: highlights)
        VStack(alignment: .leading, spacing: 10) {
            if let status = ProfileHighlightLogic.statusText(from: highlights) {
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
            }
            if badges.isEmpty {
                Text("暂无身份徽章")
                    .foregroundStyle(Theme.textSecondary)
                    .font(.subheadline)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(badges) { badge in
                        Label(LocalizedStringKey(badge.titleKey),
                              systemImage: badge.icon)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(color(for: badge.kind))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .glassEffect(.regular, in: Capsule())
                    }
                }
            }
            if let pronouns = highlights.pronouns, !pronouns.isEmpty {
                Label(pronouns, systemImage: "person.text.rectangle")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let twitter = highlights.twitterUsername, !twitter.isEmpty,
               let url = URL(string: "https://x.com/\(twitter)") {
                Link(destination: url) {
                    Label("@\(twitter)", systemImage: "at")
                        .font(.caption)
                }
            }
            Divider()
            Text("成就徽章（Achievements）GitHub 没有公开接口，App 里拿不到数据，只能去网页看。")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            if let url = ProfileHighlightLogic.achievementsURL(login: login) {
                Link(destination: url) {
                    Label("在 GitHub 网页查看成就", systemImage: "medal")
                        .font(.subheadline)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func color(for kind: ProfileBadge.Kind) -> Color {
        switch kind {
        case .gitHubStar: return Theme.orange
        case .campusExpert: return Theme.accent
        case .employee: return Theme.textPrimary
        case .developerProgram: return Theme.accent
        case .sponsors: return Theme.red
        case .hireable: return Theme.green
        case .limitedAvailability: return Theme.orange
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            highlights = try await GitHubAPI.shared.profileHighlights(login: login)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
