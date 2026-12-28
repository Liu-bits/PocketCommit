import SwiftUI

/// 任意两提交对比：从已加载的提交列表选，或手输 SHA / 分支名 / Tag 名。
/// 走与分支比较同一 compare 接口，结果含关系、独有提交与变更文件 diff。
struct CommitCompareView: View {
    let repo: Repository
    let branch: String
    /// 已加载的提交（选择器数据源），可为空（只手输）。
    let knownCommits: [CommitSummary]

    @Environment(\.dismiss) private var dismiss
    @State private var baseRef = ""
    @State private var headRef = ""
    @State private var result: CompareResult?
    @State private var loading = false
    @State private var errorMessage: String?

    private var canCompare: Bool {
        CommitCompareLogic.canCompare(base: baseRef, head: headRef) && !loading
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    refPicker(title: "起点（base）", ref: $baseRef)
                    refPicker(title: "终点（head）", ref: $headRef)
                    HStack(spacing: 12) {
                        Button {
                            swap(&baseRef, &headRef)
                            result = nil
                        } label: {
                            Label("交换方向", systemImage: "arrow.up.arrow.down")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        Spacer()
                        Button {
                            Task { await compare() }
                        } label: {
                            if loading {
                                ProgressView()
                            } else {
                                Label("开始对比", systemImage: "arrow.left.arrow.right")
                            }
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .disabled(!canCompare)
                    }
                    if !baseRef.isEmpty && !headRef.isEmpty && !canCompare && !loading {
                        Text(baseRef == headRef
                             ? "起点和终点不能相同"
                             : "SHA 或分支/Tag 名不合法")
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    }
                } header: {
                    Text("选择两个提交")
                } footer: {
                    Text("可以从当前分支已加载的提交里选，也可以手输完整/短 SHA、分支名或 Tag 名。对比方向是 base...head：显示 head 相对 base 多了什么。")
                }

                if let errorMessage {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(errorMessage)
                                .foregroundStyle(Theme.red)
                                .font(.subheadline)
                            Button("重试") { Task { await compare() } }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                                .disabled(!canCompare)
                        }
                    }
                }

                if let result {
                    resultSections(result)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("提交对比")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                // 默认：终点为分支头提交，起点为列表里更早的一个
                if headRef.isEmpty, let first = knownCommits.first {
                    headRef = first.sha
                }
                if baseRef.isEmpty, knownCommits.count > 1 {
                    baseRef = knownCommits[1].sha
                }
            }
        }
    }

    @ViewBuilder
    private func refPicker(title: LocalizedStringKey,
                           ref: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            if !knownCommits.isEmpty {
                Menu {
                    ForEach(knownCommits) { commit in
                        Button {
                            ref.wrappedValue = commit.sha
                        } label: {
                            Text("\(commit.shortSHA) · \(commit.title)")
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "list.bullet")
                        Text(ref.wrappedValue.isEmpty
                             ? NSLocalizedString("从已加载提交选择", comment: "")
                             : CommitCompareLogic.displayRef(ref.wrappedValue))
                            .font(.subheadline.monospaced())
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            TextField("或手输 SHA / 分支名 / Tag 名", text: ref)
                .font(.subheadline.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func resultSections(_ result: CompareResult) -> some View {
        Section("对比结果") {
            VStack(alignment: .leading, spacing: 8) {
                Text(CompareLogic.summary(
                    base: CommitCompareLogic.displayRef(baseRef),
                    head: CommitCompareLogic.displayRef(headRef),
                    result: result))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                let totals = CompareLogic.totals(files: result.files ?? [])
                HStack(spacing: 12) {
                    Label(String(format: NSLocalizedString("%lld 个提交", comment: ""),
                                 result.commitTotal),
                          systemImage: "arrow.triangle.branch")
                    Label(String(format: NSLocalizedString("%lld 个文件", comment: ""),
                                 result.files?.count ?? 0),
                          systemImage: "doc.on.doc")
                    Text("+\(totals.additions)")
                        .foregroundStyle(Theme.green)
                    Text("−\(totals.deletions)")
                        .foregroundStyle(Theme.red)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                if result.commitsTruncated {
                    Text(String(format: NSLocalizedString(
                        "GitHub 最多返回 250 个提交，这里只显示前 %lld 个，真实总数 %lld 个。",
                        comment: ""), result.commits.count, result.commitTotal))
                        .font(.caption)
                        .foregroundStyle(Theme.orange)
                }
                if (result.files?.count ?? 0) >= 300 {
                    Text("变更文件达到 GitHub 返回上限（300 个），可能还有更多未显示。")
                        .font(.caption)
                        .foregroundStyle(Theme.orange)
                }
            }
            .padding(.vertical, 4)
        }

        if !result.commits.isEmpty {
            Section("独有提交") {
                ForEach(result.commits) { commit in
                    NavigationLink {
                        CommitDetailView(repo: repo, summary: commit)
                    } label: {
                        CommitRow(commit: commit)
                    }
                }
            }
        }

        Section("变更的文件") {
            if let files = result.files, !files.isEmpty {
                ForEach(files) { file in
                    CommitFileRow(file: file)
                }
            } else {
                Text("两个提交之间没有文件差异")
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func compare() async {
        guard canCompare else { return }
        loading = true
        defer { loading = false }
        do {
            result = try await GitHubAPI.shared.compareRefs(
                repo: repo,
                base: baseRef.trimmingCharacters(in: .whitespacesAndNewlines),
                head: headRef.trimmingCharacters(in: .whitespacesAndNewlines))
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            result = nil
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
