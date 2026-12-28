import SwiftUI

/// 仓库健康检查 + 模板预览：README/LICENSE/行为准则等门面文件齐不齐、
/// 健康分多少、缺的先补哪些；Issue/PR 模板长什么样点开预览。
/// 健康判定只看当前分支文件树，组织级默认健康文件查不到，如实说明。
struct RepoHealthView: View {
    let repo: Repository
    let branch: String

    @State private var items: [HealthCheckItem] = []
    @State private var truncated = false
    @State private var issueTemplates: [IssueTemplate] = []
    @State private var blankIssuesEnabled = true
    @State private var prTemplates: [PullRequestTemplate] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var templatesError: String?

    private var score: Int { RepoHealthLogic.score(items: items) }

    var body: some View {
        Group {
            if loading && items.isEmpty {
                SkeletonListView()
            } else if items.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else {
                List {
                    scoreSection
                    checksSection
                    templatesSection
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("健康检查与模板")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    // MARK: - 健康分

    private var scoreSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(score)")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(scoreColor)
                    Text("/ 100")
                        .foregroundStyle(Theme.textSecondary)
                    StatusBadge(
                        text: LocalizedStringKey(
                            RepoHealthLogic.gradeKey(score: score)),
                        color: scoreColor)
                    Spacer()
                    Text(String(format: NSLocalizedString(
                        "%lld/%lld 项齐全", comment: ""),
                        items.filter(\.isPresent).count, items.count))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                ProgressView(value: Double(score), total: 100)
                    .tint(scoreColor)
                    .accessibilityLabel(Text("健康分"))
                    .accessibilityValue(Text("\(score)"))
                let missing = RepoHealthLogic.missingByPriority(items: items)
                if let first = missing.first {
                    Text(String(format: NSLocalizedString(
                        "先补这一项最划算：%@（建议放在 %@）", comment: ""),
                        NSLocalizedString(first.titleKey, comment: ""),
                        first.suggestedPath))
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                } else if !items.isEmpty {
                    Text("检查项全齐了，这个仓库的门面很完整。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.green)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(String(format: NSLocalizedString(
                "健康分（%@ 分支）", comment: ""), branch))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("按当前分支的文件树判定，必需项权重最高。组织账号的默认健康文件（放在组织 .github 仓库里的）这里查不到，可能显示缺失但实际生效。")
                if truncated {
                    Text("仓库文件太多，GitHub 没返回全部路径，这次检查可能不全。")
                        .foregroundStyle(Theme.orange)
                }
            }
        }
    }

    private var scoreColor: Color {
        switch score {
        case 70...: return Theme.green
        case 40..<70: return Theme.orange
        default: return Theme.red
        }
    }

    // MARK: - 检查项

