import SwiftUI

struct GistsView: View {
    @State private var gists: [Gist] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var showEditor = false
    @State private var editing: Gist?
    @State private var toDelete: Gist?

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if gists.isEmpty {
                EmptyStateView(icon: "doc.text",
                               title: "还没有 Gist",
                               message: "点右上角加号，建第一个代码片段。")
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
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task { await load() }
    }

    private func load() async {
        do { gists = try await GitHubAPI.shared.gists(); errorMessage = nil }
        catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        loading = false
    }

    private func delete(_ gist: Gist) async {
        do { try await GitHubAPI.shared.deleteGist(id: gist.id); await load() }
        catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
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
                    ForEach(gist.sortedFiles) { file in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(file.filename, systemImage: "doc.text")
                                .font(.subheadline.weight(.semibold))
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
                EmptyStateView(icon: "exclamationmark.triangle",
                               title: "加载失败", message: LocalizedStringKey(errorMessage))
            } else {
                ProgressView().padding(.top, 60)
            }
        }
        .appBackground()
        .navigationTitle(gist?.title ?? "Gist")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { gist = try await GitHubAPI.shared.gist(id: gistID) }
            catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
    }
}

struct GistEditorView: View {
    let existing: Gist?
    let onSaved: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var description = ""
    @State private var isPublic = false
    @State private var files: [(name: String, content: String)] = [("", "")]
    @State private var removedNames: [String] = []
    @State private var loaded = false
    @State private var saving = false
    @State private var errorMessage: String?

    private var valid: Bool {
        !files.isEmpty && files.allSatisfy {
            InputValidation.isValidGistFilename($0.name) && !$0.content.isEmpty
        } && Set(files.map(\.name)).count == files.count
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
                                if let existing,
                                   existing.files[files[i].name] != nil {
                                    removedNames.append(files[i].name)
                                }
                                files.remove(at: i)
                            }
                        }
                    }
                }
                Section {
                    Button("加一个文件") { files.append(("", "")) }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.red) }
                }
            }
            .navigationTitle(existing == nil ? "新建 Gist" : "编辑 Gist")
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
            .task { await loadExisting() }
        }
    }

    private func loadExisting() async {
        guard let existing, !loaded else { return }
        loaded = true
        description = existing.description ?? ""
        isPublic = existing.isPublic
        do {
            let full = try await GitHubAPI.shared.gist(id: existing.id)
            files = full.sortedFiles.map { ($0.filename, $0.content ?? "") }
            if files.isEmpty { files = [("", "")] }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            if let existing {
                var payload: [(name: String, newName: String?, content: String?)] =
                    files.map { ($0.name, nil, $0.content) }
                payload += removedNames.map { ($0, nil, nil) }
                _ = try await GitHubAPI.shared.updateGist(
                    id: existing.id, description: description, files: payload)
            } else {
                _ = try await GitHubAPI.shared.createGist(
                    description: description, isPublic: isPublic, files: files)
            }
            await onSaved()
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
