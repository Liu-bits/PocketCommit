import SwiftUI

/// 通知收件箱：未读/全部范围 + 按原因分类（提及/指派/审查请求），
/// 未读标记、标为已读、全部已读，点开进对应仓库。分类是本地过滤已加载列表。
struct NotificationsView: View {
    @State private var notifications: [GitHubNotification] = []
    @State private var showAll = false       // false = 只看未读，true = 全部
    @State private var filter: NotificationFilter = .all
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var markingAll = false
    @State private var markingIDs: Set<String> = []
    @State private var threadBusyIDs: Set<String> = []

    private var unreadCount: Int { notifications.filter(\.unread).count }
    private var filtered: [GitHubNotification] { filter.apply(to: notifications) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("范围", selection: $showAll) {
                Text("未读").tag(false)
                Text("全部").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            filterChips

            if let notice {
                Text(notice)
                    .font(.subheadline)
                    .foregroundStyle(Theme.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            content
        }
        .appBackground()
        .navigationTitle("通知")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    MyInvitationsView()
                } label: {
                    Image(systemName: "envelope")
                }
                .iconButtonAccessibility("我收到的邀请")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    WatchedReposView()
                } label: {
                    Image(systemName: "eye")
                }
                .iconButtonAccessibility("我 Watch 的仓库")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await markAllRead() }
                } label: {
                    if markingAll {
                        ProgressView()
                    } else {
                        Label("全部已读", systemImage: "checkmark.circle")
                    }
                }
                .disabled(markingAll || unreadCount == 0)
            }
        }
        .refreshable { await load() }
        .task(id: showAll) { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if loading && notifications.isEmpty {
            SkeletonListView()
        } else if notifications.isEmpty, let errorMessage {
            ErrorRetryView(message: errorMessage) {
                Task { await load() }
            }
        } else if filtered.isEmpty {
            EmptyStateView(icon: "bell.slash",
                           title: notifications.isEmpty
                               ? (showAll ? "没有通知" : "没有未读通知")
                               : "这个分类下没有通知",
                           message: notifications.isEmpty
                               ? "Issue、PR、Release 有新动态时会通知到这里。"
                               : "换个分类看看，或者切到「全部」范围。")
        } else {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                    }
                }
                ForEach(filtered) { item in
                    NavigationLink {
                        RepoDetailView(repo: item.repository)
                    } label: {
                        NotificationRow(item: item)
                    }
                    .swipeActions(edge: .leading) {
                        if item.unread {
                            Button {
                                Task { await markRead(item) }
                            } label: {
                                Label("标为已读", systemImage: "checkmark.circle.fill")
                            }
                            .tint(Theme.green)
                            .disabled(markingIDs.contains(item.id))
                        }
                    }
                    .contextMenu {
                        if item.unread {
                            Button {
                                Task { await markRead(item) }
                            } label: {
                                Label("标为已读", systemImage: "checkmark.circle")
                            }
                            .disabled(markingIDs.contains(item.id))
                        }
                        Button {
                            Task { await ignoreThread(item) }
                        } label: {
                            Label("忽略此话题", systemImage: "bell.slash")
                        }
                        .disabled(threadBusyIDs.contains(item.id))
                        Button {
                            Task { await unsubscribeThread(item) }
                        } label: {
                            Label("取消订阅此话题", systemImage: "bell")
                        }
                        .disabled(threadBusyIDs.contains(item.id))
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    /// 分类 chips：带各自计数，选中态用 accent 填充
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NotificationFilter.allCases) { candidate in
                    let count = candidate.count(in: notifications)
                    Button {
                        filter = candidate
                    } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: candidate.label)
                            Text(verbatim: "\(count)")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    filter == candidate
                                        ? Color.white.opacity(0.25)
                                        : Theme.surface,
                                    in: Capsule())
                        }
                        .font(.subheadline.weight(filter == candidate ? .semibold : .regular))
                        .foregroundStyle(filter == candidate ? Color.white : Theme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            filter == candidate ? Theme.accent : Theme.surface,
                            in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            notifications = try await GitHubAPI.shared.notifications(all: showAll)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func markRead(_ item: GitHubNotification) async {
        guard !markingIDs.contains(item.id) else { return }
        markingIDs.insert(item.id)
        defer { markingIDs.remove(item.id) }
        do {
            try await GitHubAPI.shared.markNotificationRead(id: item.id)
            if showAll {
                notifications = notifications.map {
                    $0.id == item.id
                        ? GitHubNotification(id: $0.id, unread: false, reason: $0.reason,
                                             updatedAt: $0.updatedAt, subject: $0.subject,
                                             repository: $0.repository)
                        : $0
                }
            } else {
                notifications.removeAll { $0.id == item.id }
            }
            notice = NSLocalizedString("已标为已读", comment: "")
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 忽略单个话题：之后这个 Issue/PR 再有动态也不通知，
    /// 不影响仓库级 Watch 设置。
    private func ignoreThread(_ item: GitHubNotification) async {
        guard !threadBusyIDs.contains(item.id) else { return }
        threadBusyIDs.insert(item.id)
        defer { threadBusyIDs.remove(item.id) }
        do {
            _ = try await GitHubAPI.shared.setThreadSubscription(
                id: item.id, ignored: true)
            notifications.removeAll { $0.id == item.id }
            notice = NSLocalizedString(
                "已忽略此话题，之后它有新动态也不再通知", comment: "")
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 取消话题订阅：回到由仓库级 Watch 设置决定是否通知。
    private func unsubscribeThread(_ item: GitHubNotification) async {
        guard !threadBusyIDs.contains(item.id) else { return }
        threadBusyIDs.insert(item.id)
        defer { threadBusyIDs.remove(item.id) }
        do {
            try await GitHubAPI.shared.deleteThreadSubscription(id: item.id)
            notice = NSLocalizedString(
                "已取消订阅此话题，之后按仓库的 Watch 设置决定",
                comment: "")
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func markAllRead() async {
        guard !markingAll else { return }
        markingAll = true
        defer { markingAll = false }
        do {
            try await GitHubAPI.shared.markAllNotificationsRead()
            if showAll {
                notifications = notifications.map {
                    GitHubNotification(id: $0.id, unread: false, reason: $0.reason,
                                       updatedAt: $0.updatedAt, subject: $0.subject,
                                       repository: $0.repository)
                }
            } else {
                notifications = []
            }
            notice = NSLocalizedString("全部通知已标为已读", comment: "")
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

struct NotificationRow: View {
    let item: GitHubNotification

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: item.iconName)
                    .foregroundStyle(item.unread ? Theme.accent : Theme.textSecondary)
                    .padding(8)
                    .glassEffect(.regular, in: Circle())
                if item.unread {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 9, height: 9)
                        .offset(x: 2, y: -2)
                        .decorativeAccessibility()
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.subject.title)
                    .font(.subheadline.weight(item.unread ? .semibold : .regular))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    StatusBadge(text: LocalizedStringKey(item.typeText),
                                color: Theme.accent)
                    Text(verbatim: item.reasonText)
                    Text(item.repository.fullName)
                        .lineLimit(1)
                    Text("·")
                    Text(item.updatedAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .opacity(item.unread ? 1 : 0.65)
        // 未读不能只靠蓝点+加粗：整行合并念，状态放最前面
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: AccessibilityText.joined([
            item.unread ? NSLocalizedString("未读", comment: "") : nil,
            item.subject.title, item.typeText, item.repository.fullName,
        ])))
    }
}
