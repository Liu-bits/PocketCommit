import SwiftUI

/// Release 列表与资产下载（与 Actions 产物同一套选路径下载流程）。
struct ReleasesView: View {
    let repo: Repository
    @EnvironmentObject var downloads: DownloadManager

    @State private var releases: [Release] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var showFolderPicker = false
    @State private var pendingAsset: ReleaseAsset?
    @State private var pendingRelease: Release?

    var body: some View {
        Group {
            if loading && releases.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载 Release…").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if releases.isEmpty {
                EmptyStateView(icon: "shippingbox",
                               title: "还没有 Release",
                               message: LocalizedStringKey(errorMessage
                                   ?? NSLocalizedString("这个仓库还没有发布版本。打 tag 发布后，IPA 等文件可以在这里选路径下载。", comment: "")))
            } else {
                List {
                    if let notice {
                        Section {
                            Text(notice).foregroundStyle(Theme.green).font(.subheadline)
                        }
                    }
                    ForEach(releases) { release in
                        Section {
                            if release.assets.isEmpty {
                                Text("这个版本没有附件")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ForEach(release.assets) { asset in
                                HStack(spacing: 12) {
                                    Image(systemName: asset.name.lowercased().hasSuffix(".ipa")
                                          ? "app.badge.fill" : "doc.fill")
                                        .foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(asset.name).lineLimit(1)
                                        Text("\(formatBytes(Int64(asset.size))) · \(asset.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                    Button("下载") { startDownload(asset, release) }
                                        .buttonStyle(.glass)
                                        .controlSize(.small)
                                }
                            }
                        } header: {
                            HStack(spacing: 8) {
                                Text(release.name ?? release.tagName)
                                if release.prerelease {
                                    StatusBadge(text: "预发布", color: Theme.orange)
                                }
                                if release.draft {
                                    StatusBadge(text: "草稿", color: Theme.textSecondary)
                                }
                                Spacer()
                                if let date = release.publishedAt {
                                    Text(date, style: .relative)
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker { url in
                downloads.setDestination(url)
                if let asset = pendingAsset, let release = pendingRelease {
                    beginDownload(asset, release)
                    pendingAsset = nil
                    pendingRelease = nil
                }
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            releases = try await GitHubAPI.shared.releases(repo: repo)
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func startDownload(_ asset: ReleaseAsset, _ release: Release) {
        if !downloads.hasDestination {
            pendingAsset = asset
            pendingRelease = release
            showFolderPicker = true
        } else {
            beginDownload(asset, release)
        }
    }

    private func beginDownload(_ asset: ReleaseAsset, _ release: Release) {
        do {
            let request = try GitHubAPI.shared.releaseAssetDownloadRequest(
                repo: repo, assetID: asset.id)
            let isIPA = asset.name.lowercased().hasSuffix(".ipa")
            downloads.start(
                request: request,
                fileName: asset.name,
                source: String(format: NSLocalizedString("Release %@ · %@", comment: ""),
                               release.tagName, repo.name),
                extractIPA: false)
            notice = isIPA
                ? String(format: NSLocalizedString("开始下载 %@，到「下载」页看进度，完成后可分享给 SideStore", comment: ""), asset.name)
                : String(format: NSLocalizedString("开始下载 %@，到「下载」页看进度", comment: ""), asset.name)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
