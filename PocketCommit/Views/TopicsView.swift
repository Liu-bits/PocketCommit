import SwiftUI

/// 话题探索：常用话题点选 + 手输话题，按话题找仓库。
struct TopicsExploreView: View {
    @State private var customTopic = ""
    @State private var openTopic = ""
    @State private var showCustomTopic = false

    private var customValid: Bool { TopicsLogic.isValid(customTopic) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("按话题找仓库，点一个话题看看这个方向最受欢迎的项目。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110),
                                              spacing: 10)],
                          spacing: 10) {
                    ForEach(TopicsLogic.popular, id: \.self) { topic in
                        NavigationLink {
                            TopicReposView(topic: topic)
                        } label: {
                            Label(topic, systemImage: "tag")
                                .font(.subheadline)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.glass)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("其他话题")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 8) {
                        TextField("输入话题名，如 swiftui", text: $customTopic)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { openCustom() }
                            .padding(10)
                            .background(Theme.surface,
                                        in: RoundedRectangle(cornerRadius: 12))
                        Button("打开") { openCustom() }
                            .buttonStyle(.glassProminent)
                            .disabled(!customValid)
                    }
                    if !customTopic.isEmpty && !customValid {
                        Text("话题名只能是小写字母、数字和连字符，最长 50 个字符。")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    } else {
                        Text("空格和下划线会自动转成连字符，如 machine learning。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(14)
                .cardStyle()
            }
            .padding(16)
        }
        .appBackground()
        .navigationTitle("话题探索")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showCustomTopic) {
            TopicReposView(topic: openTopic)
        }
    }

    private func openCustom() {
        guard customValid else { return }
        openTopic = TopicsLogic.normalize(customTopic)
        showCustomTopic = true
    }
}

/// 某话题下的仓库：按星标排序、分页、语言过滤、相关话题跳转。
struct TopicReposView: View {
    let topic: String

    @State private var language: String?
    @State private var repos: [Repository] = []
    @State private var page = 1
    @State private var loading = false
    @State private var loadingMore = false
    @State private var loadedOnce = false
    @State private var errorMessage: String?
    /// 切语言后旧请求不覆盖新列表
    @State private var requestSerial = 0

    private var mayHaveMore: Bool { repos.count >= page * 30 }
    private var related: [String] {
        TopicsLogic.relatedTopics(from: repos, excluding: topic)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    languageChip(title: NSLocalizedString("全部语言", comment: ""),
                                 value: nil)
                    ForEach(TrendingLogic.languages, id: \.self) { name in
                        languageChip(title: name, value: name)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            content
        }
        .appBackground()
        .navigationTitle("#\(TopicsLogic.normalize(topic))")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: language) { _, _ in Task { await load() } }
    }

    @ViewBuilder
    private var content: some View {
        if loading && repos.isEmpty {
            SkeletonListView()
        } else if repos.isEmpty, let errorMessage {
            ErrorRetryView(message: errorMessage) {
                Task { await load() }
            }
        } else if repos.isEmpty && loadedOnce {
            EmptyStateView(
                icon: "tag.slash",
                title: "这个话题下暂时没有仓库",
                message: "换个语言，或者检查话题名拼写。")
        } else {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(Theme.red)
                            .font(.subheadline)
                    }
                }
                if !related.isEmpty {
                    Section("相关话题") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(related, id: \.self) { name in
                                    NavigationLink {
                                        TopicReposView(topic: name)
                                    } label: {
                                        Label(name, systemImage: "tag")
                                            .font(.caption)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                    }
                                    .buttonStyle(.glass)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    ForEach(repos) { repo in
                        NavigationLink {
                            RepoDetailView(repo: repo)
                        } label: {
                            RepoRow(repo: repo)
                        }
                    }
                    if mayHaveMore {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            HStack {
                                Spacer()
                                if loadingMore {
                                    ProgressView()
                                } else {
                                    Text("加载更多")
                                }
                                Spacer()
                            }
                        }
                        .disabled(loadingMore)
                    }
                } footer: {
                    Text("按星标数排序，来自 GitHub 搜索的 topic 限定符。")
                }
            }
            .refreshable { await load() }
        }
    }

    private func languageChip(title: String, value: String?) -> some View {
        Button {
            language = value
        } label: {
            Text(title)
                .font(.caption)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(language == value
                                ? Theme.accent.opacity(0.2) : Theme.surface,
                            in: Capsule())
                .foregroundStyle(language == value
                                     ? Theme.accent : Theme.textPrimary)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        requestSerial += 1
        let serial = requestSerial
        loading = true
        page = 1
        do {
            let items = try await GitHubAPI.shared.topicRepositories(
                topic: topic, language: language, page: 1)
            guard serial == requestSerial else { return }
            repos = items
            errorMessage = nil
        } catch is CancellationError {
            // 视图离开取消，不刷假错误
        } catch {
            guard serial == requestSerial else { return }
            errorMessage = error.localizedDescription
        }
        if serial == requestSerial {
            loading = false
            loadedOnce = true
        }
    }

    private func loadMore() async {
        guard !loadingMore else { return }
        loadingMore = true
        let serial = requestSerial
        do {
            let items = try await GitHubAPI.shared.topicRepositories(
                topic: topic, language: language, page: page + 1)
            guard serial == requestSerial else {
                loadingMore = false
                return
            }
            repos = TopicsLogic.merged(repos, items)
            page += 1
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            if serial == requestSerial {
                errorMessage = error.localizedDescription
            }
        }
        loadingMore = false
    }
}
