import SwiftUI

struct CommitReviewView: View {
    let repo: Repository
    let branch: String
    @EnvironmentObject var drafts: DraftStore
    @Environment(\.dismiss) var dismiss

    @State private var message = ""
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
                                .lineLimit(1...4)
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
            .navigationTitle("提交到 \(branch)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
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

    private func commit() async {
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

    private var stats: (added: Int, removed: Int) {
        DiffEngine.stats(original: change.originalContent, new: change.content)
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
                    Text("内容无变化").font(.caption).foregroundStyle(Theme.textSecondary)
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
