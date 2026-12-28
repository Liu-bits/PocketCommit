import SwiftUI

/// PR 详情「请求审查」段：待审查的个人与团队、从协作者里选人请求、
/// 手输用户名/团队 slug 请求、撤销请求。全部走 requested_reviewers 接口，
/// 没权限或对方不是协作者时 GitHub 的拒绝原因原样显示。
struct ReviewRequestSection: View {
    let repo: Repository
    let number: Int
    let authorLogin: String?
    let isOpen: Bool

    @State private var requested: RequestedReviewers?
    @State private var candidates: [Collaborator] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var notice: String?
    @State private var busyLogin: String?
    @State private var manualName = ""
    @State private var manualIsTeam = false

    var body: some View {
        Group {
            if loading && requested == nil {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载待审查名单…").foregroundStyle(Theme.textSecondary)
                }
            } else if let loadError, requested == nil {
                ErrorRetryView(message: loadError) { Task { await load() } }
            } else {
                content
            }
            if let notice {
                Text(notice).font(.caption).foregroundStyle(Theme.green)
            }
            if let actionError {
                Text(actionError).font(.caption).foregroundStyle(Theme.red)
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        let users = requested?.users ?? []
        let teams = requested?.teams ?? []
        if users.isEmpty && teams.isEmpty {
            Text("还没有请求任何人审查")
                .foregroundStyle(Theme.textSecondary)
        }
        ForEach(users) { user in
            HStack(spacing: 10) {
                CachedAsyncImage(url: user.avatarUrl) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "person.crop.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(width: 28, height: 28)
                .clipShape(Circle())
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(user.login).foregroundStyle(Theme.textPrimary)
                    Text("等待审查").font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if isOpen {
                    Button("撤销") {
                        Task { await remove(reviewers: [user.login], teams: []) }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(busyLogin != nil)
                }
            }
        }
        ForEach(teams) { team in
            HStack(spacing: 10) {
                Image(systemName: "person.3.fill")
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(team.name).foregroundStyle(Theme.textPrimary)
                    Text("团队 · @\(team.slug)").font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if isOpen {
                    Button("撤销") {
                        Task { await remove(reviewers: [], teams: [team.slug]) }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(busyLogin != nil)
                }
            }
        }

        if isOpen {
            if !candidates.isEmpty {
                Menu {
                    ForEach(candidates) { person in
                        Button(person.login) {
                            Task { await request(reviewers: [person.login], teams: []) }
                        }
                    }
                } label: {
                    Label("从协作者里选人请求审查", systemImage: "person.badge.plus")
                }
                .disabled(busyLogin != nil)
            }
            Picker("请求对象", selection: $manualIsTeam) {
                Text("个人").tag(false)
                Text("团队").tag(true)
            }
            .pickerStyle(.segmented)
            HStack(spacing: 10) {
                TextField(manualIsTeam ? "团队 slug（小写）" : "GitHub 用户名",
                          text: $manualName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .cardStyle(cornerRadius: 14)
                Button("请求审查") {
                    let name = manualName.trimmingCharacters(in: .whitespaces)
                    Task {
                        if manualIsTeam {
                            await request(reviewers: [], teams: [name])
                        } else {
                            await request(reviewers: [name], teams: [])
                        }
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(busyLogin != nil || !manualValid)
            }
            if !manualName.trimmingCharacters(in: .whitespaces).isEmpty && !manualValid {
                Text(manualIsTeam
                     ? "团队 slug 只能是小写字母、数字和连字符。"
                     : "用户名只能是字母、数字和连字符，不能以连字符开头或结尾。")
                    .font(.caption)
                    .foregroundStyle(Theme.orange)
            }
            Text("只能请求有仓库访问权限的人；请求 PR 作者本人会被 GitHub 拒绝。")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        } else {
            Text("PR 已关闭，不能再请求审查。")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var manualValid: Bool {
        let name = manualName.trimmingCharacters(in: .whitespaces)
        if manualIsTeam {
            return ReviewRequestLogic.isValidTeamSlug(name)
                && !(requested?.teams ?? []).contains {
                    $0.slug.caseInsensitiveCompare(name) == .orderedSame
                }
        }
        return ReviewRequestLogic.isValidUsername(name)
            && ReviewRequestLogic.canRequest(
                login: name, authorLogin: authorLogin,
                alreadyRequested: (requested?.users ?? []).map(\.login))
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let r = GitHubAPI.shared.requestedReviewers(repo: repo, number: number)
            async let c = GitHubAPI.shared.collaborators(repo: repo)
            let result = try await r
            requested = result
            // 协作者拉不到（没权限）只影响选人菜单，手输仍可用
            let people = (try? await c) ?? []
            candidates = ReviewRequestLogic.candidates(
                collaborators: people, authorLogin: authorLogin,
                alreadyRequested: result.users.map(\.login))
            loadError = nil
        } catch {
            if error.isCancellationError { return }
            loadError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func request(reviewers: [String], teams: [String]) async {
        guard busyLogin == nil else { return }
        busyLogin = reviewers.first ?? teams.first ?? ""
        defer { busyLogin = nil }
        actionError = nil
        notice = nil
        do {
            requested = try await GitHubAPI.shared.requestReviewers(
                repo: repo, number: number, reviewers: reviewers, teams: teams)
            manualName = ""
            notice = NSLocalizedString("审查请求已发送", comment: "")
            await load()
        } catch {
            if error.isCancellationError { return }
            actionError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func remove(reviewers: [String], teams: [String]) async {
        guard busyLogin == nil else { return }
        busyLogin = reviewers.first ?? teams.first ?? ""
        defer { busyLogin = nil }
        actionError = nil
        notice = nil
        do {
            requested = try await GitHubAPI.shared.removeRequestedReviewers(
                repo: repo, number: number, reviewers: reviewers, teams: teams)
            notice = NSLocalizedString("审查请求已撤销", comment: "")
            await load()
        } catch {
            if error.isCancellationError { return }
            actionError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
