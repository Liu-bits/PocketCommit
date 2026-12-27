import SwiftUI

struct RepoDetailView: View {
    let repo: Repository
    @EnvironmentObject var drafts: DraftStore
    @State private var branch: String
    @State private var branches: [Branch] = []
    @State private var tab = 0

    @State private var isStarred: Bool?
    @State private var starring = false
    @State private var showNewBranch = false
    @State private var newBranchName = ""
    @State private var branchToDelete: Branch?
    @State private var showCodeSearch = false
    @State private var showSettings = false
    @State private var notice: String?
    @State private var errorMessage: String?

    init(repo: Repository) {
        self.repo = repo
        _branch = State(initialValue: repo.defaultBranch)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("页签", selection: $tab) {
                Text("文件").tag(0)
                Text("提交").tag(1)
                Text("Issues").tag(2)
                Text("Actions").tag(3)
                Text("Release").tag(4)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if let notice {
                Text(notice)
                    .font(.subheadline)
                    .foregroundStyle(Theme.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(Theme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            switch tab {
            case 0:
                FileBrowserView(repo: repo, branch: branch)
            case 1:
                CommitsView(repo: repo, branch: branch)
            case 2:
                IssuesView(repo: repo)
            case 3:
                ActionsView(repo: repo, branch: branch)
            default:
                ReleasesView(repo: repo)
            }
        }
        .appBackground()
        .navigationTitle(repo.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                Button {
                    showCodeSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                Button {
                    Task { await toggleStar() }
                } label: {
                    if starring {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: isStarred == true ? "star.fill" : "star")
                            .foregroundStyle(isStarred == true ? .yellow : Theme.textPrimary)
                    }
                }
                .disabled(starring || isStarred == nil)
                branchMenu
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { RepoSettingsView(repo: repo) }
        }
        .sheet(isPresented: $showCodeSearch) {
            CodeSearchView(repo: repo, branch: branch)
        }
        .alert("新建分支", isPresented: $showNewBranch) {
            TextField("新分支名", text: $newBranchName)
                .autocapitalization(.none)
            Button("取消", role: .cancel) { newBranchName = "" }
            Button("创建") {
                Task { await createBranch() }
            }
            .disabled(!InputValidation.isValidBranchName(newBranchName))
        } message: {
            Text(String(format: NSLocalizedString("从当前分支 %@ 创建", comment: ""), branch))
        }
        .confirmationDialog(
            branchToDelete.map {
                String(format: NSLocalizedString("删除分支 %@？", comment: ""), $0.name)
            } ?? "",
            isPresented: Binding(get: { branchToDelete != nil },
                                 set: { if !$0 { branchToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除分支", role: .destructive) {
                if let target = branchToDelete {
                    Task { await deleteBranch(target) }
                }
                branchToDelete = nil
            }
            Button("取消", role: .cancel) { branchToDelete = nil }
        } message: {
            Text("分支删掉后，上面独有的提交可能找不回来。")
        }
        .task {
            await loadBranches()
            isStarred = (try? await GitHubAPI.shared.isStarred(repo: repo)) ?? false
        }
    }

    private var branchMenu: some View {
        Menu {
            ForEach(branches) { b in
                Button {
                    branch = b.name
                } label: {
                    if b.name == branch {
                        Label(b.name, systemImage: "checkmark")
                    } else {
                        Text(b.name)
                    }
                }
            }
            Divider()
            Button {
                newBranchName = ""
                showNewBranch = true
            } label: {
                Label("新建分支", systemImage: "plus")
            }
            Menu {
                ForEach(branches.filter {
                    $0.name != branch && $0.name != repo.defaultBranch
                }) { b in
                    Button(role: .destructive) {
                        branchToDelete = b
                    } label: {
                        Label(b.name, systemImage: "trash")
                    }
                }
            } label: {
                Label("删除分支", systemImage: "trash")
            }
        } label: {
            Label(branch, systemImage: "arrow.triangle.branch")
                .font(.subheadline)
        }
    }

    private func loadBranches() async {
        branches = (try? await GitHubAPI.shared.branches(repo: repo)) ?? []
        if !branches.contains(where: { $0.name == branch }),
           let first = branches.first {
            branch = first.name
        }
    }

    private func toggleStar() async {
        guard !starring, let current = isStarred else { return }
        starring = true
        defer { starring = false }
        do {
            if current {
                try await GitHubAPI.shared.unstar(repo: repo)
                isStarred = false
                notice = String(format: NSLocalizedString("已取消星标 %@", comment: ""),
                                repo.fullName)
            } else {
                try await GitHubAPI.shared.star(repo: repo)
                isStarred = true
                notice = String(format: NSLocalizedString("已星标 %@", comment: ""),
                                repo.fullName)
            }
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func createBranch() async {
        let name = newBranchName.trimmingCharacters(in: .whitespaces)
        newBranchName = ""
        guard InputValidation.isValidBranchName(name) else {
            errorMessage = NSLocalizedString(
                "分支名不合法：不能含空格和 ~ ^ : ? * [ \\，不能以 / 或 . 开头结尾",
                comment: "")
            return
        }
        if branches.contains(where: { $0.name == name }) {
            errorMessage = String(format: NSLocalizedString("分支 %@ 已存在", comment: ""), name)
            return
        }
        do {
            try await GitHubAPI.shared.createBranch(repo: repo, name: name, from: branch)
            await loadBranches()
            branch = name
            notice = String(format: NSLocalizedString("已创建并切换到分支 %@", comment: ""), name)
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteBranch(_ target: Branch) async {
        do {
            try await GitHubAPI.shared.deleteBranch(repo: repo, name: target.name)
            await loadBranches()
            notice = String(format: NSLocalizedString("已删除分支 %@", comment: ""), target.name)
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
