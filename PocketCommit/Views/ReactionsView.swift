import SwiftUI

/// 表情反应条：挂在 Issue/PR 正文和每条评论下面。
/// 已有人点的种类显示成玻璃胶囊（emoji + 人数，我点的描边高亮），
/// 点胶囊切换我的反应；笑脸按钮打开全部 8 种菜单。
/// 加载失败只在这一条里报错重试，不挡正文和评论；
/// 没人点过时只留一个添加按钮，不占版面、不编造计数。
struct ReactionsBar: View {
    let repo: Repository
    let target: ReactionTarget

    @EnvironmentObject var auth: AuthService
    @State private var reactions: [GitHubReaction] = []
    @State private var loaded = false
    @State private var loading = false
    @State private var busyKind: ReactionKind?
    @State private var errorMessage: String?
    @State private var showWho: ReactionGroup?

    private var groups: [ReactionGroup] {
        ReactionsLogic.groups(from: reactions, myLogin: auth.user?.login)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if loading && !loaded {
                    ProgressView().controlSize(.small)
                    Text("正在加载反应…")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(groups) { group in
                        chip(group)
                    }
                    addMenu
                }
                Spacer(minLength: 0)
            }
            if loaded && ReactionsLogic.mayBeTruncated(
                loadedCount: reactions.count) {
                Text("反应很多，只显示前 100 条，计数可能不全。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let errorMessage {
                HStack(spacing: 8) {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Theme.red)
                    Button("重试") {
                        Task { await load() }
                    }
                    .font(.caption)
                    .disabled(loading)
                }
            }
        }
        .task { await load() }
        .sheet(item: $showWho) { group in
            NavigationStack {
                List {
                    Section {
                        ForEach(group.userLogins, id: \.self) { login in
                            Text(login)
                                .foregroundStyle(Theme.textPrimary)
                        }
                        if group.userLogins.count < group.count {
                            Text("还有人的账号已注销，只计人数不显示名字。")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } header: {
                        Text("\(group.kind.emoji) \(group.count)")
                    }
                }
                .appBackground()
                .navigationTitle(LocalizedStringKey(group.kind.labelKey))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showWho = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func chip(_ group: ReactionGroup) -> some View {
        Button {
            Task { await toggle(group.kind) }
        } label: {
            HStack(spacing: 4) {
                Text(group.kind.emoji)
                Text("\(group.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(group.isMine
                                     ? Theme.accent : Theme.textPrimary)
                if busyKind == group.kind {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(.regular.tint(group.isMine
                                       ? Theme.accent.opacity(0.25)
                                       : Color.clear),
                         in: Capsule())
            .overlay {
                if group.isMine {
                    Capsule().strokeBorder(Theme.accent, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(busyKind != nil)
        .accessibilityLabel(Text(String(
            format: NSLocalizedString("%@，%lld 人", comment: ""),
            NSLocalizedString(group.kind.labelKey, comment: ""),
            group.count)))
        .accessibilityValue(Text(group.isMine
                                 ? NSLocalizedString("你已点，点按取消",
                                                     comment: "")
                                 : NSLocalizedString("点按添加你的反应",
                                                     comment: "")))
        .contextMenu {
            Button {
                showWho = group
            } label: {
                Label("谁点的", systemImage: "person.2")
            }
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(ReactionKind.allCases) { kind in
                let mine = groups.first { $0.kind == kind }?.isMine == true
                Button {
                    Task { await toggle(kind) }
                } label: {
                    Label {
                        Text("\(kind.emoji) \(NSLocalizedString(kind.labelKey, comment: ""))\(mine ? " ✓" : "")")
                    } icon: {
                        Image(systemName: mine
                              ? "checkmark.circle.fill" : "circle")
                    }
                }
            }
        } label: {
            Image(systemName: "face.smiling")
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: Capsule())
        }
        .disabled(busyKind != nil)
        .iconButtonAccessibility("添加表情反应")
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            reactions = try await GitHubAPI.shared.reactions(
                repo: repo, target: target)
            loaded = true
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 点一下切换：我点过就删，没点就加。
    /// 失败不改本地列表（不假装成功），错误显示在反应条下面。
    private func toggle(_ kind: ReactionKind) async {
        guard busyKind == nil else { return }
        busyKind = kind
        defer { busyKind = nil }
        do {
            if let myID = groups.first(where: { $0.kind == kind })?
                .myReactionID {
                try await GitHubAPI.shared.removeReaction(
                    repo: repo, target: target, reactionID: myID)
                reactions = ReactionsLogic.applyingRemove(
                    reactionID: myID, from: reactions)
            } else {
                let created = try await GitHubAPI.shared.addReaction(
                    repo: repo, target: target, kind: kind)
                reactions = ReactionsLogic.applyingAdd(
                    created, to: reactions)
            }
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
