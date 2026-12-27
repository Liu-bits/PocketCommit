import SwiftUI

/// 编辑器多标签页：顶部标签栏切换/关闭，+ 打开仓库里其他文件。
/// 内容区复用现有 FileView，靠 .id(path) 让每个标签独立加载；
/// 切走时 FileView 的 onDisappear 会自动存草稿，不丢编辑。
struct EditorTabsView: View {
    let repo: Repository
    let branch: String
    let headSHA: String

    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var drafts: DraftStore
    @State private var tabs: EditorTabsState
    @State private var availablePaths: [String]
    @State private var showOpenFile = false

    init(repo: Repository, branch: String, initialPath: String,
         headSHA: String, allPaths: [String] = []) {
        self.repo = repo
        self.branch = branch
        self.headSHA = headSHA
        _tabs = State(initialValue: EditorTabsState(initialPath: initialPath))
        _availablePaths = State(initialValue: allPaths)
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            if let selected = tabs.selected {
                FileView(repo: repo, branch: branch, path: selected, headSHA: headSHA,
                         editorFontSize: CGFloat(settings.editorFontSize))
                    .id(selected)
            } else {
                EmptyStateView(icon: "doc", title: "没有打开的文件",
                               message: "点右上角 + 打开一个文件")
            }
        }
        .sheet(isPresented: $showOpenFile) {
            OpenFilePickerView(repo: repo, branch: branch,
                               knownPaths: availablePaths
                                   + drafts.changes(repo: repo.fullName, branch: branch)
                                       .filter { $0.kind != .delete }
                                       .map(\.path)) { path in
                tabs.open(path)
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tabs.paths, id: \.self) { path in
                        tabChip(path: path)
                    }
                }
                .padding(.horizontal, 2)
            }
            Button {
                showOpenFile = true
            } label: {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.semibold))
                    .padding(9)
                    .glassEffect(.regular, in: Circle())
            }
            .accessibilityLabel("打开文件")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func tabChip(path: String) -> some View {
        let isSelected = tabs.selected == path
        // 同名文件开多个标签时带上父目录，不然分不清哪个是哪个
        let name = (path as NSString).lastPathComponent
        let duplicated = tabs.paths.filter {
            ($0 as NSString).lastPathComponent == name
        }.count > 1
        let parent = ((path as NSString).deletingLastPathComponent as NSString)
            .lastPathComponent
        return HStack(spacing: 6) {
            Text(duplicated && !parent.isEmpty ? "\(parent)/\(name)" : name)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
            Button {
                if tabs.close(path) { dismiss() }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
            }
            .accessibilityLabel("关闭标签")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
        .glassEffect(isSelected ? .regular.tint(Theme.accent.opacity(0.30)) : .regular,
                     in: Capsule())
        .onTapGesture { tabs.select(path) }
    }
}

/// 打开文件选择器：优先用文件浏览已加载的路径，没有就自己拉一次文件树。
struct OpenFilePickerView: View {
    let repo: Repository
    let branch: String
    let knownPaths: [String]
    let onPick: (String) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var paths: [String] = []
    @State private var search = ""
    @State private var loading = true
    @State private var errorMessage: String?

    private var visiblePaths: [String] {
        if search.isEmpty { return paths }
        return paths.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading && paths.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载文件树…").foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage, paths.isEmpty {
                    ErrorRetryView(message: errorMessage) {
                        Task { await load() }
                    }
                } else if visiblePaths.isEmpty {
                    EmptyStateView(icon: "doc",
                                   title: search.isEmpty ? "没有文件" : "没搜到文件",
                                   message: search.isEmpty
                                       ? "这个仓库在这个分支上还没有文件"
                                       : "换个关键词试试")
                } else {
                    List(visiblePaths, id: \.self) { path in
                        Button {
                            onPick(path)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "doc")
                                    .foregroundStyle(Theme.textSecondary)
                                Text(path)
                                    .font(.subheadline.monospaced())
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .navigationTitle("打开文件")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "搜索全部文件")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        if knownPaths.count > 1 {
            paths = Array(Set(knownPaths)).sorted()
            loading = false
            errorMessage = nil
            return
        }
        loading = true
        defer { loading = false }
        do {
            let tree = try await GitHubAPI.shared.tree(repo: repo, branch: branch)
            paths = tree.tree.filter { !$0.isDirectory }.map(\.path).sorted()
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
