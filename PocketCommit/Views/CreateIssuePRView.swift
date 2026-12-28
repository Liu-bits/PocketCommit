import SwiftUI

/// 新建 Issue：标题 / 正文 / 标签多选 / 指派人多选。
struct CreateIssueView: View {
    let repo: Repository
    var onCreated: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var bodyText = ""
    @State private var labels: [IssueLabel] = []
    @State private var selectedLabels: Set<String> = []
    @State private var assignees: [GitHubUser] = []
    @State private var selectedAssignees: Set<String> = []
    @State private var working = false
    @State private var errorMessage: String?
    @State private var pickersLoading = true
    @State private var pickersError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("标题") {
                    TextField("Issue 标题", text: $title)
                }
                Section("正文") {
                    TextEditor(text: $bodyText)
                        .frame(minHeight: 120)
                }
                Section("标签") {
                    if pickersLoading {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在加载…").foregroundStyle(Theme.textSecondary)
                        }
                    } else if let pickersError {
                        Text(pickersError).foregroundStyle(Theme.red).font(.caption)
                    } else if labels.isEmpty {
                        Text("这个仓库还没有标签。")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        ForEach(labels) { label in
                            Button {
                                toggle(label.name, in: &selectedLabels)
                            } label: {
                                HStack {
                                    LabelChip(label: label)
                                    Spacer()
                                    if selectedLabels.contains(label.name) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Theme.green)
                                    }
                                }
                            }
                            .foregroundStyle(Theme.textPrimary)
                        }
                    }
                }
                Section("指派人") {
                    if assignees.isEmpty {
                        Text("没有可指派的用户（需要仓库写权限）。")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        ForEach(assignees) { user in
                            Button {
                                toggle(user.login, in: &selectedAssignees)
                            } label: {
                                HStack(spacing: 10) {
                                    CachedAsyncImage(url: user.avatarUrl) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: {
                                        Image(systemName: "person.crop.circle.fill")
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    .frame(width: 28, height: 28)
                                    .clipShape(Circle())
                                    Text(user.login)
                                    Spacer()
                                    if selectedAssignees.contains(user.login) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Theme.green)
                                    }
                                }
                            }
                            .foregroundStyle(Theme.textPrimary)
                        }
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
            }
            .navigationTitle("新建 Issue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { Task { await create() } }
                        .disabled(working || !InputValidation.isValidTitle(title))
                }
            }
            .overlay { if working { ProgressView() } }
            .interactiveDismissDisabled(working)
            .task { await loadPickers() }
        }
    }

    private func toggle(_ value: String, in set: inout Set<String>) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
    }

    private func loadPickers() async {
        pickersLoading = true
        defer { pickersLoading = false }
        do {
            async let fetchedLabels = GitHubAPI.shared.labels(repo: repo)
            async let fetchedAssignees = GitHubAPI.shared.assignees(repo: repo)
            labels = try await fetchedLabels
            assignees = try await fetchedAssignees
            pickersError = nil
        } catch {
            if error.isCancellationError { return }
            // 拉取失败不能显示成「还没有标签/没有可指派用户」
            pickersError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func create() async {
        guard !working, InputValidation.isValidTitle(title) else { return }
        working = true
        defer { working = false }
        do {
            _ = try await GitHubAPI.shared.createIssue(
                repo: repo,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                body: bodyText,
                labels: Array(selectedLabels).sorted(),
                assignees: Array(selectedAssignees).sorted())
            onCreated()
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 新建 Pull Request：选 head/base 分支（同仓库）、标题正文、草稿开关。
struct CreatePullRequestView: View {
    let repo: Repository
    var onCreated: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var branches: [Branch] = []
    @State private var head = ""
    @State private var base = ""
    @State private var title = ""
    @State private var bodyText = ""
    @State private var draft = false
    @State private var working = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("分支") {
                    Picker("源分支 head", selection: $head) {
                        ForEach(branches) { branch in
                            Text(branch.name).tag(branch.name)
                        }
                    }
                    Picker("目标分支 base", selection: $base) {
                        ForEach(branches) { branch in
                            Text(branch.name).tag(branch.name)
                        }
                    }
                    if !head.isEmpty, head == base {
                        Text("源分支和目标分支不能相同。")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    }
                    Text("只支持同仓库分支之间新建 PR，跨 Fork 的 PR 请在网页上建。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Section("标题") {
                    TextField("PR 标题", text: $title)
                }
                Section("正文") {
                    TextEditor(text: $bodyText)
                        .frame(minHeight: 120)
                }
                Section {
                    Toggle("草稿 PR", isOn: $draft)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
            }
            .navigationTitle("新建 Pull Request")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { Task { await create() } }
                        .disabled(working || !InputValidation.isValidTitle(title) ||
                                  !InputValidation.isValidPullRequestBranches(
                                      head: head, base: base))
                }
            }
            .overlay { if working { ProgressView() } }
            .interactiveDismissDisabled(working)
            .task { await loadBranches() }
        }
    }

    private func loadBranches() async {
        do {
            branches = try await GitHubAPI.shared.branches(repo: repo)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            branches = []
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        base = repo.defaultBranch
        head = branches.first(where: { $0.name != repo.defaultBranch })?.name
            ?? repo.defaultBranch
    }

    private func create() async {
        guard !working,
              InputValidation.isValidPullRequestBranches(head: head, base: base)
        else { return }
        working = true
        defer { working = false }
        do {
            _ = try await GitHubAPI.shared.createPullRequest(
                repo: repo,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                body: bodyText, head: head, base: base, draft: draft)
            onCreated()
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
