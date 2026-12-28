import SwiftUI
import UniformTypeIdentifiers

/// 单文件导出文档（原始字节），供 fileExporter 保存到文件 App / iCloud Drive。
struct RawFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// 代码片段分享：选行号范围 → 预览 → 复制链接 / 分享卡。
struct SnippetShareView: View {
    let repo: Repository
    let branch: String
    let path: String
    let source: String

    @Environment(\.dismiss) private var dismiss
    @State private var startLine = 1
    @State private var endLine = 1
    @State private var copied = false

    private var lineCount: Int { max(1, source.components(separatedBy: "\n").count) }
    private var range: (Int, Int) {
        ShareTools.clampLineRange(start: startLine, end: endLine, lineCount: lineCount)
    }
    private var code: String {
        ShareTools.snippet(source: source, start: range.0, end: range.1)
    }
    private var link: URL? {
        ShareTools.filePermalink(repoFullName: repo.fullName, branch: branch,
                                 path: path, startLine: range.0, endLine: range.1)
    }
    private var cardText: String {
        ShareTools.shareCardText(repoFullName: repo.fullName, path: path, branch: branch,
                                 start: range.0, end: range.1, code: code, link: link)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("行号范围") {
                    Stepper(value: $startLine, in: 1...lineCount) {
                        Text(String(format: NSLocalizedString("起始行 %lld", comment: ""), startLine))
                    }
                    Stepper(value: $endLine, in: 1...lineCount) {
                        Text(String(format: NSLocalizedString("结束行 %lld", comment: ""), endLine))
                    }
                    Text(String(format: NSLocalizedString("共 %lld 行", comment: ""), lineCount))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Section("预览") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(verbatim: code.isEmpty ? " " : code)
                            .font(.caption.monospaced())
                            .foregroundStyle(Theme.textPrimary)
                    }
                    if let link {
                        Text(verbatim: link.absoluteString)
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                            .lineLimit(2)
                    }
                }
                Section {
                    Button {
                        if let link { UIPasteboard.general.string = link.absoluteString }
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制链接",
                              systemImage: copied ? "checkmark" : "link")
                    }
                    ShareLink(item: cardText) {
                        Label("分享代码片段", systemImage: "square.and.arrow.up")
                    }
                    if let link {
                        ShareLink(item: link) {
                            Label("只分享链接", systemImage: "link.circle")
                        }
                    }
                }
            }
            .appBackground()
            .navigationTitle("分享代码片段")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { if endLine == 1 { endLine = min(lineCount, 20) } }
            .onChange(of: startLine) { _, newValue in
                if endLine < newValue { endLine = newValue }
                copied = false
            }
            .onChange(of: endLine) { _, newValue in
                if startLine > newValue { startLine = newValue }
                copied = false
            }
        }
    }
}

/// 草稿箱：所有仓库/分支的未提交草稿集中查看、丢弃、跳转编辑。
struct DraftsInboxView: View {
    @EnvironmentObject var drafts: DraftStore
    @State private var groupToDiscard: DraftGroup?
    @State private var changeToDiscard: DraftChange?
    @State private var opening: DraftChange?
    @State private var openedTarget: DraftTarget?

    /// 草稿直达目标：仓库 + 草稿所在分支 + 文件（删除类只进文件页签）
    struct DraftTarget: Identifiable, Hashable {
        let repo: Repository
        let branch: String
        let path: String
        let headSHA: String
        let isDelete: Bool
        var id: String { repo.fullName + "|" + branch + "|" + path }
    }
    @State private var errorMessage: String?

    private var groups: [DraftGroup] { DraftGrouping.groups(from: drafts.changes) }

