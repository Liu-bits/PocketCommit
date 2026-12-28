import SwiftUI

/// 转移状态与接收转移。
/// GitHub 没有查询待接受转移、也没有代替接收方接受的公开接口：
/// 这里展示本机记录的待处理转移并逐条核查所有者，
/// 接收转移给网页入口（打开新地址点 Accept transfer）。
struct TransferStatusView: View {
    /// 从某个仓库进来时预填预期新地址（可空）。
    var presetFullName: String = ""

    @State private var pending: [PendingTransfer] = []
    @State private var statuses: [String: TransferLogic.Status] = [:]
    @State private var checking: Set<String> = []
    @State private var receiveInput = ""
    @State private var receiveResult: String?
    @State private var receiveBusy = false
    @State private var errorMessage: String?
    @Environment(\.openURL) private var openURL

    private let store = PendingTransferStore()

    var body: some View {
        List {
            Section("我发起的转移") {
                if pending.isEmpty {
                    Text("本机没有待处理转移记录。在 App 里发起转让后会自动记在这里；换设备或重装 App 记录就没有了，GitHub 没有接口能查回来。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                ForEach(pending) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(item.oldFullName) → \(item.expectedFullName)")
                            .font(.subheadline.weight(.semibold))
                        Text(String(format: NSLocalizedString(
                            "发起于 %@", comment: ""),
                            item.initiatedAt.formatted(
                                date: .abbreviated, time: .shortened)))
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                        statusLine(item)
                        HStack(spacing: 12) {
                            Button("核查状态") {
                                Task { await check(item) }
                            }
                            .disabled(checking.contains(item.id))
                            if checking.contains(item.id) {
                                ProgressView().controlSize(.small)
                            }
                            Spacer()
                            Button("移除记录", role: .destructive) {
                                pending = store.remove(id: item.id)
                                statuses[item.id] = nil
                            }
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 2)
                }
            }
            Section("接收转移") {
                Text("有人把仓库转给你时，GitHub 没有接口能在 App 里直接接受：打开新地址的网页，登录后点 Accept transfer 才算接收完成。下面先核查新地址现在归谁，再去网页接受。")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                TextField("预期新地址 owner/repo", text: $receiveInput)
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
                if !receiveInput.isEmpty
                    && !TransferLogic.isValidFullName(receiveInput) {
                    Text("填 owner/repo 这种完整地址")
                        .font(.caption).foregroundStyle(Theme.red)
                }
                Button("核查新地址") { Task { await checkReceive() } }
                    .disabled(receiveBusy
                              || !TransferLogic.isValidFullName(receiveInput))
                if let receiveResult {
                    Text(receiveResult)
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if let parts = TransferLogic.splitFullName(receiveInput),
                   let url = URL(string:
                    "https://github.com/\(parts.owner)/\(parts.name)") {
                    Button {
                        openURL(url)
                    } label: {
                        Label("打开网页接受转移",
                              systemImage: "safari")
                    }
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(Theme.red) }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("转移状态")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            pending = store.load()
            if receiveInput.isEmpty { receiveInput = presetFullName }
        }
        .refreshable { pending = store.load() }
    }

    @ViewBuilder
    private func statusLine(_ item: PendingTransfer) -> some View {
        switch statuses[item.id] {
        case .completed(let current):
            Label(String(format: NSLocalizedString(
                "已完成，现在是 %@", comment: ""), current),
                  systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(Theme.green)
        case .stillOldOwner:
            Label("还在旧所有者名下，对方还没接受",
                  systemImage: "clock")
                .font(.caption).foregroundStyle(Theme.orange)
        case .movedElsewhere(let current):
            Label(String(format: NSLocalizedString(
                "仓库现在在 %@ 名下", comment: ""), current),
                  systemImage: "arrow.triangle.branch")
                .font(.caption).foregroundStyle(Theme.orange)
        case .notVisible:
            Label("查不到这个仓库，可能还没接受、已过期或你没权限看",
                  systemImage: "questionmark.circle")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        case nil:
            EmptyView()
        }
    }

    private func check(_ item: PendingTransfer) async {
        guard !checking.contains(item.id) else { return }
        checking.insert(item.id)
        defer { checking.remove(item.id) }
        // 先查新地址，查不到再查旧地址（转移后旧地址会重定向）
        var fetched: Repository?
        do {
            fetched = try await GitHubAPI.shared.repository(
                fullName: item.expectedFullName)
        } catch let error as GitHubError where error.isNotFound {
            fetched = try? await GitHubAPI.shared.repository(
                fullName: item.oldFullName)
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            return
        }
        errorMessage = nil
        statuses[item.id] = TransferLogic.status(
            pending: item, fetched: fetched)
    }

    private func checkReceive() async {
        guard let parts = TransferLogic.splitFullName(receiveInput),
              !receiveBusy else { return }
        receiveBusy = true
        defer { receiveBusy = false }
        do {
            let repo = try await GitHubAPI.shared.repository(
                fullName: "\(parts.owner)/\(parts.name)")
            if repo.ownerLogin.lowercased() == parts.owner.lowercased() {
                receiveResult = String(format: NSLocalizedString(
                    "%@ 已经在 %@ 名下。如果还没接受，打开网页看有没有 Accept transfer 按钮。",
                    comment: ""), repo.fullName, parts.owner)
            } else {
                receiveResult = String(format: NSLocalizedString(
                    "这个地址现在实际是 %@，还没转到 %@ 名下。",
                    comment: ""), repo.fullName, parts.owner)
            }
            errorMessage = nil
        } catch let error as GitHubError where error.isNotFound {
            receiveResult = NSLocalizedString(
                "查不到这个地址：转移可能还没接受、已过期，或仓库是私有的你暂时看不到。打开网页确认。",
                comment: "")
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// Fork 同步上游：看落后多少，一键 merge-upstream。
/// 冲突（409）不硬覆盖，如实说明去网页/PR 解决。
struct ForkSyncView: View {
    let repo: Repository
    let branch: String

    @State private var detail: Repository?
    @State private var compare: CompareResult?
    @State private var loading = true
    @State private var syncing = false
    @State private var confirmSync = false
    @State private var notice: String?
    @State private var errorMessage: String?
    @State private var conflict = false
    @Environment(\.openURL) private var openURL

    private var parent: Repository.ParentRepo? {
        detail?.parent ?? detail?.source ?? repo.parent ?? repo.source
    }

    var body: some View {
        List {
            if loading {
                Section { SkeletonListView(rows: 3) }
            } else if repo.isFork != true && parent == nil {
                Section {
                    EmptyStateView(
                        icon: "arrow.triangle.branch",
                        title: "这不是 Fork",
                        message: "只有 Fork 出来的仓库才能同步上游。")
                }
            } else if let parent {
                Section("上游仓库") {
                    Text(parent.fullName)
                        .font(.subheadline.weight(.semibold))
                    Text(String(format: NSLocalizedString(
                        "同步分支 %@ 到上游同名分支", comment: ""), branch))
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                    if let url = parent.htmlUrl {
                        Button {
                            openURL(url)
                        } label: {
                            Label("打开上游仓库", systemImage: "safari")
                        }
                    }
                }
                Section("同步状态") {
                    if let compare {
                        stateLine(compare)
                        Button("同步上游更新…") { confirmSync = true }
                            .disabled(syncing || !ForkSyncLogic.canSync(
                                aheadBy: compare.aheadBy,
                                behindBy: compare.behindBy))
                    } else {
                        Text("没能比对出落后多少，可以直接尝试同步，GitHub 会判定。")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                        Button("同步上游更新…") { confirmSync = true }
                            .disabled(syncing)
                    }
                    if syncing {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在同步…").font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            } else {
                Section {
                    EmptyStateView(
                        icon: "questionmark.circle",
                        title: "找不到上游",
                        message: "这个 Fork 的上游信息拉不到，可能上游已被删除或离开了 Fork 网络。")
                }
            }
            if conflict {
                Section("有冲突") {
                    Text("上游更新和你分支的改动冲突，GitHub 不能自动同步。去网页用 Sync fork 创建 PR 解决冲突，或在电脑上合并上游。App 不会强行覆盖你的分支。")
                        .font(.caption).foregroundStyle(Theme.orange)
                    if let url = repo.htmlUrl {
                        Button {
                            openURL(url)
                        } label: {
                            Label("打开仓库网页处理", systemImage: "safari")
                        }
                    }
                }
            }
            if let notice {
                Section { Text(notice).foregroundStyle(Theme.green) }
            }
            if let errorMessage {
                Section {
                    ErrorRetryView(message: errorMessage) {
                        Task { await load() }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("同步上游")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("同步上游更新？",
                            isPresented: $confirmSync,
                            titleVisibility: .visible) {
            Button("确认同步") { Task { await sync() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text(String(format: NSLocalizedString(
                "把上游 %@ 的 %@ 分支合并进你的 Fork。你的独有提交会保留；有冲突时 GitHub 会拒绝，不会覆盖。",
                comment: ""), parent?.fullName ?? "", branch))
        }
    }

    @ViewBuilder
    private func stateLine(_ compare: CompareResult) -> some View {
        switch ForkSyncLogic.state(aheadBy: compare.aheadBy,
                                   behindBy: compare.behindBy) {
        case .upToDate:
            Label("已经和上游一致", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.green)
        case .behind(let count):
            Label(String(format: NSLocalizedString(
                "落后上游 %lld 个提交", comment: ""), count),
                  systemImage: "arrow.down.circle")
                .foregroundStyle(Theme.orange)
        case .aheadOnly(let count):
            Label(String(format: NSLocalizedString(
                "比上游多 %lld 个提交，不用同步", comment: ""), count),
                  systemImage: "arrow.up.circle")
                .foregroundStyle(Theme.textSecondary)
        case .diverged(let ahead, let behind):
            Label(String(format: NSLocalizedString(
                "已分叉：你多 %lld 个，落后上游 %lld 个", comment: ""),
                ahead, behind),
                  systemImage: "arrow.triangle.branch")
                .foregroundStyle(Theme.orange)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let fetched = try await GitHubAPI.shared.repositoryDetail(
                repo: repo)
            detail = fetched
            errorMessage = nil
            if let parent = fetched.parent ?? fetched.source,
               let owner = parent.ownerLogin {
                // 比对失败不挡同步按钮，状态区如实说明没比对出来
                compare = try? await GitHubAPI.shared.compareRefs(
                    repo: repo,
                    base: ForkSyncLogic.upstreamRef(
                        parentOwner: owner, branch: branch),
                    head: branch)
            }
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func sync() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        conflict = false
        do {
            let result = try await GitHubAPI.shared.mergeUpstream(
                repo: repo, branch: branch)
            if let key = ForkSyncLogic.mergeTypeTextKey(result.mergeType) {
                notice = NSLocalizedString(key, comment: "")
            } else if let message = result.message, !message.isEmpty {
                notice = message
            } else {
                notice = NSLocalizedString("同步完成", comment: "")
            }
            errorMessage = nil
            await load()
        } catch let error as GitHubError
            where ForkSyncLogic.isConflict(statusCode: error.statusCode) {
            conflict = true
            notice = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
