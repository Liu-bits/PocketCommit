import SwiftUI

/// 仓库体积分析：只拉文件树大小，不下载文件内容。
/// 合计是所选分支当前快照，不含 Git 历史；LFS 真实体积不在内（界面明说）。
struct RepoSizeView: View {
    let repo: Repository

    @State private var branch: String
    @State private var branches: [String] = []
    @State private var headSHA = ""
    @State private var analysis: RepoSizeLogic.Analysis?
    @State private var entries: [TreeEntry] = []
    @State private var largeThreshold: Int64 = 1_024 * 1_024
    @State private var treeTruncated = false
    /// 结果对应的分支：分析后切换 Picker 不能让文件链接串到新分支
    @State private var analyzedBranch = ""
    @State private var loading = false
    @State private var error: String?

    init(repo: Repository) {
        self.repo = repo
        _branch = State(initialValue: repo.defaultBranch)
    }

    var body: some View {
        List {
            controlSection
            if let analysis {
                summarySection(analysis)
                largestSection(analysis)
                largeFilesSection(analysis)
                duplicatesSection()
                dependencyFilesSection()
                ciConfigSection()
                licenseFilesSection()
                directorySection(analysis)
                extensionSection(analysis)
                bucketSection(analysis)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationTitle("仓库体积分析")
        .task {
            await loadBranches()
            await load()
        }
    }

    private var controlSection: some View {
        Section {
            if branches.count > 1 {
                Picker("分支", selection: $branch) {
                    ForEach(branches, id: \.self) { Text($0).tag($0) }
                }
                .disabled(loading)
                .onChange(of: branch) { _, _ in
                    Task { await load() }
                }
            } else {
                LabeledContent("分支", value: branch)
            }
            if loading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在拉取文件树…").foregroundStyle(.secondary)
                }
            } else {
                Button {
                    Task { await load() }
                } label: {
                    Label(analysis == nil ? "开始分析" : "重新分析",
                          systemImage: "externaldrive")
                }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if !analyzedBranch.isEmpty, analyzedBranch != branch {
                LabeledContent("已分析分支", value: analyzedBranch)
            }
        } footer: {
            Text("只用文件树里的大小，不下载文件内容；合计是所选分支当前快照，不含 Git 历史。Git LFS 文件在树里只是指针，真实体积不在内。")
        }
    }

    private func summarySection(_ a: RepoSizeLogic.Analysis) -> some View {
        Section("汇总") {
            LabeledContent("文件总大小", value: formatBytes(a.totalBytes))
            LabeledContent("文件数", value: "\(a.fileCount)")
            LabeledContent("目录数", value: "\(a.directoryCount)")
            if a.submoduleCount > 0 {
                LabeledContent("子模块", value: "\(a.submoduleCount)")
            }
            if a.emptyFileCount > 0 {
                LabeledContent("空文件", value: "\(a.emptyFileCount)")
            }
            LabeledContent("单个文件大小中位数", value: formatBytes(a.medianBytes))
            LabeledContent("单个文件平均大小", value: formatBytes(a.meanBytes))
            LabeledContent("最大的 10 个文件占比",
                           value: percent(a.top10Share))
            if a.binaryBytes > 0 {
                LabeledContent("二进制文件",
                               value: "\(formatBytes(a.binaryBytes)) · \(percent(RepoSizeLogic.share(part: a.binaryBytes, total: a.totalBytes)))")
            }
            if a.vendoredBytes > 0 {
                LabeledContent("第三方目录",
                               value: "\(formatBytes(a.vendoredBytes)) · \(percent(RepoSizeLogic.share(part: a.vendoredBytes, total: a.totalBytes)))")
            }
            if let sizeKB = repo.sizeKB {
                LabeledContent("GitHub 报告的仓库大小",
                               value: formatBytes(Int64(sizeKB) * 1024))
                Text("GitHub 报告值含 Git 历史等，与上面当前分支文件合计口径不同，不能直接相减。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if a.unknownSizeCount > 0 {
                Text(String(format: NSLocalizedString("有 %lld 个文件 GitHub 没给大小，未计入合计。", comment: ""),
                            a.unknownSizeCount))
                    .font(.footnote).foregroundStyle(.orange)
            }
            if treeTruncated {
                Text("仓库文件树被 GitHub 截断，统计只覆盖返回的部分。")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private func largestSection(_ a: RepoSizeLogic.Analysis) -> some View {
        Section("最大的文件") {
            if a.largestFiles.isEmpty {
                Text("这个分支没有文件。").foregroundStyle(.secondary)
            }
            ForEach(a.largestFiles) { file in
                NavigationLink {
                    FileView(repo: repo, branch: analyzedBranch.isEmpty ? branch : analyzedBranch, path: file.path,
                             headSHA: headSHA)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.path).font(.subheadline).lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(formatBytes(file.bytes)) · \(percent(RepoSizeLogic.share(part: file.bytes, total: a.totalBytes)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func largeFilesSection(_ a: RepoSizeLogic.Analysis) -> some View {
        let summary = RepoLargeDuplicateLogic.largeFiles(
            entries: entries, threshold: largeThreshold)
        return Section {
            Picker("大文件阈值", selection: $largeThreshold) {
                ForEach(RepoLargeDuplicateLogic.thresholdOptions, id: \.self) { option in
                    Text(String(format: NSLocalizedString("大于 %@", comment: ""),
                                formatBytes(option)))
                        .tag(option)
                }
            }
            if summary.files.isEmpty {
                Text("没有超过这个大小的文件。").foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个大文件合计", comment: ""),
                           summary.files.count),
                    value: "\(formatBytes(summary.totalBytes)) · \(percent(RepoSizeLogic.share(part: summary.totalBytes, total: a.totalBytes)))")
                if summary.overLimitCount > 0 {
                    Text(String(format: NSLocalizedString("有 %lld 个文件超过 GitHub 100 MB 上限，正常推送会被拒绝（多半是 LFS 或历史遗留）。", comment: ""),
                                summary.overLimitCount))
                        .font(.footnote).foregroundStyle(.red)
                } else if summary.overWarningCount > 0 {
                    Text(String(format: NSLocalizedString("有 %lld 个文件超过 50 MB，推送时 GitHub 会警告，建议改用 Git LFS。", comment: ""),
                                summary.overWarningCount))
                        .font(.footnote).foregroundStyle(.orange)
                }
                ForEach(summary.files.prefix(50)) { file in
                    NavigationLink {
                        FileView(repo: repo, branch: analyzedBranch.isEmpty ? branch : analyzedBranch, path: file.path,
                                 headSHA: headSHA)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.path).font(.subheadline).lineLimit(1)
                                .truncationMode(.middle)
                            HStack(spacing: 6) {
                                Text(formatBytes(file.bytes))
                                    .font(.caption).foregroundStyle(.secondary)
                                if file.overGitHubLimit {
                                    Text("超过 100 MB").font(.caption2)
                                        .foregroundStyle(.red)
                                } else if file.overGitHubWarning {
                                    Text("超过 50 MB").font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
                if summary.files.count > 50 {
                    Text(String(format: NSLocalizedString("还有 %lld 个大文件未显示。", comment: ""),
                                summary.files.count - 50))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("大文件清单")
        } footer: {
            Text("GitHub 单文件超过 50 MB 推送警告、超过 100 MB 拒绝；LFS 文件在树里只是指针，不会出现在这里。")
        }
    }

    private func duplicatesSection() -> some View {
        let summary = RepoLargeDuplicateLogic.duplicates(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有内容完全相同的文件。").foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 组重复 · %lld 个文件", comment: ""),
                           summary.groups.count, summary.duplicateFileCount),
                    value: String(format: NSLocalizedString("可省 %@", comment: ""),
                                  formatBytes(summary.wastedBytes)))
                ForEach(summary.groups.prefix(30)) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: NSLocalizedString("%lld 份 · 每份 %@ · 可省 %@", comment: ""),
                                    group.count, formatBytes(group.bytesEach),
                                    formatBytes(group.wastedBytes)))
                            .font(.subheadline.weight(.medium))
                        ForEach(group.paths, id: \.self) { path in
                            NavigationLink {
                                FileView(repo: repo, branch: analyzedBranch.isEmpty ? branch : analyzedBranch, path: path,
                                         headSHA: headSHA)
                            } label: {
                                Text(path).font(.caption).lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                if summary.groups.count > 30 {
                    Text(String(format: NSLocalizedString("还有 %lld 组重复未显示。", comment: ""),
                                summary.groups.count - 30))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if summary.emptyFileCount > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个空文件（不占体积，未计入重复）。", comment: ""),
                            summary.emptyFileCount))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if summary.unknownSizeCount > 0 {
                Text(String(format: NSLocalizedString("有 %lld 个文件 GitHub 没给大小，无法判定是否重复。", comment: ""),
                            summary.unknownSizeCount))
                    .font(.footnote).foregroundStyle(.orange)
            }
        } header: {
            Text("重复文件")
        } footer: {
            Text("按 Git blob SHA 判定：SHA 相同就是内容逐字节相同；大小相同但内容不同不算重复。只留一份能省的体积如上。")
        }
    }

    private func dependencyFilesSection() -> some View {
        let summary = RepoDependencyFilesLogic.summarize(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现常见的依赖清单或锁文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个生态 · %lld 个文件", comment: ""),
                           summary.groups.count, summary.fileCount),
                    value: String(format: NSLocalizedString("清单 %lld · 锁文件 %lld", comment: ""),
                                  summary.manifestCount, summary.lockCount))
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(group.ecosystem)
                                .font(.subheadline.weight(.medium))
                            if group.manifestWithoutLock {
                                Text("未发现锁文件").font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            Text(formatBytes(group.totalBytes))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files) { file in
                            NavigationLink {
                                FileView(repo: repo,
                                         branch: analyzedBranch.isEmpty ? branch : analyzedBranch,
                                         path: file.path, headSHA: headSHA)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(file.path).font(.caption).lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Text(kindTitle(file.kind)).font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if let bytes = file.bytes {
                                        Text(formatBytes(bytes)).font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个依赖文件在第三方目录里，未计入（不是本项目自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("依赖文件清单")
        } footer: {
            Text("按文件名识别各生态的清单与锁文件，只看文件树不解析依赖本身；解析依赖去安全页的依赖图（需要仓库开启）。同名普通文件可能误认。")
        }
    }

    private func ciConfigSection() -> some View {
        let summary = RepoCIConfigLogic.summarize(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现常见的 CI 配置文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个服务 · %lld 个文件", comment: ""),
                           summary.groups.count, summary.fileCount),
                    value: String(format: NSLocalizedString("GitHub Actions 工作流 %lld 个", comment: ""),
                                  summary.workflowCount))
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(group.provider)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(formatBytes(group.totalBytes))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files) { file in
                            treeFileRow(path: file.path,
                                        detail: ciKindTitle(file.kind),
                                        bytes: file.bytes)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个 CI 配置文件在第三方目录里，未计入（不是本项目自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("CI 配置文件清单")
        } footer: {
            Text("按各家 CI 的约定路径识别，只看文件树不解析内容；通用文件名（如 pipeline.yml）不猜。GitHub Actions 的触发与运行在 Actions 页。")
        }
    }

    private func ciKindTitle(_ kind: RepoCIConfigLogic.Kind) -> String {
        switch kind {
        case .workflow: return NSLocalizedString("工作流", comment: "")
        case .pipeline: return NSLocalizedString("流水线", comment: "")
        case .config: return NSLocalizedString("配置", comment: "")
        case .script: return NSLocalizedString("脚本", comment: "")
        }
    }

    private func licenseFilesSection() -> some View {
        let summary = RepoLicenseFilesLogic.summarize(entries: entries)
        return Section {
            if summary.files.isEmpty {
                Text("没有发现许可证类文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("根目录许可证 %lld 份", comment: ""),
                           summary.rootLicenseCount),
                    value: summary.hints.isEmpty
                        ? NSLocalizedString("文件名无提示", comment: "")
                        : summary.hints.joined(separator: " · "))
                ForEach(summary.files) { file in
                    treeFileRow(path: file.path,
                                detail: licenseDetail(file),
                                bytes: file.bytes)
                }
            }
            if summary.missingRootLicense {
                Text("根目录没有许可证文件：默认保留全部权利，别人不能合法复用（子目录或 NOTICE 不算）。")
                    .font(.footnote).foregroundStyle(.orange)
            } else if summary.multipleRootLicenses {
                Text("根目录有多份许可证文件：可能是双重许可，也可能需要人工确认以哪份为准。")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个许可证类文件在第三方目录里，未计入（是依赖自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("许可证文件")
        } footer: {
            Text("按文件名找全仓库的 LICENSE/COPYING/NOTICE 等文件，根目录与子目录分开报；文件名后缀（如 LICENSE-MIT）只是提示，真正条款以文件内容为准。GitHub 识别的那一份在仓库概览的许可证详情里。")
        }
    }

    private func licenseDetail(_ file: RepoLicenseFilesLogic.LicenseFile) -> String {
        let kind: String
        switch file.kind {
        case .license: kind = NSLocalizedString("许可证", comment: "")
        case .notice: kind = "NOTICE"
        case .copyright: kind = "COPYRIGHT"
        }
        let scope = file.scope == .root
            ? NSLocalizedString("根目录", comment: "")
            : NSLocalizedString("子目录", comment: "")
        if let hint = file.hint {
            return "\(kind) · \(scope) · \(hint)"
        }
        return "\(kind) · \(scope)"
    }

    private func treeFileRow(path: String, detail: String,
                             bytes: Int64?) -> some View {
        NavigationLink {
            FileView(repo: repo,
                     branch: analyzedBranch.isEmpty ? branch : analyzedBranch,
                     path: path, headSHA: headSHA)
        } label: {
            HStack(spacing: 6) {
                Text(path).font(.caption).lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(detail).font(.caption2)
                    .foregroundStyle(.secondary)
                if let bytes {
                    Text(formatBytes(bytes)).font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func kindTitle(_ kind: RepoDependencyFilesLogic.Kind) -> String {
        switch kind {
        case .manifest: return NSLocalizedString("清单", comment: "")
        case .lock: return NSLocalizedString("锁文件", comment: "")
        case .config: return NSLocalizedString("配置", comment: "")
        }
    }

    private func directorySection(_ a: RepoSizeLogic.Analysis) -> some View {
        Section("按顶层目录") {
            ForEach(a.topDirectories) { group in
                groupRow(title: group.key.isEmpty
                            ? NSLocalizedString("根目录", comment: "")
                            : group.key + "/",
                         group: group, total: a.totalBytes)
            }
        }
    }

    private func extensionSection(_ a: RepoSizeLogic.Analysis) -> some View {
        Section("按扩展名") {
            ForEach(a.extensions.prefix(20)) { group in
                groupRow(title: group.key.isEmpty
                            ? NSLocalizedString("无扩展名", comment: "")
                            : "." + group.key,
                         group: group, total: a.totalBytes)
            }
            if a.extensions.count > 20 {
                Text(String(format: NSLocalizedString("还有 %lld 种扩展名未显示。", comment: ""),
                            a.extensions.count - 20))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func bucketSection(_ a: RepoSizeLogic.Analysis) -> some View {
        Section("按文件大小分布") {
            ForEach(a.buckets) { bucket in
                HStack {
                    Text(bucketTitle(bucket.lowerBound))
                        .font(.subheadline)
                    Spacer()
                    Text(String(format: NSLocalizedString("%lld 个 · %@", comment: ""),
                                bucket.files, formatBytes(bucket.bytes)))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func groupRow(title: String, group: RepoSizeLogic.GroupTotal,
                          total: Int64) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                Spacer()
                Text("\(formatBytes(group.bytes)) · \(percent(RepoSizeLogic.share(part: group.bytes, total: total)))")
                    .font(.subheadline.monospacedDigit())
            }
            ProgressView(value: RepoSizeLogic.share(part: group.bytes, total: total))
            Text(String(format: NSLocalizedString("%lld 个文件", comment: ""), group.files))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func bucketTitle(_ lower: Int64) -> String {
        switch lower {
        case 0: return NSLocalizedString("小于 1 KB", comment: "")
        case 1_024: return "1 KB – 10 KB"
        case 10_240: return "10 KB – 100 KB"
        case 102_400: return "100 KB – 1 MB"
        case 1_048_576: return "1 MB – 10 MB"
        default: return NSLocalizedString("10 MB 以上", comment: "")
        }
    }

    private func percent(_ share: Double) -> String {
        String(format: "%.1f%%", share * 100)
    }

    private func loadBranches() async {
        if let fetched = try? await GitHubAPI.shared.branches(repo: repo) {
            branches = fetched.map(\.name)
            if !branches.contains(branch) { branch = repo.defaultBranch }
        }
    }

    private func load() async {
        guard !loading else { return }
        let targetBranch = branch
        loading = true
        error = nil
        defer { loading = false }
        do {
            let sha = try await GitHubAPI.shared.branchHeadSHA(
                repo: repo, branch: targetBranch)
            let response = try await GitHubAPI.shared.tree(
                repo: repo, branch: targetBranch)
            headSHA = sha
            treeTruncated = response.truncated
            entries = response.tree
            analysis = RepoSizeLogic.analyze(entries: response.tree)
            analyzedBranch = targetBranch
        } catch is CancellationError {
            // 离开页面取消，不刷错误
        } catch {
            self.error = error.localizedDescription
        }
    }
}
