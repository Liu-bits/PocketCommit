import SwiftUI

/// 仓库安全与规则入口：Dependabot 警报、安全公告、规则集、赞助、依赖图。
/// 入口在仓库概览 entryCard 第二行。
struct RepoSecurityView: View {
    let repo: Repository
    let branch: String

    var body: some View {
        List {
            Section {
                NavigationLink {
                    DependabotAlertsView(repo: repo)
                } label: {
                    entryRow(icon: "exclamationmark.shield",
                             title: "Dependabot 警报",
                             subtitle: "依赖里已知漏洞的警报，需要管理员或安全权限")
                }
                NavigationLink {
                    SecurityAdvisoriesView(repo: repo)
                } label: {
                    entryRow(icon: "doc.text.magnifyingglass",
                             title: "安全公告",
                             subtitle: "这个仓库发布的安全公告（GHSA）")
                }
                NavigationLink {
                    DependencyGraphView(repo: repo)
                } label: {
                    entryRow(icon: "point.3.connected.trianglepath.dotted",
                             title: "依赖图",
                             subtitle: "清单文件与它们声明的依赖")
                }
                NavigationLink {
                    CodeScanningAlertsView(repo: repo)
                } label: {
                    entryRow(icon: "magnifyingglass",
                             title: "代码扫描警报",
                             subtitle: "CodeQL 等扫描工具报出的问题")
                }
                NavigationLink {
                    SecretScanningAlertsView(repo: repo)
                } label: {
                    entryRow(icon: "key",
                             title: "秘密扫描警报",
                             subtitle: "泄露的密钥与令牌，不显示明文")
                }
            } header: {
                Text("安全")
            } footer: {
                Text("依赖图是 Dependabot 警报的数据来源：GitHub 解析清单文件得到依赖关系，再和漏洞数据库比对出警报。")
            }
            Section {
                NavigationLink {
                    RulesetsView(repo: repo)
                } label: {
                    entryRow(icon: "list.bullet.rectangle.portrait",
                             title: "规则集",
                             subtitle: "分支/标签/推送规则，含组织继承的")
                }
                NavigationLink {
                    SponsorsView(repo: repo, branch: branch)
                } label: {
                    entryRow(icon: "heart",
                             title: "赞助",
                             subtitle: "FUNDING.yml 链接与 GitHub Sponsors")
                }
            } header: {
                Text("规则与赞助")
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("安全与规则")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func entryRow(icon: String, title: LocalizedStringKey,
                          subtitle: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
                .decorativeAccessibility()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 严重度徽章：critical 红 / high 橙 / medium 黄 / low 灰，未知原样显示
struct SeverityBadge: View {
    let severity: String

    var body: some View {
        StatusBadge(text: label, color: color)
    }

    private var label: LocalizedStringKey {
        switch severity.lowercased() {
        case "critical": return "严重"
        case "high": return "高危"
        case "medium", "moderate": return "中危"
        case "low": return "低危"
        default: return LocalizedStringKey(severity)
        }
    }

    private var color: Color {
        switch SecurityLogic.severityRank(severity) {
        case 4: return Theme.red
        case 3: return Theme.orange
        case 2: return .yellow
        default: return Theme.textSecondary
        }
    }
}

/// 没权限看安全数据的统一空状态（403/404 都按这个处理，
/// GitHub 对无权限的安全接口经常直接回 404 防探测）
private struct SecurityPermissionView: View {
    var body: some View {
        EmptyStateView(
            icon: "lock.shield",
            title: "需要管理员或安全权限",
            message: "Dependabot 警报和安全公告只有仓库管理员或有安全权限的人能看。如果你是管理员却还看到这个，可能是仓库没开启 Dependabot alerts，去 GitHub 网页仓库 Settings → Code security 里开启。")
    }
}

private func isPermissionError(_ error: Error) -> Bool {
    guard let gitHubError = error as? GitHubError else { return false }
    if gitHubError.isNotFound { return true }
    if case .http(let code, _) = gitHubError { return code == 403 }
    return false
}

// MARK: - Dependabot 警报

struct DependabotAlertsView: View {
    let repo: Repository

    @State private var alerts: [DependabotAlert] = []
    @State private var loading = true
    @State private var noPermission = false
    @State private var errorMessage: String?
    @State private var filter: Filter = .open

    private enum Filter: String, CaseIterable {
        case open, all, fixed, dismissed
        var title: LocalizedStringKey {
            switch self {
            case .open: return "未关闭"
            case .all: return "全部"
            case .fixed: return "已修复"
            case .dismissed: return "已忽略"
            }
        }
        func matches(_ alert: DependabotAlert) -> Bool {
            switch self {
            case .open: return alert.state == "open"
            case .all: return true
            case .fixed: return alert.state == "fixed"
            case .dismissed:
                return alert.state == "dismissed"
                    || alert.state == "auto_dismissed"
            }
        }
    }

    private var visible: [DependabotAlert] {
        SecurityLogic.sortedAlerts(alerts.filter { filter.matches($0) })
    }

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else if noPermission {
                SecurityPermissionView()
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if alerts.isEmpty {
                EmptyStateView(
                    icon: "checkmark.shield",
                    title: "没有 Dependabot 警报",
                    message: "这个仓库的依赖目前没有已知漏洞警报。仓库没开启 Dependabot alerts 时这里也是空的，可去 GitHub 网页 Settings → Code security 确认。")
            } else {
                List {
                    Section {
                        Picker("筛选", selection: $filter) {
                            ForEach(Filter.allCases, id: \.self) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        summaryRow
                    }
                    if visible.isEmpty {
                        Section {
                            Text("这个分类下没有警报。")
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } else {
                        Section {
                            ForEach(visible) { alert in
                                NavigationLink {
                                    DependabotAlertDetailView(alert: alert)
                                } label: {
                                    alertRow(alert)
                                }
                            }
                        } footer: {
                            if alerts.count >= 100 {
                                Text("只显示最近 100 条警报，更多请去 GitHub 网页查看。")
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("Dependabot 警报")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private var summaryRow: some View {
        let open = SecurityLogic.openCount(alerts)
        let urgent = SecurityLogic.urgentOpenCount(alerts)
        return HStack(spacing: 8) {
            Image(systemName: open == 0
                  ? "checkmark.shield" : "exclamationmark.shield")
                .foregroundStyle(open == 0 ? Theme.green : Theme.red)
                .decorativeAccessibility()
            Text(String(format: NSLocalizedString(
                "未关闭 %lld 条，其中严重/高危 %lld 条", comment: ""),
                open, urgent))
                .font(.callout)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private func alertRow(_ alert: DependabotAlert) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                SeverityBadge(severity: alert.severity)
                Text(alert.packageName.isEmpty
                     ? NSLocalizedString("未知包", comment: "")
                     : alert.packageName)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                if !alert.isOpen {
                    StatusBadge(text: stateLabel(alert.state),
                                color: Theme.textSecondary)
                }
            }
            if let summary = alert.securityAdvisory?.summary, !summary.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                if !alert.ecosystem.isEmpty {
                    Text(alert.ecosystem)
                }
                if let manifest = alert.dependency?.manifestPath {
                    Text(manifest)
                }
                if let patched = alert.securityVulnerability?
                    .firstPatchedVersion?.identifier {
                    Text(String(format: NSLocalizedString(
                        "升级到 %@ 修复", comment: ""), patched))
                        .foregroundStyle(Theme.green)
                }
            }
            .font(.caption2)
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)
        }
        .padding(.vertical, 2)
    }

    private func stateLabel(_ state: String) -> LocalizedStringKey {
        switch state {
        case "fixed": return "已修复"
        case "dismissed", "auto_dismissed": return "已忽略"
        default: return LocalizedStringKey(state)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            alerts = try await GitHubAPI.shared.dependabotAlerts(repo: repo)
            noPermission = false
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            if isPermissionError(error) {
                noPermission = true
                errorMessage = nil
            } else {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

struct DependabotAlertDetailView: View {
    let alert: DependabotAlert

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    SeverityBadge(severity: alert.severity)
                    Text(alert.packageName)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
                if let summary = alert.securityAdvisory?.summary {
                    Text(summary)
                        .foregroundStyle(Theme.textPrimary)
                }
                if let ghsa = alert.securityAdvisory?.ghsaId {
                    LabeledContent("GHSA", value: ghsa)
                }
                if let cve = alert.securityAdvisory?.cveId {
                    LabeledContent("CVE", value: cve)
                }
                if let score = alert.securityAdvisory?.cvss?.score {
                    LabeledContent("CVSS", value: String(format: "%.1f", score))
                }
                if !alert.ecosystem.isEmpty {
                    LabeledContent("生态系统",
                                   value: alert.ecosystem)
                }
                if let manifest = alert.dependency?.manifestPath {
                    LabeledContent("清单文件",
                                   value: manifest)
                }
                if let range = alert.securityVulnerability?
                    .vulnerableVersionRange {
                    LabeledContent("受影响版本",
                                   value: range)
                }
                if let patched = alert.securityVulnerability?
                    .firstPatchedVersion?.identifier {
                    LabeledContent("修复版本",
                                   value: patched)
                }
                if let createdAt = alert.createdAt {
                    LabeledContent("警报时间") {
                        Text(createdAt, style: .date)
                    }
                }
            }
            if let description = alert.securityAdvisory?.description,
               !description.isEmpty {
                Section {
                    MarkdownPreview(text: description, embedded: true)
                } header: {
                    Text("详情")
                }
            }
            if let url = alert.htmlUrl {
                Section {
                    Link(destination: url) {
                        Label("在 GitHub 网页打开", systemImage: "safari")
                    }
                } footer: {
                    Text("忽略、重新打开等处置操作请在 GitHub 网页完成，App 里只查看。")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(String(format: NSLocalizedString(
            "警报 #%lld", comment: ""), alert.number))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 安全公告

struct SecurityAdvisoriesView: View {
    let repo: Repository

    @State private var advisories: [RepoSecurityAdvisory] = []
    @State private var loading = true
    @State private var noPermission = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else if noPermission {
                SecurityPermissionView()
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if advisories.isEmpty {
                EmptyStateView(
                    icon: "doc.text.magnifyingglass",
                    title: "没有安全公告",
                    message: "这个仓库还没有发布过安全公告。发现漏洞时，维护者可以在 GitHub 网页 Security 页签里私下起草公告、协调修复后再发布。")
            } else {
                List {
                    ForEach(SecurityLogic.sortedAdvisories(advisories)) { advisory in
                        NavigationLink {
                            SecurityAdvisoryDetailView(advisory: advisory)
                        } label: {
                            advisoryRow(advisory)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("安全公告")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func advisoryRow(_ advisory: RepoSecurityAdvisory) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                SeverityBadge(severity: advisory.severity ?? "unknown")
                Text(advisory.summary ?? advisory.ghsaId)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Spacer()
                if !advisory.isPublished {
                    StatusBadge(text: stateLabel(advisory.state),
                                color: Theme.orange)
                }
            }
            HStack(spacing: 6) {
                Text(advisory.ghsaId)
                if let cve = advisory.cveId { Text(cve) }
                if let publishedAt = advisory.publishedAt {
                    Text(publishedAt, style: .date)
                }
            }
            .font(.caption2)
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(.vertical, 2)
    }

    private func stateLabel(_ state: String?) -> LocalizedStringKey {
        switch state {
        case "draft": return "草稿"
        case "triage": return "分诊中"
        case "closed": return "已关闭"
        case "withdrawn": return "已撤回"
        default: return LocalizedStringKey(state ?? "")
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            advisories = try await GitHubAPI.shared
                .securityAdvisories(repo: repo)
            noPermission = false
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            if isPermissionError(error) {
                noPermission = true
                errorMessage = nil
            } else {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

struct SecurityAdvisoryDetailView: View {
    let advisory: RepoSecurityAdvisory

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    SeverityBadge(severity: advisory.severity ?? "unknown")
                    Text(advisory.summary ?? advisory.ghsaId)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
                LabeledContent("GHSA", value: advisory.ghsaId)
                if let cve = advisory.cveId {
                    LabeledContent("CVE", value: cve)
                }
                if let score = advisory.cvss?.score {
                    LabeledContent("CVSS", value: String(format: "%.1f", score))
                }
                if let publishedAt = advisory.publishedAt {
                    LabeledContent("发布时间") {
                        Text(publishedAt, style: .date)
                    }
                }
            }
            if let vulnerabilities = advisory.vulnerabilities,
               !vulnerabilities.isEmpty {
                Section {
                    ForEach(vulnerabilities) { vulnerability in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vulnerability.package?.name ?? "")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            HStack(spacing: 6) {
                                if let ecosystem = vulnerability.package?.ecosystem {
                                    Text(ecosystem)
                                }
                                if let range = vulnerability
                                    .vulnerableVersionRange {
                                    Text(String(format: NSLocalizedString(
                                        "受影响 %@", comment: ""), range))
                                }
                                if let patched = vulnerability.patchedVersions {
                                    Text(String(format: NSLocalizedString(
                                        "已修复 %@", comment: ""), patched))
                                        .foregroundStyle(Theme.green)
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        }
                    }
                } header: {
                    Text("受影响的包")
                }
            }
            if let description = advisory.description, !description.isEmpty {
                Section {
                    MarkdownPreview(text: description, embedded: true)
                } header: {
                    Text("详情")
                }
            }
            if let url = advisory.htmlUrl {
                Section {
                    Link(destination: url) {
                        Label("在 GitHub 网页打开", systemImage: "safari")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("安全公告")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 规则集

struct RulesetsView: View {
    let repo: Repository

    @State private var rulesets: [RulesetSummary] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if rulesets.isEmpty {
                EmptyStateView(
                    icon: "list.bullet.rectangle.portrait",
                    title: "没有规则集",
                    message: "这个仓库（连同所属组织）还没有规则集。规则集可以保护分支和标签：要求审查、状态检查通过、禁止强推等，在 GitHub 网页 Settings → Rules 里创建。")
            } else {
                List {
                    Section {
                        ForEach(RulesetLogic.sorted(rulesets)) { ruleset in
                            NavigationLink {
                                RulesetDetailView(repo: repo, summary: ruleset)
                            } label: {
                                rulesetRow(ruleset)
                            }
                        }
                    } header: {
                        Text(String(format: NSLocalizedString(
                            "规则集（%lld 个，生效中 %lld 个）", comment: ""),
                            rulesets.count, RulesetLogic.activeCount(rulesets)))
                    } footer: {
                        Text("规则集的创建和修改请在 GitHub 网页完成，App 里只查看。")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("规则集")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func rulesetRow(_ ruleset: RulesetSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(ruleset.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                StatusBadge(text: enforcementLabel(ruleset.enforcement),
                            color: enforcementColor(ruleset.enforcement))
            }
            HStack(spacing: 6) {
                Text(targetLabel(ruleset.target))
                if ruleset.isInherited {
                    Text(String(format: NSLocalizedString(
                        "继承自 %@", comment: ""),
                        ruleset.source ?? ruleset.sourceType ?? ""))
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            rulesets = try await GitHubAPI.shared.rulesets(repo: repo)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

private func enforcementLabel(_ enforcement: String?) -> LocalizedStringKey {
    switch enforcement {
    case "active": return "生效中"
    case "evaluate": return "评估中"
    case "disabled": return "已停用"
    default: return LocalizedStringKey(enforcement ?? "")
    }
}

private func enforcementColor(_ enforcement: String?) -> Color {
    switch enforcement {
    case "active": return Theme.green
    case "evaluate": return Theme.orange
    default: return Theme.textSecondary
    }
}

private func targetLabel(_ target: String?) -> LocalizedStringKey {
    switch target {
    case "branch": return "分支"
    case "tag": return "标签"
    case "push": return "推送"
    default: return LocalizedStringKey(target ?? "")
    }
}

struct RulesetDetailView: View {
    let repo: Repository
    let summary: RulesetSummary

    @State private var detail: RulesetDetail?
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if let detail {
                List {
                    Section {
                        HStack(spacing: 8) {
                            StatusBadge(
                                text: enforcementLabel(detail.enforcement),
                                color: enforcementColor(detail.enforcement))
                            StatusBadge(text: targetLabel(detail.target),
                                        color: Theme.accent)
                            if detail.isInherited {
                                StatusBadge(text: "继承", color: Theme.orange)
                            }
                        }
                        if detail.enforcement == "evaluate" {
                            Text("评估中：只记录违规、不拦截推送，用来先看规则会拦住谁。")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        if let source = detail.source, detail.isInherited {
                            LabeledContent("来源",
                                value: source)
                        }
                        if let bypass = detail.currentUserCanBypass {
                            LabeledContent("你能否绕过",
                                value: bypassText(bypass))
                        }
                    }
                    if let refName = detail.conditions?.refName {
                        Section {
                            patternRows(title: "包含",
                                        patterns: refName.include)
                            patternRows(title: "排除",
                                        patterns: refName.exclude)
                        } header: {
                            Text("适用范围")
                        }
                    }
                    Section {
                        if let rules = detail.rules, !rules.isEmpty {
                            ForEach(rules) { rule in
                                ruleRow(rule)
                            }
                        } else {
                            Text("这个规则集没有规则。")
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } header: {
                        Text(String(format: NSLocalizedString(
                            "规则（%lld 条）", comment: ""),
                            detail.rules?.count ?? 0))
                    }
                    if let actors = detail.bypassActors, !actors.isEmpty {
                        Section {
                            ForEach(actors) { actor in
                                HStack {
                                    Text(actorTypeText(actor.actorType))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    Text(bypassModeText(actor.bypassMode))
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        } header: {
                            Text("可绕过名单")
                        } footer: {
                            Text("名单里的人或应用可以绕过这套规则（按各自的绕过方式）。")
                        }
                    }
                    if let url = detail.htmlUrl {
                        Section {
                            Link(destination: url) {
                                Label("在 GitHub 网页打开",
                                      systemImage: "safari")
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(summary.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func patternRows(title: LocalizedStringKey,
                             patterns: [String]?) -> some View {
        if let patterns, !patterns.isEmpty {
            ForEach(patterns, id: \.self) { pattern in
                HStack {
                    Text(title)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(patternDisplay(pattern))
                        .font(.callout.monospaced())
                        .foregroundStyle(Theme.textPrimary)
                }
            }
        }
    }

    /// ~DEFAULT_BRANCH / ~ALL 是 GitHub 的特殊写法，翻成人话
    private func patternDisplay(_ pattern: String) -> String {
        switch pattern {
        case "~DEFAULT_BRANCH":
            return NSLocalizedString("默认分支", comment: "")
        case "~ALL":
            return NSLocalizedString("全部", comment: "")
        default:
            return pattern
        }
    }

    private func bypassText(_ value: String) -> String {
        switch value {
        case "always": return NSLocalizedString("随时可以", comment: "")
        case "pull_requests_only":
            return NSLocalizedString("只能通过 PR", comment: "")
        case "never": return NSLocalizedString("不能", comment: "")
        default: return value
        }
    }

    private func actorTypeText(_ type: String?) -> String {
        switch type {
        case "Integration": return NSLocalizedString("GitHub App", comment: "")
        case "OrganizationAdmin":
            return NSLocalizedString("组织管理员", comment: "")
        case "RepositoryRole": return NSLocalizedString("仓库角色", comment: "")
        case "Team": return NSLocalizedString("团队", comment: "")
        case "DeployKey": return NSLocalizedString("部署密钥", comment: "")
        default: return type ?? ""
        }
    }

    private func bypassModeText(_ mode: String?) -> String {
        switch mode {
        case "always": return NSLocalizedString("随时绕过", comment: "")
        case "pull_request":
            return NSLocalizedString("仅 PR 时绕过", comment: "")
        case "exempt": return NSLocalizedString("完全豁免", comment: "")
        default: return mode ?? ""
        }
    }

    private func ruleRow(_ rule: RulesetRule) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(ruleTitle(rule.type))
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
            ForEach(ruleDetails(rule), id: \.self) { line in
                Text(line)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func ruleTitle(_ type: String) -> LocalizedStringKey {
        switch type {
        case "creation": return "限制创建"
        case "update": return "限制更新"
        case "deletion": return "禁止删除"
        case "required_linear_history": return "要求线性历史"
        case "required_signatures": return "要求签名提交"
        case "pull_request": return "必须走 Pull Request"
        case "required_status_checks": return "必须通过状态检查"
        case "non_fast_forward": return "禁止强制推送"
        case "commit_message_pattern": return "提交信息格式"
        case "commit_author_email_pattern": return "提交作者邮箱格式"
        case "committer_email_pattern": return "提交者邮箱格式"
        case "branch_name_pattern": return "分支名格式"
        case "tag_name_pattern": return "标签名格式"
        case "file_path_restriction": return "限制文件路径"
        case "max_file_path_length": return "文件路径长度上限"
        case "file_extension_restriction": return "限制文件扩展名"
        case "max_file_size": return "文件大小上限"
        case "workflows": return "必须通过工作流"
        case "code_scanning": return "代码扫描"
        case "required_deployments": return "必须先部署到环境"
        case "merge_queue": return "合并队列"
        case "copilot_code_review": return "Copilot 代码审查"
        default: return LocalizedStringKey(type)
        }
    }

    /// 把规则参数翻成一行行人话；没有参数的规则给一句说明
    private func ruleDetails(_ rule: RulesetRule) -> [String] {
        let p = rule.parameters
        var lines: [String] = []
        switch rule.type {
        case "pull_request":
            if let count = p?.requiredApprovingReviewCount {
                lines.append(String(format: NSLocalizedString(
                    "需要 %lld 个批准审查", comment: ""), count))
            }
            if p?.requireCodeOwnerReview == true {
                lines.append(NSLocalizedString(
                    "需要代码所有者批准", comment: ""))
            }
            if p?.dismissStaleReviewsOnPush == true {
                lines.append(NSLocalizedString(
                    "新推送后旧批准失效", comment: ""))
            }
            if p?.requireLastPushApproval == true {
                lines.append(NSLocalizedString(
                    "最后一次推送需他人批准", comment: ""))
            }
            if p?.requiredReviewThreadResolution == true {
                lines.append(NSLocalizedString(
                    "审查对话必须全部解决", comment: ""))
            }
            if let methods = p?.allowedMergeMethods, !methods.isEmpty {
                lines.append(String(format: NSLocalizedString(
                    "允许的合并方式：%@", comment: ""),
                    methods.joined(separator: " / ")))
            }
        case "required_status_checks":
            for check in p?.requiredStatusChecks ?? [] {
                lines.append(check.context)
            }
            if p?.strictRequiredStatusChecksPolicy == true {
                lines.append(NSLocalizedString(
                    "分支必须先与目标分支同步", comment: ""))
            }
        case "commit_message_pattern", "commit_author_email_pattern",
             "committer_email_pattern", "branch_name_pattern",
             "tag_name_pattern":
            if let pattern = p?.pattern {
                let negate = p?.negate == true
                    ? NSLocalizedString("不匹配", comment: "")
                    : NSLocalizedString("匹配", comment: "")
                lines.append(String(format: NSLocalizedString(
                    "必须%@：%@", comment: ""), negate, pattern))
            }
        case "file_path_restriction":
            lines.append(contentsOf: p?.restrictedFilePaths ?? [])
        case "file_extension_restriction":
            lines.append(contentsOf: p?.restrictedFileExtensions ?? [])
        case "max_file_path_length":
            if let max = p?.maxFilePathLength {
                lines.append(String(format: NSLocalizedString(
                    "最长 %lld 个字符", comment: ""), max))
            }
        case "max_file_size":
            if let max = p?.maxFileSize {
                lines.append(String(format: NSLocalizedString(
                    "单个文件不超过 %lld MB", comment: ""), max))
            }
        case "required_deployments":
            lines.append(contentsOf:
                p?.requiredDeploymentEnvironments ?? [])
        case "creation":
            lines.append(NSLocalizedString(
                "只有可绕过名单里的人能创建匹配的分支/标签", comment: ""))
        case "deletion":
            lines.append(NSLocalizedString(
                "匹配的分支/标签不能被删除", comment: ""))
        case "non_fast_forward":
            lines.append(NSLocalizedString(
                "不允许改写历史的强制推送", comment: ""))
        case "required_linear_history":
            lines.append(NSLocalizedString(
                "不允许合并提交，历史必须是一条直线", comment: ""))
        case "required_signatures":
            lines.append(NSLocalizedString(
                "提交必须带已验证的签名", comment: ""))
        default:
            break
        }
        return lines
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            detail = try await GitHubAPI.shared.ruleset(
                repo: repo, id: summary.id)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 赞助

struct SponsorsView: View {
    let repo: Repository
    let branch: String

    @State private var funding: [FundingLink] = []
    @State private var sponsorInfo: SponsorInfo?
    @State private var loading = true
    @State private var fundingError: String?
    @State private var sponsorError: String?

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else {
                List {
                    fundingSection
                    sponsorsSection
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("赞助")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private var fundingSection: some View {
        Section {
            if let fundingError {
                Text(fundingError)
                    .foregroundStyle(Theme.red)
            } else if funding.isEmpty {
                Text("这个仓库没有 .github/FUNDING.yml，所以仓库页不会显示 Sponsor 按钮。")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(funding) { link in
                    if let url = link.url {
                        Link(destination: url) {
                            fundingRow(link)
                        }
                    } else {
                        fundingRow(link)
                    }
                }
            }
        } header: {
            Text("FUNDING.yml 链接")
        } footer: {
            Text("这些链接来自仓库 .github/FUNDING.yml，点开去对应平台赞助。")
        }
    }

    private func fundingRow(_ link: FundingLink) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "heart")
                .foregroundStyle(Theme.red)
                .decorativeAccessibility()
            VStack(alignment: .leading, spacing: 2) {
                Text(link.platformDisplayName)
                    .foregroundStyle(Theme.textPrimary)
                Text(link.value)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if link.url != nil {
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .decorativeAccessibility()
            }
        }
    }

    @ViewBuilder
    private var sponsorsSection: some View {
        Section {
            if let sponsorError {
                Text(sponsorError)
                    .foregroundStyle(Theme.red)
            } else if let info = sponsorInfo {
                if !info.isSponsorable {
                    Text(String(format: NSLocalizedString(
                        "%@ 还没有开通 GitHub Sponsors。", comment: ""),
                        repo.ownerLogin))
                        .foregroundStyle(Theme.textSecondary)
                } else if info.activeEntries.isEmpty {
                    Text(String(format: NSLocalizedString(
                        "%@ 已开通 GitHub Sponsors，目前还没有赞助者。",
                        comment: ""), repo.ownerLogin))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(info.activeEntries) { entry in
                        sponsorRow(entry)
                    }
                }
            }
        } header: {
            if let info = sponsorInfo, info.isSponsorable {
                Text(String(format: NSLocalizedString(
                    "GitHub Sponsors（共 %lld 位）", comment: ""),
                    info.totalCount))
            } else {
                Text("GitHub Sponsors")
            }
        } footer: {
            Text("赞助和收款在 GitHub 网页完成，App 里只查看。私密赞助者只显示为「私密赞助者」。")
        }
    }

    private func sponsorRow(_ entry: SponsorshipEntry) -> some View {
        HStack(spacing: 10) {
            if let avatarUrl = entry.sponsorEntity?.avatarUrl {
                CachedAsyncImage(url: avatarUrl) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Theme.surfaceElevated)
                }
                .frame(width: 32, height: 32)
                .clipShape(Circle())
                .decorativeAccessibility()
            } else {
                Image(systemName: "person.crop.circle")
                    .font(.title3)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 32, height: 32)
                    .decorativeAccessibility()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.isPrivate
                     ? NSLocalizedString("私密赞助者", comment: "")
                     : (entry.sponsorEntity?.login ?? ""))
                    .foregroundStyle(Theme.textPrimary)
                HStack(spacing: 6) {
                    if let tierName = entry.tier?.name, !tierName.isEmpty {
                        Text(tierName)
                    }
                    if let price = entry.tier?.monthlyPriceInDollars {
                        Text(entry.tier?.isOneTime == true
                             ? String(format: NSLocalizedString(
                                "一次性 $%lld", comment: ""), price)
                             : String(format: NSLocalizedString(
                                "$%lld/月", comment: ""), price))
                    }
                    if let createdAt = entry.createdAt {
                        Text(createdAt, style: .date)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        // 两路独立加载：一路失败不拖垮另一路
        async let fundingTask: [FundingLink] = GitHubAPI.shared
            .fundingLinks(repo: repo, branch: branch)
        async let sponsorTask: SponsorInfo = GitHubAPI.shared
            .sponsorInfo(ownerLogin: repo.ownerLogin)
        do {
            funding = try await fundingTask
            fundingError = nil
        } catch {
            if error.isCancellationError { return }
            fundingError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        do {
            sponsorInfo = try await sponsorTask
            sponsorError = nil
        } catch {
            if error.isCancellationError { return }
            sponsorError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - 依赖图

struct DependencyGraphView: View {
    let repo: Repository

    @State private var manifests: [DependencyManifest] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if manifests.isEmpty {
                EmptyStateView(
                    icon: "point.3.connected.trianglepath.dotted",
                    title: "没有依赖图数据",
                    message: "GitHub 没解析到这个仓库的依赖清单。可能是仓库没开启依赖图（Settings → Code security → Dependency graph），或没有受支持的清单文件（如 Package.swift、package.json、requirements.txt）。依赖图是 Dependabot 警报的数据来源。")
            } else {
                List {
                    Section {
                        summaryRow
                    } footer: {
                        Text("依赖图由 GitHub 解析清单文件生成；Dependabot 拿它和漏洞数据库比对，命中就产生警报。每个清单最多显示前 100 条依赖。")
                    }
                    ForEach(manifests) { manifest in
                        Section {
                            ForEach(manifest.entries) { entry in
                                dependencyRow(entry)
                            }
                            if manifest.isTruncated {
                                Text(String(format: NSLocalizedString(
                                    "还有 %lld 条未显示，去 GitHub 网页看完整依赖图。",
                                    comment: ""),
                                    (manifest.dependenciesCount ?? 0)
                                        - manifest.entries.count))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        } header: {
                            Text(manifest.blobPath
                                 ?? manifest.filename ?? "")
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("依赖图")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private var summaryRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: NSLocalizedString(
                "%lld 个清单文件，共 %lld 条依赖", comment: ""),
                manifests.count,
                DependencyLogic.totalDependencies(manifests)))
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
            let managers = DependencyLogic.managerCounts(manifests)
            if !managers.isEmpty {
                HStack(spacing: 6) {
                    ForEach(managers, id: \.manager) { item in
                        StatusBadge(
                            text: LocalizedStringKey(
                                "\(item.manager) \(item.count)"),
                            color: Theme.accent)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func dependencyRow(_ entry: DependencyEntry) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.packageName ?? "")
                    .font(.callout)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let manager = entry.packageManager {
                        Text(manager)
                    }
                    if let requirements = entry.requirements,
                       !requirements.isEmpty {
                        Text(requirements)
                    }
                    if entry.hasDependencies == true {
                        Text("有传递依赖")
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            }
            Spacer()
            if let url = entry.repository?.url {
                Link(destination: url) {
                    Image(systemName: "arrow.up.right")
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("打开依赖仓库")
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            manifests = try await GitHubAPI.shared
                .dependencyManifests(repo: repo)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
