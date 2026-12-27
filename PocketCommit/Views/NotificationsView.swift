import SwiftUI

/// 通知收件箱：未读标记、标为已读、全部已读，点开进对应仓库。
struct NotificationsView: View {
    @State private var notifications: [GitHubNotification] = []
    @State private var showAll = false       // false = 只看未读，true = 全部
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var markingAll = false
    @State private var markingIDs: Set<String> = []

    private var unreadCount: Int { notifications.filter(\.unread).count }

    var body: some View {
        VStack(spacing: 0) {
            Picker("范围", selection: $showAll) {
                Text("未读").tag(false)
                Text("全部").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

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
        } else if notifications.isEmpty {
            EmptyStateView(icon: "bell.slash",
                           title: showAll ? "没有通知" : "没有未读通知",
                           message: "Issue、PR、Release 有新动态时会通知到这里。")
        } else {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Theme.red).font(.subheadline)
                    }
                }
                ForEach(notifications) { item in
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
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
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
    }
}