    private var checksSection: some View {
        Section("健康文件") {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.isPresent
                          ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(item.isPresent
                                         ? Theme.green : Theme.red)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(LocalizedStringKey(item.titleKey))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            StatusBadge(text: importanceText(item.importance),
                                        color: importanceColor(item.importance))
                        }
                        Text(LocalizedStringKey(item.detailKey))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        if let foundPath = item.foundPath {
                            Text(foundPath)
                                .font(.caption2.monospaced())
                                .foregroundStyle(Theme.green)
                        } else {
                            Text(String(format: NSLocalizedString(
                                "建议放在 %@", comment: ""),
                                item.suggestedPath))
                                .font(.caption2.monospaced())
                                .foregroundStyle(Theme.orange)
                        }
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(String(format: NSLocalizedString(
                    "%@，%@", comment: ""),
                    NSLocalizedString(item.titleKey, comment: ""),
                    NSLocalizedString(item.isPresent ? "已有" : "缺失",
                                      comment: ""))))
            }
        }
    }

    private func importanceText(
        _ importance: HealthCheckItem.Importance) -> LocalizedStringKey {
        switch importance {
        case .essential: return "必需"
        case .recommended: return "推荐"
        case .optional: return "可选"
        }
    }

    private func importanceColor(
        _ importance: HealthCheckItem.Importance) -> Color {
        switch importance {
        case .essential: return Theme.red
        case .recommended: return Theme.orange
        case .optional: return Theme.textSecondary
        }
    }

    // MARK: - 模板预览

    private var templatesSection: some View {
        Section {
            if let templatesError {
                VStack(alignment: .leading, spacing: 6) {
                    Text(templatesError)
                        .font(.subheadline)
                        .foregroundStyle(Theme.red)
                    Button("重试") { Task { await load() } }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            }
            if issueTemplates.isEmpty && prTemplates.isEmpty
                && templatesError == nil {
                Text("这个仓库没有 Issue 模板，也没有 PR 模板。新建 Issue/PR 时是空白表单。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            ForEach(issueTemplates) { template in
                NavigationLink {
                    IssueTemplatePreviewView(repo: repo, branch: branch,
                                             template: template)
                } label: {
                    templateRow(
                        icon: "exclamationmark.bubble",
                        title: template.name,
                        subtitle: template.about.isEmpty
                            ? template.path : template.about,
                        badge: template.isForm ? "表单模板" : "Markdown")
                }
            }
            ForEach(prTemplates) { template in
                NavigationLink {
                    PullRequestTemplatePreviewView(
                        repo: repo, branch: branch, template: template)
                } label: {
                    templateRow(
                        icon: "arrow.triangle.pull",
                        title: template.displayName,
                        subtitle: template.path,
                        badge: "PR 模板")
                }
            }
            if !blankIssuesEnabled {
                Label("这个仓库不允许空白 Issue，必须选模板才能新建。",
                      systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(Theme.orange)
            }
        } header: {
            Text("模板预览")
        } footer: {
            Text("点开看模板正文和自动套用的标题、标签、指派。真正新建时在 Issues / PR 页选模板套用。")
        }
    }

    private func templateRow(icon: String, title: String,
                             subtitle: String,
                             badge: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            Spacer()
            StatusBadge(text: badge, color: Theme.accent)
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        // 健康检查和模板并行拉，一边失败不挡另一边
        async let healthTask = GitHubAPI.shared.repoHealth(
            repo: repo, branch: branch)
        async let issueTask = GitHubAPI.shared.issueTemplates(
            repo: repo, branch: branch)
        async let prTask = GitHubAPI.shared.pullRequestTemplates(
            repo: repo, branch: branch)
        do {
            let health = try await healthTask
            items = health.items
            truncated = health.truncated
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        do {
            let result = try await issueTask
            issueTemplates = result.templates
            blankIssuesEnabled = result.blankIssuesEnabled
            prTemplates = try await prTask
            templatesError = nil
        } catch {
            if error.isCancellationError { return }
            templatesError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// Issue 模板预览：字段 + 正文渲染。表单模板没有现成正文，如实说明。
struct IssueTemplatePreviewView: View {
    let repo: Repository
    let branch: String
    let template: IssueTemplate

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(template.name)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    if !template.about.isEmpty {
                        Text(template.about)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Text(template.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 4)
            }
            let fields = TemplatePreviewLogic.issueTemplateFields(template)
            if !fields.isEmpty {
                Section("套用时自动填") {
                    ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                        HStack {
                            Text(LocalizedStringKey(field.titleKey))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text(field.value)
                                .foregroundStyle(Theme.textPrimary)
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.subheadline)
                    }
                }
            }
            Section("模板正文") {
                if template.isForm {
                    Text("这是 YAML 表单模板：新建 Issue 时 GitHub 会按表单字段逐项让报告者填，App 内套用只能带上标题、标签和指派，字段本身要去 GitHub 网页填。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                } else if template.body.isEmpty {
                    Text("这个模板没有正文，只有标题/标签等字段。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    MarkdownPreview(
                        text: template.body,
                        imageContext: MarkdownImageContext(
                            repo: repo, branch: branch,
                            filePath: template.path),
                        embedded: true)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("Issue 模板")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// PR 模板预览：正文渲染 + 字数。
struct PullRequestTemplatePreviewView: View {
    let repo: Repository
    let branch: String
    let template: PullRequestTemplate

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(template.displayName)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(template.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                    Text(String(format: NSLocalizedString(
                        "正文 %lld 字", comment: ""),
                        TemplatePreviewLogic.bodyCharacterCount(template.body)))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 4)
            }
            Section("模板正文") {
                if template.body.trimmingCharacters(
                    in: .whitespacesAndNewlines).isEmpty {
                    Text("这个模板正文是空的。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    MarkdownPreview(
                        text: template.body,
                        imageContext: MarkdownImageContext(
                            repo: repo, branch: branch,
                            filePath: template.path),
                        embedded: true)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("PR 模板")
        .navigationBarTitleDisplayMode(.inline)
    }
}
