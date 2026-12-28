import SwiftUI

/// Markdown 编辑增强条：工具栏（加粗/标题/列表/代码块…）+
/// 引用自动补全（文末打 # 弹 Issue/PR、打 @ 弹协作者/贡献者）。
/// 挂在任意绑定 String 的输入框下面即可，候选数据按仓库懒加载一次，
/// 拉不到就只剩工具栏，不挡正常打字。
struct MarkdownComposerBar: View {
    let repo: Repository
    @Binding var text: String

    @State private var issues: [Issue] = []
    @State private var userLogins: [String] = []
    @State private var candidatesLoaded = false
    @State private var candidatesFailed = false

    private var trigger: MentionTrigger? {
        MentionLogic.detectTrigger(in: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let trigger {
                suggestionList(trigger)
            }
            toolbar
        }
        .task { await loadCandidates() }
    }

    // MARK: 工具栏

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(MarkdownAction.allCases) { action in
                    Button {
                        text = MarkdownToolbarLogic.apply(
                            action, to: text,
                            placeholder: NSLocalizedString("文字", comment: ""))
                    } label: {
                        Image(systemName: action.systemImage)
                            .font(.footnote)
                            .frame(width: 34, height: 30)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 9))
                    .iconButtonAccessibility(LocalizedStringKey(action.titleKey))
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: 补全候选

    @ViewBuilder
    private func suggestionList(_ trigger: MentionTrigger) -> some View {
        switch trigger.kind {
        case .issue:
            let matches = MentionLogic.filterIssues(issues, query: trigger.query)
            if matches.isEmpty {
                hint(candidatesFailed
                     ? "引用候选加载失败，可以直接手输编号。"
                     : "没有匹配的 Issue / PR，可以直接手输编号。")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(matches) { issue in
                        Button {
                            text = MentionLogic.applying(
                                "#\(issue.number)", trigger: trigger, to: text)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: issue.isPullRequest
                                      ? "arrow.triangle.pull"
                                      : "smallcircle.filled.circle")
                                    .foregroundStyle(issue.isOpen
                                                     ? Theme.green : Theme.textSecondary)
                                Text("#\(issue.number)")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                                Text(issue.title)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                    .foregroundStyle(Theme.textPrimary)
                                if !issue.isOpen {
                                    Text("已关闭")
                                        .font(.caption2)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
            }
        case .user:
            let matches = MentionLogic.filterUsers(userLogins, query: trigger.query)
            if matches.isEmpty {
                hint(candidatesFailed
                     ? "引用候选加载失败，可以直接手输用户名。"
                     : "没有匹配的用户，可以直接手输用户名。")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(matches, id: \.self) { login in
                            Button {
                                text = MentionLogic.applying(
                                    "@\(login)", trigger: trigger, to: text)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "at")
                                        .font(.caption2)
                                    Text(login).font(.subheadline)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular, in: Capsule())
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func hint(_ key: String) -> some View {
        Text(NSLocalizedString(key, comment: ""))
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
    }

    // MARK: 候选数据

    /// Issue/PR 一次拉最近更新的 100 个（含已关闭，issues 接口混入 PR
    /// 正好两类都有）；用户优先协作者（没权限 403 时退贡献者），
    /// 再补仓库所有者。任何一路失败都不挡打字，只在弹候选时如实提示。
    private func loadCandidates() async {
        guard !candidatesLoaded else { return }
        candidatesLoaded = true
        var failed = false
        do {
            issues = try await GitHubAPI.shared.issues(
                repo: repo, state: "all", page: 1, perPage: 100)
        } catch {
            if !error.isCancellationError { failed = true }
        }
        var logins: [String] = [repo.owner.login]
        do {
            logins += try await GitHubAPI.shared.collaborators(repo: repo)
                .map(\.login)
        } catch {
            do {
                logins += try await GitHubAPI.shared.contributors(repo: repo)
                    .compactMap(\.login)
            } catch {
                if !error.isCancellationError { failed = true }
            }
        }
        userLogins = logins
        candidatesFailed = failed
    }
}
