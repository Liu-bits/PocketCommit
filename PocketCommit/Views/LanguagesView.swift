import SwiftUI

extension Color {
    /// "F05138" 这类 6 位十六进制色（Linguist 语言色）；解析不出退回强调色。
    init(hex: String) {
        guard let value = UInt64(hex, radix: 16) else {
            self = Theme.accent
            return
        }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

/// 语言探索：常用语言点选 + 手输语言，按语言找仓库。
struct LanguagesExploreView: View {
    @State private var customLanguage = ""
    @State private var openLanguage = ""
    @State private var showCustomLanguage = false

    private var customValid: Bool { LanguagesLogic.isValid(customLanguage) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("按编程语言找仓库，点一种语言看看这个方向最受欢迎的项目。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110),
                                              spacing: 10)],
                          spacing: 10) {
                    ForEach(LanguagesLogic.popular, id: \.self) { language in
                        NavigationLink {
                            LanguageReposView(language: language)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(color(for: language))
                                    .frame(width: 9, height: 9)
                                Text(language)
                                    .font(.subheadline)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.glass)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("其他语言")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 8) {
                        TextField("输入语言名，如 Objective-C",
                                  text: $customLanguage)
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
                    if !customLanguage.isEmpty && !customValid {
                        Text("语言名只能是字母、数字、空格和 + # - .，最长 30 个字符。")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    } else {
                        Text("大小写不用管，cpp、objc 这类简称也能认。")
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
        .navigationTitle("语言探索")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showCustomLanguage) {
            LanguageReposView(language: openLanguage)
        }
    }

    private func color(for language: String) -> Color {
        Color(hex: LanguageSlice(name: language, bytes: 1,
                                 fraction: 1).colorHex)
    }

    private func openCustom() {
        guard customValid else { return }
        openLanguage = LanguagesLogic.normalize(customLanguage)
        showCustomLanguage = true
    }
}

/// 某语言下的仓库：按星标排序、分页、星标下限过滤、已加载统计。
struct LanguageReposView: View {
    let language: String

    @State private var minStars = 0
    @State private var repos: [Repository] = []
    @State private var page = 1
    @State private var loading = false
    @State private var loadingMore = false
    @State private var loadedOnce = false
    @State private var errorMessage: String?
    /// 切下限后旧请求不覆盖新列表
    @State private var requestSerial = 0

    private var mayHaveMore: Bool { repos.count >= page * 30 }
    private var stats: LanguageRepoStats {
        LanguageRepoStats.summarize(repos)
    }
    private var displayName: String { LanguagesLogic.normalize(language) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([0, 100, 1000, 10000], id: \.self) { threshold in
                        thresholdChip(threshold)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            content
        }
        .appBackground()
        .navigationTitle(displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: minStars) { _, _ in Task { await load() } }
    }

    private func thresholdChip(_ threshold: Int) -> some View {
        Button {
            minStars = threshold
        } label: {
            Text(threshold == 0
                 ? NSLocalizedString("全部星标", comment: "")
                 : String(format: NSLocalizedString("星标 ≥ %lld",
                                                    comment: ""), threshold))
                .font(.caption)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(minStars == threshold
                                ? Theme.accent.opacity(0.2) : Theme.surface,
                            in: Capsule())
                .foregroundStyle(minStars == threshold
                                     ? Theme.accent : Theme.textPrimary)
        }
        .buttonStyle(.plain)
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
                icon: "chevron.left.forwardslash.chevron.right",
                title: "这种语言下暂时没有仓库",
                message: "降低星标下限，或者检查语言名拼写。")
        } else {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(Theme.red)
                            .font(.subheadline)
                    }
                }
                if !repos.isEmpty {
                    Section("已加载统计") {
                        statsRows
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
                    Text("按星标数排序，来自 GitHub 搜索的 language 限定符；统计只算已加载的仓库。")
                }
            }
            .refreshable { await load() }
        }
    }

    @ViewBuilder
    private var statsRows: some View {
        LabeledContent("已加载仓库", value: "\(stats.count)")
        LabeledContent("星标总和", value: "\(stats.totalStars)")
        LabeledContent("Fork 总和", value: "\(stats.totalForks)")
        LabeledContent("平均星标",
                       value: String(format: "%.0f", stats.averageStars))
        LabeledContent("星标中位数",
                       value: String(format: "%.0f", stats.medianStars))
        if stats.primaryLanguages.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                Text("主语言分布")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                ForEach(stats.primaryLanguages.prefix(6)) { item in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(hex: LanguageSlice(
                                name: item.name, bytes: 1,
                                fraction: 1).colorHex))
                            .frame(width: 9, height: 9)
                        Text(item.name).font(.caption)
                        Spacer()
                        Text("\(item.count)")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func load() async {
        requestSerial += 1
        let serial = requestSerial
        loading = true
        page = 1
        do {
            let items = try await GitHubAPI.shared.languageRepositories(
                language: language, minStars: minStars, page: 1)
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
            let items = try await GitHubAPI.shared.languageRepositories(
                language: language, minStars: minStars, page: page + 1)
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