    var body: some View {
        Group {
            if groups.isEmpty {
                EmptyStateView(icon: "tray", title: "草稿箱是空的",
                               message: "在文件里编辑并存草稿后，未提交的改动会集中出现在这里。")
            } else {
                List {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.changes) { change in
                                Button {
                                    Task { await open(change) }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: icon(for: change.kind))
                                            .foregroundStyle(Theme.accent)
                                            .frame(width: 24)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(verbatim: change.path)
                                                .font(.subheadline)
                                                .foregroundStyle(Theme.textPrimary)
                                                .lineLimit(1)
                                            Text("\(change.kind.label) · \(change.updatedAt.formatted(.relative(presentation: .named)))")
                                                .font(.caption)
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                        Spacer()
                                        if opening?.id == change.id {
                                            ProgressView().controlSize(.small)
                                        }
                                    }
                                }
                                .disabled(opening != nil)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        changeToDiscard = change
                                    } label: {
                                        Label("丢弃", systemImage: "trash")
                                    }
                                }
                            }
                        } header: {
                            HStack {
                                Text(verbatim: "\(group.repoFullName) · \(group.branch)")
                                Spacer()
                                Button("全部丢弃", role: .destructive) {
                                    groupToDiscard = group
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("草稿箱")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openedTarget) { target in
            if target.isDelete {
                RepoDetailView(repo: target.repo, initialBranch: target.branch, initialTab: 1)
            } else {
                FileView(repo: target.repo, branch: target.branch,
                         path: target.path, headSHA: target.headSHA)
            }
        }
        .confirmationDialog("丢弃这条草稿？", isPresented: Binding(
            get: { changeToDiscard != nil },
            set: { if !$0 { changeToDiscard = nil } }),
            titleVisibility: .visible) {
            Button("丢弃", role: .destructive) {
                if let change = changeToDiscard { drafts.remove(change) }
                changeToDiscard = nil
            }
            Button("取消", role: .cancel) { changeToDiscard = nil }
        } message: {
            Text("丢弃后这条未提交改动就没了，远程仓库不受影响。")
        }
        .confirmationDialog("丢弃这一组的全部草稿？", isPresented: Binding(
            get: { groupToDiscard != nil },
            set: { if !$0 { groupToDiscard = nil } }),
            titleVisibility: .visible) {
            Button("全部丢弃", role: .destructive) {
                if let group = groupToDiscard {
                    drafts.clear(repo: group.repoFullName, branch: group.branch)
                }
                groupToDiscard = nil
            }
            Button("取消", role: .cancel) { groupToDiscard = nil }
        } message: {
            Text("丢弃后这些未提交改动就没了，远程仓库不受影响。")
        }
        .alert("打不开", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func icon(for kind: DraftChange.Kind) -> String {
        switch kind {
        case .create: return "doc.badge.plus"
        case .modify: return "pencil"
        case .delete: return "trash"
        case .rename: return "arrow.right.doc.on.clipboard"
        case .copy: return "doc.on.doc"
        }
    }

    /// 直达：拉仓库+草稿分支头，直接进该分支的该文件（删除类进文件页签）。
    private func open(_ change: DraftChange) async {
        guard opening == nil else { return }
        opening = change
        defer { opening = nil }
        do {
            let repo = try await GitHubAPI.shared.repository(fullName: change.repoFullName)
            let head = (try? await GitHubAPI.shared.branchHeadSHA(
                repo: repo, branch: change.branch)) ?? change.baseHeadSHA
            openedTarget = DraftTarget(repo: repo, branch: change.branch,
                                       path: change.path, headSHA: head,
                                       isDelete: change.kind == .delete)
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 仓库分享菜单项（克隆地址复制 + 网页打开），仓库页/文件页统一用。
struct RepoShareMenuItems: View {
    let repo: Repository
    @State private var copiedHTTPS = false
    @State private var copiedSSH = false
    @State private var copiedDeepLink = false

    var body: some View {
        Button {
            UIPasteboard.general.string = ShareTools.httpsCloneURL(repoFullName: repo.fullName)
            copiedHTTPS = true
        } label: {
            Label(copiedHTTPS ? "已复制 HTTPS 克隆地址" : "复制 HTTPS 克隆地址",
                  systemImage: copiedHTTPS ? "checkmark" : "link")
        }
        Button {
            UIPasteboard.general.string = ShareTools.sshCloneURL(repoFullName: repo.fullName)
            copiedSSH = true
        } label: {
            Label(copiedSSH ? "已复制 SSH 克隆地址" : "复制 SSH 克隆地址",
                  systemImage: copiedSSH ? "checkmark" : "key")
        }
        Button {
            if let url = DeepLinkParser.url(
                for: .repository(fullName: repo.fullName)) {
                UIPasteboard.general.string = url.absoluteString
                copiedDeepLink = true
            }
        } label: {
            Label(copiedDeepLink ? "已复制 PocketCommit 深链接"
                      : "复制 PocketCommit 深链接",
                  systemImage: copiedDeepLink ? "checkmark" : "arrow.up.forward.app")
        }
        if let url = repo.htmlUrl ?? ShareTools.repoWebURL(repoFullName: repo.fullName) {
            Link(destination: url) {
                Label("在 GitHub 网页打开", systemImage: "safari")
            }
            ShareLink(item: url) {
                Label("分享仓库链接", systemImage: "square.and.arrow.up")
            }
        }
    }
}
