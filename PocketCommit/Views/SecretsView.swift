import SwiftUI

/// Actions 仓库密钥：列表 / 删除真接通。
/// 新建需要先取仓库公钥再用 libsodium sealed box 加密后上传，
/// iOS 系统库没有 sealed box、项目也未引入 libsodium，所以这里如实说明
/// 并给 GitHub 网页直达链接，不假装能新建。密钥值永不回读，只显示名字与时间。
struct SecretsView: View {
    let repo: Repository

    @Environment(\.dismiss) var dismiss
    @State private var secrets: [ActionsSecret] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var secretToDelete: ActionsSecret?
    @State private var deletingName: String?

    private var webURL: URL? {
        URL(string: "https://github.com/\(repo.fullName)/settings/secrets/actions")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("新建密钥请去 GitHub 网页", systemImage: "lock.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("新建或更新密钥要先用仓库公钥做 sealed box 加密再上传，当前版本还没接这个加密，所以这里只能看名单和删除，不假装能新建。密钥的值任何时候都读不回来，只显示名字和更新时间。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        if let webURL {
                            Link(destination: webURL) {
                                Label("在 GitHub 网页新建密钥", systemImage: "arrow.up.right.square")
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let notice {
                    Section {
                        Text(notice).foregroundStyle(Theme.green).font(.subheadline)
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                    }
                }

                Section("仓库密钥") {
                    if loading && secrets.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载密钥…").foregroundStyle(Theme.textSecondary)
                        }
                    } else if secrets.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "lock")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(Theme.textSecondary)
                                .padding(18)
                                .glassEffect(.regular, in: Circle())
                            Text("还没有密钥")
                                .font(.headline)
                                .foregroundStyle(Theme.textPrimary)
                            Text("在 GitHub 网页新建后，下拉刷新就能在这里看到名字。")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    } else {
                        ForEach(secrets) { secret in
                            HStack(spacing: 12) {
                                Image(systemName: "lock.fill")
                                    .foregroundStyle(Theme.orange)
                                    .padding(8)
                                    .glassEffect(.regular, in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(secret.name)
                                        .font(.subheadline.monospaced().weight(.semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                    if let updated = secret.updatedAt {
                                        Text(updated, style: .relative)
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button(role: .destructive) {
                                    secretToDelete = secret
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    secretToDelete = secret
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                .disabled(deletingName == secret.name)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("Actions 密钥")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .confirmationDialog(
                secretToDelete.map {
                    String(format: NSLocalizedString("删除密钥 %@？", comment: ""), $0.name)
                } ?? "",
                isPresented: Binding(get: { secretToDelete != nil },
                                     set: { if !$0 { secretToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除密钥", role: .destructive) {
                    if let target = secretToDelete {
                        Task { await deleteSecret(target) }
                    }
                    secretToDelete = nil
                }
                Button("取消", role: .cancel) { secretToDelete = nil }
            } message: {
                Text("删掉后引用它的工作流会读到空值，且删掉的值找不回来，只能重新新建。")
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            secrets = try await GitHubAPI.shared.secrets(repo: repo)
                .sorted { $0.name < $1.name }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteSecret(_ secret: ActionsSecret) async {
        guard deletingName == nil else { return }
        deletingName = secret.name
        defer { deletingName = nil }
        do {
            try await GitHubAPI.shared.deleteSecret(repo: repo, name: secret.name)
            secrets.removeAll { $0.name == secret.name }
            notice = String(format: NSLocalizedString("已删除密钥 %@", comment: ""),
                            secret.name)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
