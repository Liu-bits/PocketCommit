import SwiftUI

/// 缓存清理：看各层缓存占多少、逐项或全部清掉。
/// 只清缓存与历史记录，不动草稿、下载文件、登录凭据和设置。
struct CacheCleanupView: View {
    @ObservedObject private var recentRepos = RecentReposStore.shared
    @ObservedObject private var recentFiles = RecentFilesStore.shared
    @ObservedObject private var searchHistory = SearchHistoryStore.shared

    @State private var offline = CacheUsage.empty
    @State private var images = CacheUsage.empty
    @State private var httpBytes: Int64 = 0
    @State private var favorites = CacheUsage.empty
    @State private var pendingClear: ClearTarget?
    @State private var message: String?

    enum ClearTarget: String, Identifiable {
        case offline, images, http, history, favorites, all
        var id: String { rawValue }

        var titleKey: String {
            switch self {
            case .offline: return "离线缓存"
            case .images: return "图片缓存"
            case .http: return "网络缓存"
            case .history: return "历史记录"
            case .favorites: return "工作流收藏"
            case .all: return "全部缓存"
            }
        }
    }

    private var historyCount: Int {
        recentRepos.items.count + recentFiles.items.count
            + searchHistory.items.count
    }

    private var totalBytes: Int64 {
        offline.bytes + images.bytes + httpBytes
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Label("缓存总占用", systemImage: "internaldrive")
                    Spacer()
                    Text(verbatim: formatBytes(totalBytes))
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
                Button(role: .destructive) {
                    pendingClear = .all
                } label: {
                    Label("清理全部缓存", systemImage: "trash")
                }
                .disabled(totalBytes == 0 && historyCount == 0
                          && favorites.count == 0)
            } footer: {
                Text("清理只删缓存和历史记录，不动草稿、已下载文件、登录凭据和设置。清完下次打开仓库/文件会重新联网拉取，断网时没有离线内容可看。")
            }

            Section("文件缓存") {
                cacheRow(icon: "wifi.slash", title: "离线缓存",
                         detail: countText(offline),
                         bytes: offline.bytes, target: .offline)
                cacheRow(icon: "photo", title: "图片缓存",
                         detail: countText(images),
                         bytes: images.bytes, target: .images)
                cacheRow(icon: "network", title: "网络缓存",
                         detail: NSLocalizedString(
                            "接口响应的 HTTP 缓存", comment: ""),
                         bytes: httpBytes, target: .http)
            }

            Section {
                cacheRow(icon: "clock.arrow.circlepath", title: "历史记录",
                         detail: String(format: NSLocalizedString(
                            "最近仓库 %lld · 最近文件 %lld · 搜索 %lld",
                            comment: ""),
                            recentRepos.items.count,
                            recentFiles.items.count,
                            searchHistory.items.count),
                         bytes: nil, target: .history)
                cacheRow(icon: "pin", title: "工作流收藏",
                         detail: String(format: NSLocalizedString(
                            "收藏了 %lld 个工作流", comment: ""),
                            favorites.count),
                         bytes: nil, target: .favorites)
            } header: {
                Text("历史与收藏")
            } footer: {
                Text("历史记录只存在本机，清掉不影响 GitHub 上的任何数据；工作流收藏清掉后 Actions 页不再置顶收藏。")
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("缓存清理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .iconButtonAccessibility("刷新缓存占用")
            }
        }
        .onAppear { refresh() }
        .confirmationDialog(
            pendingClear.map {
                String(format: NSLocalizedString("清理%@？", comment: ""),
                       NSLocalizedString($0.titleKey, comment: ""))
            } ?? "",
            isPresented: Binding(get: { pendingClear != nil },
                                 set: { if !$0 { pendingClear = nil } }),
            titleVisibility: .visible) {
            if let target = pendingClear {
                Button("清理", role: .destructive) { clear(target) }
            }
            Button("取消", role: .cancel) { pendingClear = nil }
        } message: {
            Text("只删缓存/历史记录，草稿、下载文件和登录不受影响。")
        }
        .alert("缓存清理", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func cacheRow(icon: String, title: LocalizedStringKey,
                          detail: String, bytes: Int64?,
                          target: ClearTarget) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
                .decorativeAccessibility()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.textPrimary)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if let bytes {
                Text(verbatim: formatBytes(bytes))
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
            Button(role: .destructive) {
                pendingClear = target
            } label: {
                Text("清理")
            }
            .buttonStyle(.borderless)
            .disabled(isEmpty(target))
        }
    }

    private func isEmpty(_ target: ClearTarget) -> Bool {
        switch target {
        case .offline: return offline.count == 0
        case .images: return images.count == 0
        case .http: return httpBytes == 0
        case .history: return historyCount == 0
        case .favorites: return favorites.count == 0
        case .all:
            return totalBytes == 0 && historyCount == 0 && favorites.count == 0
        }
    }

    private func countText(_ usage: CacheUsage) -> String {
        String(format: NSLocalizedString("%lld 条", comment: ""), usage.count)
    }

    private func refresh() {
        offline = OfflineCacheStore.shared.usage()
        images = ImageCacheStore.shared.diskUsage()
        httpBytes = GitHubAPI.shared.httpCacheBytes
        favorites = WorkflowFavoritesCacheLogic.usage(in: .standard)
    }

    private func clear(_ target: ClearTarget) {
        pendingClear = nil
        switch target {
        case .offline:
            let removed = OfflineCacheStore.shared.clearAll()
            message = removedText(removed)
        case .images:
            let removed = ImageCacheStore.shared.clearAll()
            message = removedText(removed)
        case .http:
            GitHubAPI.shared.clearHTTPCache()
            message = NSLocalizedString("网络缓存已清理。", comment: "")
        case .history:
            recentRepos.clear()
            recentFiles.clearAll()
            searchHistory.clear()
            message = NSLocalizedString("历史记录已清理。", comment: "")
        case .favorites:
            WorkflowFavoritesCacheLogic.clear(in: .standard)
            message = NSLocalizedString("工作流收藏已清理。", comment: "")
        case .all:
            let removed = OfflineCacheStore.shared.clearAll()
                + ImageCacheStore.shared.clearAll()
            GitHubAPI.shared.clearHTTPCache()
            recentRepos.clear()
            recentFiles.clearAll()
            searchHistory.clear()
            WorkflowFavoritesCacheLogic.clear(in: .standard)
            message = String(format: NSLocalizedString(
                "全部缓存已清理，删掉 %lld 个缓存文件（%@），历史记录与收藏也已清空。",
                comment: ""), removed.count, formatBytes(removed.bytes))
        }
        refresh()
    }

    private func removedText(_ removed: CacheUsage) -> String {
        String(format: NSLocalizedString(
            "已清理 %lld 条，释放 %@。", comment: ""),
            removed.count, formatBytes(removed.bytes))
    }
}
