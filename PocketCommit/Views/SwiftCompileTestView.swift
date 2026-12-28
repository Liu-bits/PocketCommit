import SwiftUI

/// Swift 文件页「编译测试」：真接通的一条路是触发本仓库的 Actions
/// workflow_dispatch 构建（复用 Actions 页的 DispatchView 填参+触发）。
/// 仓库没有 workflow 时明确提示，并给本地基础检查兜底
/// （只查括号/字符串闭合，不是真编译，文案如实标注）。
struct SwiftCompileTestView: View {
    let repo: Repository
    let branch: String
    let path: String
    let source: String
    let isDirty: Bool

    @Environment(\.dismiss) var dismiss
    @State private var workflows: [Workflow] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var dispatchTarget: Workflow?
    @State private var dispatchedName: String?

    private var issues: [SwiftBasicCheck.Issue] {
        SwiftBasicCheck.check(source)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text((path as NSString).lastPathComponent)
                            .font(.headline.monospaced())
                        Text("真编译走 GitHub Actions：在 \(repo.fullName) 的 \(branch) 分支触发 workflow_dispatch 构建。本地只做基础检查，不冒充编译。")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                        if isDirty {
                            Label("当前文件有未提交的草稿改动，Actions 编译的是仓库里已提交的版本，不含草稿。先提交再测才测得准。",
                                  systemImage: "exclamationmark.triangle")
                                .font(.subheadline)
                                .foregroundStyle(Theme.orange)
                        }
                        if let dispatchedName {
                            Label("已触发 \(dispatchedName)，到仓库 Actions 页看进度和日志。",
                                  systemImage: "checkmark.circle")
                                .font(.subheadline)
                                .foregroundStyle(Theme.green)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Actions 构建") {
                    if loading && workflows.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在读取仓库的工作流…")
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } else if workflows.isEmpty, let errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(errorMessage).foregroundStyle(Theme.red)
                            Button("重试") { Task { await load() } }
                        }
                    } else if workflows.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("这个仓库还没有 workflow，没法触发 Actions 编译",
                                  systemImage: "hammer")
                                .font(.subheadline.weight(.semibold))
                            Text("在仓库 .github/workflows 下加一个带 workflow_dispatch 的 YAML（比如用 macos 构建机跑 xcodebuild / swift build），提交后回到这里就能触发。")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(Theme.red)
                        }
                        ForEach(workflows) { workflow in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workflow.name)
                                        .font(.subheadline.weight(.medium))
                                    Text(workflow.path)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(Theme.textSecondary)
                                    if workflow.state != "active" {
                                        Text("已禁用，先在 Actions 页启用")
                                            .font(.caption)
                                            .foregroundStyle(Theme.orange)
                                    }
                                }
                                Spacer()
                                Button("触发构建") {
                                    dispatchTarget = workflow
                                }
                                .buttonStyle(.glassProminent)
                                .disabled(workflow.state != "active")
                            }
                            .padding(.vertical, 2)
                        }
                        Text("没有 workflow_dispatch 的工作流触发时会由 GitHub 报错说明，不会假装触发成功。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Section("本地基础检查（不是编译）") {
                    if issues.isEmpty {
                        Label("括号与字符串闭合没查出问题。类型错误、未定义符号等要靠 Actions 真编译才能发现。",
                              systemImage: "checkmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(Theme.green)
                    } else {
                        ForEach(issues) { issue in
                            Label("第 \(issue.line) 行：\(issue.message)",
                                  systemImage: "xmark.circle")
                                .font(.subheadline)
                                .foregroundStyle(Theme.red)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("编译测试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(item: $dispatchTarget) { workflow in
                DispatchView(repo: repo, workflow: workflow, branch: branch) {
                    dispatchedName = workflow.name
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            workflows = try await GitHubAPI.shared.workflows(repo: repo)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
