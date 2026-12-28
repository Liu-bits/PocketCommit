import SwiftUI

/// 常用工作流收藏：按仓库存工作流 id，UserDefaults 持久化，置顶显示。
enum WorkflowFavorites {
    private static func key(_ repoFullName: String) -> String {
        "workflow-favorites-" + repoFullName
    }
    static func ids(repoFullName: String) -> Set<Int> {
        Set(UserDefaults.standard.array(forKey: key(repoFullName)) as? [Int] ?? [])
    }
    static func toggle(repoFullName: String, workflowID: Int) -> Set<Int> {
        var set = ids(repoFullName: repoFullName)
        if set.contains(workflowID) { set.remove(workflowID) } else { set.insert(workflowID) }
        UserDefaults.standard.set(Array(set), forKey: key(repoFullName))
        return set
    }
    /// 收藏的排前面，其余保持原序
    static func sorted(_ workflows: [Workflow], favorites: Set<Int>) -> [Workflow] {
        workflows.filter { favorites.contains($0.id) }
            + workflows.filter { !favorites.contains($0.id) }
    }
}

struct ActionsView: View {
    let repo: Repository
    let branch: String

    @State private var workflows: [Workflow] = []
    @State private var runs: [WorkflowRun] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var dispatchTarget: Workflow?
    @State private var notice: String?
    @State private var togglingWorkflowID: Int?
    @State private var showVariables = false
    @State private var showSecrets = false
    @State private var showEnvironments = false
    @State private var showCaches = false
    @State private var favoriteIDs: Set<Int> = []

