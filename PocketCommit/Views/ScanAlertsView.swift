import SwiftUI

/// 没权限/没开启扫描的统一空状态。GitHub 对无权限的安全接口
/// 经常直接回 404 防探测，所以 403/404 都按这个处理并讲清开启位置。
private struct ScanPermissionView: View {
    let message: LocalizedStringKey

    var body: some View {
        EmptyStateView(
            icon: "lock.shield",
            title: "需要管理员或安全权限",
            message: message)
    }
}

private func isScanPermissionError(_ error: Error) -> Bool {
    guard let gitHubError = error as? GitHubError else { return false }
    if gitHubError.isNotFound { return true }
    if case .http(let code, _) = gitHubError { return code == 403 }
    return false
}

// MARK: - 代码扫描警报

struct CodeScanningAlertsView: View {
    let repo: Repository

    @State private var alerts: [CodeScanningAlert] = []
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
        func matches(_ alert: CodeScanningAlert) -> Bool {
            switch self {
            case .open: return alert.state == "open"
            case .all: return true
            case .fixed: return alert.state == "fixed"
            case .dismissed: return alert.state == "dismissed"
            }
        }
    }

    private var visible: [CodeScanningAlert] {
        ScanAlertLogic.sortedCodeAlerts(alerts.filter { filter.matches($0) })
    }

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else if noPermission {
                ScanPermissionView(message: "代码扫描警报只有仓库管理员或有安全权限的人能看。如果你是管理员却还看到这个，可能是仓库没开启 code scanning，去 GitHub 网页仓库 Settings → Code security 里开启（公开仓库免费，私有仓库需要 GitHub Advanced Security）。")
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if alerts.isEmpty {
                EmptyStateView(
                    icon: "checkmark.shield",
                    title: "没有代码扫描警报",
                    message: "CodeQL 等扫描工具目前没有报出问题。仓库没开启 code scanning 时这里也是空的，可去 GitHub 网页 Settings → Code security 确认。")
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
                                    CodeScanningAlertDetailView(alert: alert)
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
        .navigationTitle("代码扫描警报")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private var summaryRow: some View {
        let open = ScanAlertLogic.openCodeCount(alerts)
        let urgent = ScanAlertLogic.urgentCodeCount(alerts)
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

    private func alertRow(_ alert: CodeScanningAlert) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                SeverityBadge(severity: alert.displaySeverity)
                Text(alert.rule?.description
                     ?? alert.rule?.name
                     ?? NSLocalizedString("未知规则", comment: ""))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Spacer()
                if !alert.isOpen {
                    StatusBadge(text: stateLabel(alert.state),
                                color: Theme.textSecondary)
                }
            }
            if let message = alert.mostRecentInstance?.message?.text,
               !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                if let location = alert.mostRecentInstance?
                    .location?.displayText {
                    Text(location)
                }
                if let tool = alert.tool?.name {
                    Text(tool)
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
        case "dismissed": return "已忽略"
        default: return LocalizedStringKey(state)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            alerts = try await GitHubAPI.shared
                .codeScanningAlerts(repo: repo)
            noPermission = false
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            if isScanPermissionError(error) {
                noPermission = true
                errorMessage = nil
            } else {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

struct CodeScanningAlertDetailView: View {
    let alert: CodeScanningAlert

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    SeverityBadge(severity: alert.displaySeverity)
                    Text(alert.rule?.description
                         ?? alert.rule?.name
                         ?? NSLocalizedString("未知规则", comment: ""))
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
                if let message = alert.mostRecentInstance?.message?.text,
                   !message.isEmpty {
                    Text(message)
                        .foregroundStyle(Theme.textPrimary)
                }
                if let ruleID = alert.rule?.id {
                    LabeledContent("规则", value: ruleID)
                }
                if let tool = alert.tool?.name {
                    LabeledContent("扫描工具",
                                   value: alert.tool?.version.map {
                                       "\(tool) \($0)"
                                   } ?? tool)
                }
                if let location = alert.mostRecentInstance?
                    .location?.displayText {
                    LabeledContent("位置", value: location)
                }
                if let ref = alert.mostRecentInstance?.ref {
                    LabeledContent("分支/引用", value: ref)
                }
                if let sha = alert.mostRecentInstance?.commitSha {
                    LabeledContent("提交", value: String(sha.prefix(7)))
                }
                if let createdAt = alert.createdAt {
                    LabeledContent("警报时间") {
                        Text(createdAt, style: .date)
                    }
                }
                if alert.state == "dismissed" {
                    if let key = ScanAlertLogic
                        .dismissedReasonKey(alert.dismissedReason) {
                        LabeledContent("忽略原因",
                                       value: NSLocalizedString(key,
                                                                comment: ""))
                    } else if let reason = alert.dismissedReason {
                        LabeledContent("忽略原因", value: reason)
                    }
                    if let comment = alert.dismissedComment,
                       !comment.isEmpty {
                        LabeledContent("忽略说明", value: comment)
                    }
                }
                if let tags = alert.rule?.tags, !tags.isEmpty {
                    LabeledContent("标签",
                                   value: tags.joined(separator: ", "))
                }
            }
            if let help = alert.rule?.help, !help.isEmpty {
                Section {
                    MarkdownPreview(text: help, embedded: true)
                } header: {
                    Text("修复建议")
                }
            } else if let full = alert.rule?.fullDescription,
                      !full.isEmpty {
                Section {
                    Text(full)
                        .foregroundStyle(Theme.textPrimary)
                } header: {
                    Text("详情")
                }
            }
            Section {
                if let helpUri = alert.rule?.helpUri {
                    Link(destination: helpUri) {
                        Label("规则文档", systemImage: "book")
                    }
                }
                if let url = alert.htmlUrl {
                    Link(destination: url) {
                        Label("在 GitHub 网页打开", systemImage: "safari")
                    }
                }
            } footer: {
                Text("忽略、重新打开等处置操作请在 GitHub 网页完成，App 里只查看。")
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(String(format: NSLocalizedString(
            "警报 #%lld", comment: ""), alert.number))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 秘密扫描警报

struct SecretScanningAlertsView: View {
    let repo: Repository

    @State private var alerts: [SecretScanningAlert] = []
    @State private var loading = true
    @State private var noPermission = false
    @State private var errorMessage: String?
    @State private var filter: Filter = .open

    private enum Filter: String, CaseIterable {
        case open, all, resolved
        var title: LocalizedStringKey {
            switch self {
            case .open: return "未关闭"
            case .all: return "全部"
            case .resolved: return "已处置"
            }
        }
        func matches(_ alert: SecretScanningAlert) -> Bool {
            switch self {
            case .open: return alert.state == "open"
            case .all: return true
            case .resolved: return alert.state == "resolved"
            }
        }
    }

    private var visible: [SecretScanningAlert] {
        ScanAlertLogic.sortedSecretAlerts(
            alerts.filter { filter.matches($0) })
    }

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else if noPermission {
                ScanPermissionView(message: "秘密扫描警报只有仓库管理员或有安全权限的人能看。如果你是管理员却还看到这个，可能是仓库没开启 secret scanning，去 GitHub 网页仓库 Settings → Code security 里开启（公开仓库免费，私有仓库需要 GitHub Advanced Security）。")
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if alerts.isEmpty {
                EmptyStateView(
                    icon: "key",
                    title: "没有秘密扫描警报",
                    message: "没有发现泄露的密钥或令牌。仓库没开启 secret scanning 时这里也是空的，可去 GitHub 网页 Settings → Code security 确认。")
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
                                    SecretScanningAlertDetailView(
                                        repo: repo, alert: alert)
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
        .navigationTitle("秘密扫描警报")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private var summaryRow: some View {
        let open = ScanAlertLogic.openSecretCount(alerts)
        let active = ScanAlertLogic.activeSecretCount(alerts)
        return HStack(spacing: 8) {
            Image(systemName: open == 0 ? "key" : "exclamationmark.shield")
                .foregroundStyle(open == 0 ? Theme.green : Theme.red)
                .decorativeAccessibility()
            Text(String(format: NSLocalizedString(
                "未关闭 %lld 条，其中仍有效 %lld 条", comment: ""),
                open, active))
                .font(.callout)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private func alertRow(_ alert: SecretScanningAlert) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .foregroundStyle(alert.isOpen
                                     ? Theme.red : Theme.textSecondary)
                    .decorativeAccessibility()
                Text(alert.displayType.isEmpty
                     ? NSLocalizedString("未知类型", comment: "")
                     : alert.displayType)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                if !alert.isOpen {
                    StatusBadge(text: "已处置",
                                color: Theme.textSecondary)
                }
            }
            HStack(spacing: 6) {
                if let key = ScanAlertLogic.validityKey(alert.validity) {
                    Text(NSLocalizedString(key, comment: ""))
                        .foregroundStyle(alert.validity == "active"
                                         ? Theme.red : Theme.textSecondary)
                }
                if alert.publiclyLeaked == true {
                    Text("已公开泄露")
                        .foregroundStyle(Theme.red)
                }
                if alert.pushProtectionBypassed == true {
                    Text("曾绕过推送保护")
                        .foregroundStyle(Theme.orange)
                }
                if let createdAt = alert.createdAt {
                    Text(createdAt, style: .relative)
                }
            }
            .font(.caption2)
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            alerts = try await GitHubAPI.shared
                .secretScanningAlerts(repo: repo)
            noPermission = false
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            if isScanPermissionError(error) {
                noPermission = true
                errorMessage = nil
            } else {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

struct SecretScanningAlertDetailView: View {
    let repo: Repository
    let alert: SecretScanningAlert

    @State private var locations: [SecretScanningLocation] = []
    @State private var locationsLoading = true
    @State private var locationsError: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(alert.isOpen
                                         ? Theme.red : Theme.green)
                        .decorativeAccessibility()
                    Text(alert.displayType.isEmpty
                         ? NSLocalizedString("未知类型", comment: "")
                         : alert.displayType)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
                if let key = ScanAlertLogic.validityKey(alert.validity) {
                    LabeledContent("有效性",
                                   value: NSLocalizedString(key,
                                                            comment: ""))
                }
                if alert.publiclyLeaked == true {
                    LabeledContent("公开泄露", value: NSLocalizedString(
                        "是，已在公开仓库出现", comment: ""))
                }
                if alert.multiRepo == true {
                    LabeledContent("跨仓库", value: NSLocalizedString(
                        "同一密钥也出现在其他仓库", comment: ""))
                }
                if alert.pushProtectionBypassed == true {
                    LabeledContent("推送保护", value: NSLocalizedString(
                        "曾被绕过", comment: ""))
                    if let bypassedAt = alert.pushProtectionBypassedAt {
                        LabeledContent("绕过时间") {
                            Text(bypassedAt, style: .date)
                        }
                    }
                }
                if let createdAt = alert.createdAt {
                    LabeledContent("警报时间") {
                        Text(createdAt, style: .date)
                    }
                }
                if alert.state == "resolved" {
                    if let key = ScanAlertLogic
                        .resolutionKey(alert.resolution) {
                        LabeledContent("处置方式",
                                       value: NSLocalizedString(key,
                                                                comment: ""))
                    } else if let resolution = alert.resolution {
                        LabeledContent("处置方式", value: resolution)
                    }
                    if let comment = alert.resolutionComment,
                       !comment.isEmpty {
                        LabeledContent("处置说明", value: comment)
                    }
                }
            } footer: {
                Text("出于安全，App 不显示密钥明文。泄露的密钥光删提交没用，要去发证方吊销并轮换新密钥，再在 GitHub 网页把警报标为已处置。")
            }
            Section {
                if locationsLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在加载出现位置…")
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else if let locationsError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(locationsError)
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                        Button("重试") {
                            Task { await loadLocations() }
                        }
                    }
                } else if locations.isEmpty {
                    Text("没有返回出现位置。")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(locations) { location in
                        locationRow(location)
                    }
                }
            } header: {
                Text("出现位置")
            }
            if let url = alert.htmlUrl {
                Section {
                    Link(destination: url) {
                        Label("在 GitHub 网页打开", systemImage: "safari")
                    }
                } footer: {
                    Text("处置操作请在 GitHub 网页完成，App 里只查看。")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(String(format: NSLocalizedString(
            "警报 #%lld", comment: ""), alert.number))
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadLocations() }
    }

    @ViewBuilder
    private func locationRow(
        _ location: SecretScanningLocation) -> some View {
        let typeText = ScanAlertLogic.locationTypeKey(location.type)
            .map { NSLocalizedString($0, comment: "") }
            ?? location.type
            ?? NSLocalizedString("未知位置", comment: "")
        if let url = location.details?.webURL {
            Link(destination: url) {
                locationContent(typeText: typeText, location: location)
            }
        } else {
            locationContent(typeText: typeText, location: location)
        }
    }

    private func locationContent(
        typeText: String,
        location: SecretScanningLocation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(typeText)
                .foregroundStyle(Theme.textPrimary)
            if let display = location.details?.displayText {
                Text(display)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let sha = location.details?.commitSha {
                Text(String(sha.prefix(7)))
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func loadLocations() async {
        locationsLoading = true
        defer { locationsLoading = false }
        do {
            locations = try await GitHubAPI.shared
                .secretScanningLocations(repo: repo, number: alert.number)
            locationsError = nil
        } catch {
            if error.isCancellationError { return }
            locationsError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
