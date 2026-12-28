import SwiftUI

struct FileBrowserView: View {
    let repo: Repository
    let branch: String
    @EnvironmentObject var drafts: DraftStore
    @ObservedObject private var recentFiles = RecentFilesStore.shared

    @State private var entries: [TreeEntry] = []
    @State private var headSHA = ""
    @State private var currentPath = ""        // "" 为根目录
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var truncated = false
    @State private var search = ""

    @State private var showNewFile = false
    @State private var showNewFolder = false
    @State private var showCommit = false
    @State private var actionTarget: TreeEntry?
    @State private var actionKind: FileAction?
    @State private var newName = ""
    @State private var busyMessage: String?
    @AppStorage(SettingsTransferLogic.showLastCommitKey)
    private var showLastCommit = false
    @State private var lastCommits: [String: CommitSummary] = [:]
    @State private var lastCommitMissing: Set<String> = []
    @State private var loadingLastCommits = false
    @State private var repoTotalBytes: Int64 = 0

    enum FileAction { case rename, copy, delete }

    private var draftCount: Int { drafts.count(repo: repo.fullName, branch: branch) }

    private var recentItems: [RecentFile] {
        recentFiles.items(repoFullName: repo.fullName, branch: branch)
    }

    /// 列表行渲染要用的派生数据，一次算好整表共用。
    /// 以前每行各自全量扫草稿、全树算文件夹统计、全树拼 allPaths，
    /// 大仓库是 O(行数 × 全树)，滑动必卡；现在整表只扫一遍，行内只查表。
    private struct RowContext {
        let draftPaths: Set<String>
        let folderStats: [String: FileTreeLogic.FolderStats]
        let allPaths: [String]
    }

    private func makeRowContext(visible: [TreeEntry]) -> RowContext {
        let all = allEntries
        let prefix = currentPath.isEmpty ? "" : currentPath + "/"
        let visibleDirs = Set(visible.filter(\.isDirectory).map(\.path))
        var counts: [String: Int] = [:]
        var bytes: [String: Int64] = [:]
        var allPaths: [String] = []
        allPaths.reserveCapacity(all.count)
        for entry in all where !entry.isDirectory {
            allPaths.append(entry.path)
            // 文件夹统计口径与 FileTreeLogic.folderStats 一致：
            // 当前目录下每个可见文件夹的全部后代文件数与总大小
            guard !visibleDirs.isEmpty, entry.path.hasPrefix(prefix)
            else { continue }
            let rest = entry.path.dropFirst(prefix.count)
            guard let slash = rest.firstIndex(of: "/") else { continue }
            let dir = prefix + String(rest[..<slash])
            guard visibleDirs.contains(dir) else { continue }
            counts[dir, default: 0] += 1
            bytes[dir, default: 0] += Int64(max(entry.size ?? 0, 0))
        }
        var stats: [String: FileTreeLogic.FolderStats] = [:]
        for dir in visibleDirs {
            stats[dir] = FileTreeLogic.FolderStats(
                fileCount: counts[dir] ?? 0, totalBytes: bytes[dir] ?? 0)
        }
        return RowContext(
            draftPaths: Set(drafts.changes(repo: repo.fullName,
                                           branch: branch).map(\.path)),
            folderStats: stats, allPaths: allPaths)
    }

    /// 草稿里新建/复制/改名出来、远程还不存在的文件也要能看到能打开，
    /// 不然「创建并编辑」建完就找不到了。
    private var draftOnlyEntries: [TreeEntry] {
        let known = Set(entries.map(\.path))
        return drafts.changes(repo: repo.fullName, branch: branch)
            .filter { $0.kind != .delete && !known.contains($0.path) }
            .map { TreeEntry(path: $0.path, type: "blob", sha: "", size: nil) }
    }

    private var allEntries: [TreeEntry] { entries + draftOnlyEntries }

