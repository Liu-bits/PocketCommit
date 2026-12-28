import SwiftUI
import UIKit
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
            .scrollContentBackground(.hidden)
            .background(PocketBackground())
            .tint(PocketPalette.blue)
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

/// 草稿箱：所有仓库/分支的未提交草稿集中查看、丢弃、跳转编辑，
/// 以及整包导出/导入（换手机、重装后恢复未提交改动）。
struct DraftsInboxView: View {
    @EnvironmentObject var drafts: DraftStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var groupToDiscard: DraftGroup?
    @State private var changeToDiscard: DraftChange?
    @State private var opening: DraftChange?
    @State private var openedTarget: DraftTarget?
    @State private var exportData: Data?
    @State private var exportFilename = "pocketcommit-drafts.json"
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var pendingBundle: DraftBundle?
    @State private var showImportPreview = false
    @State private var shareItem: ShareURLItem?
    @State private var transferMessage: String?

    struct ShareURLItem: Identifiable {
        let url: URL
        var id: String { url.path }
    }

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
                               message: "在文件里编辑并存草稿后，未提交的改动会集中出现在这里。也可以导入之前导出的草稿包恢复。",
                               actionTitle: "导入草稿包",
                               actionIcon: "square.and.arrow.down") {
                    showImporter = true
                }
            } else {
                List {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.changes) { change in
                                Button {
                                    Task { await open(change) }
                                } label: {
                                    HStack(spacing: 12) {
                                        ColoredIconSquare(
                                            icon: icon(for: change.kind),
                                            color: color(for: change.kind),
                                            size: 34)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(verbatim: change.path)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(Theme.textPrimary)
                                                .lineLimit(1)
                                            Text("\(change.kind.label) · \(change.updatedAt.formatted(.relative(presentation: .named)))")
                                                .font(.caption)
                                                .foregroundStyle(Theme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 8)
                                        if opening?.id == change.id {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Image(systemName: "chevron.right")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(Theme.textSecondary.opacity(0.6))
                                                .decorativeAccessibility()
                                        }
                                    }
                                    .padding(.vertical, 4)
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
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PocketPalette.blue)
                                    .decorativeAccessibility()
                                Text(verbatim: "\(group.repoFullName) · \(group.branch)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Menu {
                                    Button {
                                        startExport(group.changes,
                                                    repoFullName: group.repoFullName)
                                    } label: {
                                        Label("导出这一组", systemImage: "square.and.arrow.up")
                                    }
                                    Button {
                                        startShare(group.changes,
                                                   repoFullName: group.repoFullName)
                                    } label: {
                                        Label("分享这一组", systemImage: "square.and.arrow.up.on.square")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                }
                                .iconButtonAccessibility("这一组的草稿操作")
                                Button("全部丢弃", role: .destructive) {
                                    groupToDiscard = group
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .listRowBackground(PocketPalette.card(colorScheme))
                .scrollContentBackground(.hidden)
            }
        }
        .background(PocketBackground())
        .tint(PocketPalette.blue)
        .navigationTitle("草稿箱")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入草稿包", systemImage: "square.and.arrow.down")
                    }
                    Divider()
                    Button {
                        startExport(drafts.changes, repoFullName: nil)
                    } label: {
                        Label("导出全部草稿", systemImage: "square.and.arrow.up")
                    }
                    .disabled(drafts.changes.isEmpty)
                    Button {
                        startShare(drafts.changes, repoFullName: nil)
                    } label: {
                        Label("分享全部草稿包", systemImage: "square.and.arrow.up.on.square")
                    }
                    .disabled(drafts.changes.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .iconButtonAccessibility("草稿导入导出")
            }
        }
        .fileExporter(isPresented: $showExporter,
                      document: RawFileDocument(data: exportData ?? Data()),
                      contentType: .json,
                      defaultFilename: exportFilename) { result in
            if case .failure(let error) = result {
                transferMessage = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showImportPreview) {
            if let pendingBundle {
                DraftImportPreviewView(
                    bundle: pendingBundle,
                    existingCount: drafts.changes.count,
                    conflictCount: DraftTransferLogic.conflictCount(
                        incoming: pendingBundle.changes,
                        existing: drafts.changes)) { strategy in
                    applyImport(pendingBundle, strategy: strategy)
                }
            }
        }
        .sheet(item: $shareItem) { item in
            DraftShareSheet(url: item.url)
        }
        .alert("草稿导入导出", isPresented: Binding(
            get: { transferMessage != nil },
            set: { if !$0 { transferMessage = nil } })) {
            Button("好", role: .cancel) { transferMessage = nil }
        } message: {
            Text(transferMessage ?? "")
        }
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

    private func color(for kind: DraftChange.Kind) -> Color {
        switch kind {
        case .create: return Color(red: 0.38, green: 0.82, blue: 0.55)
        case .modify: return PocketPalette.blue
        case .delete: return Theme.red
        case .rename: return Color(red: 0.75, green: 0.35, blue: 0.95)
        case .copy: return Color(red: 0.98, green: 0.62, blue: 0.16)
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

    // MARK: 导出 / 导入

    private func startExport(_ changes: [DraftChange], repoFullName: String?) {
        guard !changes.isEmpty,
              let data = DraftTransferLogic.encode(changes) else {
            transferMessage = NSLocalizedString("没有可导出的草稿。", comment: "")
            return
        }
        exportData = data
        exportFilename = DraftTransferLogic.fileName(repoFullName: repoFullName)
        showExporter = true
    }

    private func startShare(_ changes: [DraftChange], repoFullName: String?) {
        guard !changes.isEmpty,
              let data = DraftTransferLogic.encode(changes) else {
            transferMessage = NSLocalizedString("没有可导出的草稿。", comment: "")
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                DraftTransferLogic.fileName(repoFullName: repoFullName))
        do {
            try data.write(to: url, options: [.atomic])
            shareItem = ShareURLItem(url: url)
        } catch {
            transferMessage = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            transferMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                transferMessage = NSLocalizedString(
                    "读不到这个文件，换个位置再试。", comment: "")
                return
            }
            switch DraftTransferLogic.decode(data) {
            case .failure(let error):
                transferMessage = error.errorDescription
            case .success(let bundle):
                pendingBundle = bundle
                showImportPreview = true
            }
        }
    }

    private func applyImport(_ bundle: DraftBundle,
                             strategy: DraftImportStrategy) {
        let plan = DraftTransferLogic.plan(incoming: bundle.changes,
                                           existing: drafts.changes,
                                           strategy: strategy)
        drafts.replaceAll(plan.result)
        pendingBundle = nil
        transferMessage = String(format: NSLocalizedString(
            "导入完成：新增 %lld 条，跳过 %lld 条，草稿箱共 %lld 条。",
            comment: ""), plan.addedCount, plan.skippedCount, plan.result.count)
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

/// 导入预览：先看清草稿包里有什么、与本机冲突多少，再选导入方式。
/// 替换全部是破坏性的，必须二次确认；合并/跳过不丢本机草稿。
struct DraftImportPreviewView: View {
    let bundle: DraftBundle
    let existingCount: Int
    let conflictCount: Int
    let onImport: (DraftImportStrategy) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var confirmReplace = false

    private var folded: [DraftChange] {
        DraftTransferLogic.folded(bundle.changes)
    }
    private var groups: [DraftGroup] { DraftGrouping.groups(from: folded) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("导出时间",
                                   value: bundle.exportedAt.formatted(
                                    date: .abbreviated, time: .shortened))
                    LabeledContent("草稿包条数",
                                   value: "\(folded.count)")
                    LabeledContent("本机现有草稿",
                                   value: "\(existingCount)")
                    LabeledContent("冲突条数",
                                   value: "\(conflictCount)")
                    Text("冲突指同一仓库、同一分支、同一路径本机已有草稿。导入只动本机草稿箱，不会提交到远程。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Section("草稿包内容") {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(group.repoFullName) · \(group.branch)")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textPrimary)
                            Text(String(format: NSLocalizedString(
                                "%lld 条", comment: ""), group.changes.count))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                Section("导入方式") {
                    Button {
                        onImport(.merge)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 12) {
                                ColoredIconSquare(icon: "arrow.triangle.merge",
                                                  color: PocketPalette.blue)
                                Text("合并导入")
                                    .foregroundStyle(Theme.textPrimary)
                            }
                            Text("冲突的以草稿包为准折叠，本机其它草稿保留。")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Button {
                        onImport(.skipConflicts)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 12) {
                                ColoredIconSquare(
                                    icon: "forward.end.fill",
                                    color: Color(red: 0.98, green: 0.62, blue: 0.16))
                                Text("跳过冲突")
                                    .foregroundStyle(Theme.textPrimary)
                            }
                            Text("只导入本机没有的，冲突的保持本机版本。")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Button(role: .destructive) {
                        confirmReplace = true
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 12) {
                                ColoredIconSquare(icon: "arrow.2.squarepath",
                                                  color: Theme.red)
                                Text("替换全部草稿")
                                    .foregroundStyle(Theme.red)
                            }
                            Text("丢弃本机全部草稿，只留草稿包里的。")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listRowBackground(PocketPalette.card(colorScheme))
            .scrollContentBackground(.hidden)
            .background(PocketBackground())
            .tint(PocketPalette.blue)
            .navigationTitle("导入草稿包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .confirmationDialog("替换全部草稿？", isPresented: $confirmReplace,
                                titleVisibility: .visible) {
                Button("替换全部", role: .destructive) {
                    onImport(.replaceAll)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本机现有草稿会被丢弃，只留草稿包里的。远程仓库不受影响。")
            }
        }
    }
}

/// 系统分享面板（分享草稿包文件用）。
struct DraftShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController,
                                context: Context) {}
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
