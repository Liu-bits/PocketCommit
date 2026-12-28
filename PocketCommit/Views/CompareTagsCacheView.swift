import SwiftUI

// MARK: - 分支比较

/// 选 base/head 两个分支，展示领先/落后、独有提交与变更文件。
/// 入口：仓库页分支菜单。
struct BranchCompareView: View {
    let repo: Repository
    let currentBranch: String

    @State private var branches: [Branch] = []
    @State private var base = ""
    @State private var head = ""
    @State private var result: CompareResult?
    @State private var loadingBranches = true
    @State private var comparing = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loadingBranches && branches.isEmpty {
                SkeletonListView(rows: 4)
            } else if branches.count < 2 {
                EmptyStateView(
                    icon: "arrow.triangle.branch",
                    title: "至少要有两个分支才能比较",
                    message: "这个仓库现在只有一个分支。新建一个分支改点东西，再回来和默认分支比较领先/落后与文件改动。")
            } else {
                List {
                    pickerSection
                    if let errorMessage, result == nil, !comparing {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(errorMessage)
                                    .foregroundStyle(Theme.red).font(.subheadline)
                                Button("重试") { Task { await compare() } }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                                    .disabled(!CompareLogic.canCompare(base: base, head: head))
                            }
                        }
                    }
                    if comparing {
                        Section {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("正在比较…").foregroundStyle(Theme.textSecondary)
                            }
                        }
                    } else if let result {
                        summarySection(result)
                        commitsSection(result)
                        filesSection(result)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("分支比较")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadBranches() }
    }

    private var pickerSection: some View {
        Section {
            Picker("基础分支", selection: $base) {
                ForEach(branches) { Text($0.name).tag($0.name) }
            }
            .pickerStyle(.menu)
            HStack {
                Button {
                    swap(&base, &head)
                } label: {
                    Label("交换", systemImage: "arrow.up.arrow.down")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(comparing)
                Spacer()
                Button {
                    Task { await compare() }
                } label: {
                    if comparing {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("比较").bold()
                    }
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .disabled(comparing || !CompareLogic.canCompare(base: base, head: head))
            }
            Picker("对比分支", selection: $head) {
                ForEach(branches) { Text($0.name).tag($0.name) }
            }
            .pickerStyle(.menu)
            if base == head, !base.isEmpty {
                Text("选择两个不同的分支才能比较")
                    .font(.caption)
                    .foregroundStyle(Theme.orange)
            }
        } footer: {
            Text("看对比分支相对基础分支领先/落后多少、多了哪些提交、改了哪些文件。")
        }
    }

    private func summarySection(_ result: CompareResult) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: summaryIcon(result))
                        .font(.title3)
                        .foregroundStyle(summaryColor(result))
                    Text(verbatim: CompareLogic.summary(base: base, head: head,
                                                         result: result))
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
                HStack(spacing: 8) {
                    StatusBadge(
                        text: LocalizedStringKey(String(
                            format: NSLocalizedString("领先 %lld 个提交", comment: ""),
                            result.aheadBy)),
                        color: Theme.green)
                    StatusBadge(
                        text: LocalizedStringKey(String(
                            format: NSLocalizedString("落后 %lld 个提交", comment: ""),
                            result.behindBy)),
                        color: Theme.orange)
                    let totals = CompareLogic.totals(files: result.files ?? [])
                    Text("+\(totals.additions)").foregroundStyle(Theme.green)
                    Text("−\(totals.deletions)").foregroundStyle(Theme.red)
                }
                .font(.caption.weight(.semibold))
            }
            .padding(.vertical, 4)
        }
    }

    private func summaryIcon(_ result: CompareResult) -> String {
        switch CompareLogic.relation(aheadBy: result.aheadBy,
                                     behindBy: result.behindBy) {
        case .identical: return "equal.circle.fill"
        case .ahead: return "arrow.up.circle.fill"
        case .behind: return "arrow.down.circle.fill"
        case .diverged: return "arrow.triangle.branch"
        }
    }

    private func summaryColor(_ result: CompareResult) -> Color {
        switch CompareLogic.relation(aheadBy: result.aheadBy,
                                     behindBy: result.behindBy) {
        case .identical: return Theme.textSecondary
        case .ahead: return Theme.green
        case .behind: return Theme.orange
        case .diverged: return Theme.red
        }
    }

    private func commitsSection(_ result: CompareResult) -> some View {
        Section("比较里的提交") {
            if result.commits.isEmpty {
                Text("没有独有提交").foregroundStyle(Theme.textSecondary)
            }
            ForEach(result.commits) { commit in
                NavigationLink {
                    CommitDetailView(repo: repo, summary: commit)
                } label: {
                    CommitRow(commit: commit)
                }
            }
            if result.commitsTruncated {
                Text(String(format: NSLocalizedString(
                    "GitHub 只返回前 %lld 个提交，实际共 %lld 个", comment: ""),
                    result.commits.count, result.commitTotal))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func filesSection(_ result: CompareResult) -> some View {
        Section {
            if let files = result.files, !files.isEmpty {
                ForEach(files) { file in
                    if file.status == "removed" {
                        // 对比分支上已删掉的文件打开会 404，只展示 diff
                        CommitFileRow(file: file)
                    } else {
                        NavigationLink {
                            FileView(repo: repo, branch: head, path: file.filename,
                                     headSHA: headSHA)
                        } label: {
                            CommitFileRow(file: file)
                        }
                    }
                }
            } else {
                Text("这个比较没有文件改动").foregroundStyle(Theme.textSecondary)
            }
        } header: {
            Text("改动的文件")
        } footer: {
            Text("点文件查看对比分支上的内容；已删除的文件只显示 diff。")
        }
    }

    private var headSHA: String {
        branches.first(where: { $0.name == head })?.commit.sha ?? ""
    }

    private func loadBranches() async {
        loadingBranches = true
        defer { loadingBranches = false }
        do {
            branches = try await GitHubAPI.shared.branches(repo: repo)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            return
        }
        let names = branches.map(\.name)
        base = names.contains(repo.defaultBranch)
            ? repo.defaultBranch : (names.first ?? "")
        head = names.contains(currentBranch) && currentBranch != base
            ? currentBranch
            : (names.first(where: { $0 != base }) ?? base)
        if CompareLogic.canCompare(base: base, head: head) {
            await compare()
        }
    }

    private func compare() async {
        guard !comparing, CompareLogic.canCompare(base: base, head: head) else { return }
        comparing = true
        defer { comparing = false }
        do {
            result = try await GitHubAPI.shared.compareBranches(
                repo: repo, base: base, head: head)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - Tags 管理

/// Tag 列表 / 新建轻量 Tag / 删除。入口：仓库页分支菜单。
struct TagsView: View {
    let repo: Repository
    let currentBranch: String

    @State private var tags: [RepoTag] = []
    @State private var branches: [Branch] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var showCreate = false
    @State private var tagToDelete: RepoTag?
    @State private var deletingName: String?

    var body: some View {
        Group {
            if loading && tags.isEmpty {
                SkeletonListView(rows: 5)
            } else if tags.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if tags.isEmpty {
                EmptyStateView(
                    icon: "tag",
                    title: "还没有 Tag",
                    message: "这个仓库还没有 Tag。新建一个轻量 Tag 标记分支头，发布版本时能和 Release 对上。",
                    actionTitle: "新建 Tag") {
                    showCreate = true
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
                    Section {
                        ForEach(tags) { tag in
                            HStack(spacing: 12) {
                                Image(systemName: "tag.fill")
                                    .foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tag.name)
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(tag.shortSHA)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                if deletingName == tag.name {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button(role: .destructive) {
                                        tagToDelete = tag
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(deletingName != nil)
                                }
                            }
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button {
                                    UIPasteboard.general.string = tag.name
                                    notice = String(format: NSLocalizedString(
                                        "已复制 Tag 名 %@", comment: ""), tag.name)
                                } label: {
                                    Label("复制 Tag 名", systemImage: "doc.on.doc")
                                }
                            }
                        }
                    } footer: {
                        Text("轻量 Tag 直接指向某个提交，不带附注信息；删 Tag 不影响提交和 Release。")
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("Tag 管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreate = true
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(branches.isEmpty)
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showCreate) {
            CreateTagView(repo: repo, branches: branches,
                          currentBranch: currentBranch,
                          existingNames: Set(tags.map(\.name))) { name in
                notice = String(format: NSLocalizedString("已创建 Tag %@", comment: ""), name)
                Task { await load() }
            }
        }
        .confirmationDialog(
            tagToDelete.map {
                String(format: NSLocalizedString("删除 Tag %@？", comment: ""), $0.name)
            } ?? "",
            isPresented: Binding(get: { tagToDelete != nil },
                                 set: { if !$0 { tagToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除 Tag", role: .destructive) {
                if let target = tagToDelete {
                    Task { await delete(target) }
                }
                tagToDelete = nil
            }
            Button("取消", role: .cancel) { tagToDelete = nil }
        } message: {
            Text("只删 Tag 本身，提交和 Release 不受影响；删掉后同名 Tag 可以重建。")
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let tagList = GitHubAPI.shared.tags(repo: repo)
            async let branchList = GitHubAPI.shared.branches(repo: repo)
            tags = try await tagList
            branches = try await branchList
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func delete(_ tag: RepoTag) async {
        guard deletingName == nil else { return }
        deletingName = tag.name
        defer { deletingName = nil }
        do {
            try await GitHubAPI.shared.deleteTag(repo: repo, name: tag.name)
            tags.removeAll { $0.name == tag.name }
            notice = String(format: NSLocalizedString("已删除 Tag %@", comment: ""), tag.name)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 新建轻量 Tag 表单：名字校验 + 选打在哪个分支头上。
struct CreateTagView: View {
    let repo: Repository
    let branches: [Branch]
    let currentBranch: String
    let existingNames: Set<String>
    let onCreated: (String) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var branch = ""
    @State private var creating = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespaces)
    }
    private var nameIsValid: Bool {
        InputValidation.isValidTagName(trimmedName)
    }
    private var nameExists: Bool {
        existingNames.contains(trimmedName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("如 v1.0.0", text: $name)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    Picker("打在分支上", selection: $branch) {
                        ForEach(branches) { Text($0.name).tag($0.name) }
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("新建 Tag")
                } footer: {
                    Text("轻量 Tag 直接指向所选分支的头提交，不带附注信息。")
                }
                if !trimmedName.isEmpty, !nameIsValid {
                    Section {
                        Text("Tag 名不合法：不能含空格和 ~ ^ : ? * [ \\，不能以 / 或 . 开头结尾")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    }
                } else if nameExists {
                    Section {
                        Text(String(format: NSLocalizedString("Tag %@ 已存在", comment: ""),
                                    trimmedName))
                            .font(.caption)
                            .foregroundStyle(Theme.red)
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
            .navigationTitle("新建 Tag")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(creating)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(creating)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await create() }
                    } label: {
                        if creating { ProgressView() } else { Text("创建").bold() }
                    }
                    .disabled(creating || !nameIsValid || nameExists || branch.isEmpty)
                }
            }
            .onAppear {
                if branch.isEmpty {
                    branch = branches.contains(where: { $0.name == currentBranch })
                        ? currentBranch
                        : (branches.first?.name ?? "")
                }
            }
        }
    }

    private func create() async {
        guard !creating, nameIsValid, !nameExists, !branch.isEmpty else { return }
        creating = true
        errorMessage = nil
        defer { creating = false }
        do {
            try await GitHubAPI.shared.createTag(
                repo: repo, name: trimmedName, branch: branch)
            onCreated(trimmedName)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

// MARK: - Actions 缓存管理

/// Actions 缓存列表 / 删单个 / 按 key 删 / 清空全部。入口：Actions 页仓库设置。
struct ActionsCachesView: View {
    let repo: Repository

    @Environment(\.dismiss) var dismiss
    @State private var caches: [ActionsCache] = []
    @State private var totalCount = 0
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var deletingID: Int?
    @State private var deletingKey: String?
    @State private var clearingAll = false
    @State private var cacheToDelete: ActionsCache?
    @State private var keyToDelete: ActionsCache?
    @State private var showClearAll = false

    private var busy: Bool {
        deletingID != nil || deletingKey != nil || clearingAll
    }
    private var totalSizeText: String {
        CacheLogic.formatSize(CacheLogic.totalSize(caches))
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading && caches.isEmpty {
                    SkeletonListView(rows: 5)
                } else if caches.isEmpty, let errorMessage {
                    ErrorRetryView(message: errorMessage) {
                        Task { await load() }
                    }
                } else if caches.isEmpty {
                    EmptyStateView(
                        icon: "internaldrive",
                        title: "还没有缓存",
                        message: "这个仓库还没有 Actions 缓存。工作流用 actions/cache 存过依赖后，缓存会出现在这里，可以在这里删掉腾空间。")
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
                        Section {
                            HStack {
                                Text(String(format: NSLocalizedString(
                                    "共 %lld 个缓存，总大小 %@", comment: ""),
                                    totalCount, totalSizeText))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Button(role: .destructive) {
                                    showClearAll = true
                                } label: {
                                    if clearingAll {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Text("清空全部缓存")
                                    }
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                                .disabled(busy)
                            }
                            if totalCount > caches.count {
                                Text(String(format: NSLocalizedString(
                                    "只显示最近使用的前 %lld 个，共 %lld 个；清空只清显示的这些",
                                    comment: ""), caches.count, totalCount))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        Section {
                            ForEach(caches) { cache in
                                cacheRow(cache)
                            }
                        } footer: {
                            Text("删缓存后下次构建要重新下载依赖，可能变慢；不会影响代码和构建记录。按 key 删除会删掉所有分支下同名的缓存。")
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .navigationTitle("Actions 缓存")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .disabled(busy)
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .confirmationDialog(
                "删除这个缓存？",
                isPresented: Binding(get: { cacheToDelete != nil },
                                     set: { if !$0 { cacheToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除缓存", role: .destructive) {
                    if let target = cacheToDelete {
                        Task { await deleteOne(target) }
                    }
                    cacheToDelete = nil
                }
                Button("取消", role: .cancel) { cacheToDelete = nil }
            } message: {
                Text(cacheToDelete.map {
                    String(format: NSLocalizedString("%@（%@）", comment: ""),
                           $0.key, CacheLogic.formatSize($0.sizeInBytes))
                } ?? "")
            }
            .confirmationDialog(
                "删除同 key 的全部缓存？",
                isPresented: Binding(get: { keyToDelete != nil },
                                     set: { if !$0 { keyToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除同 key 的全部缓存", role: .destructive) {
                    if let target = keyToDelete {
                        Task { await deleteByKey(target) }
                    }
                    keyToDelete = nil
                }
                Button("取消", role: .cancel) { keyToDelete = nil }
            } message: {
                Text("所有分支下同名的缓存都会删掉，下次构建要重新下载依赖。")
            }
            .confirmationDialog(
                String(format: NSLocalizedString(
                    "清空全部 %lld 个缓存（%@）？", comment: ""),
                    caches.count, totalSizeText),
                isPresented: $showClearAll,
                titleVisibility: .visible
            ) {
                Button("清空全部缓存", role: .destructive) {
                    Task { await clearAll() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删掉后下次构建要重新下载依赖，可能变慢；不会影响代码和构建记录。")
            }
        }
    }

    private func cacheRow(_ cache: ActionsCache) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "internaldrive.fill")
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(cache.key)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text(CacheLogic.formatSize(cache.sizeInBytes))
                    if let branch = cache.branchDisplay {
                        Text(String(format: NSLocalizedString("分支 %@", comment: ""),
                                    branch))
                    } else {
                        Text("未知分支")
                    }
                    if let last = cache.lastAccessedAt {
                        HStack(spacing: 2) {
                            Text("最近使用")
                            Text(last, style: .relative)
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if deletingID == cache.id || deletingKey == cache.key {
                ProgressView().controlSize(.small)
            } else {
                Menu {
                    Button(role: .destructive) {
                        cacheToDelete = cache
                    } label: {
                        Label("删除这个缓存", systemImage: "trash")
                    }
                    Button(role: .destructive) {
                        keyToDelete = cache
                    } label: {
                        Label("删除同 key 的全部缓存", systemImage: "trash.slash")
                    }
                    Button {
                        UIPasteboard.general.string = cache.key
                        notice = NSLocalizedString("已复制缓存 key", comment: "")
                    } label: {
                        Label("复制缓存 key", systemImage: "doc.on.doc")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(Theme.textSecondary)
                }
                .disabled(busy)
            }
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let response = try await GitHubAPI.shared.actionsCaches(repo: repo)
            caches = CacheLogic.sortedByLastUsed(response.actionsCaches)
            totalCount = response.totalCount
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteOne(_ cache: ActionsCache) async {
        guard !busy else { return }
        deletingID = cache.id
        defer { deletingID = nil }
        do {
            try await GitHubAPI.shared.deleteCache(repo: repo, id: cache.id)
            caches.removeAll { $0.id == cache.id }
            totalCount = max(totalCount - 1, caches.count)
            notice = String(format: NSLocalizedString("已删除缓存 %@", comment: ""),
                            cache.key)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteByKey(_ cache: ActionsCache) async {
        guard !busy else { return }
        deletingKey = cache.key
        defer { deletingKey = nil }
        do {
            let deleted = try await GitHubAPI.shared.deleteCaches(
                repo: repo, key: cache.key)
            notice = String(format: NSLocalizedString(
                "已删除同 key 的 %lld 个缓存", comment: ""), deleted.totalCount)
            errorMessage = nil
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 逐个删当前列表里的缓存；个别失败不中断，最后如实报成功/失败数。
    private func clearAll() async {
        guard !busy, !caches.isEmpty else { return }
        clearingAll = true
        defer { clearingAll = false }
        let snapshot = caches
        var deleted = 0
        var failed = 0
        for cache in snapshot {
            do {
                try await GitHubAPI.shared.deleteCache(repo: repo, id: cache.id)
                deleted += 1
                caches.removeAll { $0.id == cache.id }
            } catch {
                if error.isCancellationError { break }
                failed += 1
            }
        }
        if failed == 0 {
            notice = String(format: NSLocalizedString("已清空 %lld 个缓存", comment: ""),
                            deleted)
            errorMessage = nil
        } else {
            notice = nil
            errorMessage = String(format: NSLocalizedString(
                "已删除 %lld 个，%lld 个失败，可下拉刷新后重试", comment: ""),
                deleted, failed)
        }
        await load()
    }
}
