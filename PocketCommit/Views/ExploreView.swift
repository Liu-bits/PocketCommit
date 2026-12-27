import SwiftUI

/// 发现：全局搜索 GitHub 任意仓库并打开；新建仓库。
struct ExploreView: View {
    @State private var query = ""
    @State private var results: [Repository] = []
    @State private var searching = false
    @State private var searched = false
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var showCreate = false
    @State private var createdRepo: Repository?

    var body: some View {
        Group {
            if searching && results.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在搜索 GitHub…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                EmptyStateView(icon: "safari",
                               title: searched ? "没搜到仓库" : "搜 GitHub 上的任意仓库",
                               message: LocalizedStringKey(errorMessage
                                   ?? (searched
                                       ? NSLocalizedString("换个关键词试试，也可以用 owner/repo 精确找。", comment: "")
                                       : NSLocalizedString("输入关键词按回车搜索，点开就能浏览、编辑、看 Actions。", comment: ""))))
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
                    ForEach(results) { repo in
                        NavigationLink {
                            RepoDetailView(repo: repo)
                        } label: {
                            RepoRow(repo: repo)
                        }
                        .contextMenu {
                            Button {
                                Task { await star(repo) }
                            } label: {
                                Label("星标", systemImage: "star")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("发现")
        .searchable(text: $query, prompt: "搜索 GitHub 仓库")
        .onSubmit(of: .search) {
            Task { await search() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreate = true
                } label: {
                    Label("新建仓库", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showCreate) {
            CreateRepositoryView { repo in
                createdRepo = repo
                notice = String(format: NSLocalizedString("已创建仓库 %@", comment: ""),
                                repo.fullName)
            }
        }
        .navigationDestination(item: $createdRepo) { repo in
            RepoDetailView(repo: repo)
        }
    }

    private func search() async {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !searching else { return }
        searching = true
        defer { searching = false }
        do {
            results = try await GitHubAPI.shared.searchRepositories(query: trimmed)
            searched = true
            errorMessage = nil
        } catch {
            searched = true
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func star(_ repo: Repository) async {
        do {
            try await GitHubAPI.shared.star(repo: repo)
            notice = String(format: NSLocalizedString("已星标 %@", comment: ""),
                            repo.fullName)
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 新建仓库表单。
struct CreateRepositoryView: View {
    let onCreated: (Repository) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var repoDescription = ""
    @State private var isPrivate = false
    @State private var autoInit = true
    @State private var creating = false
    @State private var errorMessage: String?

    private var nameValid: Bool { InputValidation.isValidRepositoryName(name) }

    var body: some View {
        NavigationStack {
            Form {
                Section("仓库") {
                    TextField("仓库名（字母、数字、- _ .）", text: $name)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    if !name.isEmpty && !nameValid {
                        Text("仓库名只能用字母、数字和 - _ .，不能以 . 开头")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    }
                    TextField("描述（可选）", text: $repoDescription)
                }
                Section("可见性") {
                    Picker("可见性", selection: $isPrivate) {
                        Text("公开").tag(false)
                        Text("私有").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Toggle("自动创建 README", isOn: $autoInit)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("新建仓库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await create() }
                    } label: {
                        if creating { ProgressView() } else { Text("创建").bold() }
                    }
                    .disabled(creating || !nameValid)
                }
            }
        }
    }

    private func create() async {
        guard nameValid, !creating else { return }
        creating = true
        errorMessage = nil
        defer { creating = false }
        do {
            let repo = try await GitHubAPI.shared.createRepository(
                name: name.trimmingCharacters(in: .whitespaces),
                description: repoDescription.trimmingCharacters(in: .whitespaces),
                isPrivate: isPrivate,
                autoInit: autoInit)
            onCreated(repo)
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
