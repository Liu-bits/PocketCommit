import SwiftUI

/// Issue/PR 头部的指派人 / 里程碑展示行（标签在详情页已有 chip 行）。
struct IssueMetaSummary: View {
    let assignees: [GitHubUser]
    let milestone: Milestone?

    var body: some View {
        if !assignees.isEmpty || milestone != nil {
            VStack(alignment: .leading, spacing: 4) {
                if !assignees.isEmpty {
                    Label(assignees.map(\.login).joined(separator: ", "),
                          systemImage: "person.crop.circle.badge.checkmark")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                if let milestone {
                    Label(milestone.title, systemImage: "flag")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }
}

/// 编辑已有 Issue/PR 的标签、指派人、里程碑。
/// 保存走 PATCH /issues/{number}，labels/assignees 传完整新集合。
struct IssueMetaEditView: View {
    let repo: Repository
    let number: Int
    var onSaved: (Issue) -> Void = { _ in }

    @Environment(\.dismiss) var dismiss
    @State private var allLabels: [IssueLabel] = []
    @State private var allAssignees: [GitHubUser] = []
    @State private var allMilestones: [Milestone] = []
    @State private var selectedLabels: Set<String>
    @State private var selectedAssignees: Set<String>
    @State private var selectedMilestone: Int   // 0 = 无里程碑
    @State private var loading = true
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var loadFailed = false

    init(repo: Repository, number: Int,
         currentLabels: [String], currentAssignees: [String],
         currentMilestone: Int?,
         onSaved: @escaping (Issue) -> Void = { _ in }) {
        self.repo = repo
        self.number = number
        self.onSaved = onSaved
        _selectedLabels = State(initialValue: Set(currentLabels))
        _selectedAssignees = State(initialValue: Set(currentAssignees))
        _selectedMilestone = State(initialValue: currentMilestone ?? 0)
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载标签与指派人…")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Form {
                        Section("标签") {
                            if allLabels.isEmpty {
                                Text("这个仓库还没有标签")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ForEach(allLabels) { label in
                                toggleRow(
                                    title: label.name,
                                    detail: label.description,
                                    isOn: selectedLabels.contains(label.name)) {
                                    toggle(&selectedLabels, label.name)
                                }
                            }
                        }
                        Section("指派人") {
                            if allAssignees.isEmpty {
                                Text("没有可指派的用户")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ForEach(allAssignees) { user in
                                toggleRow(
                                    title: user.login,
                                    detail: nil,
                                    isOn: selectedAssignees.contains(user.login)) {
                                    // GitHub 最多指派 10 人
                                    if selectedAssignees.contains(user.login)
                                        || selectedAssignees.count < 10 {
                                        toggle(&selectedAssignees, user.login)
                                    }
                                }
                            }
                        }
                        Section("里程碑") {
                            Picker("里程碑", selection: $selectedMilestone) {
                                Text("无里程碑").tag(0)
                                ForEach(allMilestones) { milestone in
                                    Text(milestone.isOpen
                                         ? milestone.title
                                         : String(format: NSLocalizedString(
                                            "%@（已关闭）", comment: ""),
                                            milestone.title))
                                        .tag(milestone.number)
                                }
                            }
                            if allMilestones.isEmpty {
                                Text("这个仓库还没有里程碑")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        if let errorMessage {
                            Section {
                                Text(errorMessage)
                                    .foregroundStyle(Theme.red)
                                    .font(.subheadline)
                                if loadFailed {
                                    Button("重试") { Task { await load() } }
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .navigationTitle("编辑标签与指派")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving { ProgressView().controlSize(.small) }
                        else { Text("保存") }
                    }
                    .disabled(loading || saving || loadFailed)
                }
            }
            .task { await load() }
        }
    }

    private func toggleRow(title: String, detail: String?,
                           isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? Theme.green : Theme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.textPrimary)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
            }
        }
    }

    private func toggle(_ set: inout Set<String>, _ value: String) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let labels = GitHubAPI.shared.labels(repo: repo)
            async let assignees = GitHubAPI.shared.assignees(repo: repo)
            async let milestones = GitHubAPI.shared.milestones(repo: repo)
            allLabels = try await labels
            allAssignees = try await assignees
            allMilestones = try await milestones
            errorMessage = nil
            loadFailed = false
        } catch {
            if error.isCancellationError { return }
            // 列表没拉全时保存会把看不见的选中项一起写回，先禁用保存
            loadFailed = true
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let updated = try await GitHubAPI.shared.updateIssueMeta(
                repo: repo, number: number,
                labels: Array(selectedLabels).sorted(),
                assignees: Array(selectedAssignees).sorted(),
                milestone: selectedMilestone == 0 ? nil : selectedMilestone,
                clearMilestone: selectedMilestone == 0)
            onSaved(updated)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
