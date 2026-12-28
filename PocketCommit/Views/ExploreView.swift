import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// 发现：全局搜索 GitHub 仓库 / 用户 / Issue·PR / 代码（跨仓库）；新建仓库。
struct ExploreView: View {
    @State private var scope: GlobalSearchScope = .repositories
    @State private var query = ""
    @State private var repos: [Repository] = []
    @State private var users: [GitHubUser] = []
    @State private var issues: [GlobalIssueSearchItem] = []
    @State private var codeItems: [CodeSearchItem] = []
    @State private var searching = false
    @State private var searched = false
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var showCreate = false
    @State private var createdRepo: Repository?
    @State private var openingIssueID: Int?
    @State private var openedIssue: OpenedIssue?
    @State private var openedCode: OpenedCodeFile?
    @State private var openingCodeID: String?
    @State private var starringID: Int?
    @ObservedObject private var savedSearches = SavedSearchStore.shared
    @State private var showExport = false
    @State private var exportData: Data?
    @State private var exportFilename = "search.md"
    @State private var exportType: UTType = .plainText
    @State private var shareItem: ShareFileItem?
    @State private var exportMessage: String?

    struct ShareFileItem: Identifiable {
        let url: URL
        var id: String { url.path }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSavedSearch: Bool {
        SavedSearchLogic.contains(scope: scope, query: trimmedQuery,
                                  in: savedSearches.items)
    }

    private var exportItems: [SearchExportItem] {
        switch scope {
        case .repositories: return SearchExportLogic.items(repos: repos)
        case .users: return SearchExportLogic.items(users: users)
        case .issues: return SearchExportLogic.items(issues: issues)
        case .code: return SearchExportLogic.items(code: codeItems)
        }
    }

    private var scopeTitle: String {
        switch scope {
        case .repositories: return NSLocalizedString("仓库", comment: "")
        case .users: return NSLocalizedString("用户", comment: "")
        case .issues: return "Issue/PR"
        case .code: return NSLocalizedString("代码", comment: "")
        }
    }

    /// 全局搜索点开 Issue/PR：先拉仓库（PR 还要拉 PR 对象）再进详情。
    struct OpenedIssue: Identifiable, Hashable {
        let repo: Repository
        let issue: GlobalIssueSearchItem
        let pullRequest: PullRequest?
        var id: Int { issue.id }
    }

    struct OpenedCodeFile: Identifiable, Hashable {
        let repo: Repository
        let branch: String
        let path: String
        let headSHA: String
        var id: String { repo.fullName + "/" + path }
    }

    private var resultCount: Int {
        switch scope {
        case .repositories: return repos.count
        case .users: return users.count
        case .issues: return issues.count
        case .code: return codeItems.count
        }
    }

    private var emptyTitle: LocalizedStringKey {
        if searched { return "没搜到" }
        switch scope {
        case .repositories: return "搜 GitHub 上的任意仓库"
        case .users: return "搜 GitHub 用户和组织"
        case .issues: return "搜所有仓库的 Issue 和 PR"
        case .code: return "跨仓库搜代码"
        }
    }

    private var emptyMessage: LocalizedStringKey {
        if searched { return "换个关键词试试，也可以用 GitHub 搜索语法，如 language:swift、is:open。" }
        switch scope {
        case .repositories: return "输入关键词按回车搜索，点开就能浏览、编辑、看 Actions。"
        case .users: return "输入用户名按回车搜索，点开看主页和仓库。"
        case .issues: return "支持 GitHub 搜索语法，如 is:pr is:open author:名字。"
        case .code: return "只搜各仓库默认分支，点开直接看文件。"
        }
    }