    /// 当前目录下的直接子项（文件夹在前）
    private var visibleEntries: [TreeEntry] {
        if !search.isEmpty {
            return allEntries.filter {
                !$0.isDirectory && $0.path.localizedCaseInsensitiveContains(search)
            }.sorted { $0.path < $1.path }
        }
        let prefix = currentPath.isEmpty ? "" : currentPath + "/"
        var dirs = Set<String>()
        var files: [TreeEntry] = []
        for entry in allEntries {
            guard entry.path.hasPrefix(prefix) else { continue }
            let rest = String(entry.path.dropFirst(prefix.count))
            if rest.isEmpty { continue }
            if let slash = rest.firstIndex(of: "/") {
                dirs.insert(String(rest[..<slash]))
            } else if !entry.isDirectory {
                files.append(entry)
            } else {
                dirs.insert(rest)
            }
        }
        let dirEntries = dirs.sorted().map {
            TreeEntry(path: prefix + $0, type: "tree", sha: "", size: nil)
        }
        return dirEntries + files.sorted { $0.name < $1.name }
    }

    var body: some View {
        let visible = visibleEntries
        let context = makeRowContext(visible: visible)
        return VStack(spacing: 0) {
            if !currentPath.isEmpty {
                HStack(spacing: 8) {
                    Button {
                        let parent = (currentPath as NSString).deletingLastPathComponent
                        currentPath = parent == "." ? "" : parent
                    } label: {
                        Label("上一级", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    Text("/" + currentPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.10),
                                           lineWidth: 0.7)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }

            if let errorMessage, !entries.isEmpty {
                banner(errorMessage, color: Theme.red)
            }
            if truncated {
                banner(NSLocalizedString(
                    "仓库文件太多，GitHub 只返回了部分列表，搜索结果可能不全",
                    comment: ""), color: Theme.orange)
            }

            Group {
                if loading && entries.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载文件树…").foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage, entries.isEmpty {
                    ErrorRetryView(message: errorMessage) {
                        Task { await load() }
                    }
                } else if visible.isEmpty {
                    EmptyStateView(icon: "folder",
                                   title: search.isEmpty ? "空目录" : "没搜到文件",
                                   message: search.isEmpty ? "点右上角 + 新建文件" : "换个关键词试试")
                } else {
                    List {
                        if search.isEmpty && currentPath.isEmpty && !recentItems.isEmpty {
                            Section {
                                ForEach(recentItems.prefix(5)) { item in
                                    NavigationLink {
                                        EditorTabsView(repo: repo, branch: branch,
                                                       initialPath: item.path,
                                                       headSHA: headSHA,
                                                       allPaths: context.allPaths)
                                    } label: {
                                        HStack(spacing: 12) {
                                            iconSquare("clock",
                                                       color: Theme.accent)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(item.fileName)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(Theme.textPrimary)
                                                    .lineLimit(1)
                                                Text(item.path)
                                                    .font(.caption.monospaced())
                                                    .foregroundStyle(Theme.textSecondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                            Spacer(minLength: 8)
                                            Text(item.openedAt, style: .relative)
                                                .font(.caption)
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                    }
                                    .cardRow()
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            recentFiles.remove(item)
                                        } label: {
                                            Label("移除", systemImage: "trash")
                                        }
                                    }
                                }
                            } header: {
                                HStack {
                                    Text("最近文件")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    Button("清空") {
                                        recentFiles.clear(repoFullName: repo.fullName,
                                                          branch: branch)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                }
                                .padding(.horizontal, 16)
                                .padding(.top, 6)
                                .textCase(nil)
                            }
                        }
                        Section {
                            ForEach(visible) { entry in
                                row(for: entry, context: context)
                                    .cardRow()
                                    .contextMenu {
                                        if !entry.isDirectory {
                                            Button { startAction(.rename, entry) } label: {
                                                Label("改名", systemImage: "pencil")
                                            }
                                            Button { startAction(.copy, entry) } label: {
                                                Label("复制", systemImage: "doc.on.doc")
                                            }
                                        }
                                        Button(role: .destructive) { startAction(.delete, entry) } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }

            if draftCount > 0 {
                Button {
                    showCommit = true
                } label: {
                    HStack {
                        Image(systemName: "tray.and.arrow.up.fill")
                        Text("\(draftCount) 个草稿改动，查看并提交")
                            .fontWeight(.semibold)
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                .controlSize(.large)
                .padding(16)
            }
        }
        .searchable(text: $search, prompt: "搜索全部文件")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showNewFile = true } label: {
                        Label("新建文件", systemImage: "doc.badge.plus")
                    }
                    Button { showNewFolder = true } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                    Button { Task { await load() } } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    Divider()
                    Toggle(isOn: $showLastCommit) {
                        Label("显示最后提交", systemImage: "clock.arrow.circlepath")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
        .refreshable { await load() }
        .task(id: lastCommitTaskID) { await loadLastCommitsIfNeeded() }
        .task(id: branch) { currentPath = ""; await load() }
        .alert("新建文件", isPresented: $showNewFile) {
            TextField("文件名，如 notes/todo.md", text: $newName)
            Button("取消", role: .cancel) { newName = "" }
            Button("创建并编辑") { createFile() }
        } message: {
            Text("在 \(currentPath.isEmpty ? NSLocalizedString("根目录", comment: "") : currentPath) 下创建，先存草稿，提交后才真正写入仓库。")
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("文件夹名", text: $newName)
            Button("取消", role: .cancel) { newName = "" }
            Button("创建") { createFolder() }
        } message: {
            Text("Git 不能存空文件夹，会自动放一个 .gitkeep 占位文件。")
        }
        .alert(LocalizedStringKey(actionTitle), isPresented: Binding(
            get: { actionTarget != nil },
            set: { if !$0 { actionTarget = nil; actionKind = nil } })) {
            if actionKind == .delete {
                Button("取消", role: .cancel) { actionTarget = nil }
                Button("加入删除草稿", role: .destructive) { confirmAction() }
            } else {
                TextField("新路径", text: $newName)
                Button("取消", role: .cancel) { actionTarget = nil }
                Button("确定") { confirmAction() }
            }
        } message: {
            Text(actionMessage)
        }
        .sheet(isPresented: $showCommit) {
            CommitReviewView(repo: repo, branch: branch)
        }
        .overlay {
            if let busyMessage {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(busyMessage).font(.subheadline)
                }
                .padding(20)
                .cardStyle(cornerRadius: 16)
            }
        }
    }

    /// 演示图图标方块：文件夹黄、文件蓝/灰
    private func iconSquare(_ icon: String, color: Color) -> some View {
        Image(systemName: icon)
            .font(.body)
            .foregroundStyle(color)
            .frame(width: 38, height: 38)
            .background(color.opacity(0.15),
                        in: RoundedRectangle(cornerRadius: 11,
                                             style: .continuous))
            .decorativeAccessibility()
    }

    private func banner(_ text: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(color)
                .decorativeAccessibility()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(color.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 16,
                                         style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(color.opacity(0.35), lineWidth: 0.7)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func row(for entry: TreeEntry, context: RowContext) -> some View {
        let isDraft = context.draftPaths.contains(entry.path)
        if entry.isDirectory {
            Button {
                currentPath = entry.path
            } label: {
                HStack(spacing: 12) {
                    iconSquare("folder.fill", color: .yellow)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        let stats = context.folderStats[entry.path]
                            ?? FileTreeLogic.FolderStats(fileCount: 0,
                                                         totalBytes: 0)
                        Text(String(format: NSLocalizedString(
                            "%lld 个文件 · %@", comment: ""),
                            stats.fileCount, formatBytes(stats.totalBytes)))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        lastCommitLine(for: entry)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .decorativeAccessibility()
                }
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                EditorTabsView(repo: repo, branch: branch, initialPath: entry.path,
                               headSHA: headSHA, allPaths: context.allPaths)
            } label: {
                HStack(spacing: 12) {
                    iconSquare(fileIcon(entry.path), color: Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(search.isEmpty ? entry.name : entry.path)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let ext = fileExtension(entry.name) {
                                Text(verbatim: ext)
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Theme.accent.opacity(0.14),
                                                in: Capsule())
                                    .decorativeAccessibility()
                            }
                        }
                        if let size = entry.size {
                            let share = FileTreeLogic.share(
                                size: size, totalBytes: repoTotalBytes)
                            if share >= 0.01 {
                                Text(String(format: NSLocalizedString(
                                    "占仓库 %lld%%", comment: ""),
                                    Int((share * 100).rounded())))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        lastCommitLine(for: entry)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 4) {
                        if let size = entry.size {
                            Text(formatBytes(Int64(size)))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        if isDraft {
                            StatusBadge(text: "草稿", color: Theme.orange)
                        }
                    }
                }
            }
        }
    }

    /// 扩展名胶囊文案（大写，超长不显示免得挤名字）
    private func fileExtension(_ name: String) -> String? {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, ext.count <= 5 else { return nil }
        return ext.uppercased()
    }

    private func fileIcon(_ path: String) -> String {
        if SyntaxHighlighter.isImage(path: path) { return "photo" }
        switch SyntaxHighlighter.language(forPath: path) {
        case "markdown": return "doc.richtext"
        case "json", "yaml", "toml": return "curlybraces"
        case "html": return "globe"
        case "text": return "doc"
        default: return "chevron.left.forwardslash.chevron.right"
        }
    }

    private var actionTitle: String {
        switch actionKind {
        case .rename: return NSLocalizedString("改名", comment: "")
        case .copy: return NSLocalizedString("复制文件", comment: "")
        case .delete: return NSLocalizedString("删除", comment: "")
        case nil: return ""
        }
    }

    private var actionMessage: String {
        guard let target = actionTarget else { return "" }
        switch actionKind {
        case .delete:
            return target.isDirectory
                ? String(format: NSLocalizedString("将把 %@ 下全部文件加入删除草稿，提交前会单独列出确认，不会立刻删除。", comment: ""), target.path)
                : String(format: NSLocalizedString("将把 %@ 加入删除草稿，提交前会单独列出确认，不会立刻删除。", comment: ""), target.path)
        case .rename:
            return NSLocalizedString("输入新路径（含目录），旧路径会在同一次提交里删除。", comment: "")
        case .copy:
            return NSLocalizedString("输入副本路径，内容与原文件相同。", comment: "")
        case nil:
            return ""
        }
    }

    /// 最后提交加载的触发键：开关、目录、搜索词、条目数任一变化都重新评估。
    private var lastCommitTaskID: String {
        "\(showLastCommit)|\(currentPath)|\(search)|\(entries.count)|\(branch)"
    }

    /// 只给当前可见项拉最后提交（每项一次请求），上限 50 项，
    /// 已拉到的缓存在 lastCommits 里，切目录回来不重拉。
    /// 草稿-only 文件远程还没有提交，直接跳过不发请求。
    private func loadLastCommitsIfNeeded() async {
        guard showLastCommit, !entries.isEmpty else { return }
        let known = Set(entries.map(\.path))
        let targets = visibleEntries
            .filter { known.contains($0.path)
                && lastCommits[$0.path] == nil
                && !lastCommitMissing.contains($0.path) }
            .prefix(50)
        guard !targets.isEmpty else { return }
        loadingLastCommits = true
        defer { loadingLastCommits = false }
        let requestedBranch = branch
        for entry in targets {
            if Task.isCancelled || requestedBranch != branch { return }
            do {
                if let commit = try await GitHubAPI.shared.lastCommit(
                    repo: repo, path: entry.path, branch: requestedBranch) {
                    lastCommits[entry.path] = commit
                } else {
                    lastCommitMissing.insert(entry.path)
                }
            } catch {
                if error.isCancellationError { return }
                // 单项失败不刷整页错误：标为暂无，下次刷新可重试
                lastCommitMissing.insert(entry.path)
            }
        }
    }

    @ViewBuilder
    private func lastCommitLine(for entry: TreeEntry) -> some View {
        if showLastCommit {
            if let commit = lastCommits[entry.path] {
                HStack(spacing: 4) {
                    Text(commit.authorName)
                    if let date = commit.date {
                        Text("·")
                        Text(date, style: .relative)
                    }
                    Text("·")
                    Text(FileTreeLogic.lastCommitTitle(commit))
                        .lineLimit(1)
                }
                .font(.caption2)
                .foregroundStyle(Theme.textSecondary)
            } else if loadingLastCommits
                        && !lastCommitMissing.contains(entry.path) {
                Text("正在加载最后提交…")
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            headSHA = try await GitHubAPI.shared.branchHeadSHA(repo: repo, branch: branch)
            let tree = try await GitHubAPI.shared.tree(repo: repo, branch: branch)
            entries = tree.tree
            repoTotalBytes = FileTreeLogic.folderStats(
                entries: tree.tree, folderPath: "").totalBytes
            lastCommits = [:]
            lastCommitMissing = []
            truncated = tree.truncated
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func joinedPath(_ name: String) -> String {
        let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
        // 和弹窗文案一致：在当前目录下创建，名字里带 / 是子目录
        return currentPath.isEmpty ? clean : currentPath + "/" + clean
    }

    /// 新建/改名/复制的目标校验：路径合法且不和已有文件/文件夹撞名。
    private func validateTarget(_ path: String) -> Bool {
        guard InputValidation.isValidRepoFilePath(path) else {
            errorMessage = NSLocalizedString(
                "路径不合法：不能含 .. 或空段，也不能以 / 结尾", comment: "")
            return false
        }
        let collides = allEntries.contains {
            $0.path == path || $0.path.hasPrefix(path + "/")
                || (!$0.isDirectory && path.hasPrefix($0.path + "/"))
        }
        if collides {
            errorMessage = NSLocalizedString("这个路径已经存在了", comment: "")
            return false
        }
        return true
    }

    private func createFile() {
        let path = joinedPath(newName)
        newName = ""
        guard validateTarget(path) else { return }
        errorMessage = nil
        drafts.upsert(DraftChange(repoFullName: repo.fullName, branch: branch,
                                  baseHeadSHA: headSHA, kind: .create,
                                  path: path, content: ""))
    }

    private func createFolder() {
        let folder = joinedPath(newName)
        newName = ""
        guard validateTarget(folder) else { return }
        errorMessage = nil
        drafts.upsert(DraftChange(repoFullName: repo.fullName, branch: branch,
                                  baseHeadSHA: headSHA, kind: .create,
                                  path: folder + "/.gitkeep", content: ""))
    }

    private func startAction(_ kind: FileAction, _ entry: TreeEntry) {
        actionKind = kind
        actionTarget = entry
        newName = entry.path
    }

    private func confirmAction() {
        guard let target = actionTarget, let kind = actionKind else { return }
        actionTarget = nil
        actionKind = nil
        Task {
            switch kind {
            case .delete:
                if target.isDirectory {
                    let files = entries.filter {
                        !$0.isDirectory && $0.path.hasPrefix(target.path + "/")
                    }
                    if files.isEmpty {
                        errorMessage = NSLocalizedString(
                            "这个文件夹里没有文件可删", comment: "")
                        return
                    }
                    for file in files {
                        drafts.upsert(DraftChange(repoFullName: repo.fullName, branch: branch,
                                                  baseHeadSHA: headSHA, kind: .delete,
                                                  path: file.path))
                    }
                } else {
                    drafts.upsert(DraftChange(repoFullName: repo.fullName, branch: branch,
                                              baseHeadSHA: headSHA, kind: .delete,
                                              path: target.path))
                }
            case .rename, .copy:
                let destination = newName.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
                guard destination != target.path else { return }
                guard validateTarget(destination) else { return }
                errorMessage = nil
                busyMessage = NSLocalizedString("正在读取原文件…", comment: "")
                defer { busyMessage = nil }
                // 草稿里已有内容优先用草稿
                let draftContent = drafts.changes(repo: repo.fullName, branch: branch)
                    .first { $0.path == target.path }?.content
                let content: String?
                if let draftContent {
                    content = draftContent
                } else {
                    content = try? await GitHubAPI.shared
                        .fileContent(repo: repo, path: target.path, branch: branch)
                        .decodedText
                }
                guard let content else {
                    errorMessage = NSLocalizedString("读取原文件失败，二进制文件暂不支持改名/复制", comment: "")
                    return
                }
                drafts.upsert(DraftChange(
                    repoFullName: repo.fullName, branch: branch, baseHeadSHA: headSHA,
                    kind: kind == .rename ? .rename : .copy,
                    path: destination, originalPath: target.path,
                    content: content, originalContent: content))
            }
            newName = ""
        }
    }
}

/// 演示图列表卡行：白 8% 玻璃感底（primary 透明度，深浅色都成立）
/// + 高光描边，圆角 16。用 listRowBackground 而不是给 label 加底，
/// 系统 chevron / 左滑 / 长按都留在卡面内。
fileprivate extension View {
    func cardRow() -> some View {
        listRowBackground(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.07))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10),
                                      lineWidth: 0.7)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 3)
        )
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 11, leading: 30,
                                  bottom: 11, trailing: 30))
    }
}
