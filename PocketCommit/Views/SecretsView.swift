import SwiftUI

/// Actions 仓库密钥：列表 / 新建 / 更新 / 删除全接通。
/// 新建/更新时值在本机用仓库公钥做 sealed box 加密（SealedBox.swift）
/// 后才上传，明文不出设备、也不落盘。密钥值永不回读，只显示名字与时间。
struct SecretsView: View {
    let repo: Repository

    @Environment(\.dismiss) var dismiss
    @State private var secrets: [ActionsSecret] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var secretToDelete: ActionsSecret?
    @State private var deletingName: String?
    @State private var showEditor = false
    @State private var editingSecret: ActionsSecret?

    private var webURL: URL? {
        URL(string: "https://github.com/\(repo.fullName)/settings/secrets/actions")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("密钥值在本机加密后上传", systemImage: "lock.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("新建或更新时，值会先用仓库公钥做 sealed box 加密再上传，明文不出这台设备。密钥的值任何时候都读不回来，这里只显示名字和更新时间。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        Button {
                            editingSecret = nil
                            showEditor = true
                        } label: {
                            Label("新建密钥", systemImage: "plus.circle.fill")
                                .font(.subheadline.weight(.medium))
                        }
                        if let webURL {
                            Link(destination: webURL) {
                                Label("在 GitHub 网页管理密钥", systemImage: "arrow.up.right.square")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let notice {
                    Section {
                        Text(notice).foregroundStyle(Theme.green).font(.subheadline)
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                    }
                }

                Section("仓库密钥") {
                    if loading && secrets.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载密钥…").foregroundStyle(Theme.textSecondary)
                        }
                    } else if secrets.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "lock")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(Theme.textSecondary)
                                .padding(18)
                                .glassEffect(.regular, in: Circle())
                            Text("还没有密钥")
                                .font(.headline)
                                .foregroundStyle(Theme.textPrimary)
                            Text("点上方「新建密钥」添加，工作流里用 secrets.名字 引用。")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    } else {
                        ForEach(secrets) { secret in
                            HStack(spacing: 12) {
                                Image(systemName: "lock.fill")
                                    .foregroundStyle(Theme.orange)
                                    .padding(8)
                                    .glassEffect(.regular, in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(secret.name)
                                        .font(.subheadline.monospaced().weight(.semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                    if let updated = secret.updatedAt {
                                        Text(updated, style: .relative)
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button {
                                    editingSecret = secret
                                    showEditor = true
                                } label: {
                                    Label("更新值", systemImage: "key.fill")
                                }
                                Button(role: .destructive) {
                                    secretToDelete = secret
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    secretToDelete = secret
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                .disabled(deletingName == secret.name)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("Actions 密钥")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .sheet(isPresented: $showEditor) {
                SecretEditorView(repo: repo, existing: editingSecret) { name, created in
                    notice = String(
                        format: NSLocalizedString(
                            created ? "已新建密钥 %@" : "已更新密钥 %@", comment: ""),
                        name)
                    errorMessage = nil
                    Task { await load() }
                }
            }
            .confirmationDialog(
                secretToDelete.map {
                    String(format: NSLocalizedString("删除密钥 %@？", comment: ""), $0.name)
                } ?? "",
                isPresented: Binding(get: { secretToDelete != nil },
                                     set: { if !$0 { secretToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除密钥", role: .destructive) {
                    if let target = secretToDelete {
                        Task { await deleteSecret(target) }
                    }
                    secretToDelete = nil
                }
                Button("取消", role: .cancel) { secretToDelete = nil }
            } message: {
                Text("删掉后引用它的工作流会读到空值，且删掉的值找不回来，只能重新新建。")
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            secrets = try await GitHubAPI.shared.secrets(repo: repo)
                .sorted { $0.name < $1.name }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteSecret(_ secret: ActionsSecret) async {
        guard deletingName == nil else { return }
        deletingName = secret.name
        defer { deletingName = nil }
        do {
            try await GitHubAPI.shared.deleteSecret(repo: repo, name: secret.name)
            secrets.removeAll { $0.name == secret.name }
            notice = String(format: NSLocalizedString("已删除密钥 %@", comment: ""),
                            secret.name)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 新建 / 更新密钥表单。值只在内存里停留到加密上传为止，
/// 不写 UserDefaults、不写文件；更新时旧值读不回来，必须重新输入。
struct SecretEditorView: View {
    let repo: Repository
    let existing: ActionsSecret?
    let onSaved: (String, Bool) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var name: String
    @State private var value = ""
    @State private var showValue = false
    @State private var saving = false
    @State private var errorMessage: String?

    init(repo: Repository, existing: ActionsSecret?,
         onSaved: @escaping (String, Bool) -> Void) {
        self.repo = repo
        self.existing = existing
        self.onSaved = onSaved
        _name = State(initialValue: existing?.name ?? "")
    }

    private var nameValid: Bool { InputValidation.isValidSecretName(name) }
    private var canSave: Bool { nameValid && !value.isEmpty && !saving }

    var body: some View {
        NavigationStack {
            Form {
                Section("密钥") {
                    TextField("名字（字母、数字、下划线）", text: $name)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                        .disabled(existing != nil)
                    if !name.isEmpty && !nameValid {
                        Text("名字只能用字母、数字、下划线，不能以数字或 GITHUB_ 开头")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    }
                    HStack(spacing: 8) {
                        Group {
                            if showValue {
                                TextField("值", text: $value, axis: .vertical)
                                    .lineLimit(1...6)
                            } else {
                                SecureField("值", text: $value)
                            }
                        }
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                        Button {
                            showValue.toggle()
                        } label: {
                            Image(systemName: showValue ? "eye.slash" : "eye")
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showValue ? "隐藏值" : "显示值")
                    }
                    if existing != nil {
                        Text("旧值读不回来，更新就是用新值覆盖，引用它的工作流下次运行会用到新值。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Section {
                    Label("保存时先取仓库公钥，在本机 sealed box 加密后上传，明文不出设备。",
                          systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle(existing == nil ? "新建密钥" : "更新密钥")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving { ProgressView() } else { Text("保存").bold() }
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    private func save() async {
        guard canSave else { return }
        saving = true
        errorMessage = nil
        defer { saving = false }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        do {
            let created = try await GitHubAPI.shared.putSecret(
                repo: repo, name: trimmedName, value: value)
            value = ""
            onSaved(trimmedName, created)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
