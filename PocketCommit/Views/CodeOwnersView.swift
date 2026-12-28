import SwiftUI

/// CODEOWNERS 查看：规则列表 + 输入文件路径查最终归谁（最后一条匹配生效）。
struct CodeOwnersView: View {
    let repo: Repository
    let branch: String

    @State private var filePath: String?
    @State private var rules: [CodeOwnerRule] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var queryPath = ""

    var body: some View {
        Group {
            if loading {
                SkeletonListView()
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) {
                    Task { await load() }
                }
            } else if filePath == nil {
                EmptyStateView(
                    icon: "person.2.badge.gearshape",
                    title: "这个仓库没有 CODEOWNERS",
                    message: "在根目录、.github/ 或 docs/ 放一个 CODEOWNERS 文件，就能指定各目录的代码所有者，改动时 GitHub 会自动请求他们审查。")
            } else {
                List {
                    Section {
                        TextField("输入文件路径查所有者，如 Sources/App.swift",
                                  text: $queryPath)
                            .autocapitalization(.none)
                            .autocorrectionDisabled()
                        if !queryPath.trimmingCharacters(in: .whitespaces).isEmpty {
                            let owners = CodeOwnersParser.owners(
                                forPath: queryPath.trimmingCharacters(
                                    in: .whitespaces),
                                rules: rules)
                            if owners.isEmpty {
                                Text("没有规则匹配这个路径。")
                                    .foregroundStyle(Theme.textSecondary)
                            } else {
                                HStack(spacing: 6) {
                                    Image(systemName: "person.crop.circle.badge.checkmark")
                                        .foregroundStyle(Theme.green)
                                    Text(owners.joined(separator: "  "))
                                        .font(.callout.weight(.medium))
                                }
                            }
                        }
                    } header: {
                        Text("查文件所有者")
                    } footer: {
                        Text("多条规则匹配时，最后一条生效，和 GitHub 一致。")
                    }
                    Section {
                        ForEach(rules) { rule in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.pattern)
                                    .font(.callout.monospaced())
                                    .foregroundStyle(Theme.textPrimary)
                                Text(rule.owners.joined(separator: "  "))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text(String(format: NSLocalizedString(
                            "规则（%lld 条）", comment: ""), rules.count))
                    } footer: {
                        if let filePath {
                            Text(String(format: NSLocalizedString(
                                "来自 %@", comment: ""), filePath))
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("CODEOWNERS")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            if let result = try await GitHubAPI.shared.codeOwners(
                repo: repo, branch: branch) {
                filePath = result.path
                rules = result.rules
            } else {
                filePath = nil
                rules = []
            }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
