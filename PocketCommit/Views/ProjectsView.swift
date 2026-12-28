import SwiftUI

/// 项目看板（Projects）：仓库关联的 ProjectV2 列表 → 按 Status 分组的卡片。
/// 只读查看，拖卡片改状态请去网页，界面如实说明。
struct ProjectsView: View {
    let repo: Repository
    @State private var projects: [ProjectSummary] = []
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if loading {
                SkeletonListView(rows: 4)
                    .padding(16)
            } else if projects.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) { Task { await load() } }
            } else if projects.isEmpty {
                EmptyStateView(
                    icon: "rectangle.3.group",
                    title: "还没有项目看板",
                    message: "这个仓库还没关联 Projects 看板。到 GitHub 网页仓库的 Projects 页新建或关联一个，这里就能看。")
            } else {
                List {
                    ForEach(projects) { project in
                        NavigationLink {
                            ProjectBoardView(project: project)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Image(systemName: "rectangle.3.group.fill")
                                        .foregroundStyle(Theme.accent)
                                    Text(project.displayTitle)
                                        .font(.headline)
                                        .foregroundStyle(Theme.textPrimary)
                                    if project.isClosed {
                                        StatusBadge(text: "已关闭",
                                                    color: Theme.textSecondary)
                                    }
                                    if project.isPublic == true {
                                        StatusBadge(text: "公开", color: Theme.green)
                                    }
                                }
                                if let d = project.shortDescription,
                                   !d.isEmpty {
                                    Text(d).font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                HStack(spacing: 12) {
                                    if let number = project.number {
                                        Text("#\(number)")
                                    }
                                    Text(String(format: NSLocalizedString(
                                        "%lld 张卡片", comment: ""),
                                        project.itemCount))
                                    if let updated = project.updatedAt {
                                        Text(updated.formatted(
                                            .relative(presentation: .named)))
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    Section {
                        Text("看板在这里只读查看；新建看板、拖卡片改状态请到 GitHub 网页。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .appBackground()
        .navigationTitle("项目看板")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            projects = try await GitHubAPI.shared.projects(repo: repo)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        loading = false
    }
}

/// 单个看板：按 Status 分组（待办/进行中/已完成…），无状态在最后。
struct ProjectBoardView: View {
    let project: ProjectSummary
    @State private var items: [ProjectItem] = []
    @State private var totalCount = 0
    @State private var loading = true
    @State private var errorMessage: String?

    private var columns: [ProjectColumn] {
        ProjectBoardLogic.columns(from: items)
    }

    var body: some View {
        Group {
            if loading {
                SkeletonListView(rows: 5)
                    .padding(16)
            } else if items.isEmpty, let errorMessage {
                ErrorRetryView(message: errorMessage) { Task { await load() } }
            } else if columns.isEmpty {
                EmptyStateView(
                    icon: "rectangle.3.group",
                    title: "看板是空的",
                    message: "这个看板还没有卡片。到 GitHub 网页把 Issue 或 PR 加进来，这里就会显示。")
            } else {
                List {
                    ForEach(columns) { column in
                        Section {
                            ForEach(column.items) { item in
                                cardRow(item)
                            }
                        } header: {
                            HStack {
                                Text(column.name)
                                Text("\(column.items.count)")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    if totalCount > items.count {
                        Section {
                            Text(String(format: NSLocalizedString(
                                "只显示前 %lld 张，共 %lld 张；其余到 GitHub 网页看。",
                                comment: ""), items.count, totalCount))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
        }
        .appBackground()
        .navigationTitle(project.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = project.url {
                Link(destination: url) {
                    Image(systemName: "safari")
                }
                .iconButtonAccessibility("在 GitHub 网页打开")
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func cardRow(_ item: ProjectItem) -> some View {
        let row = HStack(spacing: 10) {
            Image(systemName: item.isDoneState
                  ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(item.isDoneState
                                 ? Theme.green : Theme.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .strikethrough(item.isDoneState)
                HStack(spacing: 8) {
                    StatusBadge(text: LocalizedStringKey(item.kindText),
                                color: Theme.accent)
                    if let numberText = item.numberText {
                        Text(numberText)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if item.isDoneState {
                        Text("已关闭")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            Spacer()
            if item.content?.url != nil {
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        if let url = item.content?.url {
            Link(destination: url) { row }
        } else {
            row
        }
    }

    private func load() async {
        do {
            let (fetched, total) = try await GitHubAPI.shared
                .projectItems(projectID: project.id)
            items = fetched
            totalCount = total
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        loading = false
    }
}