    private var searchPrompt: LocalizedStringKey {
        switch scope {
        case .repositories: return "搜索 GitHub 仓库"
        case .users: return "搜索用户"
        case .issues: return "搜索 Issue / PR"
        case .code: return "搜索代码"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("搜索范围", selection: $scope) {
                Text("仓库").tag(GlobalSearchScope.repositories)
                Text("用户").tag(GlobalSearchScope.users)
                Text("Issue/PR").tag(GlobalSearchScope.issues)
                Text("代码").tag(GlobalSearchScope.code)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .onChange(of: scope) { _, _ in
                // 切范围后旧结果不代表当前关键词，回到未搜索空状态
                searched = false
                errorMessage = nil
                repos = []; users = []; issues = []; codeItems = []
            }
            .onChange(of: query) { _, _ in
                if searched { searched = false }
            }

            content
        }
        .appBackground()
        .navigationTitle("发现")
        .searchable(text: $query, prompt: searchPrompt)
        .onSubmit(of: .search) {
            Task { await search() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    TopicsExploreView()
                } label: {
                    Label("话题探索", systemImage: "tag")
                }
                .iconButtonAccessibility("话题探索")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    TrendingView()
                } label: {
                    Label("趋势仓库", systemImage: "flame")
                }
                .iconButtonAccessibility("趋势仓库")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    LanguagesExploreView()
                } label: {
                    Label("语言探索", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .iconButtonAccessibility("语言探索")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    SavedSearchesView { saved in
                        scope = saved.scope
                        query = saved.query
                        Task { await search() }
                    }
                } label: {
                    Label("收藏的搜索", systemImage: "bookmark")
                }
                .iconButtonAccessibility("收藏的搜索")
            }
            if !trimmedQuery.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        savedSearches.toggle(scope: scope, query: trimmedQuery)
                        notice = NSLocalizedString(
                            isSavedSearch ? "已收藏这次搜索" : "已取消收藏这次搜索",
                            comment: "")
                    } label: {
                        Label(isSavedSearch ? "取消收藏搜索" : "收藏这次搜索",
                              systemImage: isSavedSearch
                                  ? "bookmark.fill" : "bookmark")
                    }
                    .iconButtonAccessibility(
                        isSavedSearch ? "取消收藏搜索" : "收藏这次搜索")
                }
            }
            if searched && resultCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            UIPasteboard.general.string = markdownExport
                            notice = NSLocalizedString("已复制 Markdown 结果",
                                                       comment: "")
                        } label: {
                            Label("复制 Markdown", systemImage: "doc.on.doc")
                        }
                        Button { startExport(json: false) } label: {
                            Label("保存 Markdown 文件",
                                  systemImage: "square.and.arrow.down")
                        }
                        Button { startExport(json: true) } label: {
                            Label("保存 JSON 文件",
                                  systemImage: "square.and.arrow.down")
                        }
                        Button { startShare() } label: {
                            Label("分享 Markdown 文件",
                                  systemImage: "square.and.arrow.up")
                        }
                    } label: {
                        Label("导出结果", systemImage: "square.and.arrow.up.on.square")
                    }
                    .iconButtonAccessibility("导出结果")
                }
            }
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
        .navigationDestination(item: $openedIssue) { opened in
            if let pr = opened.pullRequest {
                PullRequestDetailView(repo: opened.repo, pullRequest: pr)
            } else {
                IssueDetailView(repo: opened.repo, issue: opened.issue.asIssue)
            }
        }
        .navigationDestination(item: $openedCode) { opened in
            FileView(repo: opened.repo, branch: opened.branch,
                     path: opened.path, headSHA: opened.headSHA)
        }
        .fileExporter(isPresented: $showExport,
                      document: RawFileDocument(data: exportData ?? Data()),
                      contentType: exportType,
                      defaultFilename: exportFilename) { result in
            if case .failure(let error) = result {
                exportMessage = error.localizedDescription
            }
        }
        .sheet(item: $shareItem) { item in
            DraftShareSheet(url: item.url)
        }
        .alert("导出结果", isPresented: Binding(
            get: { exportMessage != nil },
            set: { if !$0 { exportMessage = nil } })) {
            Button("好", role: .cancel) { exportMessage = nil }
        } message: {
            Text(exportMessage ?? "")
        }
    }

    private var markdownExport: String {
        SearchExportLogic.markdown(scopeTitle: scopeTitle,
                                   query: trimmedQuery, items: exportItems)
    }

    private func startExport(json: Bool) {
        if json {
            guard let data = SearchExportLogic.json(
                scope: scope, query: trimmedQuery, items: exportItems) else {
                exportMessage = NSLocalizedString("导出失败，请重试", comment: "")
                return
            }
            exportData = data
            exportType = .json
            exportFilename = SearchExportLogic.fileName(
                scope: scope, query: trimmedQuery, fileExtension: "json")
        } else {
            exportData = Data(markdownExport.utf8)
            exportType = .plainText
            exportFilename = SearchExportLogic.fileName(
                scope: scope, query: trimmedQuery, fileExtension: "md")
        }
        showExport = true
    }

    private func startShare() {
        let name = SearchExportLogic.fileName(
            scope: scope, query: trimmedQuery, fileExtension: "md")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name)
        do {
            try Data(markdownExport.utf8).write(to: url, options: .atomic)
            shareItem = ShareFileItem(url: url)
        } catch {
            exportMessage = error.localizedDescription
        }
    }

    @ViewBuilder
    private var content: some View {
        if searching && resultCount == 0 {
            SkeletonListView()
        } else if resultCount == 0, searched, let errorMessage {
            ErrorRetryView(message: errorMessage) {
                Task { await search() }
            }
        } else if resultCount == 0 {
            EmptyStateView(icon: "safari", title: emptyTitle, message: emptyMessage)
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
                switch scope {
                case .repositories:
                    ForEach(repos) { repo in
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
                            .disabled(starringID == repo.id)
                        }
                    }
                case .users:
                    ForEach(users) { user in
                        NavigationLink {
                            ProfileView(login: user.login)
                        } label: {
                            HStack(spacing: 12) {
                                CachedAsyncImage(url: user.avatarUrl) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    Image(systemName: "person.crop.circle.fill")
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                .frame(width: 36, height: 36)
                                .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(user.name ?? user.login)
                                        .font(.headline)
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(user.login)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 2)
                        }
                    }
                case .issues:
                    ForEach(issues) { item in
                        Button {
                            Task { await openIssue(item) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.isPullRequest
                                      ? "arrow.triangle.pull"
                                      : (item.isOpen ? "circle.dotted" : "checkmark.circle"))
                                    .foregroundStyle(item.isOpen ? Theme.green
                                                     : Theme.textSecondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(2)
                                    Text("\(item.repoFullName ?? "") #\(item.number)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                if openingIssueID == item.id {
                                    ProgressView().controlSize(.small)
                                }
                                StatusBadge(text: item.isPullRequest ? "PR" : "Issue",
                                            color: item.isPullRequest ? Theme.accent
                                                : Theme.orange)
                            }
                            .padding(.vertical, 2)
                        }
                        .disabled(openingIssueID != nil)
                    }
                case .code:
                    ForEach(codeItems) { item in
                        Button {
                            Task { await openCode(item) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.path)
                                    .font(.subheadline.monospaced())
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(item.repository.fullName)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                if let fragment = item.fragment, !fragment.isEmpty {
                                    Text(fragment)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(3)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .disabled(openingCodeID != nil)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func search() async {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !searching else { return }
        searching = true
        defer { searching = false }
        let scopeAtStart = scope
        do {
            switch scopeAtStart {
            case .repositories:
                repos = try await GitHubAPI.shared.searchRepositories(query: trimmed)
            case .users:
                users = try await GitHubAPI.shared.searchUsers(query: trimmed)
            case .issues:
                issues = try await GitHubAPI.shared.searchIssues(query: trimmed)
            case .code:
                codeItems = try await GitHubAPI.shared.searchCodeGlobal(query: trimmed)
            }
            // 搜索期间切了范围，旧结果不冒充新范围的结果
            guard scopeAtStart == scope else { return }
            searched = true
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            guard scopeAtStart == scope else { return }
            searched = true
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func openIssue(_ item: GlobalIssueSearchItem) async {
        guard openingIssueID == nil, let fullName = item.repoFullName else {
            if item.repoFullName == nil {
                errorMessage = NSLocalizedString("这个结果没有仓库信息，打不开", comment: "")
            }
            return
        }
        openingIssueID = item.id
        defer { openingIssueID = nil }
        do {
            let repo = try await GitHubAPI.shared.repository(fullName: fullName)
            var pr: PullRequest?
            if item.isPullRequest {
                pr = try await GitHubAPI.shared.pullRequest(repo: repo, number: item.number)
            }
            openedIssue = OpenedIssue(repo: repo, issue: item, pullRequest: pr)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func openCode(_ item: CodeSearchItem) async {
        guard openingCodeID == nil else { return }
        openingCodeID = item.id
        defer { openingCodeID = nil }
        do {
            let branch = item.repository.defaultBranch
            let sha = try await GitHubAPI.shared.branchHeadSHA(
                repo: item.repository, branch: branch)
            openedCode = OpenedCodeFile(repo: item.repository, branch: branch,
                                        path: item.path, headSHA: sha)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func star(_ repo: Repository) async {
        guard starringID == nil else { return }
        starringID = repo.id
        defer { starringID = nil }
        do {
            try await GitHubAPI.shared.star(repo: repo)
            notice = String(format: NSLocalizedString("已星标 %@", comment: ""),
                            repo.fullName)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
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
    @State private var gitignoreTemplate = ""
    @State private var licenseTemplate = ""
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
                Section("模板文件") {
                    Picker(".gitignore 模板", selection: $gitignoreTemplate) {
                        Text("不添加").tag("")
                        ForEach(RepoTemplateCatalog.gitignoreOptions) { option in
                            Text(option.name).tag(option.value)
                        }
                    }
                    Picker("LICENSE 模板", selection: $licenseTemplate) {
                        Text("不添加").tag("")
                        ForEach(RepoTemplateCatalog.licenseOptions) { option in
                            Text(option.name).tag(option.value)
                        }
                    }
                    if !gitignoreTemplate.isEmpty || !licenseTemplate.isEmpty {
                        Text("选了模板会生成对应文件，仓库会有初始提交。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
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
            .navigationTitle("新建仓库")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(creating)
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
                autoInit: autoInit,
                gitignoreTemplate: gitignoreTemplate,
                licenseTemplate: licenseTemplate)
            onCreated(repo)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
