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
    // 批量已读（切片51）
    @State private var selecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var batchBusy = false
    @State private var batchProgress: String?

    private var unreadCount: Int { notifications.filter(\.unread).count }
    private var filtered: [GitHubNotification] { filter.apply(to: notifications) }

    var body: some View {
        VStack(spacing: 0) {
            scopeChips

            filterChips

            if let notice {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.green)
                        .decorativeAccessibility()
                    Text(notice)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.green.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 16,
                                                 style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.green.opacity(0.35),
                                      lineWidth: 0.7)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            content

            if selecting { batchBar }
        }
        .appBackground()
        .navigationTitle("通知")
        .onChange(of: filter) { _, _ in selectedIDs = [] }
        .onChange(of: showAll) { _, _ in selectedIDs = [] }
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
                Menu {
                    Button(selecting ? "完成选择" : "选择多条") {
                        selecting.toggle()
                        if !selecting { selectedIDs = [] }
                    }
                    Button {
                        Task {
                            await markBatchRead(
                                ids: BatchNotificationLogic.unreadIDs(in: filtered))
                        }
                    } label: {
                        Label("当前分类全部已读", systemImage: "checkmark.circle")
                    }
                    .disabled(batchBusy
                              || BatchNotificationLogic.unreadIDs(in: filtered).isEmpty)
                    Button {
                        Task { await markAllRead() }
                    } label: {
                        Label("全部已读", systemImage: "checkmark.circle.fill")
                    }
                    .disabled(markingAll || unreadCount == 0)
                } label: {
                    if markingAll || batchBusy {
                        ProgressView()
                    } else {
                        Label("批量已读", systemImage: "checkmark.circle")
                    }
                }
                .disabled(markingAll || batchBusy)
            }
        }
        .refreshable { await load() }
        .task(id: showAll) { await load() }
    }

    /// 范围胶囊：全部蓝选中；未读带红点与计数（演示图同款）
    private var scopeChips: some View {
        HStack(spacing: 8) {
            scopeChip(title: "全部", value: true)
            Button {
                showAll = false
            } label: {
                HStack(spacing: 6) {
                    if unreadCount > 0 {
                        Circle()
                            .fill(Theme.red)
                            .frame(width: 7, height: 7)
                            .decorativeAccessibility()
                    }
                    Text("未读")
                    if unreadCount > 0 {
                        Text(verbatim: "\(unreadCount)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(!showAll
                                        ? Color.white.opacity(0.25)
                                        : Theme.red.opacity(0.18),
                                        in: Capsule())
                    }
                }
                .font(.subheadline.weight(!showAll ? .semibold : .regular))
                .foregroundStyle(!showAll ? Color.white
                                           : Theme.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(!showAll ? Theme.accent
                                      : Color.primary.opacity(0.08),
                            in: Capsule())
                .overlay {
                    if showAll {
                        Capsule().strokeBorder(
                            Color.primary.opacity(0.10), lineWidth: 0.7)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(!showAll ? .isSelected : [])
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("范围")
    }

    private func scopeChip(title: LocalizedStringKey, value: Bool)
        -> some View {
        let selected = showAll == value
        return Button {
            showAll = value
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white
                                          : Theme.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(selected ? Theme.accent
                                     : Color.primary.opacity(0.08),
                            in: Capsule())
                .overlay {
                    if !selected {
                        Capsule().strokeBorder(
                            Color.primary.opacity(0.10), lineWidth: 0.7)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
                            .cardRow()
                    }
                }
                ForEach(filtered) { item in
                    if selecting {
                        Button {
                            if selectedIDs.contains(item.id) {
                                selectedIDs.remove(item.id)
                            } else {
                                selectedIDs.insert(item.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selectedIDs.contains(item.id)
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedIDs.contains(item.id)
                                                     ? Theme.accent
                                                     : Theme.textSecondary)
                                    .accessibilityLabel(selectedIDs.contains(item.id)
                                                        ? "已选中" : "未选中")
                                NotificationRow(item: item)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(batchBusy)
                        .cardRow()
                    } else {
                    NavigationLink {
                        RepoDetailView(repo: item.repository)
                    } label: {
                        NotificationRow(item: item)
                    }
                    .cardRow()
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
                                        : Color.primary.opacity(0.10),
                                    in: Capsule())
                        }
                        .font(.subheadline.weight(filter == candidate ? .semibold : .regular))
                        .foregroundStyle(filter == candidate ? Color.white : Theme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            filter == candidate ? Theme.accent
                                                : Color.primary.opacity(0.08),
                            in: Capsule())
                        .overlay {
                            if filter != candidate {
                                Capsule().strokeBorder(
                                    Color.primary.opacity(0.10),
                                    lineWidth: 0.7)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private var batchBar: some View {
        let selectedUnread = BatchNotificationLogic.selectedUnreadIDs(
            items: notifications, selected: selectedIDs)
        return VStack(spacing: 8) {
            HStack {
                Text("已选 \(selectedIDs.count) 条")
                    .font(.subheadline.weight(.semibold))
                if let batchProgress {
                    Text(batchProgress)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("全选当前分类未读") {
                    selectedIDs = Set(
                        BatchNotificationLogic.unreadIDs(in: filtered))
                }
                .disabled(batchBusy)
                Button("清空选择") { selectedIDs = [] }
                    .disabled(batchBusy || selectedIDs.isEmpty)
            }
            .font(.subheadline)
            Button {
                Task { await markBatchRead(ids: selectedUnread) }
            } label: {
                Label("选中标为已读（\(selectedUnread.count) 条未读）",
                      systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .disabled(batchBusy || selectedUnread.isEmpty)
            Text("逐条调用 GitHub 接口标已读；已读的自动跳过，失败的保留选中可重试。「全部已读」走 GitHub 的一键接口，「当前分类全部已读」只标当前筛选下的未读。")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16,
                                                    style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    /// 逐条标已读：成功的本地更新，失败的保留选中并报原因。
    private func markBatchRead(ids: [String]) async {
        guard !batchBusy, !ids.isEmpty else { return }
        batchBusy = true
        defer { batchBusy = false; batchProgress = nil }
        var succeeded: Set<String> = []
        var failures: [String] = []
        for (index, id) in ids.enumerated() {
            batchProgress = "\(index + 1)/\(ids.count)"
            do {
                try await GitHubAPI.shared.markNotificationRead(id: id)
                succeeded.insert(id)
            } catch {
                if error.isCancellationError { break }
                failures.append((error as? LocalizedError)?.errorDescription
                                ?? error.localizedDescription)
            }
        }
        notifications = BatchNotificationLogic.applyingRead(
            items: notifications, readIDs: succeeded, showAll: showAll)
        selectedIDs.subtract(succeeded)
        if failures.isEmpty {
            notice = String(
                format: NSLocalizedString("已标为已读 %lld 条", comment: ""),
                succeeded.count)
            errorMessage = nil
        } else {
            errorMessage = String(
                format: NSLocalizedString(
                    "成功 %lld 条，失败 %lld 条（已保留选中可重试）：%@",
                    comment: ""),
                succeeded.count, failures.count,
                failures.first ?? "")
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

    /// 类型色（演示图）：PR 紫、Issue 绿、提交蓝、Release 橙
    private var typeColor: Color {
        switch item.subject.type {
        case "PullRequest": return .purple
        case "Issue": return Theme.green
        case "Release": return Theme.orange
        case "Commit": return Theme.accent
        default: return Theme.textSecondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: item.iconName)
                    .font(.body)
                    .foregroundStyle(item.unread ? typeColor
                                                 : Theme.textSecondary)
                    .frame(width: 38, height: 38)
                    .background((item.unread ? typeColor
                                             : Theme.textSecondary)
                                    .opacity(0.15),
                                in: RoundedRectangle(cornerRadius: 11,
                                                     style: .continuous))
                    .decorativeAccessibility()
                if item.unread {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 9, height: 9)
                        .offset(x: 3, y: -3)
                        .decorativeAccessibility()
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(item.subject.title)
                    .font(.subheadline.weight(item.unread
                                              ? .semibold : .regular))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    StatusBadge(text: LocalizedStringKey(item.typeText),
                                color: typeColor)
                    Text(verbatim: item.reasonText)
                        .lineLimit(1)
                    Text("·")
                    Text(item.updatedAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                Text(item.repository.fullName)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .opacity(item.unread ? 1 : 0.65)
        // 未读不能只靠蓝点+加粗：整行合并念，状态放最前面
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: AccessibilityText.joined([
            item.unread ? NSLocalizedString("未读", comment: "") : nil,
            item.subject.title, item.typeText, item.repository.fullName,
        ])))
    }
}

/// 演示图列表卡行：白 8% 玻璃感底 + 高光描边，圆角 16。
/// 用 listRowBackground，系统 chevron / 左滑留在卡面内。
fileprivate extension View {
    func cardRow() -> some View {
        listRowBackground(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.07))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10),
                                      lineWidth: 0.7)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 3)
        )
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 11, leading: 30,
                                  bottom: 11, trailing: 30))
    }
}
