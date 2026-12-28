import SwiftUI

/// 仓库概览：描述、统计、语言占比条、README 渲染、Fork / 模板生成入口。
struct RepoHomeView: View {
    let repo: Repository
    let branch: String

    @State private var slices: [LanguageSlice] = []
    @State private var readmeText: String?
    @State private var readmePath = "README.md"
    @State private var readmeMissing = false
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var showFork = false
    @State private var showGenerate = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard
                entryCard
                if !slices.isEmpty {
                    languageCard
                }
                readmeCard
            }
            .padding(16)
        }
        .refreshable { await load() }
        .task(id: branch) { await load() }
        .sheet(isPresented: $showFork) {
            ForkRepoView(repo: repo)
        }
        .sheet(isPresented: $showGenerate) {
            GenerateFromTemplateView(template: repo)
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(repo.fullName)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                if repo.isPrivate {
                    StatusBadge(text: "私有", color: Theme.orange)
                }
                if repo.isFork == true {
                    StatusBadge(text: "Fork", color: Theme.accent)
                }
                if repo.isTemplate == true {
                    StatusBadge(text: "模板", color: Theme.green)
                }
                Spacer()
            }
            if let description = repo.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let topics = repo.topics, !topics.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(topics, id: \.self) { topic in
                            NavigationLink {
                                TopicReposView(topic: topic)
                            } label: {
                                Label(topic, systemImage: "tag")
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                }
            }
            HStack(spacing: 16) {
                NavigationLink {
                    RepoAudienceView(repo: repo, initialTab: .stargazers)
                } label: {
                    Label("\(repo.stargazersCount)", systemImage: "star.fill")
                        .foregroundStyle(.yellow)
                }
                NavigationLink {
                    RepoAudienceView(repo: repo, initialTab: .forks)
                } label: {
                    Label("\(repo.forksCount ?? 0)",
                          systemImage: "arrow.triangle.branch")
                }
                if let subscribers = repo.subscribersCount {
                    NavigationLink {
                        RepoAudienceView(repo: repo, initialTab: .watchers)
                    } label: {
                        Label("\(subscribers)", systemImage: "eye.fill")
                    }
                }
                Label(repo.defaultBranch, systemImage: "arrow.triangle.branch")
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 12) {
                Button {
                    showFork = true
                } label: {
                    Label("Fork 仓库", systemImage: "arrow.triangle.branch")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                if repo.isTemplate == true {
                    Button {
                        showGenerate = true
                    } label: {
                        Label("用模板新建", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.green)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    /// 讨论区 / 活动动态 / 安全与规则入口（页签已满 6 个，放概览卡里不挤）
    private var entryCard: some View {
        VStack(spacing: 12) {
        HStack(spacing: 12) {
            NavigationLink {
                DiscussionsView(repo: repo)
            } label: {
                Label("讨论区", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            NavigationLink {
                RepoActivityView(repo: repo)
            } label: {
                Label("活动动态", systemImage: "bolt")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            NavigationLink {
                CodeOwnersView(repo: repo, branch: branch)
            } label: {
                Label("CODEOWNERS", systemImage: "person.2.badge.gearshape")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
        }
        HStack(spacing: 12) {
            NavigationLink {
                ProjectsView(repo: repo)
            } label: {
                Label("项目看板", systemImage: "rectangle.3.group")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            NavigationLink {
                RepoSecurityView(repo: repo, branch: branch)
            } label: {
                Label("安全与规则", systemImage: "shield.lefthalf.filled")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
        }
        HStack(spacing: 12) {
            NavigationLink {
                RepoStatsView(repo: repo, branch: branch)
            } label: {
                Label("Pages 与统计", systemImage: "chart.bar")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            NavigationLink {
                RepoHealthView(repo: repo, branch: branch)
            } label: {
                Label("健康检查与模板", systemImage: "heart.text.square")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
        }
        HStack(spacing: 12) {
            NavigationLink {
                RepoAudienceView(repo: repo)
            } label: {
                Label("星标者、Fork 与订阅者", systemImage: "star")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            NavigationLink {
                MyPermissionView(repo: repo)
            } label: {
                Label("我的权限", systemImage: "key")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
        }
        HStack(spacing: 12) {
            if repo.isFork == true {
                NavigationLink {
                    ForkSyncView(repo: repo, branch: branch)
                } label: {
                    Label("同步上游", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
            }
            NavigationLink {
                TransferStatusView()
            } label: {
                Label("转移状态", systemImage: "arrow.right.circle")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
        }
        HStack(spacing: 12) {
            NavigationLink {
                RepoLicenseView(repo: repo)
            } label: {
                Label(repo.license?.isRecognized == true
                      ? (repo.license?.spdxId ?? "许可证") : "许可证",
                      systemImage: "doc.badge.gearshape")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            if let language = repo.language, !language.isEmpty {
                NavigationLink {
                    LanguageReposView(language: language)
                } label: {
                    Label(language,
                          systemImage: "chevron.left.forwardslash.chevron.right")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
            }
        }
        HStack(spacing: 12) {
            NavigationLink {
                RepoBadgesView(repo: repo, branch: branch)
            } label: {
                Label("README 徽章", systemImage: "rosette")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            NavigationLink {
                CloneGitignoreView(repo: repo, branch: branch)
            } label: {
                Label("克隆与 .gitignore", systemImage: "arrow.down.doc")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
        }
        }
    }

    private var languageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("语言占比")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            GeometryReader { geo in
                let widths = LanguageStats.barWidths(
                    fractions: slices.map(\.fraction),
                    totalWidth: geo.size.width, spacing: 2)
                HStack(spacing: 2) {
                    ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(color(for: slice))
                            .frame(width: widths[index])
                    }
                }
            }
            .frame(height: 10)
            FlowLayout(spacing: 12) {
                ForEach(slices) { slice in
                    NavigationLink {
                        LanguageReposView(language: slice.name)
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(color(for: slice))
                                .frame(width: 9, height: 9)
                            Text(slice.name).font(.caption.weight(.semibold))
                            Text(slice.percentText)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var readmeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("README")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            if loading && readmeText == nil && !readmeMissing {
                ProgressView()
            } else if let readmeText {
                MarkdownPreview(text: readmeText,
                                imageContext: MarkdownImageContext(
                                    repo: repo, branch: branch,
                                    filePath: readmePath),
                                embedded: true)
            } else if readmeMissing {
                Text("这个仓库在当前分支没有 README。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(Theme.red)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func color(for slice: LanguageSlice) -> Color {
        guard let value = UInt64(slice.colorHex, radix: 16) else { return Theme.accent }
        return Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let bytes = try await GitHubAPI.shared.languages(repo: repo)
            slices = LanguageStats.slices(from: bytes)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        do {
            let readme = try await GitHubAPI.shared.readme(repo: repo, branch: branch)
            readmeText = readme.decodedText
            readmePath = readme.path
            // 有 README 但太大读不到内容 != 没有 README
            readmeMissing = false
            if readmeText == nil {
                errorMessage = NSLocalizedString(
                    "README 太大了，GitHub 接口不返回内容", comment: "")
            }
        } catch {
            if error.isCancellationError { return }
            readmeText = nil
            if let githubError = error as? GitHubError, githubError.isNotFound {
                // 无 README 时 GitHub 返回 404，如实显示空状态
                readmeMissing = true
            } else {
                // 网络/权限错误不能冒充「没有 README」
                readmeMissing = false
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

/// 简单流式布局：语言图例自动换行。
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews,
                      cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Fork 表单：可改名、可选只复制默认分支；成功后可直达新仓库。
struct ForkRepoView: View {
    let repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var defaultBranchOnly = true
    @State private var working = false
    @State private var created: Repository?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Fork 到我的账号") {
                    TextField("新仓库名（留空用原名）", text: $name)
                        .autocapitalization(.none)
                    Toggle("只复制默认分支", isOn: $defaultBranchOnly)
                    Text(String(format: NSLocalizedString(
                        "将把 %@ 复制到你的账号，GitHub 复制需要一点时间。", comment: ""),
                        repo.fullName))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
                if let created {
                    Section {
                        NavigationLink {
                            RepoDetailView(repo: created)
                        } label: {
                            Label(String(format: NSLocalizedString(
                                "打开 %@", comment: ""), created.fullName),
                                  systemImage: "folder.fill")
                        }
                    }
                }
            }
            .navigationTitle("Fork 仓库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fork") { Task { await fork() } }
                        .disabled(working || created != nil ||
                                  (!name.isEmpty &&
                                   !InputValidation.isValidRepositoryName(name)))
                }
            }
            .overlay { if working { ProgressView() } }
            .interactiveDismissDisabled(working)
        }
    }

    private func fork() async {
        guard !working, created == nil else { return }
        working = true
        defer { working = false }
        do {
            created = try await GitHubAPI.shared.forkRepository(
                repo: repo, name: name, defaultBranchOnly: defaultBranchOnly)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 从模板仓库新建：名称/描述/可见性/是否包含全部分支。
struct GenerateFromTemplateView: View {
    let template: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var isPrivate = false
    @State private var includeAllBranches = false
    @State private var working = false
    @State private var created: Repository?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("用模板新建仓库") {
                    TextField("新仓库名", text: $name)
                        .autocapitalization(.none)
                    TextField("描述（可选）", text: $description)
                    Toggle("私有仓库", isOn: $isPrivate)
                    Toggle("包含全部分支", isOn: $includeAllBranches)
                    Text(String(format: NSLocalizedString(
                        "模板：%@。新仓库不带模板的提交历史。", comment: ""),
                        template.fullName))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red)
                    }
                }
                if let created {
                    Section {
                        NavigationLink {
                            RepoDetailView(repo: created)
                        } label: {
                            Label(String(format: NSLocalizedString(
                                "打开 %@", comment: ""), created.fullName),
                                  systemImage: "folder.fill")
                        }
                    }
                }
            }
            .navigationTitle("用模板新建")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { Task { await generate() } }
                        .disabled(working || created != nil ||
                                  !InputValidation.isValidRepositoryName(name))
                }
            }
            .overlay { if working { ProgressView() } }
            .interactiveDismissDisabled(working)
        }
    }

    private func generate() async {
        guard !working, created == nil else { return }
        working = true
        defer { working = false }
        do {
            created = try await GitHubAPI.shared.generateFromTemplate(
                template: template, name: name, description: description,
                isPrivate: isPrivate, includeAllBranches: includeAllBranches)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
