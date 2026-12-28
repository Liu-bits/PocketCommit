import SwiftUI

struct GistsView: View {
    enum Scope: String, CaseIterable {
        case mine, starred
        var title: LocalizedStringKey { self == .mine ? "我的" : "已星标" }
    }
    @State private var scope: Scope = .mine
    @State private var gists: [Gist] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var showEditor = false
    @State private var editing: Gist?
    @State private var toDelete: Gist?
    @State private var deletingID: String?
    @State private var unstarringID: String?

    var body: some View {
        Group {
            if loading && gists.isEmpty {
                SkeletonListView()
            } else if gists.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    loading = true
                    Task { await load() }
                }
            } else if gists.isEmpty {
                if scope == .mine {
                    EmptyStateView(icon: "doc.text",
                                   title: "还没有 Gist",
                                   message: "点右上角加号，建第一个代码片段。",
                                   actionTitle: "新建 Gist") {
                        showEditor = true
                    }
                } else {
                    EmptyStateView(icon: "star",
                                   title: "还没有星标的 Gist",
                                   message: "打开一个 Gist 点星标，就会收进这里。")
                }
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
                            if scope == .mine {
                                Button(role: .destructive) { toDelete = gist } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                .disabled(deletingID == gist.id)
                                Button { editing = gist } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                            } else {
                                Button { Task { await unstar(gist) } } label: {
                                    Label("取消星标", systemImage: "star.slash")
                                }
                                .disabled(unstarringID == gist.id)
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
        .safeAreaInset(edge: .top) {
            Picker("范围", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityLabel("Gist 范围")
        }
        .onChange(of: scope) { _, _ in
            loading = true
            gists = []
            errorMessage = nil
            Task { await load() }
        }
        .toolbar {
            Button { showEditor = true } label: { Image(systemName: "plus") }
                .iconButtonAccessibility("新建 Gist")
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
            get: { errorMessage != nil && !gists.isEmpty },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task { await load() }
    }

    private func load() async {
        let requested = scope
        do {
            let loaded = requested == .mine
                ? try await GitHubAPI.shared.gists()
                : try await GitHubAPI.shared.starredGists()
            // 切范围后旧请求回来不许覆盖新范围的列表
            guard requested == scope else { return }
            gists = loaded; errorMessage = nil
        }
        catch { if !error.isCancellationError { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
        loading = false
    }

    private func unstar(_ gist: Gist) async {
        guard unstarringID == nil else { return }
        unstarringID = gist.id
        defer { unstarringID = nil }
        do {
            try await GitHubAPI.shared.unstarGist(id: gist.id)
            gists.removeAll { $0.id == gist.id }
        }
        catch { if !error.isCancellationError { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
    }

    private func delete(_ gist: Gist) async {
        guard deletingID == nil else { return }
        deletingID = gist.id
        defer { deletingID = nil }
        do { try await GitHubAPI.shared.deleteGist(id: gist.id); await load() }
        catch { if !error.isCancellationError { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
    }
}

struct GistDetailView: View {
    let gistID: String
    @EnvironmentObject private var auth: AuthService
    @State private var gist: Gist?
    @State private var errorMessage: String?
    @State private var isStarred: Bool?
    @State private var starBusy = false
    @State private var forkBusy = false
    @State private var forkedGist: Gist?
    @State private var comments: [GistComment] = []
    @State private var commentsLoading = true
    @State private var commentsError: String?
    @State private var draft = ""
    @State private var sending = false
    @State private var editingComment: GistComment?
    @State private var editDraft = ""
    @State private var savingEdit = false
    @State private var toDeleteComment: GistComment?
    @State private var deletingCommentID: Int?

    private var isOwn: Bool {
        GistLogic.isOwnGist(ownerLogin: gist?.owner?.login,
                            myLogin: auth.user?.login)
    }

    var body: some View {
        ScrollView {
            if let gist {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        StatusBadge(text: gist.isPublic ? "公开" : "私密",
                                    color: gist.isPublic ? Theme.green : Theme.orange)
                        if let owner = gist.owner {
                            Text(verbatim: "@\(owner.login)")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Text(gist.updatedAt, style: .relative)
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    if let description = gist.description, !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    ForEach(gist.sortedFiles) { file in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(file.filename, systemImage: "doc.text")
                                .font(.subheadline.weight(.semibold))
                            if file.truncated == true {
                                Text("文件太大了，这里只显示了开头一部分")
                                    .font(.caption)
                                    .foregroundStyle(Theme.orange)
                            }
                            ScrollView(.horizontal) {
                                Text(file.content ?? NSLocalizedString("（无内容）", comment: ""))
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(14).cardStyle()
                    }
                    commentsSection
                }
                .padding(16)
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else {
                ProgressView().padding(.top, 60)
            }
        }
        .appBackground()
        .navigationTitle(gist?.title ?? "Gist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let gist {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { Task { await toggleStar() } } label: {
                        if starBusy {
                            ProgressView()
                        } else {
                            Image(systemName: isStarred == true ? "star.fill" : "star")
                        }
                    }
                    .disabled(starBusy || isStarred == nil)
                    .iconButtonAccessibility(isStarred == true ? "取消星标" : "星标")
                    .accessibilityValue(isStarred == true ? "已星标" : "未星标")
                    if !isOwn {
                        Button { Task { await fork() } } label: {
                            if forkBusy {
                                ProgressView()
                            } else {
                                Image(systemName: "tuningfork")
                            }
                        }
                        .disabled(forkBusy)
                        .iconButtonAccessibility("Fork 这个 Gist")
                    }
                    if let url = gist.htmlUrl {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .iconButtonAccessibility("分享")
                    }
                }
            }
        }
        .sheet(item: $forkedGist) { forked in
            NavigationStack { GistDetailView(gistID: forked.id) }
        }
        .sheet(item: $editingComment) { comment in
            NavigationStack {
                Form {
                    Section("评论") {
                        TextEditor(text: $editDraft)
                            .frame(minHeight: 120)
                    }
                    if let commentsError {
                        Section { Text(verbatim: commentsError).foregroundStyle(Theme.red) }
                    }
                }
                .navigationTitle("编辑评论")
                .navigationBarTitleDisplayMode(.inline)
                .interactiveDismissDisabled(savingEdit)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { editingComment = nil }
                            .disabled(savingEdit)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(savingEdit ? "保存中…" : "保存") {
                            Task { await saveEdit(comment) }
                        }
                        .disabled(savingEdit
                                  || !GistLogic.isValidCommentBody(editDraft))
                    }
                }
            }
        }
        .confirmationDialog("删除这条评论？", isPresented: Binding(
            get: { toDeleteComment != nil },
            set: { if !$0 { toDeleteComment = nil } }),
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let comment = toDeleteComment {
                    Task { await deleteComment(comment) }
                }
                toDeleteComment = nil
            }
            Button("取消", role: .cancel) { toDeleteComment = nil }
        } message: { Text("删掉后找不回来。") }
        .alert("出错了", isPresented: Binding(
            get: { errorMessage != nil && gist != nil },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task { await load() }
    }

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("评论").font(.headline).headingAccessibility()
            if commentsLoading {
                ProgressView()
            } else if comments.isEmpty, let commentsError {
                ErrorRetryView(message: commentsError) {
                    commentsLoading = true
                    Task { await loadComments() }
                }
            } else if comments.isEmpty {
                Text("还没有评论，来写第一条。")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(comments) { comment in
                    commentRow(comment)
                }
                if let commentsError {
                    Text(verbatim: commentsError)
                        .font(.caption).foregroundStyle(Theme.red)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $draft)
                    .frame(minHeight: 72)
                    .overlay(alignment: .topLeading) {
                        if draft.isEmpty {
                            Text("写评论，支持 Markdown…")
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.top, 8).padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("写评论")
                HStack {
                    Spacer()
                    Button {
                        Task { await sendComment() }
                    } label: {
                        if sending {
                            ProgressView()
                        } else {
                            Label("发表评论", systemImage: "paperplane")
                        }
                    }
                    .buttonStyle(.glass)
                    .frame(minHeight: 44)
                    .disabled(sending || !GistLogic.isValidCommentBody(draft))
                }
            }
            .padding(14).cardStyle()
        }
    }

    private func commentRow(_ comment: GistComment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CachedAsyncImage(url: comment.user?.avatarUrl) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "person.crop.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(width: 28, height: 28)
                .clipShape(Circle())
                .decorativeAccessibility()
                Text(verbatim: comment.user?.login
                     ?? NSLocalizedString("已注销用户", comment: ""))
                    .font(.subheadline.weight(.semibold))
                Text(comment.createdAt, style: .relative)
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                if comment.isEdited {
                    Text("已编辑").font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if GistLogic.canModify(comment: comment,
                                       myLogin: auth.user?.login) {
                    Menu {
                        Button {
                            editDraft = comment.body
                            commentsError = nil
                            editingComment = comment
                        } label: { Label("编辑", systemImage: "pencil") }
                        Button(role: .destructive) {
                            toDeleteComment = comment
                        } label: { Label("删除", systemImage: "trash") }
                            .disabled(deletingCommentID == comment.id)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .iconButtonAccessibility("评论操作")
                }
            }
            MarkdownPreview(text: comment.body, embedded: true)
        }
        .padding(14).cardStyle()
    }

    private func load() async {
        do {
            gist = try await GitHubAPI.shared.gist(id: gistID)
            errorMessage = nil
        } catch {
            if !error.isCancellationError {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
            return
        }
        async let star: Void = loadStar()
        async let list: Void = loadComments()
        _ = await (star, list)
    }

    private func loadStar() async {
        // 星标状态拉不到就不给点（isStarred 为 nil 时按钮禁用），不假装未星标
        isStarred = try? await GitHubAPI.shared.isGistStarred(id: gistID)
    }

    private func loadComments() async {
        do {
            comments = GistLogic.sortedComments(
                try await GitHubAPI.shared.gistComments(id: gistID))
            commentsError = nil
        } catch {
            if !error.isCancellationError {
                commentsError = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
        commentsLoading = false
    }

    private func toggleStar() async {
        guard let current = isStarred, !starBusy else { return }
        starBusy = true
        defer { starBusy = false }
        do {
            if current {
                try await GitHubAPI.shared.unstarGist(id: gistID)
            } else {
                try await GitHubAPI.shared.starGist(id: gistID)
            }
            isStarred = !current
        } catch {
            if !error.isCancellationError {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func fork() async {
        guard !forkBusy else { return }
        forkBusy = true
        defer { forkBusy = false }
        do {
            forkedGist = try await GitHubAPI.shared.forkGist(id: gistID)
        } catch {
            if !error.isCancellationError {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func sendComment() async {
        guard GistLogic.isValidCommentBody(draft), !sending else { return }
        sending = true
        defer { sending = false }
        do {
            let created = try await GitHubAPI.shared.createGistComment(
                id: gistID, body: GistLogic.trimmedBody(draft))
            comments = GistLogic.sortedComments(comments + [created])
            draft = ""
            commentsError = nil
        } catch {
            // 发送失败保留已输入文字，不让用户重打
            if !error.isCancellationError {
                commentsError = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func saveEdit(_ comment: GistComment) async {
        guard GistLogic.isValidCommentBody(editDraft), !savingEdit else { return }
        savingEdit = true
        defer { savingEdit = false }
        do {
            let updated = try await GitHubAPI.shared.updateGistComment(
                id: gistID, commentID: comment.id,
                body: GistLogic.trimmedBody(editDraft))
            comments = GistLogic.sortedComments(
                comments.map { $0.id == updated.id ? updated : $0 })
            editingComment = nil
            commentsError = nil
        } catch {
            if !error.isCancellationError {
                commentsError = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func deleteComment(_ comment: GistComment) async {
        guard deletingCommentID == nil else { return }
        deletingCommentID = comment.id
        defer { deletingCommentID = nil }
        do {
            try await GitHubAPI.shared.deleteGistComment(
                id: gistID, commentID: comment.id)
            comments.removeAll { $0.id == comment.id }
        } catch {
            if !error.isCancellationError {
                commentsError = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

struct GistEditorView: View {
    let existing: Gist?
    let onSaved: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var description = ""
    @State private var isPublic = false
    struct FileDraft: Identifiable {
        let id = UUID()
        var name: String
        var content: String
        /// 编辑已有 Gist 时的原文件名；改名要靠它告诉 GitHub 旧名
        var originalName: String? = nil
    }
    @State private var files: [FileDraft] = [FileDraft(name: "", content: "")]
    @State private var removedNames: [String] = []
    @State private var loaded = false
    @State private var saving = false
    @State private var errorMessage: String?

    private var valid: Bool {
        let names = files.map { $0.name.trimmingCharacters(in: .whitespaces) }
        return !files.isEmpty
            && (existing == nil || loaded)
            && files.allSatisfy {
                InputValidation.isValidGistFilename($0.name) && !$0.content.isEmpty
            }
            && Set(names).count == files.count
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
                                if let original = files[i].originalName {
                                    removedNames.append(original)
                                }
                                files.remove(at: i)
                            }
                        }
                    }
                }
                Section {
                    Button("加一个文件") { files.append(FileDraft(name: "", content: "")) }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.red) }
                }
            }
            .navigationTitle(existing == nil ? "新建 Gist" : "编辑 Gist")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .overlay {
                if existing != nil && !loaded && errorMessage == nil {
                    ProgressView()
                }
            }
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
        description = existing.description ?? ""
        isPublic = existing.isPublic
        do {
            let full = try await GitHubAPI.shared.gist(id: existing.id)
            files = full.sortedFiles.map {
                FileDraft(name: $0.filename, content: $0.content ?? "",
                          originalName: $0.filename)
            }
            if files.isEmpty { files = [FileDraft(name: "", content: "")] }
            loaded = true
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func save() async {
        guard valid, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            if let existing {
                var payload: [(name: String, newName: String?, content: String?)] =
                    files.map { file in
                        let name = file.name.trimmingCharacters(in: .whitespaces)
                        // 改名：以原名定位、newName 给新名；不然旧文件会留着变复制
                        return (file.originalName ?? name,
                                file.originalName == name ? nil : name,
                                file.content)
                    }
                payload += removedNames.map { ($0, nil, nil) }
                _ = try await GitHubAPI.shared.updateGist(
                    id: existing.id, description: description, files: payload)
            } else {
                _ = try await GitHubAPI.shared.createGist(
                    description: description, isPublic: isPublic,
                    files: files.map {
                        ($0.name.trimmingCharacters(in: .whitespaces), $0.content)
                    })
            }
            await onSaved()
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
