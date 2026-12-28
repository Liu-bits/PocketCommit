import SwiftUI

/// 仓库设置：基本信息 / 标签 / 里程碑 / 洞察 / 管理 五页签
struct RepoSettingsView: View {
    let repo: Repository
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("页签", selection: $tab) {
                Text("设置").tag(0)
                Text("标签").tag(1)
                Text("里程碑").tag(2)
                Text("洞察").tag(3)
                Text("管理").tag(4)
            }
            .pickerStyle(.segmented)
            .padding(16)
            switch tab {
            case 0: RepoBasicSettingsView(repo: repo)
            case 1: LabelsView(repo: repo)
            case 2: MilestonesView(repo: repo)
            case 3: RepoInsightsView(repo: repo)
            default: RepoAdminView(repo: repo)
            }
        }
        .appBackground()
        .navigationTitle("仓库设置")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct RepoBasicSettingsView: View {
    let repo: Repository
    @State private var description = ""
    @State private var homepage = ""
    @State private var topicsText = ""
    @State private var isPrivate: Bool
    @State private var archived: Bool
    @State private var loaded = false
    @State private var saving = false
    @State private var showVisibilityChange = false
    @State private var confirmArchive = false
    @State private var notice: String?
    @State private var errorMessage: String?
    @State private var defaultBranch: String
    @State private var branchNames: [String] = []
    @State private var pendingDefaultBranch: String?
    @State private var stateHistory: [RepoStateHistoryEntry] = []
    @State private var confirmClearHistory = false
    @State private var showTransfer = false
    @State private var showDelete = false
    @State private var deleted = false

    init(repo: Repository) {
        self.repo = repo
        _isPrivate = State(initialValue: repo.isPrivate)
        _archived = State(initialValue: repo.archived ?? false)
        _description = State(initialValue: repo.description ?? "")
        _homepage = State(initialValue: repo.homepage ?? "")
        _topicsText = State(initialValue: (repo.topics ?? []).joined(separator: ", "))
        _defaultBranch = State(initialValue: repo.defaultBranch)
    }

    private var topics: [String] {
        var seen = Set<String>()
        return topicsText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    private var topicsValid: Bool { topics.allSatisfy(InputValidation.isValidTopic) && topics.count <= 20 }

    var body: some View {
        if deleted {
            EmptyStateView(icon: "trash",
                           title: "仓库已删除",
                           message: "这个仓库已经从 GitHub 删除，关掉设置页返回即可。")
        } else {
            settingsForm
        }
    }

    private var settingsForm: some View {
        Form {
            Section("基本信息") {
                TextField("描述", text: $description)
                TextField("主页 URL", text: $homepage)
                    .autocapitalization(.none).keyboardType(.URL)
                TextField("主题标签，逗号分隔，如 swift, ios", text: $topicsText)
                    .autocapitalization(.none)
                if !topicsValid {
                    Text("主题标签只能小写字母、数字、连字符，最多 20 个")
                        .font(.caption).foregroundStyle(Theme.red)
                }
                Button(saving ? "保存中…" : "保存基本信息") { Task { await saveBasic() } }
                    .disabled(saving || !topicsValid || !loaded)
            }
            Section("默认分支") {
                HStack {
                    Text("当前")
                    Spacer()
                    Text(defaultBranch).foregroundStyle(Theme.textSecondary)
                }
                if branchNames.isEmpty {
                    Text("正在加载分支列表…")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(branchNames, id: \.self) { name in
                        Button {
                            pendingDefaultBranch = name
                        } label: {
                            HStack {
                                Text(name).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                if name == defaultBranch {
                                    StatusBadge(text: "默认", color: Theme.accent)
                                }
                            }
                        }
                        .disabled(saving || name == defaultBranch)
                    }
                }
                Text("默认分支决定克隆和新建 PR 时的默认目标，切换不会删除任何分支。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Section("可见性") {
                HStack {
                    Text("当前")
                    Spacer()
                    StatusBadge(text: isPrivate ? "私有" : "公开",
                                color: isPrivate ? Theme.orange : Theme.green)
                }
                Text(isPrivate
                     ? "改公开前会逐条说明影响，并要求输入仓库全名确认。"
                     : "改私有前会逐条说明影响（星标清零、Pages 下线等）。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Button(isPrivate ? "改为公开仓库…" : "改为私有仓库…",
                       role: isPrivate ? nil : .destructive) {
                    showVisibilityChange = true
                }
                .disabled(saving)
            }
            Section("归档") {
                HStack {
                    Text("状态")
                    Spacer()
                    StatusBadge(text: archived ? "已归档" : "正常",
                                color: archived ? Theme.orange : Theme.green)
                }
                Text("归档后仓库只读，不能再推送、开 Issue/PR 或评论；内容都还在，随时可取消归档。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Button(archived ? "取消归档…" : "归档仓库…",
                       role: archived ? nil : .destructive) {
                    confirmArchive = true
                }
                .disabled(saving)
            }
            Section("归档与可见性历史") {
                if stateHistory.isEmpty {
                    Text("本机还没有这个仓库的归档/可见性记录。在这里改公开/私有或归档/取消归档后，会记在这里。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(stateHistory) { entry in
                        HStack(spacing: 10) {
                            Image(systemName: entry.kind.isObserved
                                  ? "eye" : "clock.arrow.circlepath")
                                .foregroundStyle(entry.kind.isObserved
                                                 ? Theme.orange : Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(LocalizedStringKey(entry.titleKey))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(entry.date.formatted(
                                    date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    Button("清除本机历史…", role: .destructive) {
                        confirmClearHistory = true
                    }
                    .disabled(saving)
                }
                Text("GitHub 没有公开的可见性/归档变更历史接口，这里只记本机亲手改的，以及打开设置时发现与上次记录不一致的变化（发现时间不等于确切变更时间）。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Section("危险区") {
                Text("转让和删除都不可轻易撤销，操作前请确认。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Button("转让仓库…") { showTransfer = true }
                    .disabled(saving)
                NavigationLink {
                    TransferStatusView()
                } label: {
                    Text("转移状态与接收转移")
                }
                Button("删除仓库…", role: .destructive) { showDelete = true }
                    .disabled(saving)
            }
            if let notice {
                Section { Text(notice).foregroundStyle(Theme.green) }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(Theme.red) }
            }
        }
        .scrollContentBackground(.hidden)
        .sheet(isPresented: $showVisibilityChange) {
            RepoChangeConfirmView(
                kind: isPrivate ? .makePublic : .makePrivate,
                repo: repo
            ) {
                await toggleVisibility()
            }
        }
        .confirmationDialog(
            archived ? RepoChangeKind.unarchive.title
                     : RepoChangeKind.archive.title,
            isPresented: $confirmArchive, titleVisibility: .visible) {
            Button(archived ? RepoChangeKind.unarchive.actionTitle
                            : RepoChangeKind.archive.actionTitle,
                   role: archived ? nil : .destructive) {
                Task { await toggleArchive() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text((archived ? RepoChangeKind.unarchive.impacts
                           : RepoChangeKind.archive.impacts)
                .map { "• \($0)" }.joined(separator: "\n"))
        }
        .confirmationDialog("清除本机历史？",
                            isPresented: $confirmClearHistory,
                            titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                _ = RepoStateHistoryStore.clear(repoFullName: repo.fullName)
                stateHistory = []
                notice = NSLocalizedString("本机历史已清除", comment: "")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只清这台手机上记的归档/可见性历史，不影响仓库本身。")
        }
        .confirmationDialog("切换默认分支？",
                            isPresented: Binding(
                                get: { pendingDefaultBranch != nil },
                                set: { if !$0 { pendingDefaultBranch = nil } }),
                            titleVisibility: .visible) {
            if let target = pendingDefaultBranch {
                Button(String(format: NSLocalizedString("设为默认分支：%@", comment: ""), target)) {
                    Task { await switchDefaultBranch(to: target) }
                }
            }
            Button("取消", role: .cancel) { pendingDefaultBranch = nil }
        } message: {
            Text("切换后克隆仓库和新建 PR 默认指向新分支，已有 PR 的目标分支不会自动改变。")
        }
        .sheet(isPresented: $showTransfer) {
            TransferRepositoryView(repo: repo) { newFullName in
                notice = String(format: NSLocalizedString(
                    "转让已提交，新地址 %@（转给个人时对方接受后才完成）", comment: ""),
                    newFullName)
                errorMessage = nil
            }
        }
        .sheet(isPresented: $showDelete) {
            DeleteRepositoryView(repo: repo) {
                deleted = true
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard !loaded else { return }
        let stored = RepoStateHistoryStore.load()
        let observed = RepoStateHistoryLogic.observedEntries(
            repoFullName: repo.fullName, isPrivate: isPrivate,
            archived: archived, entries: stored)
        var all = stored
        for entry in observed {
            all = RepoStateHistoryLogic.appending(entry, to: all)
        }
        if !observed.isEmpty { RepoStateHistoryStore.save(all) }
        stateHistory = RepoStateHistoryLogic.entries(
            for: repo.fullName, in: all)
        let initialTopics = topicsText
        do {
            let fetched = try await GitHubAPI.shared.repositoryTopics(repo: repo)
            // 拉取期间用户已经改了输入框就不覆盖
            if topicsText == initialTopics {
                topicsText = fetched.joined(separator: ", ")
            }
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        do {
            branchNames = try await GitHubAPI.shared.branches(repo: repo).map(\.name)
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        loaded = true
    }

    private func switchDefaultBranch(to target: String) async {
        guard !saving,
              InputValidation.canSwitchDefaultBranch(
                current: defaultBranch, target: target, available: branchNames)
        else { pendingDefaultBranch = nil; return }
        saving = true; defer { saving = false; pendingDefaultBranch = nil }
        do {
            let updated = try await GitHubAPI.shared.setDefaultBranch(repo: repo, branch: target)
            defaultBranch = updated.defaultBranch
            notice = String(format: NSLocalizedString("默认分支已切换为 %@", comment: ""), target)
            errorMessage = nil
        } catch { if !error.isCancellationError { fail(error) } }
    }

    private func saveBasic() async {
        guard !saving else { return }
        saving = true; defer { saving = false }
        do {
            _ = try await GitHubAPI.shared.updateRepository(
                repo: repo, description: description, homepage: homepage,
                isPrivate: nil, archived: nil)
            _ = try await GitHubAPI.shared.setRepositoryTopics(repo: repo, topics: topics)
            notice = NSLocalizedString("已保存", comment: ""); errorMessage = nil
        } catch { if !error.isCancellationError { fail(error) } }
    }

    @discardableResult
    private func toggleVisibility() async -> Bool {
        guard !saving else { return false }
        saving = true; defer { saving = false }
        do {
            let updated = try await GitHubAPI.shared.updateRepository(
                repo: repo, description: nil, homepage: nil,
                isPrivate: !isPrivate, archived: nil)
            isPrivate = updated.isPrivate
            let all = RepoStateHistoryStore.record(
                repoFullName: repo.fullName,
                kind: updated.isPrivate ? .madePrivate : .madePublic)
            stateHistory = RepoStateHistoryLogic.entries(
                for: repo.fullName, in: all)
            notice = NSLocalizedString("可见性已更新", comment: ""); errorMessage = nil
            return true
        } catch {
            if !error.isCancellationError { fail(error) }
            return false
        }
    }

    private func toggleArchive() async {
        guard !saving else { return }
        saving = true; defer { saving = false }
        do {
            let updated = try await GitHubAPI.shared.updateRepository(
                repo: repo, description: nil, homepage: nil,
                isPrivate: nil, archived: !archived)
            archived = updated.archived ?? !archived
            let all = RepoStateHistoryStore.record(
                repoFullName: repo.fullName,
                kind: archived ? .archived : .unarchived)
            stateHistory = RepoStateHistoryLogic.entries(
                for: repo.fullName, in: all)
            notice = NSLocalizedString("归档状态已更新", comment: ""); errorMessage = nil
        } catch { if !error.isCancellationError { fail(error) } }
    }

    private func fail(_ error: Error) {
        errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        notice = nil
    }
}

struct LabelsView: View {
    let repo: Repository
    @State private var labels: [IssueLabel] = []
    @State private var loading = true
    @State private var editing: IssueLabel?
    @State private var showNew = false
    @State private var toDelete: IssueLabel?
    @State private var errorMessage: String?
    @State private var deletingID: Int?
    @State private var selecting = false
    @State private var selected: Set<Int> = []
    @State private var batchBusy = false
    @State private var confirmBatchDelete = false
    @State private var showBatchColor = false
    @State private var batchNotice: String?

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if labels.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) { Task { await load() } }
            } else if labels.isEmpty {
                EmptyStateView(icon: "tag", title: "还没有标签",
                               message: "点右上角加号新建标签。")
            } else {
                List {
                    ForEach(labels) { label in
                        HStack(spacing: 10) {
                            if selecting {
                                Image(systemName: selected.contains(label.id)
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(label.id)
                                                     ? Theme.accent
                                                     : Theme.textSecondary)
                            }
                            LabelChip(label: label)
                            VStack(alignment: .leading, spacing: 2) {
                                if let d = label.description, !d.isEmpty {
                                    Text(d).font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Text("#\(label.color)").font(.caption2)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            if label.isDefault == true {
                                StatusBadge(text: "默认", color: Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selecting {
                                if selected.contains(label.id) {
                                    selected.remove(label.id)
                                } else {
                                    selected.insert(label.id)
                                }
                            } else {
                                editing = label
                            }
                        }
                        .swipeActions {
                            if !selecting {
                                Button(role: .destructive) { toDelete = label } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                .disabled(deletingID == label.id)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                HStack(spacing: 12) {
                    Text(String(format: NSLocalizedString(
                        "已选 %lld 个", comment: ""), selected.count))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("批量改色") { showBatchColor = true }
                        .disabled(selected.isEmpty || batchBusy)
                    Button("批量删除", role: .destructive) {
                        confirmBatchDelete = true
                    }
                    .disabled(selected.isEmpty || batchBusy)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if selecting {
                    Button(selected.count == labels.count && !labels.isEmpty
                           ? "取消全选" : "全选") {
                        selected = BatchLogic.toggledAll(
                            selected, all: labels.map(\.id))
                    }
                    .disabled(batchBusy)
                    Button("完成") {
                        selecting = false
                        selected = []
                    }
                    .disabled(batchBusy)
                } else {
                    Button("选择") { selecting = true }
                        .disabled(labels.isEmpty)
                    Button { showNew = true } label: {
                        Image(systemName: "plus")
                    }
                    .iconButtonAccessibility("新建")
                }
            }
        }
        .sheet(isPresented: $showNew) {
            LabelEditorView(repo: repo, existing: nil) { await load() }
        }
        .sheet(isPresented: $showBatchColor) {
            BatchLabelColorView(count: selected.count) { hex in
                await batchRecolor(hex: hex)
            }
        }
        .confirmationDialog(
            String(format: NSLocalizedString(
                "删除选中的 %lld 个标签？", comment: ""), selected.count),
            isPresented: $confirmBatchDelete, titleVisibility: .visible) {
            Button("批量删除", role: .destructive) {
                Task { await batchDelete() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已打上这些标签的 Issue 会失去它们，这个操作不能撤销。")
        }
        .alert("批量操作完成", isPresented: Binding(
            get: { batchNotice != nil },
            set: { if !$0 { batchNotice = nil } })) {
            Button("好", role: .cancel) { batchNotice = nil }
        } message: { Text(batchNotice ?? "") }
        .sheet(item: $editing) { label in
            LabelEditorView(repo: repo, existing: label) { await load() }
        }
        .confirmationDialog("删除这个标签？", isPresented: Binding(
            get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let label = toDelete { Task { await delete(label) } }
                toDelete = nil
            }
            Button("取消", role: .cancel) { toDelete = nil }
        } message: { Text("已打上这个标签的 Issue 会失去它。") }
        .alert("出错了", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task { await load() }
    }

    private func load() async {
        do {
            labels = try await GitHubAPI.shared.labels(repo: repo)
            errorMessage = nil
            selected = BatchLogic.prunedSelection(
                selected, existing: labels.map(\.id))
        }
        catch { if !error.isCancellationError { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
        loading = false
    }

    private var selectedLabels: [IssueLabel] {
        labels.filter { selected.contains($0.id) }
    }

    private func batchDelete() async {
        guard !batchBusy, !selectedLabels.isEmpty else { return }
        batchBusy = true
        defer { batchBusy = false }
        var result = BatchResult()
        var failedIDs: Set<Int> = []
        for label in selectedLabels {
            do {
                try await GitHubAPI.shared.deleteLabel(
                    repo: repo, name: label.name)
                result.succeeded += 1
            } catch {
                if error.isCancellationError { return }
                result.failed += 1
                failedIDs.insert(label.id)
            }
        }
        await load()
        selected = failedIDs
        if failedIDs.isEmpty { selecting = false }
        batchNotice = result.summaryText
    }

    private func batchRecolor(hex: String) async {
        guard !batchBusy, !selectedLabels.isEmpty else { return }
        batchBusy = true
        defer { batchBusy = false }
        var result = BatchResult()
        var failedIDs: Set<Int> = []
        for label in selectedLabels {
            do {
                _ = try await GitHubAPI.shared.updateLabel(
                    repo: repo, currentName: label.name,
                    newName: label.name, color: hex,
                    description: label.description ?? "")
                result.succeeded += 1
            } catch {
                if error.isCancellationError { return }
                result.failed += 1
                failedIDs.insert(label.id)
            }
        }
        await load()
        selected = failedIDs
        if failedIDs.isEmpty { selecting = false }
        batchNotice = result.summaryText
    }

    private func delete(_ label: IssueLabel) async {
        guard deletingID == nil else { return }
        deletingID = label.id
        defer { deletingID = nil }
        do { try await GitHubAPI.shared.deleteLabel(repo: repo, name: label.name); await load() }
        catch { if !error.isCancellationError { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
    }
}

struct LabelEditorView: View {
    let repo: Repository
    let existing: IssueLabel?
    let onSaved: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var colorHex = "0e8a16"
    @State private var labelDescription = ""
    @State private var saving = false
    @State private var errorMessage: String?

    private let presets = ["d73a4a", "0e8a16", "1d76db", "fbca04",
                           "5319e7", "e99695", "f9d0c4", "c2e0c6"]
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && InputValidation.normalizedHexColor(colorHex) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("预览") {
                    LabelChip(label: IssueLabel(
                        id: 0, name: name.isEmpty ? "label" : name,
                        color: InputValidation.normalizedHexColor(colorHex) ?? "888888",
                        description: nil, isDefault: nil))
                }
                Section {
                    TextField("标签名", text: $name)
                    TextField("说明（可选）", text: $labelDescription)
                    HStack {
                        Text("颜色 #")
                        TextField("0e8a16", text: $colorHex)
                            .autocapitalization(.none)
                    }
                    HStack(spacing: 10) {
                        ForEach(presets, id: \.self) { hex in
                            Circle()
                                .fill(color(from: hex))
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(
                                    colorHex.lowercased() == hex
                                        ? Theme.textPrimary : .clear, lineWidth: 2))
                                .onTapGesture { colorHex = hex }
                        }
                    }
                    if InputValidation.normalizedHexColor(colorHex) == nil {
                        Text("颜色要 6 位十六进制，如 0e8a16")
                            .font(.caption).foregroundStyle(Theme.red)
                    }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.red) }
                }
            }
            .navigationTitle(existing == nil ? "新建标签" : "编辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") { Task { await save() } }
                        .disabled(!valid || saving)
                }
            }
            .onAppear {
                if let existing {
                    name = existing.name
                    colorHex = existing.color
                    labelDescription = existing.description ?? ""
                }
            }
        }
    }

    private func color(from hex: String) -> Color {
        guard let v = UInt64(hex, radix: 16) else { return Theme.accent }
        return Color(red: Double((v >> 16) & 0xFF) / 255,
                     green: Double((v >> 8) & 0xFF) / 255,
                     blue: Double(v & 0xFF) / 255)
    }

    private func save() async {
        guard let color = InputValidation.normalizedHexColor(colorHex),
              !saving else { return }
        saving = true; defer { saving = false }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        do {
            if let existing {
                _ = try await GitHubAPI.shared.updateLabel(
                    repo: repo, currentName: existing.name, newName: trimmedName,
                    color: color, description: labelDescription)
            } else {
                _ = try await GitHubAPI.shared.createLabel(
                    repo: repo, name: trimmedName, color: color,
                    description: labelDescription)
            }
            await onSaved(); dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct MilestonesView: View {
    let repo: Repository
    @State private var milestones: [Milestone] = []
    @State private var loading = true
    @State private var showNew = false
    @State private var errorMessage: String?
    @State private var togglingID: Int?
    @State private var selecting = false
    @State private var selected: Set<Int> = []
    @State private var batchBusy = false
    @State private var confirmBatchDelete = false
    @State private var toDelete: Milestone?
    @State private var batchNotice: String?

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if milestones.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) { Task { await load() } }
            } else if milestones.isEmpty {
                EmptyStateView(icon: "flag", title: "还没有里程碑",
                               message: "点右上角加号新建里程碑。")
            } else {
                List {
                    ForEach(milestones) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                if selecting {
                                    Image(systemName: selected.contains(m.id)
                                          ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected.contains(m.id)
                                                         ? Theme.accent
                                                         : Theme.textSecondary)
                                }
                                Image(systemName: m.isOpen ? "flag.fill" : "flag.slash")
                                    .foregroundStyle(m.isOpen ? Theme.green : Theme.textSecondary)
                                Text(m.title).font(.headline)
                                StatusBadge(text: m.isOpen ? "打开的" : "已关闭",
                                            color: m.isOpen ? Theme.green : Theme.textSecondary)
                            }
                            if let d = m.description, !d.isEmpty {
                                Text(d).font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ProgressView(value: m.progress)
                                .accessibilityLabel("里程碑进度")
                                .accessibilityValue(Text(verbatim:
                                    AccessibilityText.percent(m.progress)))
                            Text(String(format: NSLocalizedString(
                                "%lld 个打开 · %lld 个已关闭", comment: ""),
                                m.openIssues, m.closedIssues))
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                            if let due = m.dueOn {
                                Text(String(format: NSLocalizedString("截止 %@", comment: ""),
                                            due.formatted(date: .abbreviated, time: .omitted)))
                                    .font(.caption).foregroundStyle(Theme.orange)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard selecting else { return }
                            if selected.contains(m.id) {
                                selected.remove(m.id)
                            } else {
                                selected.insert(m.id)
                            }
                        }
                        .swipeActions {
                            if !selecting {
                                Button(role: .destructive) {
                                    toDelete = m
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                .disabled(togglingID == m.id)
                                Button {
                                    Task { await toggle(m) }
                                } label: {
                                    Label(m.isOpen ? "关闭" : "重开",
                                          systemImage: m.isOpen ? "flag.slash" : "flag")
                                }
                                .disabled(togglingID == m.id)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                HStack(spacing: 12) {
                    Text(String(format: NSLocalizedString(
                        "已选 %lld 个", comment: ""), selected.count))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("批量关闭") {
                        Task { await batchSetState(closed: true) }
                    }
                    .disabled(selected.isEmpty || batchBusy)
                    Button("批量重开") {
                        Task { await batchSetState(closed: false) }
                    }
                    .disabled(selected.isEmpty || batchBusy)
                    Button("批量删除", role: .destructive) {
                        confirmBatchDelete = true
                    }
                    .disabled(selected.isEmpty || batchBusy)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if selecting {
                    Button(selected.count == milestones.count
                           && !milestones.isEmpty ? "取消全选" : "全选") {
                        selected = BatchLogic.toggledAll(
                            selected, all: milestones.map(\.id))
                    }
                    .disabled(batchBusy)
                    Button("完成") {
                        selecting = false
                        selected = []
                    }
                    .disabled(batchBusy)
                } else {
                    Button("选择") { selecting = true }
                        .disabled(milestones.isEmpty)
                    Button { showNew = true } label: {
                        Image(systemName: "plus")
                    }
                    .iconButtonAccessibility("新建")
                }
            }
        }
        .sheet(isPresented: $showNew) {
            MilestoneEditorView(repo: repo) { await load() }
        }
        .confirmationDialog(
            String(format: NSLocalizedString(
                "删除选中的 %lld 个里程碑？", comment: ""), selected.count),
            isPresented: $confirmBatchDelete, titleVisibility: .visible) {
            Button("批量删除", role: .destructive) {
                Task { await batchDelete() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("挂着这些里程碑的 Issue/PR 只是失去里程碑，本身不受影响；删除不能撤销。")
        }
        .confirmationDialog("删除这个里程碑？", isPresented: Binding(
            get: { toDelete != nil },
            set: { if !$0 { toDelete = nil } }),
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let m = toDelete { Task { await delete(m) } }
                toDelete = nil
            }
            Button("取消", role: .cancel) { toDelete = nil }
        } message: {
            Text("挂着它的 Issue/PR 只是失去里程碑，本身不受影响；删除不能撤销。")
        }
        .alert("批量操作完成", isPresented: Binding(
            get: { batchNotice != nil },
            set: { if !$0 { batchNotice = nil } })) {
            Button("好", role: .cancel) { batchNotice = nil }
        } message: { Text(batchNotice ?? "") }
        .alert("出错了", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task { await load() }
    }

    private func load() async {
        do {
            milestones = try await GitHubAPI.shared.milestones(repo: repo)
            errorMessage = nil
            selected = BatchLogic.prunedSelection(
                selected, existing: milestones.map(\.id))
        }
        catch { if !error.isCancellationError { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
        loading = false
    }

    private var selectedMilestones: [Milestone] {
        milestones.filter { selected.contains($0.id) }
    }

    /// 批量关闭/重开：已经是目标状态的跳过不发请求，结果报成功/失败/跳过。
    private func batchSetState(closed: Bool) async {
        guard !batchBusy, !selectedMilestones.isEmpty else { return }
        batchBusy = true
        defer { batchBusy = false }
        let targets = closed
            ? BatchLogic.milestonesToClose(selectedMilestones)
            : BatchLogic.milestonesToReopen(selectedMilestones)
        var result = BatchResult(
            skipped: selectedMilestones.count - targets.count)
        var failedIDs: Set<Int> = []
        for m in targets {
            do {
                _ = try await GitHubAPI.shared.setMilestoneState(
                    repo: repo, number: m.number,
                    state: closed ? "closed" : "open")
                result.succeeded += 1
            } catch {
                if error.isCancellationError { return }
                result.failed += 1
                failedIDs.insert(m.id)
            }
        }
        await load()
        selected = failedIDs
        if failedIDs.isEmpty { selecting = false }
        batchNotice = result.summaryText
    }

    private func batchDelete() async {
        guard !batchBusy, !selectedMilestones.isEmpty else { return }
        batchBusy = true
        defer { batchBusy = false }
        var result = BatchResult()
        var failedIDs: Set<Int> = []
        for m in selectedMilestones {
            do {
                try await GitHubAPI.shared.deleteMilestone(
                    repo: repo, number: m.number)
                result.succeeded += 1
            } catch {
                if error.isCancellationError { return }
                result.failed += 1
                failedIDs.insert(m.id)
            }
        }
        await load()
        selected = failedIDs
        if failedIDs.isEmpty { selecting = false }
        batchNotice = result.summaryText
    }

    private func delete(_ m: Milestone) async {
        guard togglingID == nil else { return }
        togglingID = m.id
        defer { togglingID = nil }
        do {
            try await GitHubAPI.shared.deleteMilestone(
                repo: repo, number: m.number)
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func toggle(_ m: Milestone) async {
        guard togglingID == nil else { return }
        togglingID = m.id
        defer { togglingID = nil }
        do {
            _ = try await GitHubAPI.shared.setMilestoneState(
                repo: repo, number: m.number, state: m.isOpen ? "closed" : "open")
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct MilestoneEditorView: View {
    let repo: Repository
    let onSaved: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var milestoneDescription = ""
    @State private var saving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("里程碑标题，如 v1.0", text: $title)
                    TextField("说明（可选）", text: $milestoneDescription, axis: .vertical)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.red) }
                }
            }
            .navigationTitle("新建里程碑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") { Task { await save() } }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
        }
    }

    private func save() async {
        guard !saving,
              !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        saving = true; defer { saving = false }
        do {
            _ = try await GitHubAPI.shared.createMilestone(
                repo: repo,
                title: title.trimmingCharacters(in: .whitespaces),
                description: milestoneDescription)
            await onSaved(); dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}


/// 转让仓库：POST /repos/{owner}/{repo}/transfer。
/// 如实说明权限：需要仓库 admin 权限；转给个人对方要接受邀请；
/// 转给组织需在该组织有建仓权限。权限不够时 GitHub 的报错原样显示。
struct TransferRepositoryView: View {
    let repo: Repository
    let onTransferred: (String) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var newOwner = ""
    @State private var confirm = false
    @State private var busy = false
    @State private var errorMessage: String?

    private var ownerValid: Bool {
        DangerZoneLogic.isValidTransferOwner(newOwner)
            && newOwner.trimmingCharacters(in: .whitespaces) != repo.ownerLogin
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("转让到") {
                    TextField("新所有者用户名或组织名", text: $newOwner)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    if !newOwner.isEmpty && !ownerValid {
                        Text("填 GitHub 用户名或组织名，不能和现在的所有者相同")
                            .font(.caption).foregroundStyle(Theme.red)
                    }
                }
                Section("先说清楚") {
                    Text("需要你对这个仓库有管理员（admin）权限。转给个人时，对方接受邀请后才完成；转给组织时，你要在该组织有创建仓库的权限。权限不够 GitHub 会拒绝，这里会把原因显示出来。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                    Text("转让后仓库地址变成新所有者名下，旧地址会自动跳转一段时间。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.red) }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("转让仓库")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("转让…", role: .destructive) { confirm = true }
                        .disabled(!ownerValid || busy)
                }
            }
            .confirmationDialog(
                String(format: NSLocalizedString("把 %@ 转让给 %@？", comment: ""),
                       repo.fullName,
                       newOwner.trimmingCharacters(in: .whitespaces)),
                isPresented: $confirm, titleVisibility: .visible) {
                Button("确认转让", role: .destructive) {
                    Task { await transfer() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("转让后你可能失去这个仓库的管理权。")
            }
        }
    }

    private func transfer() async {
        guard ownerValid, !busy else { return }
        busy = true
        defer { busy = false }
        errorMessage = nil
        do {
            let trimmedOwner = newOwner.trimmingCharacters(in: .whitespaces)
            let updated = try await GitHubAPI.shared.transferRepository(
                repo: repo,
                newOwner: trimmedOwner)
            // GitHub 没有查待接受转移的接口，记在本机供「转移状态」核查
            PendingTransferStore().record(
                oldFullName: repo.fullName, repoName: repo.name,
                newOwner: trimmedOwner)
            onTransferred(updated.fullName)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 删除仓库：手输完整 owner/repo + 二次确认。
/// 如实说明：删仓接口还要求 token 有 delete_repo 权限，
/// 本 App 登录权限是 repo+workflow，没有 delete_repo 时会被 GitHub 拒绝。
struct DeleteRepositoryView: View {
    let repo: Repository
    let onDeleted: () -> Void

    @Environment(\.dismiss) var dismiss
    @State private var typed = ""
    @State private var confirm = false
    @State private var busy = false
    @State private var errorMessage: String?

    private var matched: Bool {
        DangerZoneLogic.isDeleteConfirmed(input: typed, fullName: repo.fullName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(String(format: NSLocalizedString(
                        "删除 %@ 后，代码、Issue、PR、Release 全部消失，不能恢复。", comment: ""),
                        repo.fullName),
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.red)
                }
                Section("输入仓库全名确认") {
                    Text(repo.fullName)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                    TextField("owner/repo", text: $typed)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    if !typed.isEmpty && !matched {
                        Text("和仓库全名不一致，删除按钮不会启用")
                            .font(.caption).foregroundStyle(Theme.red)
                    }
                }
                Section("权限说明") {
                    Text("GitHub 删仓接口要求授权里有 delete_repo 权限。本 App 登录时申请的是 repo 和 workflow，没有 delete_repo，被拒绝时这里会显示 GitHub 的原因；那种情况请到 GitHub 网页仓库设置里删。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.red) }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("删除仓库")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        confirm = true
                    } label: {
                        if busy { ProgressView() } else { Text("删除").bold() }
                    }
                    .foregroundStyle(Theme.red)
                    .disabled(!matched || busy)
                }
            }
            .confirmationDialog(
                String(format: NSLocalizedString("真的删除 %@？", comment: ""), repo.fullName),
                isPresented: $confirm, titleVisibility: .visible) {
                Button("永久删除", role: .destructive) {
                    Task { await delete() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("这一步不能撤销。")
            }
        }
    }

    private func delete() async {
        guard matched, !busy else { return }
        busy = true
        defer { busy = false }
        errorMessage = nil
        do {
            try await GitHubAPI.shared.deleteRepository(repo: repo)
            onDeleted()
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 可见性变更确认页：影响逐条列清；改公开要求手输仓库全名，
/// 改私有也要看完影响再点确认。失败时留在页内（错误在设置页显示）。
struct RepoChangeConfirmView: View {
    let kind: RepoChangeKind
    let repo: Repository
    let onConfirm: () async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var busy = false

    private var matched: Bool {
        !kind.requiresTypedConfirmation
            || DangerZoneLogic.isDeleteConfirmed(input: typed,
                                                 fullName: repo.fullName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(repo.fullName,
                          systemImage: kind == .makePublic
                              ? "globe" : "lock.fill")
                        .font(.headline)
                }
                Section("会发生什么") {
                    ForEach(kind.impacts, id: \.self) { impact in
                        Label(impact, systemImage: "exclamationmark.circle")
                            .font(.subheadline)
                    }
                }
                if kind.requiresTypedConfirmation {
                    Section("输入仓库全名确认") {
                        Text(repo.fullName)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(Theme.textSecondary)
                        TextField("owner/repo", text: $typed)
                            .autocapitalization(.none)
                            .autocorrectionDisabled()
                        if !typed.isEmpty && !matched {
                            Text("和仓库全名不一致，确认按钮不会启用")
                                .font(.caption).foregroundStyle(Theme.red)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task {
                            busy = true
                            let ok = await onConfirm()
                            busy = false
                            if ok { dismiss() }
                        }
                    } label: {
                        if busy { ProgressView() }
                        else { Text(kind.actionTitle).bold() }
                    }
                    .foregroundStyle(kind == .makePrivate
                                     ? Theme.red : Theme.accent)
                    .disabled(!matched || busy)
                }
            }
        }
    }
}

/// 批量改标签颜色：选预设色或填 hex，确认后逐个更新（名字和说明不变）。
struct BatchLabelColorView: View {
    let count: Int
    let onApply: (String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var colorHex = "1d76db"
    @State private var busy = false

    private let presets = ["d73a4a", "0e8a16", "1d76db", "fbca04",
                           "5319e7", "e99695", "f9d0c4", "c2e0c6"]
    private var normalized: String? {
        InputValidation.normalizedHexColor(colorHex)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(String(format: NSLocalizedString(
                        "把选中的 %lld 个标签都改成这个颜色，名字和说明不变。",
                        comment: ""), count))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    HStack {
                        Text("颜色 #")
                        TextField("1d76db", text: $colorHex)
                            .autocapitalization(.none)
                    }
                    HStack(spacing: 10) {
                        ForEach(presets, id: \.self) { hex in
                            Circle()
                                .fill(color(from: hex))
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(
                                    colorHex.lowercased() == hex
                                        ? Theme.textPrimary : .clear,
                                    lineWidth: 2))
                                .onTapGesture { colorHex = hex }
                        }
                    }
                    if normalized == nil {
                        Text("颜色要 6 位十六进制，如 0e8a16")
                            .font(.caption).foregroundStyle(Theme.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("批量改色")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "处理中…" : "应用") {
                        guard let hex = normalized else { return }
                        Task {
                            busy = true
                            await onApply(hex)
                            busy = false
                            dismiss()
                        }
                    }
                    .disabled(normalized == nil || busy)
                }
            }
        }
    }

    private func color(from hex: String) -> Color {
        guard let v = UInt64(hex, radix: 16) else { return Theme.accent }
        return Color(red: Double((v >> 16) & 0xFF) / 255,
                     green: Double((v >> 8) & 0xFF) / 255,
                     blue: Double(v & 0xFF) / 255)
    }
}
