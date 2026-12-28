import SwiftUI

struct CommitReviewView: View {
    let repo: Repository
    let branch: String
    @EnvironmentObject var drafts: DraftStore
    @Environment(\.dismiss) var dismiss

    @State private var message = ""
    @State private var commitType: CommitType = .feat
    @State private var scope = ""
    @State private var breaking = false
    @State private var confirmedDestructive = false
    @State private var committing = false
    @State private var errorMessage: String?
    @State private var successSHA: String?

    private var changes: [DraftChange] {
        drafts.changes(repo: repo.fullName, branch: branch)
    }
    private var destructive: [DraftChange] { changes.filter(\.isDestructive) }
    private var normal: [DraftChange] { changes.filter { !$0.isDestructive } }
    private var canCommit: Bool {
        !changes.isEmpty && !committing
            && (destructive.isEmpty || confirmedDestructive)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let successSHA {
                    VStack(spacing: 16) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(Theme.green)
                        Text("提交成功").font(.title2.bold())
                            .foregroundStyle(Theme.textPrimary)
                        Text("commit \(String(successSHA.prefix(7))) 已推送到 \(branch)")
                            .foregroundStyle(Theme.textSecondary)
                        Button("完成") { dismiss() }
                            .buttonStyle(.glassProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if changes.isEmpty {
                    EmptyStateView(icon: "tray", title: "没有草稿改动",
                                   message: "编辑文件后点「存草稿」，改动会出现在这里")
                } else {
                    List {
                        if !destructive.isEmpty {
                            Section {
                                ForEach(destructive) { change in
                                    ChangeRow(change: change)
                                }
                                Toggle("我确认删除/改名以上 \(destructive.count) 项",
                                       isOn: $confirmedDestructive)
                                    .foregroundStyle(Theme.red)
                            } header: {
                                Label("删除 / 改名（单独确认）",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Theme.red)
                            }
                        }
                        if !normal.isEmpty {
                            Section("新建 / 修改 / 复制") {
                                ForEach(normal) { change in
                                    ChangeRow(change: change)
                                }
                            }
                        }
                        Section("提交信息") {
                            TextField("写一句这次改了什么", text: $message, axis: .vertical)
                                .lineLimit(1...6)
                            if !message.trimmingCharacters(
                                in: .whitespacesAndNewlines).isEmpty {
                                ForEach(CommitMessageLogic.lint(message)) { issue in
                                    Label(lintText(issue), systemImage: "exclamationmark.circle")
                                        .font(.caption)
                                        .foregroundStyle(Theme.orange)
                                }
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(CommitType.allCases) { type in
                                        Button {
                                            commitType = type
                                        } label: {
                                            Text("\(type.rawValue) \(type.title)")
                                                .font(.caption)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(
                                                    commitType == type
                                                        ? Theme.accent.opacity(0.25)
                                                        : Theme.textSecondary.opacity(0.12),
                                                    in: Capsule())
                                                .foregroundStyle(Theme.textPrimary)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(
                                            commitType == type ? .isSelected : [])
                                    }
                                }
                            }
                            HStack {
                                TextField("范围（可选，如 editor）", text: $scope)
                                    .autocorrectionDisabled()
                                Toggle("破坏性变更", isOn: $breaking)
                                    .fixedSize()
                            }
                            if !CommitMessageLogic.isValidScope(scope) {
                                Text("范围不能含括号或冒号，最长 30 个字符")
                                    .font(.caption).foregroundStyle(Theme.red)
                            }
                            Button {
                                applyTemplate()
                            } label: {
                                Label("套用模板到提交信息", systemImage: "text.badge.plus")
                            }
                            .disabled(!canApplyTemplate)
                            Text("模板是 Conventional Commits 规范，检查只提醒不拦截；不套用、直接写一句话也可以提交。")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        if let errorMessage {
                            Section {
                                Text(errorMessage)
                                    .foregroundStyle(Theme.red)
                                    .font(.subheadline)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .onAppear {
                if let suggested = CommitMessageLogic.suggestType(
                    paths: changes.map(\.path)) {
                    commitType = suggested
                }
            }
            .interactiveDismissDisabled(committing)
            .navigationTitle("提交到 \(branch)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .disabled(committing)
                }
                if successSHA == nil && !changes.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            Task { await commit() }
                        } label: {
                            if committing {
                                ProgressView()
                            } else {
                                Text("提交 \(changes.count) 个文件")
                                    .fontWeight(.semibold)
                            }
                        }
                        .disabled(!canCommit)
                    }
                }
            }
        }
    }

    private var canApplyTemplate: Bool {
        CommitMessageLogic.isValidScope(scope)
            && !subjectPart.isEmpty
    }

    /// 当前信息的第一行去掉已有 type 前缀后当 subject，正文保留。
    private var subjectPart: String {
        if let parsed = CommitMessageLogic.parseHeader(message) {
            return parsed.subject
        }
        return (message.components(separatedBy: "\n").first ?? "")
            .trimmingCharacters(in: .whitespaces)
    }

    private func applyTemplate() {
        let lines = message.components(separatedBy: "\n")
        let body = lines.dropFirst()
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let built = CommitMessageLogic.build(
            type: commitType, scope: scope, breaking: breaking,
            subject: subjectPart, body: body) {
            message = built
        }
    }

    private func lintText(_ issue: CommitLintIssue) -> String {
        switch issue.kind {
        case .emptySubject:
            return NSLocalizedString("提交信息是空的", comment: "")
        case .subjectTooLong(let count):
            return String(format: NSLocalizedString(
                "标题 %lld 个字符，建议不超过 72 个", comment: ""), count)
        case .subjectEndsWithPeriod:
            return NSLocalizedString("标题末尾不用加句号", comment: "")
        case .unknownType(let type):
            return String(format: NSLocalizedString(
                "类型 %@ 不在常用规范里（feat/fix/docs 等）", comment: ""), type)
        case .missingBlankLineAfterSubject:
            return NSLocalizedString("标题和正文之间建议空一行", comment: "")
        case .bodyLineTooLong(let count):
            return String(format: NSLocalizedString(
                "正文有一行 %lld 个字符，建议折行", comment: ""), count)
        case .wipSubject:
            return NSLocalizedString("标题还是 WIP，提交前记得改", comment: "")
        case .breakingWithoutFooter:
            return NSLocalizedString(
                "标了破坏性变更，建议在正文写 BREAKING CHANGE: 说明", comment: "")
        }
    }

    private func commit() async {
        guard !committing, !changes.isEmpty else { return }
        committing = true
        errorMessage = nil
        defer { committing = false }
        let finalMessage = message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? defaultMessage()
            : message
        do {
            let result = try await GitHubAPI.shared.commit(
                repo: repo, branch: branch, message: finalMessage, changes: changes)
            drafts.clear(repo: repo.fullName, branch: branch)
            successSHA = result.sha
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func defaultMessage() -> String {
        if changes.count == 1, let only = changes.first {
            return "\(only.kind.label) \(only.path)"
        }
        return String(format: NSLocalizedString("更新 %lld 个文件（PocketCommit）", comment: ""), changes.count)
    }
}

struct ChangeRow: View {
    let change: DraftChange
    @EnvironmentObject var drafts: DraftStore
    @State private var expanded = false
    /// diff 统计只算一次：body 每次重渲染都跑 LCS，大文件会卡
    @State private var stats: (added: Int, removed: Int)

    init(change: DraftChange) {
        self.change = change
        _stats = State(initialValue: DiffEngine.stats(
            original: change.originalContent, new: change.content))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusBadge(text: LocalizedStringKey(change.kind.label), color: badgeColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(change.path)
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let original = change.originalPath {
                        Text("来自 \(original)")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                if change.kind != .delete {
                    Text("+\(stats.added)").font(.caption.monospaced())
                        .foregroundStyle(Theme.green)
                    Text("-\(stats.removed)").font(.caption.monospaced())
                        .foregroundStyle(Theme.red)
                }
                Button {
                    expanded.toggle()
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            if expanded {
                let lines = DiffEngine.diff(original: change.originalContent,
                                            new: change.content)
                if lines.isEmpty {
                    // 删除/改名常常没有内容 diff，别误报「内容无变化」
                    Text(change.kind == .delete
                         ? "将删除这个文件"
                         : change.kind == .rename
                             ? "只改路径，内容不变"
                             : "内容无变化")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(lines) { line in
                                Text(prefix(for: line) + line.text)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(color(for: line))
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .padding(10)
                    }
                    .appBackground()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                Button(role: .destructive) {
                    drafts.remove(change)
                } label: {
                    Label("丢弃这条草稿", systemImage: "trash")
                        .font(.caption)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var badgeColor: Color {
        switch change.kind {
        case .create: return Theme.green
        case .modify: return Theme.accent
        case .delete: return Theme.red
        case .rename: return Theme.orange
        case .copy: return Theme.textSecondary
        }
    }

    private func prefix(for line: DiffLine) -> String {
        switch line.kind {
        case .added: return "+ "
        case .removed: return "- "
        case .context: return "  "
        }
    }

    private func color(for line: DiffLine) -> Color {
        switch line.kind {
        case .added: return Theme.green
        case .removed: return Theme.red
        case .context: return Theme.textSecondary
        }
    }
}
