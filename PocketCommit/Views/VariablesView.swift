import SwiftUI

/// Actions 仓库变量：查看 / 新建 / 编辑 / 删除。
/// 注意：变量不是密钥（Secrets 接口不回读值），这里只管 variables。
struct VariablesView: View {
    let repo: Repository

    @Environment(\.dismiss) var dismiss
    @State private var variables: [ActionsVariable] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var editing: ActionsVariable?
    @State private var showCreate = false
    @State private var variableToDelete: ActionsVariable?
    @State private var deletingName: String?

    var body: some View {
        NavigationStack {
            Group {
                if loading && variables.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载变量…").foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if variables.isEmpty, let errorMessage {
                    ErrorRetryView(message: errorMessage) {
                        Task { await load() }
                    }
                } else if variables.isEmpty {
                    VStack(spacing: 12) {
                        if let notice {
                            Text(notice).foregroundStyle(Theme.green)
                                .font(.subheadline)
                                .padding(.top, 16)
                        }
                        EmptyStateView(icon: "slider.horizontal.3",
                                       title: "还没有变量",
                                       message: "Actions 变量可以在工作流里用 vars.名字 读取。点右上角 + 新建。")
                    }
                } else {
                    List {
                        if let notice {
                            Section {
                                Text(notice).foregroundStyle(Theme.green)
                                    .font(.subheadline)
                            }
                        }
                        if let errorMessage {
                            Section {
                                Text(errorMessage).foregroundStyle(Theme.red)
                                    .font(.subheadline)
                            }
                        }
                        ForEach(variables) { variable in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(variable.name)
                                    .font(.subheadline.monospaced().weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(variable.value.isEmpty ? "（空值）" : variable.value)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(3)
                                    .textSelection(.enabled)
                                if let updated = variable.updatedAt {
                                    Text(updated, style: .relative)
                                        .font(.caption2)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button {
                                    editing = variable
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    variableToDelete = variable
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    variableToDelete = variable
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    editing = variable
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                .tint(Theme.accent)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .navigationTitle("Actions 变量")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCreate = true
                    } label: {
                        Label("新建变量", systemImage: "plus")
                    }
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .sheet(isPresented: $showCreate) {
                VariableEditorView(repo: repo, existing: nil) { name in
                    notice = String(format: NSLocalizedString("已创建变量 %@", comment: ""), name)
                    Task { await load() }
                }
            }
            .sheet(item: $editing) { variable in
                VariableEditorView(repo: repo, existing: variable) { name in
                    notice = String(format: NSLocalizedString("已更新变量 %@", comment: ""), name)
                    Task { await load() }
                }
            }
            .confirmationDialog(
                variableToDelete.map {
                    String(format: NSLocalizedString("删除变量 %@？", comment: ""), $0.name)
                } ?? "",
                isPresented: Binding(get: { variableToDelete != nil },
                                     set: { if !$0 { variableToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除变量", role: .destructive) {
                    if let target = variableToDelete {
                        Task { await deleteVariable(target) }
                    }
                    variableToDelete = nil
                }
                Button("取消", role: .cancel) { variableToDelete = nil }
            } message: {
                Text("删掉后，引用它的工作流会读到空值。")
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            variables = try await GitHubAPI.shared.variables(repo: repo)
                .sorted { $0.name < $1.name }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteVariable(_ variable: ActionsVariable) async {
        guard deletingName == nil else { return }
        deletingName = variable.name
        defer { deletingName = nil }
        do {
            try await GitHubAPI.shared.deleteVariable(repo: repo, name: variable.name)
            variables.removeAll { $0.name == variable.name }
            notice = String(format: NSLocalizedString("已删除变量 %@", comment: ""),
                            variable.name)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 新建 / 编辑变量表单。编辑时名字不可改（改名等于删旧建新）。
struct VariableEditorView: View {
    let repo: Repository
    let existing: ActionsVariable?
    let onSaved: (String) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var name: String
    @State private var value: String
    @State private var saving = false
    @State private var errorMessage: String?

    init(repo: Repository, existing: ActionsVariable?,
         onSaved: @escaping (String) -> Void) {
        self.repo = repo
        self.existing = existing
        self.onSaved = onSaved
        _name = State(initialValue: existing?.name ?? "")
        _value = State(initialValue: existing?.value ?? "")
    }

    private var nameValid: Bool { InputValidation.isValidVariableName(name) }

    var body: some View {
        NavigationStack {
            Form {
                Section("变量") {
                    TextField("名字（字母、数字、下划线）", text: $name)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                        .disabled(existing != nil)
                    if !name.isEmpty && !nameValid {
                        Text("名字只能用字母、数字、下划线，不能以数字或 GITHUB_ 开头")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    }
                    TextField("值", text: $value, axis: .vertical)
                        .lineLimit(1...6)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle(existing == nil ? "新建变量" : "编辑变量")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving { ProgressView() } else { Text("保存").bold() }
                    }
                    .disabled(saving || !nameValid)
                }
            }
        }
    }

    private func save() async {
        guard nameValid, !saving else { return }
        saving = true
        errorMessage = nil
        defer { saving = false }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        do {
            if existing != nil {
                try await GitHubAPI.shared.updateVariable(
                    repo: repo, name: trimmedName, value: value)
            } else {
                try await GitHubAPI.shared.createVariable(
                    repo: repo, name: trimmedName, value: value)
            }
            onSaved(trimmedName)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
