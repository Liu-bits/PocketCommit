import SwiftUI

/// 讨论区列表。GitHub 讨论区只有 GraphQL 接口；
/// 仓库没开启讨论区时显示空状态并说明去网页开启，不刷错误。
struct DiscussionsView: View {
    let repo: Repository

    @State private var discussions: [DiscussionSummary] = []
    @State private var categories: [DiscussionCategory] = []
    @State private var selectedCategoryId: String?
    @State private var totalCount = 0
    @State private var hasNextPage = false
    @State private var endCursor: String?
    @State private var loading = true
    @State private var loadingMore = false
    @State private var notEnabled = false
    @State private var errorMessage: String?
    @State private var showCreate = false

    private var filtered: [DiscussionSummary] {
        guard let selectedCategoryId else { return discussions }
        return discussions.filter { $0.category?.id == selectedCategoryId }
    }

    var body: some View {
        Group {
            if loading && discussions.isEmpty {
                SkeletonListView()
            } else if notEnabled {
                EmptyStateView(
                    icon: "bubble.left.and.bubble.right",
                    title: "讨论区未开启",
                    message: "这个仓库还没有开启 GitHub 讨论区。仓库管理员可以在 GitHub 网页的仓库设置里开启 Discussions，开启后这里就能看和发讨论。")
            } else if discussions.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage, title: "讨论加载失败") {
                    Task { await load() }
                }
            } else if discussions.isEmpty {
                EmptyStateView(
                    icon: "bubble.left.and.bubble.right",
                    title: "还没有讨论",
                    message: "点右上角 + 发起第一条讨论。",
                    actionTitle: "新建讨论") {
                    showCreate = true
                }
            } else {
                List {
                    if !categories.isEmpty {
                        Section {
                            categoryChips
                                .listRowSeparator(.hidden)
                        }
                    }
                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(Theme.red)
                                .font(.subheadline)
                        }
                    }
                    Section {
                        if filtered.isEmpty {
                            Text("这个分类下还没有讨论")
                                .foregroundStyle(Theme.textSecondary)
                        }
                        ForEach(filtered) { discussion in
                            NavigationLink {
                                DiscussionDetailView(repo: repo,
                                                     summary: discussion)
                            } label: {
                                DiscussionRow(discussion: discussion)
                            }
                        }
                        if hasNextPage {
                            Button {
                                Task { await loadMore() }
                            } label: {
                                if loadingMore {
                                    HStack {
                                        ProgressView().controlSize(.small)
                                        Text("正在加载…")
                                    }
                                } else {
                                    Text(String(format: NSLocalizedString(
                                        "加载更多（共 %lld 条）", comment: ""),
                                        totalCount))
                                }
                            }
                            .disabled(loadingMore)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("讨论区")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreate = true
                } label: {
                    Image(systemName: "plus")
                }
                .iconButtonAccessibility("新建讨论")
                .disabled(notEnabled)
            }
        }
        .sheet(isPresented: $showCreate) {
            CreateDiscussionView(repo: repo, categories: categories) { created in
                discussions.insert(created, at: 0)
                totalCount += 1
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: NSLocalizedString("全部", comment: ""),
                     selected: selectedCategoryId == nil) {
                    selectedCategoryId = nil
                }
                ForEach(categories) { category in
                    chip(title: categoryLabel(category),
                         selected: selectedCategoryId == category.id) {
                        selectedCategoryId = category.id
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func categoryLabel(_ category: DiscussionCategory) -> String {
        if let emoji = category.emoji, !emoji.isEmpty {
            return "\(emoji) \(category.name)"
        }
        return category.name
    }

    private func chip(title: String, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassEffect(.regular.tint(selected
                                           ? Theme.accent.opacity(0.35)
                                           : Color.clear),
                             in: Capsule())
                .foregroundStyle(selected ? Theme.accent : Theme.textPrimary)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let page = try await GitHubAPI.shared.discussions(repo: repo)
            discussions = page.discussions
            totalCount = page.totalCount
            hasNextPage = page.hasNextPage
            endCursor = page.endCursor
            notEnabled = false
            errorMessage = nil
            // 分类拉不到不挡列表（筛选 chips 不显示即可），
            // 但新建讨论时会再拉一次并如实报错
            categories = (try? await GitHubAPI.shared
                .discussionCategories(repo: repo)) ?? categories
        } catch {
            if error.isCancellationError { return }
            if (error as? GitHubError)?.isNotFound == true {
                notEnabled = true
                discussions = []
                errorMessage = nil
            } else {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func loadMore() async {
        guard !loadingMore, hasNextPage, let endCursor else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await GitHubAPI.shared.discussions(
                repo: repo, after: endCursor)
            let known = Set(discussions.map(\.id))
            discussions.append(contentsOf: page.discussions.filter {
                !known.contains($0.id)
            })
            totalCount = page.totalCount
            hasNextPage = page.hasNextPage
            self.endCursor = page.endCursor
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct DiscussionRow: View {
    let discussion: DiscussionSummary

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CachedAsyncImage(url: discussion.author?.avatarUrl) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Circle().fill(Theme.surfaceElevated)
            }
            .frame(width: 36, height: 36)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(discussion.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text("#\(discussion.number)")
                    if let category = discussion.category {
                        Text(category.name)
                    }
                    if let author = discussion.author {
                        Text("@\(author.login)")
                    }
                    Text(discussion.updatedAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 8) {
                    Label("\(discussion.commentCount)",
                          systemImage: "text.bubble")
                    if let upvotes = discussion.upvoteCount, upvotes > 0 {
                        Label("\(upvotes)", systemImage: "arrow.up")
                    }
                    if discussion.hasAnswer {
                        StatusBadge(text: "已有答案", color: Theme.green)
                    }
                    if discussion.isClosed {
                        StatusBadge(text: "已关闭", color: Theme.textSecondary)
                    }
                    if discussion.isLocked {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(Theme.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 新建讨论：必须选分类；分类还没拉到时在这里拉，
/// 拉不到如实报错，不给假表单。
struct CreateDiscussionView: View {
    let repo: Repository
    var categories: [DiscussionCategory]
    var onCreated: (DiscussionSummary) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var loadedCategories: [DiscussionCategory] = []
    @State private var categoryId: String?
    @State private var title = ""
    @State private var bodyText = ""
    @State private var loadingCategories = false
    @State private var sending = false
    @State private var errorMessage: String?

    private var allCategories: [DiscussionCategory] {
        loadedCategories.isEmpty ? categories : loadedCategories
    }

    private var canSend: Bool {
        !sending && categoryId != nil
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("分类") {
                    if loadingCategories {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("正在加载分类…")
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } else if allCategories.isEmpty {
                        Text("没有可用分类，仓库可能还没开启讨论区或没建分类。")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Picker("分类", selection: $categoryId) {
                            ForEach(allCategories) { category in
                                Text(categoryLabel(category))
                                    .tag(Optional(category.id))
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                Section("标题") {
                    TextField("讨论标题", text: $title)
                }
                Section("正文") {
                    TextField("写下想讨论的内容，支持 Markdown…",
                              text: $bodyText, axis: .vertical)
                        .lineLimit(5...14)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(Theme.red)
                            .font(.subheadline)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("新建讨论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await send() }
                    } label: {
                        if sending {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("发布")
                        }
                    }
                    .disabled(!canSend)
                }
            }
            .interactiveDismissDisabled(sending)
            .task { await loadCategoriesIfNeeded() }
        }
    }

    private func categoryLabel(_ category: DiscussionCategory) -> String {
        if let emoji = category.emoji, !emoji.isEmpty {
            return "\(emoji) \(category.name)"
        }
        return category.name
    }

    private func loadCategoriesIfNeeded() async {
        if categoryId == nil { categoryId = allCategories.first?.id }
        guard allCategories.isEmpty else { return }
        loadingCategories = true
        defer { loadingCategories = false }
        do {
            loadedCategories = try await GitHubAPI.shared
                .discussionCategories(repo: repo)
            if categoryId == nil { categoryId = loadedCategories.first?.id }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? GitHubError)?.isNotFound == true
                ? NSLocalizedString("讨论区未开启", comment: "")
                : ((error as? LocalizedError)?.errorDescription
                   ?? error.localizedDescription)
        }
    }

    private func send() async {
        guard canSend, let categoryId else { return }
        sending = true
        defer { sending = false }
        do {
            let created = try await GitHubAPI.shared.createDiscussion(
                repo: repo, categoryId: categoryId,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                body: bodyText.trimmingCharacters(in: .whitespacesAndNewlines))
            onCreated(created)
            dismiss()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 讨论详情：正文 Markdown 渲染、评论与回复、发评论/回复。
struct DiscussionDetailView: View {
    let repo: Repository
    let summary: DiscussionSummary

    @State private var detail: DiscussionDetail?
    @State private var comments: [DiscussionCommentItem] = []
    @State private var totalComments = 0
    @State private var hasNextPage = false
    @State private var endCursor: String?
    @State private var loading = true
    @State private var loadingMore = false
    @State private var draft = ""
    @State private var replyTarget: DiscussionCommentItem?
    @State private var sending = false
    @State private var errorMessage: String?
    @State private var notice: String?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if loading && detail == nil {
                    SkeletonListView()
                } else if detail == nil, let errorMessage {
                    ErrorRetryView(message: errorMessage,
                                   title: "讨论加载失败") {
                        Task { await load() }
                    }
                } else {
                    List {
                        Section {
                            header
                        }
                        if let notice {
                            Section {
                                Text(notice)
                                    .foregroundStyle(Theme.green)
                                    .font(.subheadline)
                            }
                        }
                        if let errorMessage {
                            Section {
                                Text(errorMessage)
                                    .foregroundStyle(Theme.red)
                                    .font(.subheadline)
                            }
                        }
                        Section {

                            if comments.isEmpty {
                                Text("还没有评论，来发表第一条。")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ForEach(comments) { comment in
                                DiscussionCommentRow(
                                    comment: comment,
                                    onReply: {
                                        replyTarget = comment
                                    })
                            }
                            if hasNextPage {
                                Button {
                                    Task { await loadMore() }
                                } label: {
                                    if loadingMore {
                                        HStack {
                                            ProgressView().controlSize(.small)
                                            Text("正在加载…")
                                        }
                                    } else {
                                        Text("加载更多评论")
                                    }
                                }
                                .disabled(loadingMore)
                            }
                        } header: {
                            Text(String(format: NSLocalizedString(
                                "评论（%lld）", comment: ""), totalComments))
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            composer
        }
        .appBackground()
        .navigationTitle("#\(summary.number)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = detail?.url ?? summary.url {
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: url) {
                        Image(systemName: "safari")
                    }
                    .iconButtonAccessibility("在 GitHub 网页打开")
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    @ViewBuilder
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(detail?.title ?? summary.title)
                .font(.title3.bold())
                .foregroundStyle(Theme.textPrimary)
            HStack(spacing: 8) {
                if let category = detail?.category ?? summary.category {
                    StatusBadge(text: LocalizedStringKey(category.name),
                                color: Theme.accent)
                }
                if (detail?.hasAnswer ?? summary.hasAnswer) {
                    StatusBadge(text: "已有答案", color: Theme.green)
                }
                if (detail?.isClosed ?? summary.isClosed) {
                    StatusBadge(text: "已关闭", color: Theme.textSecondary)
                }
                if (detail?.isLocked ?? summary.isLocked) {
                    StatusBadge(text: "已锁定", color: Theme.orange)
                }
            }
            HStack(spacing: 8) {
                CachedAsyncImage(url: (detail?.author ?? summary.author)?.avatarUrl) {
                    image in image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Theme.surfaceElevated)
                }
                .frame(width: 24, height: 24)
                .clipShape(Circle())
                if let author = detail?.author ?? summary.author {
                    Text("@\(author.login)")
                }
                Text(summary.createdAt, style: .relative)
                if let upvotes = detail?.upvoteCount ?? summary.upvoteCount,
                   upvotes > 0 {
                    Label("\(upvotes)", systemImage: "arrow.up")
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)

            if let body = detail?.body, !body.isEmpty {
                MarkdownPreview(text: body, embedded: true)
            } else if detail != nil {
                Text("（没有正文）")
                    .foregroundStyle(Theme.textSecondary)
                    .font(.subheadline)
            }
        }
        .padding(.vertical, 4)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if detail?.isLocked == true {
                Label("讨论已锁定，只有对仓库有写权限的人能评论。",
                      systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.orange)
            }
            if let replyTarget {
                HStack(spacing: 6) {
                    Text(String(format: NSLocalizedString(
                        "回复 @%@ 的评论", comment: ""),
                        replyTarget.author?.login ?? ""))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    Button {
                        self.replyTarget = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .iconButtonAccessibility("取消回复")
                    Spacer()
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField(replyTarget == nil ? "写一条评论…" : "写回复…",
                          text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .cardStyle(cornerRadius: 18)
                Button {
                    Task { await send() }
                } label: {
                    if sending {
                        ProgressView()
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.green)
                .iconButtonAccessibility("发送评论")
                .disabled(sending || detail == nil
                          || draft.trimmingCharacters(
                            in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let result = try await GitHubAPI.shared.discussion(
                repo: repo, number: summary.number)
            detail = result.detail
            comments = result.comments.comments
            totalComments = result.comments.totalCount
            hasNextPage = result.comments.hasNextPage
            endCursor = result.comments.endCursor
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !loadingMore, hasNextPage, let endCursor else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let result = try await GitHubAPI.shared.discussion(
                repo: repo, number: summary.number,
                commentsAfter: endCursor)
            let known = Set(comments.map(\.id))
            comments.append(contentsOf: result.comments.comments.filter {
                !known.contains($0.id)
            })
            totalComments = result.comments.totalCount
            hasNextPage = result.comments.hasNextPage
            self.endCursor = result.comments.endCursor
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func send() async {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !sending, let detail else { return }
        sending = true
        defer { sending = false }
        do {
            try await GitHubAPI.shared.addDiscussionComment(
                discussionId: detail.id, body: body,
                replyToId: replyTarget?.id)
            draft = ""
            let wasReply = replyTarget != nil
            replyTarget = nil
            notice = wasReply
                ? NSLocalizedString("回复已发表", comment: "")
                : NSLocalizedString("评论已发表", comment: "")
            errorMessage = nil
            await load()
        } catch {
            if error.isCancellationError { return }
            // 发送失败保留输入文字，不吞
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct DiscussionCommentRow: View {
    let comment: DiscussionCommentItem
    var onReply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            commentHeader(author: comment.author, date: comment.createdAt,
                          isAnswer: comment.isAnswer == true,
                          upvotes: comment.upvoteCount)
            MarkdownText(text: comment.body)
            Button {
                onReply()
            } label: {
                Label("回复", systemImage: "arrowshape.turn.up.left")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)

            ForEach(comment.replyList) { reply in
                VStack(alignment: .leading, spacing: 6) {
                    commentHeader(author: reply.author, date: reply.createdAt,
                                  isAnswer: reply.isAnswer == true,
                                  upvotes: nil)
                    MarkdownText(text: reply.body)
                }
                .padding(.leading, 16)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.border)
                        .frame(width: 2)
                }
            }
            if comment.hasMoreReplies {
                Text(String(format: NSLocalizedString(
                    "还有 %lld 条回复未显示，可到 GitHub 网页查看", comment: ""),
                    comment.replyTotal - comment.replyList.count))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, 16)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func commentHeader(author: DiscussionAuthor?, date: Date,
                               isAnswer: Bool, upvotes: Int?) -> some View {
        HStack(spacing: 8) {
            CachedAsyncImage(url: author?.avatarUrl) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Circle().fill(Theme.surfaceElevated)
            }
            .frame(width: 24, height: 24)
            .clipShape(Circle())
            if let author {
                Text("@\(author.login)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            Text(date, style: .relative)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            if isAnswer {
                StatusBadge(text: "答案", color: Theme.green)
            }
            if let upvotes, upvotes > 0 {
                Label("\(upvotes)", systemImage: "arrow.up")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}
