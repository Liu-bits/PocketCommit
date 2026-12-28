import SwiftUI

/// Release 列表、资产下载（与 Actions 产物同一套选路径下载流程）、
/// 新建 / 编辑 / 删除 Release。
struct ReleasesView: View {
    let repo: Repository
    @EnvironmentObject var downloads: DownloadManager

    @State private var releases: [Release] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var showFolderPicker = false
    @State private var pendingAsset: ReleaseAsset?
    @State private var pendingRelease: Release?
    @State private var showCreate = false
    @State private var editingRelease: Release?
    @State private var releaseToDelete: Release?
    @State private var deletingID: Int?

    var body: some View {
        Group {
            if loading && releases.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载 Release…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if releases.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if releases.isEmpty {
                VStack(spacing: 16) {
                    EmptyStateView(icon: "shippingbox",
                                   title: "还没有 Release",
                                   message: "这个仓库还没有发布版本。点下面新建，或打 tag 发布后，IPA 等文件可以在这里选路径下载。")
                    Button {
                        showCreate = true
                    } label: {
                        Label("新建 Release", systemImage: "plus")
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                    .padding(.bottom, 32)
                }
            } else {
                List {
                    if let notice {
                        Section {
                            banner(notice, icon: "checkmark.circle.fill",
                                   color: Theme.green)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(
                                    top: 4, leading: 16,
                                    bottom: 4, trailing: 16))
                        }
                    }
                    if let errorMessage {
                        Section {
                            banner(errorMessage,
                                   icon: "exclamationmark.circle.fill",
                                   color: Theme.red)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(
                                    top: 4, leading: 16,
                                    bottom: 4, trailing: 16))
                        }
                    }
                    ForEach(releases) { release in
                        releaseCard(release)
                            .cardRow()
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreate = true
                } label: {
                    Label("新建 Release", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showCreate) {
            ReleaseEditorView(repo: repo, existing: nil) { created in
                notice = String(format: NSLocalizedString("已创建 Release %@", comment: ""),
                                created.tagName)
                Task { await load() }
            }
        }
        .sheet(item: $editingRelease) { release in
            ReleaseEditorView(repo: repo, existing: release) { updated in
                notice = String(format: NSLocalizedString("已更新 Release %@", comment: ""),
                                updated.tagName)
                Task { await load() }
            }
        }
        .confirmationDialog(
            releaseToDelete.map {
                String(format: NSLocalizedString("删除 Release %@？", comment: ""), $0.tagName)
            } ?? "",
            isPresented: Binding(get: { releaseToDelete != nil },
                                 set: { if !$0 { releaseToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除 Release", role: .destructive) {
                if let target = releaseToDelete {
                    Task { await deleteRelease(target) }
                }
                releaseToDelete = nil
            }
            Button("取消", role: .cancel) { releaseToDelete = nil }
        } message: {
            Text("只删这个 Release 和它的附件，不删 tag。")
        }
        .sheet(isPresented: $showFolderPicker, onDismiss: {
            pendingAsset = nil
            pendingRelease = nil
        }) {
            FolderPicker { url in
                if downloads.setDestination(url),
                   let asset = pendingAsset, let release = pendingRelease {
                    beginDownload(asset, release)
                }
                pendingAsset = nil
                pendingRelease = nil
            }
        }
    }

    private func banner(_ text: String, icon: String, color: Color)
        -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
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
    }

    /// 演示图版本卡：tag 蓝胶囊 + 标题 + 日期，说明、附件、操作都在卡内
    private func releaseCard(_ release: Release) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: release.tagName)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Theme.accent, in: Capsule())
                Text(release.name.flatMap { $0.isEmpty ? nil : $0 }
                     ?? release.tagName)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                if release.prerelease {
                    StatusBadge(text: "预发布", color: Theme.orange)
                }
                if release.draft {
                    StatusBadge(text: "草稿", color: Theme.textSecondary)
                }
                Spacer(minLength: 8)
                if let date = release.publishedAt {
                    Text(date, style: .relative)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if let body = release.body, !body.isEmpty {
                MarkdownText(text: body)
            }
            if release.assets.isEmpty {
                Text("这个版本没有附件")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            ForEach(release.assets) { asset in
                HStack(spacing: 12) {
                    Image(systemName: asset.name.lowercased().hasSuffix(".ipa")
                          ? "app.badge.fill" : "doc.fill")
                        .font(.body)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 38, height: 38)
                        .background(Theme.accent.opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: 11,
                                                         style: .continuous))
                        .decorativeAccessibility()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(asset.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(formatBytes(Int64(asset.size))) · \(asset.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button {
                        startDownload(asset, release)
                    } label: {
                        Label("下载", systemImage: "arrow.down.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 10) {
                Button {
                    editingRelease = release
                } label: {
                    Label("编辑", systemImage: "pencil")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                Button(role: .destructive) {
                    releaseToDelete = release
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(deletingID == release.id)
                Spacer(minLength: 0)
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            releases = try await GitHubAPI.shared.releases(repo: repo)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func deleteRelease(_ release: Release) async {
        guard deletingID == nil else { return }
        deletingID = release.id
        defer { deletingID = nil }
        do {
            try await GitHubAPI.shared.deleteRelease(repo: repo, releaseID: release.id)
            releases.removeAll { $0.id == release.id }
            notice = String(format: NSLocalizedString("已删除 Release %@", comment: ""),
                            release.tagName)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func startDownload(_ asset: ReleaseAsset, _ release: Release) {
        if !downloads.hasDestination {
            pendingAsset = asset
            pendingRelease = release
            showFolderPicker = true
        } else {
            beginDownload(asset, release)
        }
    }

    private func beginDownload(_ asset: ReleaseAsset, _ release: Release) {
        do {
            let request = try GitHubAPI.shared.releaseAssetDownloadRequest(
                repo: repo, assetID: asset.id)
            let isIPA = asset.name.lowercased().hasSuffix(".ipa")
            downloads.start(
                request: request,
                fileName: asset.name,
                source: String(format: NSLocalizedString("Release %@ · %@", comment: ""),
                               release.tagName, repo.name),
                extractIPA: false)
            notice = isIPA
                ? String(format: NSLocalizedString("开始下载 %@，到「下载」页看进度，完成后可分享给 SideStore", comment: ""), asset.name)
                : String(format: NSLocalizedString("开始下载 %@，到「下载」页看进度", comment: ""), asset.name)
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// 新建 / 编辑 Release 表单。
struct ReleaseEditorView: View {
    let repo: Repository
    let existing: Release?
    let onSaved: (Release) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var tag: String
    @State private var name: String
    @State private var releaseBody: String
    @State private var targetBranch: String
    @State private var draft: Bool
    @State private var prerelease: Bool
    @State private var saving = false
    @State private var errorMessage: String?

    init(repo: Repository, existing: Release?,
         onSaved: @escaping (Release) -> Void) {
        self.repo = repo
        self.existing = existing
        self.onSaved = onSaved
        _tag = State(initialValue: existing?.tagName ?? "")
        _name = State(initialValue: existing?.name ?? "")
        _releaseBody = State(initialValue: existing?.body ?? "")
        _targetBranch = State(initialValue: existing?.targetCommitish
                              ?? repo.defaultBranch)
        _draft = State(initialValue: existing?.draft ?? false)
        _prerelease = State(initialValue: existing?.prerelease ?? false)
    }

    private var tagValid: Bool { InputValidation.isValidTagName(tag) }

    var body: some View {
        NavigationStack {
            Form {
                Section("版本") {
                    TextField("Tag（如 v1.0.0）", text: $tag)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    if !tag.isEmpty && !tagValid {
                        Text("Tag 不合法：不能含空格和 ~ ^ : ? * [ \\")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    }
                    TextField("标题（可选）", text: $name)
                    if existing == nil {
                        TextField("目标分支（tag 不存在时从这里打）", text: $targetBranch)
                            .autocapitalization(.none)
                            .autocorrectionDisabled()
                    }
                }
                Section("发布说明") {
                    TextEditor(text: $releaseBody)
                        .frame(minHeight: 120)
                }
                Section("选项") {
                    Toggle("草稿", isOn: $draft)
                    Toggle("预发布", isOn: $prerelease)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle(existing == nil ? "新建 Release" : "编辑 Release")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving { ProgressView() } else { Text("保存").bold() }
                    }
                    .disabled(saving || !tagValid)
                }
            }
        }
    }

    private func save() async {
        guard tagValid, !saving else { return }
        saving = true
        errorMessage = nil
        defer { saving = false }
        let trimmedTag = tag.trimmingCharacters(in: .whitespaces)
        do {
            let saved: Release
            if let existing {
                saved = try await GitHubAPI.shared.updateRelease(
                    repo: repo, releaseID: existing.id, tag: trimmedTag,
                    name: name, body: releaseBody, draft: draft, prerelease: prerelease)
            } else {
                saved = try await GitHubAPI.shared.createRelease(
                    repo: repo, tag: trimmedTag, name: name, body: releaseBody,
                    targetBranch: targetBranch.trimmingCharacters(in: .whitespaces),
                    draft: draft, prerelease: prerelease)
            }
            onSaved(saved)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 演示图列表卡行：白 8% 玻璃感底 + 高光描边，圆角 16。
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
        .listRowInsets(EdgeInsets(top: 14, leading: 30,
                                  bottom: 14, trailing: 30))
    }
}
