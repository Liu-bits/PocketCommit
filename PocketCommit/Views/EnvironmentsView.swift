import SwiftUI

/// Actions 环境（environments）：列表 / 新建 / 删除，点进环境管它的变量。
/// 保护规则（审查人、等待时间）接口能读，本页只展示有没有，不在这里改。
struct EnvironmentsView: View {
    let repo: Repository

    @Environment(\.dismiss) var dismiss
    @State private var environments: [ActionsEnvironment] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var showCreate = false
    @State private var newName = ""
    @State private var creating = false
    @State private var toDelete: ActionsEnvironment?
    @State private var deletingID: Int?

    var body: some View {
        NavigationStack {
            Group {
                if loading && environments.isEmpty {
                    SkeletonListView()
                } else if environments.isEmpty, let errorMessage {
                    ErrorRetryView(message: errorMessage) {
                        Task { await load() }
                    }
                } else if environments.isEmpty {
                    EmptyStateView(
                        icon: "shippingbox",
                        title: "还没有环境",
                        message: "环境用来给部署分开配置和变量，如 production、staging。点右上角 + 新建。")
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
                        ForEach(environments) { env in
                            NavigationLink {
                                EnvironmentVariablesView(repo: repo, environment: env)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "shippingbox.fill")
                                        .foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(env.name)
                                            .font(.headline)
                                            .foregroundStyle(Theme.textPrimary)
                                        if let updated = env.updatedAt {
                                            Text(updated, style: .relative)
                                                .font(.caption)
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                    }
                                    Spacer()
                                    if env.hasProtection {
                                        StatusBadge(text: "有保护规则", color: Theme.orange)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    toDelete = env
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                .disabled(deletingID == env.id)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .navigationTitle("Actions 环境")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newName = ""
                        showCreate = true
                    } label: {
                        Label("新建环境", systemImage: "plus")
                    }
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .alert("新建环境", isPresented: $showCreate) {
                TextField("环境名，如 production", text: $newName)
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
                Button("取消", role: .cancel) { newName = "" }
                Button("创建") { Task { await create() } }
                    .disabled(!DangerZoneLogic.isValidEnvironmentName(newName) || creating)
            } message: {
                Text("环境名不能含斜杠。新建的是无保护规则的普通环境，审查人等保护规则请在 GitHub 网页设置。")
            }
            .confirmationDialog(
                toDelete.map {
                    String(format: NSLocalizedString("删除环境 %@？", comment: ""), $0.name)
                } ?? "",
                isPresented: Binding(get: { toDelete != nil },
                                     set: { if !$0 { toDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除环境", role: .destructive) {
                    if let target = toDelete {
                        Task { await delete(target) }
                    }
                    toDelete = nil
                }
                Button("取消", role: .cancel) { toDelete = nil }
            } message: {
                Text("环境里的变量和密钥会一起删掉，引用它的部署会失败。")
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            environments = try await GitHubAPI.shared.environments(repo: repo)
                .sorted { $0.name.lowercased() < $1.name.lowercased() }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard DangerZoneLogic.isValidEnvironmentName(name), !creating else { return }
        // PUT 同名是更新：空 body 可能把已有保护规则冲掉，必须拦住
        if environments.contains(where: {
            $0.name.lowercased() == name.lowercased()
        }) {
            errorMessage = NSLocalizedString("这个环境已经存在了", comment: "")
            return
        }
        creating = true
        defer { creating = false }
        do {
            _ = try await GitHubAPI.shared.createEnvironment(repo: repo, name: name)
            notice = String(format: NSLocalizedString("已创建环境 %@", comment: ""), name)
            errorMessage = nil
            newName = ""
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func delete(_ env: ActionsEnvironment) async {
        guard deletingID == nil else { return }
        deletingID = env.id
        defer { deletingID = nil }
        do {
            try await GitHubAPI.shared.deleteEnvironment(repo: repo, name: env.name)
            environments.removeAll { $0.id == env.id }
            notice = String(format: NSLocalizedString("已删除环境 %@", comment: ""), env.name)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 某个环境的变量：查看 / 新建 / 编辑 / 删除（和仓库变量同一套规则）。
struct EnvironmentVariablesView: View {
    let repo: Repository
    let environment: ActionsEnvironment

    @State private var variables: [ActionsVariable] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var editing: ActionsVariable?
    @State private var showCreate = false
    @State private var toDelete: ActionsVariable?
    @State private var deletingName: String?

    var body: some View {
        Group {
            if loading && variables.isEmpty {
                SkeletonListView()
            } else if variables.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if variables.isEmpty {
                EmptyStateView(
                    icon: "slider.horizontal.3",
                    title: "这个环境还没有变量",
                    message: "部署到这个环境时，工作流可以用 vars.名字 读取。点右上角 + 新建。")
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
                        }
                        .padding(.vertical, 2)
                        .contextMenu {
                            Button { editing = variable } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            Button(role: .destructive) { toDelete = variable } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { toDelete = variable } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button { editing = variable } label: {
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
        .navigationTitle(environment.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showCreate = true } label: {
                    Label("新建变量", systemImage: "plus")
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showCreate) {
            EnvironmentVariableEditorView(repo: repo, environment: environment.name,
                                          existing: nil) { name in
                notice = String(format: NSLocalizedString("已创建变量 %@", comment: ""), name)
                Task { await load() }
            }
        }
        .sheet(item: $editing) { variable in
            EnvironmentVariableEditorView(repo: repo, environment: environment.name,
                                          existing: variable) { name in
                notice = String(format: NSLocalizedString("已更新变量 %@", comment: ""), name)
                Task { await load() }
            }
        }
        .confirmationDialog(
            toDelete.map {
                String(format: NSLocalizedString("删除变量 %@？", comment: ""), $0.name)
            } ?? "",
            isPresented: Binding(get: { toDelete != nil },
                                 set: { if !$0 { toDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除变量", role: .destructive) {
                if let target = toDelete {
                    Task { await delete(target) }
                }
                toDelete = nil
            }
            Button("取消", role: .cancel) { toDelete = nil }
        } message: {
            Text("删掉后，引用它的工作流会读到空值。")
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            variables = try await GitHubAPI.shared
                .environmentVariables(repo: repo, environment: environment.name)
                .sorted { $0.name < $1.name }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func delete(_ variable: ActionsVariable) async {
        guard deletingName == nil else { return }
        deletingName = variable.name
        defer { deletingName = nil }
        do {
            try await GitHubAPI.shared.deleteEnvironmentVariable(
                repo: repo, environment: environment.name, name: variable.name)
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

/// 新建 / 编辑环境变量表单。编辑时名字不可改。
struct EnvironmentVariableEditorView: View {
    let repo: Repository
    let environment: String
    let existing: ActionsVariable?
    let onSaved: (String) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var name: String
    @State private var value: String
    @State private var saving = false
    @State private var errorMessage: String?

    init(repo: Repository, environment: String,
         existing: ActionsVariable?, onSaved: @escaping (String) -> Void) {
        self.repo = repo
        self.environment = environment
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
                try await GitHubAPI.shared.updateEnvironmentVariable(
                    repo: repo, environment: environment,
                    name: trimmedName, value: value)
            } else {
                try await GitHubAPI.shared.createEnvironmentVariable(
                    repo: repo, environment: environment,
                    name: trimmedName, value: value)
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