    var body: some View {
        Group {
            if loading && runs.isEmpty && workflows.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载 Actions…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if workflows.isEmpty && runs.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else {
                List {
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
                    if workflows.isEmpty {
                        Section("工作流") {
                            Text("这个仓库还没有工作流。在 .github/workflows 下加一个 YAML 文件后，这里就能触发和查看构建。")
                                .foregroundStyle(Theme.textSecondary)
                                .font(.subheadline)
                        }
                    }
                    if !workflows.isEmpty {
                        Section("工作流（点播放手动触发）") {
                            ForEach(WorkflowFavorites.sorted(workflows, favorites: favoriteIDs)) { workflow in
                                HStack(spacing: 12) {
                                    Image(systemName: "play.circle.fill")
                                        .foregroundStyle(Theme.green)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(workflow.name)
                                            .foregroundStyle(Theme.textPrimary)
                                        Text(workflow.path)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                    Button {
                                        favoriteIDs = WorkflowFavorites.toggle(
                                            repoFullName: repo.fullName, workflowID: workflow.id)
                                    } label: {
                                        Image(systemName: favoriteIDs.contains(workflow.id)
                                              ? "pin.fill" : "pin")
                                            .foregroundStyle(favoriteIDs.contains(workflow.id)
                                                             ? Theme.orange : Theme.textSecondary)
                                    }
                                    .buttonStyle(.plain)
                                    .iconButtonAccessibility(
                                        favoriteIDs.contains(workflow.id)
                                            ? "取消收藏工作流" : "收藏工作流")
                                    .accessibilityValue(
                                        favoriteIDs.contains(workflow.id)
                                            ? "已收藏" : "未收藏")
                                    if workflow.state != "active" {
                                        StatusBadge(text: workflowStateText(workflow.state), color: Theme.orange)
                                    }
                                    Button {
                                        Task { await toggleWorkflow(workflow) }
                                    } label: {
                                        if togglingWorkflowID == workflow.id {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Text(LocalizedStringKey(workflow.state == "active" ? "禁用" : "启用"))
                                        }
                                    }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                                    .disabled(togglingWorkflowID != nil)
                                    Button("触发") { dispatchTarget = workflow }
                                        .buttonStyle(.glass)
                                        .controlSize(.small)
                                        .disabled(workflow.state != "active")
                                }
                            }
                        }
                    }
                    Section("仓库设置") {
                        Button {
                            showVariables = true
                        } label: {
                            Label("Actions 变量", systemImage: "slider.horizontal.3")
                        }
                        Button {
                            showSecrets = true
                        } label: {
                            Label("Actions 密钥", systemImage: "lock.shield")
                        }
                        Button {
                            showEnvironments = true
                        } label: {
                            Label("Actions 环境", systemImage: "shippingbox")
                        }
                        Button {
                            showCaches = true
                        } label: {
                            Label("Actions 缓存", systemImage: "internaldrive")
                        }
                    }
                    Section("最近运行") {
                        if runs.isEmpty {
                            Text("还没有运行记录").foregroundStyle(Theme.textSecondary)
                        }
                        ForEach(runs) { run in
                            NavigationLink {
                                RunDetailView(repo: repo, run: run)
                            } label: {
                                RunRow(run: run)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showSecrets = true
                } label: {
                    Image(systemName: "lock.shield")
                }
                .iconButtonAccessibility("Secrets")
                Button {
                    showVariables = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .iconButtonAccessibility("变量")
            }
        }
        .refreshable { await load() }
        .task(id: branch) { favoriteIDs = WorkflowFavorites.ids(repoFullName: repo.fullName); await load() }
        .sheet(isPresented: $showVariables) {
            VariablesView(repo: repo)
        }
        .sheet(isPresented: $showSecrets) {
            SecretsView(repo: repo)
        }
        .sheet(isPresented: $showEnvironments) {
            EnvironmentsView(repo: repo)
        }
        .sheet(isPresented: $showCaches) {
            ActionsCachesView(repo: repo)
        }
        .sheet(item: $dispatchTarget) { workflow in
            DispatchView(repo: repo, workflow: workflow, branch: branch) {
                notice = String(format: NSLocalizedString("已触发 %@，稍等几秒下拉刷新看运行状态", comment: ""), workflow.name)
                Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    await load()
                }
            }
        }
    }

    private func workflowStateText(_ state: String) -> LocalizedStringKey {
        switch state {
        case "disabled_manually": return "已手动禁用"
        case "disabled_inactivity": return "因不活跃禁用"
        case "disabled_fork": return "Fork 中禁用"
        default: return "已禁用"
        }
    }

    private func toggleWorkflow(_ workflow: Workflow) async {
        guard togglingWorkflowID == nil else { return }
        togglingWorkflowID = workflow.id
        defer { togglingWorkflowID = nil }
        let enable = workflow.state != "active"
        do {
            try await GitHubAPI.shared.setWorkflowEnabled(
                repo: repo, workflowID: workflow.id, enabled: enable)
            notice = String(format: NSLocalizedString(
                enable ? "已启用工作流 %@" : "已禁用工作流 %@", comment: ""),
                workflow.name)
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let wf = GitHubAPI.shared.workflows(repo: repo)
            async let rn = GitHubAPI.shared.runs(repo: repo)
            workflows = try await wf
            runs = try await rn
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct RunRow: View {
    let run: WorkflowRun
    var body: some View {
        HStack(spacing: 12) {
            statusIcon
            VStack(alignment: .leading, spacing: 3) {
                Text(run.displayTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text("#\(run.runNumber)")
                    if let branch = run.headBranch { Text(branch) }
                    Text(run.event)
                    Text(run.createdAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            StatusBadge(text: LocalizedStringKey(run.statusText), color: statusColor)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusIcon: some View {
        if run.isRunning {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: run.conclusion == "success"
                  ? "checkmark.circle.fill"
                  : (run.conclusion == "cancelled" || run.conclusion == "skipped"
                     || run.conclusion == "neutral")
                      ? "minus.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(statusColor)
        }
    }

    private var statusColor: Color {
        if run.isRunning { return Theme.orange }
        switch run.conclusion {
        case "success": return Theme.green
        case "cancelled", "skipped", "neutral": return Theme.textSecondary
        case "action_required": return Theme.orange
        default: return Theme.red
        }
    }
}

/// 手动触发：按 workflow YAML 的 inputs 动态生成表单
struct DispatchView: View {
    let repo: Repository
    let workflow: Workflow
    let branch: String
    let onDispatched: () -> Void

    @Environment(\.dismiss) var dismiss
    @State private var inputs: [DispatchInput] = []
    @State private var values: [String: String] = [:]
    @State private var loadingInputs = true
    @State private var dispatching = false
    @State private var errorMessage: String?
    @State private var inputsFailed = false

    var body: some View {
        NavigationStack {
            Form {
                Section("触发 \(workflow.name)") {
                    HStack {
                        Text("分支")
                        Spacer()
                        Text(branch).foregroundStyle(Theme.textSecondary)
                    }
                    if loadingInputs {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在读取参数定义…").foregroundStyle(Theme.textSecondary)
                        }
                    } else if inputs.isEmpty {
                        Text("这个工作流没有参数，点触发直接运行")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(inputs) { input in
                        inputField(input)
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("手动触发")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(dispatching)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await dispatch() }
                    } label: {
                        if dispatching { ProgressView() } else { Text("触发运行").bold() }
                    }
                    .disabled(dispatching || loadingInputs || inputsFailed)
                }
            }
            .task { await loadInputs() }
        }
    }

    @ViewBuilder
    private func inputField(_ input: DispatchInput) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(input.name).font(.subheadline.weight(.medium))
                if input.required {
                    Text("必填").font(.caption2).foregroundStyle(Theme.red)
                }
            }
            if !input.description.isEmpty {
                Text(input.description).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            switch input.type {
            case "boolean":
                Toggle("开启", isOn: Binding(
                    get: { values[input.name] == "true" },
                    set: { values[input.name] = $0 ? "true" : "false" }))
            case "choice" where !input.options.isEmpty:
                Picker(input.name, selection: Binding(
                    get: { values[input.name] ?? input.options.first ?? "" },
                    set: { values[input.name] = $0 })) {
                    ForEach(input.options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            case "number":
                TextField(input.defaultValue.isEmpty ? "输入数字" : input.defaultValue,
                          text: Binding(get: { values[input.name] ?? "" },
                                        set: { values[input.name] = $0 }))
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
            default:
                TextField(input.defaultValue.isEmpty ? "输入内容" : input.defaultValue,
                          text: Binding(get: { values[input.name] ?? "" },
                                        set: { values[input.name] = $0 }))
                    .autocapitalization(.none)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .padding(.vertical, 2)
    }

    private func loadInputs() async {
        loadingInputs = true
        defer { loadingInputs = false }
        do {
            inputs = try await GitHubAPI.shared.dispatchInputs(
                repo: repo, workflow: workflow, branch: branch)
            values = DispatchFormLogic.initialValues(for: inputs)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            // 读不到参数定义就别让用户盲触发
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            inputsFailed = true
        }
    }

    private func dispatch() async {
        guard !dispatching else { return }
        if let invalid = DispatchFormLogic.firstInvalid(inputs: inputs, values: values) {
            errorMessage = invalid.reason == "number"
                ? String(format: NSLocalizedString("参数 %@ 需要填数字", comment: ""), invalid.name)
                : String(format: NSLocalizedString("参数 %@ 是必填的", comment: ""), invalid.name)
            return
        }
        dispatching = true
        errorMessage = nil
        defer { dispatching = false }
        do {
            let filled = values.filter { !$0.value.isEmpty }
            try await GitHubAPI.shared.dispatchWorkflow(
                repo: repo, workflowID: workflow.id, ref: branch, inputs: filled)
            onDispatched()
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
