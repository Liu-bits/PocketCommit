import SwiftUI

/// 仓库许可证详情：GitHub 识别到的许可证、目录里的权限/条件/限制、
/// 许可证文件正文。没有许可证如实说明默认保留所有权利。
struct RepoLicenseView: View {
    let repo: Repository

    @State private var licenseFile: RepoLicenseFile?
    @State private var catalog: LicenseCatalogEntry?
    @State private var loading = true
    @State private var loadedOnce = false
    @State private var errorMessage: String?
    @State private var showBody = false

    private var summary: RepoLicenseSummary? {
        licenseFile?.license ?? repo.license
    }
    private var recognized: Bool { summary?.isRecognized == true }

    var body: some View {
        content
            .appBackground()
            .navigationTitle("许可证")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if loading && !loadedOnce {
            SkeletonListView()
        } else if let errorMessage, licenseFile == nil, !loadedOnce {
            ErrorRetryView(message: errorMessage) {
                Task { await load() }
            }
        } else if licenseFile == nil && loadedOnce {
            EmptyStateView(
                icon: "doc.badge.gearshape",
                title: "这个仓库没有许可证",
                message: "没有许可证时默认保留所有权利，别人不能合法使用、修改或分发这份代码。仓库所有者可以在网页添加 LICENSE 文件。")
        } else {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(Theme.red)
                            .font(.subheadline)
                    }
                }
                headerSection
                if let catalog {
                    termsSection(title: "允许", icon: "checkmark.circle",
                                 color: Theme.green,
                                 terms: catalog.permissions ?? [])
                    termsSection(title: "条件", icon: "list.bullet.clipboard",
                                 color: Theme.orange,
                                 terms: catalog.conditions ?? [])
                    termsSection(title: "限制", icon: "xmark.circle",
                                 color: Theme.red,
                                 terms: catalog.limitations ?? [])
                    if let description = catalog.description,
                       !description.isEmpty {
                        Section("说明") {
                            Text(description)
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    if let implementation = catalog.implementation,
                       !implementation.isEmpty {
                        Section("怎么用") {
                            Text(implementation)
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                } else if loadedOnce && licenseFile != nil {
                    Section {
                        Text(LocalizedStringKey(recognized
                             ? "许可证目录里查不到这份许可证的权限说明，下面是文件正文，以正文为准。"
                             : "GitHub 没认出这份许可证（可能是自定义条款），下面是文件正文，以正文为准。"))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                bodySection
            }
            .refreshable { await load() }
        }
    }

    @ViewBuilder
    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.badge.gearshape")
                        .foregroundStyle(Theme.accent)
                        .decorativeAccessibility()
                    Text(summary?.name
                         ?? NSLocalizedString("未识别的许可证", comment: ""))
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    if recognized, let spdx = summary?.spdxId {
                        StatusBadge(text: LocalizedStringKey(spdx),
                                    color: Theme.green)
                    } else {
                        StatusBadge(text: "未识别", color: Theme.orange)
                    }
                }
                if let path = licenseFile?.path {
                    Label(path, systemImage: "doc.text")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                HStack(spacing: 12) {
                    if let url = licenseFile?.htmlUrl {
                        Link(destination: url) {
                            Label("在 GitHub 查看", systemImage: "safari")
                        }
                    }
                    if let url = catalog?.htmlUrl ?? summary?.url {
                        Link(destination: url) {
                            Label("许可证说明页", systemImage: "book")
                        }
                    }
                }
                .font(.subheadline)
            }
            .padding(.vertical, 4)
        } footer: {
            Text("权限、条件、限制来自 GitHub 许可证目录的概括，不构成法律意见；以许可证正文为准。")
        }
    }

    @ViewBuilder
    private func termsSection(title: LocalizedStringKey, icon: String,
                              color: Color, terms: [String]) -> some View {
        if !terms.isEmpty {
            Section(title) {
                ForEach(terms, id: \.self) { term in
                    Label {
                        if let key = LicenseLogic.termKey(for: term) {
                            Text(LocalizedStringKey(key))
                        } else {
                            // 认不出的词条原样显示，不猜
                            Text(term)
                        }
                    } icon: {
                        Image(systemName: icon)
                            .foregroundStyle(color)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    @ViewBuilder
    private var bodySection: some View {
        let text = licenseFile?.decodedText ?? catalog?.body
        if let text, !text.isEmpty {
            Section("许可证正文") {
                Button {
                    showBody.toggle()
                } label: {
                    Label(showBody ? "收起正文" : "展开正文",
                          systemImage: showBody ? "chevron.up"
                                                : "chevron.down")
                }
                if showBody {
                    Text(text)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func load() async {
        loading = true
        do {
            let file = try await GitHubAPI.shared.repoLicense(repo: repo)
            licenseFile = file
            errorMessage = nil
            // 目录详情独立拉：查不到不挡文件正文
            if let key = file?.license?.key, !key.isEmpty {
                catalog = try? await GitHubAPI.shared.licenseCatalog(key: key)
            } else {
                catalog = nil
            }
        } catch is CancellationError {
            // 视图离开取消，不刷假错误
        } catch {
            errorMessage = error.localizedDescription
        }
        loading = false
        loadedOnce = true
    }
}
