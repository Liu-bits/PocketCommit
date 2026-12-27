import SwiftUI

/// 仓库设置：基本信息 / 标签 / 里程碑 / 洞察 四页签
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
            }
            .pickerStyle(.segmented)
            .padding(16)
            switch tab {
            case 0: RepoBasicSettingsView(repo: repo)
            case 1: LabelsView(repo: repo)
            case 2: MilestonesView(repo: repo)
            default: RepoInsightsView(repo: repo)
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
    @State private var confirmVisibility = false
    @State private var notice: String?
    @State private var errorMessage: String?

    init(repo: Repository) {
        self.repo = repo
        _isPrivate = State(initialValue: repo.isPrivate)
        _archived = State(initialValue: repo.archived ?? false)
    }

    private var topics: [String] {
        topicsText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }
    private var topicsValid: Bool { topics.allSatisfy(InputValidation.isValidTopic) && topics.count <= 20 }

    var body: some View {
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
                    .disabled(saving || !topicsValid)
            }
            Section("可见性") {
                HStack {
                    Text("当前")
                    Spacer()
                    StatusBadge(text: isPrivate ? "私有" : "公开",
                                color: isPrivate ? Theme.orange : Theme.green)
                }
                Button(isPrivate ? "改为公开仓库" : "改为私有仓库",
                       role: isPrivate ? nil : .destructive) {
                    confirmVisibility = true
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
                Text("归档后仓库只读，不能再推送和开 Issue。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Button(archived ? "取消归档" : "归档仓库",
                       role: archived ? nil : .destructive) {
                    Task { await toggleArchive() }
                }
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
        .confirmationDialog(isPrivate ? "把仓库改为公开？" : "把仓库改为私有？",
                            isPresented: $confirmVisibility, titleVisibility: .visible) {
            Button(isPrivate ? "改为公开" : "改为私有",
                   role: isPrivate ? nil : .destructive) {
                Task { await toggleVisibility() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(isPrivate
                 ? "公开后任何人都能看到全部代码和历史。"
                 : "改私有后，星标和关注会清零，别人将看不到这个仓库。")
        }
        .task { await load() }
    }

    private func load() async {
        guard !loaded else { return }
        loaded = true
        description = repo.description ?? ""
        homepage = repo.homepage ?? ""
        topicsText = (repo.topics ?? []).joined(separator: ", ")
        if let fetched = try? await GitHubAPI.shared.repositoryTopics(repo: repo) {
            topicsText = fetched.joined(separator: ", ")
        }
    }

    private func saveBasic() async {
        saving = true; defer { saving = false }
        do {
            _ = try await GitHubAPI.shared.updateRepository(
                repo: repo, description: description, homepage: homepage,
                isPrivate: nil, archived: nil)
            _ = try await GitHubAPI.shared.setRepositoryTopics(repo: repo, topics: topics)
            notice = NSLocalizedString("已保存", comment: ""); errorMessage = nil
        } catch { fail(error) }
    }

    private func toggleVisibility() async {
        saving = true; defer { saving = false }
        do {
            let updated = try await GitHubAPI.shared.updateRepository(
                repo: repo, description: nil, homepage: nil,
                isPrivate: !isPrivate, archived: nil)
            isPrivate = updated.isPrivate
            notice = NSLocalizedString("可见性已更新", comment: ""); errorMessage = nil
        } catch { fail(error) }
    }

    private func toggleArchive() async {
        saving = true; defer { saving = false }
        do {
            let updated = try await GitHubAPI.shared.updateRepository(
                repo: repo, description: nil, homepage: nil,
                isPrivate: nil, archived: !archived)
            archived = updated.archived ?? !archived
            notice = NSLocalizedString("归档状态已更新", comment: ""); errorMessage = nil
        } catch { fail(error) }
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

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if labels.isEmpty {
                EmptyStateView(icon: "tag", title: "还没有标签",
                               message: "点右上角加号新建标签。")
            } else {
                List {
                    ForEach(labels) { label in
                        HStack(spacing: 10) {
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
                        .onTapGesture { editing = label }
                        .swipeActions {
                            Button(role: .destructive) { toDelete = label } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .toolbar {
            Button { showNew = true } label: { Image(systemName: "plus") }
        }
        .sheet(isPresented: $showNew) {
            LabelEditorView(repo: repo, existing: nil) { await load() }
        }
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
        do { labels = try await GitHubAPI.shared.labels(repo: repo); errorMessage = nil }
        catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        loading = false
    }

    private func delete(_ label: IssueLabel) async {
        do { try await GitHubAPI.shared.deleteLabel(repo: repo, name: label.name); await load() }
        catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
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
        guard let color = InputValidation.normalizedHexColor(colorHex) else { return }
        saving = true; defer { saving = false }
        do {
            if let existing {
                _ = try await GitHubAPI.shared.updateLabel(
                    repo: repo, currentName: existing.name, newName: name,
                    color: color, description: labelDescription)
            } else {
                _ = try await GitHubAPI.shared.createLabel(
                    repo: repo, name: name, color: color,
                    description: labelDescription)
            }
            await onSaved(); dismiss()
        } catch {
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

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if milestones.isEmpty {
                EmptyStateView(icon: "flag", title: "还没有里程碑",
                               message: "点右上角加号新建里程碑。")
            } else {
                List {
                    ForEach(milestones) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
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
                        .swipeActions {
                            Button {
                                Task { await toggle(m) }
                            } label: {
                                Label(m.isOpen ? "关闭" : "重开",
                                      systemImage: m.isOpen ? "flag.slash" : "flag")
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .toolbar {
            Button { showNew = true } label: { Image(systemName: "plus") }
        }
        .sheet(isPresented: $showNew) {
            MilestoneEditorView(repo: repo) { await load() }
        }
        .alert("出错了", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task { await load() }
    }

    private func load() async {
        do { milestones = try await GitHubAPI.shared.milestones(repo: repo); errorMessage = nil }
        catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        loading = false
    }

    private func toggle(_ m: Milestone) async {
        do {
            _ = try await GitHubAPI.shared.setMilestoneState(
                repo: repo, number: m.number, state: m.isOpen ? "closed" : "open")
            await load()
        } catch {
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
        saving = true; defer { saving = false }
        do {
            _ = try await GitHubAPI.shared.createMilestone(
                repo: repo, title: title, description: milestoneDescription)
            await onSaved(); dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
