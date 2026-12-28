import SwiftUI

struct GistsView: View {
    @State private var gists: [Gist] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var showEditor = false
    @State private var editing: Gist?
    @State private var toDelete: Gist?
    @State private var deletingID: String?

    var body: some View {
        Group {
            if loading && gists.isEmpty {
                SkeletonListView()
            } else if gists.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    loading = true
                    Task { await load() }
                }
            } else if gists.isEmpty {
                EmptyStateView(icon: "doc.text",
                               title: "还没有 Gist",
                               message: "点右上角加号，建第一个代码片段。",
                               actionTitle: "新建 Gist") {
                    showEditor = true
                }
            } else {
                List {
                    ForEach(gists) { gist in
                        NavigationLink { GistDetailView(gistID: gist.id) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(gist.title).font(.headline).lineLimit(1)
                                    StatusBadge(text: gist.isPublic ? "公开" : "私密",
                                                color: gist.isPublic ? Theme.green : Theme.orange)
                                }
                                Text(gist.sortedFiles.map(\.filename).joined(separator: "、"))
                                    .font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                                Text(gist.updatedAt, style: .relative)
                                    .font(.caption2).foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { toDelete = gist } label: {
                                Label("删除", systemImage: "trash")
                            }
                            .disabled(deletingID == gist.id)
                            Button { editing = gist } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .appBackground()
        .navigationTitle("Gist")
        .toolbar {
            Button { showEditor = true } label: { Image(systemName: "plus") }
                .iconButtonAccessibility("新建 Gist")
        }
        .sheet(isPresented: $showEditor) {
            GistEditorView(existing: nil) { await load() }
        }
        .sheet(item: $editing) { gist in
            GistEditorView(existing: gist) { await load() }
        }
        .confirmationDialog("删除这个 Gist？", isPresented: Binding(
            get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let gist = toDelete { Task { await delete(gist) } }
                toDelete = nil
            }
            Button("取消", role: .cancel) { toDelete = nil }
        } message: { Text("删掉后找不回来。") }
        .alert("出错了", isPresented: Binding(
            get: { errorMessage != nil && !gists.isEmpty },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task { await load() }
    }

    private func load() async {
        do { gists = try await GitHubAPI.shared.gists(); errorMessage = nil }
        catch { if !error.isCancellationError { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
        loading = false
    }

    private func delete(_ gist: Gist) async {
        guard deletingID == nil else { return }
        deletingID = gist.id
        defer { deletingID = nil }
        do { try await GitHubAPI.shared.deleteGist(id: gist.id); await load() }
        catch { if !error.isCancellationError { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
    }
}

struct GistDetailView: View {
    let gistID: String
    @State private var gist: Gist?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if let gist {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        StatusBadge(text: gist.isPublic ? "公开" : "私密",
                                    color: gist.isPublic ? Theme.green : Theme.orange)
                        Text(gist.updatedAt, style: .relative)
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    if let description = gist.description, !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    ForEach(gist.sortedFiles) { file in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(file.filename, systemImage: "doc.text")
                                .font(.subheadline.weight(.semibold))
                            if file.truncated == true {
                                Text("文件太大了，这里只显示了开头一部分")
                                    .font(.caption)
                                    .foregroundStyle(Theme.orange)
                            }
                            ScrollView(.horizontal) {
                                Text(file.content ?? NSLocalizedString("（无内容）", comment: ""))
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(14).cardStyle()
                    }
                }
                .padding(16)
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else {
                ProgressView().padding(.top, 60)
            }
        }
        .appBackground()
        .navigationTitle(gist?.title ?? "Gist")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            gist = try await GitHubAPI.shared.gist(id: gistID)
            errorMessage = nil
        } catch {
            if !error.isCancellationError {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

struct GistEditorView: View {
    let existing: Gist?
    let onSaved: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var description = ""
    @State private var isPublic = false
    struct FileDraft: Identifiable {
        let id = UUID()
        var name: String
        var content: String
        /// 编辑已有 Gist 时的原文件名；改名要靠它告诉 GitHub 旧名
        var originalName: String? = nil
    }
    @State private var files: [FileDraft] = [FileDraft(name: "", content: "")]
    @State private var removedNames: [String] = []
    @State private var loaded = false
    @State private var saving = false
    @State private var errorMessage: String?

    private var valid: Bool {
        let names = files.map { $0.name.trimmingCharacters(in: .whitespaces) }
        return !files.isEmpty
            && (existing == nil || loaded)
            && files.allSatisfy {
                InputValidation.isValidGistFilename($0.name) && !$0.content.isEmpty
            }
            && Set(names).count == files.count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("说明") {
                    TextField("这个 Gist 是干什么的", text: $description)
                    if existing == nil {
                        Toggle("公开", isOn: $isPublic)
                    } else {
                        Text("公开/私密建好后不能改").font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                ForEach(files.indices, id: \.self) { i in
                    Section {
                        TextField("文件名，如 notes.md", text: $files[i].name)
                            .autocapitalization(.none)
                        TextEditor(text: $files[i].content)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 140)
                        if files.count > 1 {
                            Button("移除这个文件", role: .destructive) {
                                if let original = files[i].originalName {
                                    removedNames.append(original)
                                }
                                files.remove(at: i)
                            }
                        }
                    }
                }
                Section {
                    Button("加一个文件") { files.append(FileDraft(name: "", content: "")) }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.red) }
                }
            }
            .navigationTitle(existing == nil ? "新建 Gist" : "编辑 Gist")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .overlay {
                if existing != nil && !loaded && errorMessage == nil {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") { Task { await save() } }
                        .disabled(!valid || saving)
                }
            }
            .task { await loadExisting() }
        }
    }

    private func loadExisting() async {
        guard let existing, !loaded else { return }
        description = existing.description ?? ""
        isPublic = existing.isPublic
        do {
            let full = try await GitHubAPI.shared.gist(id: existing.id)
            files = full.sortedFiles.map {
                FileDraft(name: $0.filename, content: $0.content ?? "",
                          originalName: $0.filename)
            }
            if files.isEmpty { files = [FileDraft(name: "", content: "")] }
            loaded = true
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func save() async {
        guard valid, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            if let existing {
                var payload: [(name: String, newName: String?, content: String?)] =
                    files.map { file in
                        let name = file.name.trimmingCharacters(in: .whitespaces)
                        // 改名：以原名定位、newName 给新名；不然旧文件会留着变复制
                        return (file.originalName ?? name,
                                file.originalName == name ? nil : name,
                                file.content)
                    }
                payload += removedNames.map { ($0, nil, nil) }
                _ = try await GitHubAPI.shared.updateGist(
                    id: existing.id, description: description, files: payload)
            } else {
                _ = try await GitHubAPI.shared.createGist(
                    description: description, isPublic: isPublic,
                    files: files.map {
                        ($0.name.trimmingCharacters(in: .whitespaces), $0.content)
                    })
            }
            await onSaved()
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
