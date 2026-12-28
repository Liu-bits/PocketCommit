import SwiftUI
import UniformTypeIdentifiers
import UIKit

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
    @State private var showExport = false
    @State private var exportData: Data?
    @State private var exportFilename = "health.md"
    @State private var exportType: UTType = .plainText
    @State private var shareItem: HealthShareItem?
    @State private var exportMessage: String?
    @State private var notice: String?

    struct HealthShareItem: Identifiable {
        let url: URL
        var id: String { url.path }
    }

    private var healthReport: RepoHealthReportLogic.Report {
        RepoHealthReportLogic.makeReport(
            repository: repo.fullName,
            branch: analyzedBranch.isEmpty ? branch : analyzedBranch,
            entries: entries, treeTruncated: treeTruncated)
    }

    init(repo: Repository) {
        self.repo = repo
        _branch = State(initialValue: repo.defaultBranch)
    }

    var body: some View {
        List {
            controlSection
            if let analysis {
                summarySection(analysis)
                exportSection()
                largestSection(analysis)
                largeFilesSection(analysis)
                duplicatesSection()
                dependencyFilesSection()
                ciConfigSection()
                licenseFilesSection()
                configFilesSection()
                docFilesSection()
                testFilesSection()
                imageFilesSection()
                mediaFilesSection()
                fontFilesSection()
                pathSection()
                directorySection(analysis)
                extensionSection(analysis)
                bucketSection(analysis)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationTitle("仓库体积分析")
        .fileExporter(isPresented: $showExport,
                      document: RawFileDocument(data: exportData ?? Data()),
                      contentType: exportType,
                      defaultFilename: exportFilename) { result in
            if case .failure(let error) = result {
                exportMessage = error.localizedDescription
            }
        }
        .sheet(item: $shareItem) { item in
            DraftShareSheet(url: item.url)
        }
        .alert("导出体检报告", isPresented: Binding(
            get: { exportMessage != nil },
            set: { if !$0 { exportMessage = nil } })) {
            Button("好", role: .cancel) { exportMessage = nil }
        } message: {
            Text(exportMessage ?? "")
        }
        .task {
            await loadBranches()
            await load()
        }
    }

    private func exportSection() -> some View {
        Section {
            Menu {
                Button {
                    UIPasteboard.general.string =
                        RepoHealthReportLogic.markdown(report: healthReport)
                    notice = NSLocalizedString("已复制体检报告", comment: "")
                } label: {
                    Label("复制 Markdown", systemImage: "doc.on.doc")
                }
                Button { startExport(json: false) } label: {
                    Label("保存 Markdown 文件",
                          systemImage: "square.and.arrow.down")
                }
                Button { startExport(json: true) } label: {
                    Label("保存 JSON 文件",
                          systemImage: "square.and.arrow.down")
                }
                Button { startShare() } label: {
                    Label("分享 Markdown 文件",
                          systemImage: "square.and.arrow.up")
                }
            } label: {
                Label("导出体检报告",
                      systemImage: "square.and.arrow.up.on.square")
            }
            if let notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            Text("把汇总、提醒项、分类清单与最大的文件导出成一份报告；只基于文件树，不下载内容。")
        }
    }

    private func startExport(json: Bool) {
        let report = healthReport
        if json {
            guard let data = RepoHealthReportLogic.json(report: report)
            else {
                exportMessage = NSLocalizedString("导出失败，请重试",
                                                  comment: "")
                return
            }
            exportData = data
            exportType = .json
            exportFilename = RepoHealthReportLogic.fileName(
                repository: repo.fullName, fileExtension: "json")
        } else {
            exportData = Data(
                RepoHealthReportLogic.markdown(report: report).utf8)
            exportType = .plainText
            exportFilename = RepoHealthReportLogic.fileName(
                repository: repo.fullName, fileExtension: "md")
        }
        showExport = true
    }

    private func startShare() {
        let name = RepoHealthReportLogic.fileName(
            repository: repo.fullName, fileExtension: "md")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name)
        do {
            try Data(RepoHealthReportLogic.markdown(
                report: healthReport).utf8).write(to: url, options: .atomic)
            shareItem = HealthShareItem(url: url)
        } catch {
            exportMessage = error.localizedDescription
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

    private func pathSection() -> some View {
        let summary = RepoPathLogic.summarize(entries: entries)
        return Section {
            LabeledContent(
                String(format: NSLocalizedString("最深 %lld 层", comment: ""),
                       summary.maxDepth),
                value: String(format: NSLocalizedString("隐藏 %lld · 含空格 %lld · 非 ASCII %lld", comment: ""),
                              summary.hiddenCount, summary.spaceCount,
                              summary.nonASCIICount))
            if summary.problemCount == 0 {
                Text("没有发现大小写冲突、Windows 保留名或结尾点/空格问题。")
                    .foregroundStyle(.secondary)
            }
            ForEach(summary.caseCollisionGroups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text("大小写冲突（在 Windows/macOS 上会互相覆盖）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                    ForEach(group, id: \.self) { path in
                        treeFileRow(path: path,
                                    detail: NSLocalizedString("冲突", comment: ""),
                                    bytes: nil)
                    }
                }
                .padding(.vertical, 2)
            }
            ForEach(summary.reservedNameFiles, id: \.self) { path in
                treeFileRow(path: path,
                            detail: NSLocalizedString("Windows 保留名", comment: ""),
                            bytes: nil)
            }
            ForEach(summary.trailingDotOrSpaceFiles, id: \.self) { path in
                treeFileRow(path: path,
                            detail: NSLocalizedString("结尾点/空格", comment: ""),
                            bytes: nil)
            }
            ForEach(summary.veryLongPaths.prefix(10), id: \.self) { path in
                treeFileRow(path: path,
                            detail: NSLocalizedString("路径很长", comment: ""),
                            bytes: nil)
            }
            if let deepest = summary.deepestFiles.first, deepest.depth > 0 {
                treeFileRow(path: deepest.path,
                            detail: String(format: NSLocalizedString("最深 · %lld 层", comment: ""),
                                           deepest.depth),
                            bytes: deepest.bytes)
            }
        } header: {
            Text("路径与命名体检")
        } footer: {
            Text("只看文件树路径：大小写冲突与 Windows 保留名（CON、NUL 等）在 Windows/macOS 上克隆会出事；隐藏、空格、非 ASCII 与深路径只是统计。")
        }
    }

    private func configFilesSection() -> some View {
        let summary = RepoConfigFilesLogic.summarize(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现常见的配置文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 类 · %lld 个文件", comment: ""),
                           summary.groups.count, summary.fileCount),
                    value: String(format: NSLocalizedString("根目录 %lld 个", comment: ""),
                                  summary.rootCount))
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(configCategoryTitle(group.category))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(formatBytes(group.totalBytes))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files) { file in
                            treeFileRow(
                                path: file.path,
                                detail: file.mayContainSecrets
                                    ? NSLocalizedString("可能含密钥", comment: "")
                                    : (file.isRoot
                                        ? NSLocalizedString("根目录", comment: "")
                                        : NSLocalizedString("子目录", comment: "")),
                                bytes: file.bytes)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if summary.secretRiskCount > 0 {
                Text(String(format: NSLocalizedString("有 %lld 个 .env 类文件可能含密钥：不要把内容发给别人，确认它们本就该进仓库。", comment: ""),
                            summary.secretRiskCount))
                    .font(.footnote).foregroundStyle(.orange)
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个配置文件在第三方目录里，未计入（不是本项目自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("配置文件清单")
        } footer: {
            Text("按约定文件名识别 .gitignore、.editorconfig、格式化与检查、构建与容器、版本钉选等配置，只看文件树不解析内容；同名普通文件可能误认。")
        }
    }

    private func docFilesSection() -> some View {
        let summary = RepoDocTestFilesLogic.summarizeDocs(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现文档文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 类 · %lld 个文件", comment: ""),
                           summary.groups.count, summary.fileCount),
                    value: String(format: NSLocalizedString("根目录 README %lld 个", comment: ""),
                                  summary.rootReadmeCount))
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(docCategoryTitle(group.category))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(formatBytes(group.totalBytes))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files.prefix(30)) { file in
                            treeFileRow(
                                path: file.path,
                                detail: file.localeHint.map {
                                    String(format: NSLocalizedString("语言变体 %@", comment: ""), $0)
                                } ?? (file.isRoot
                                    ? NSLocalizedString("根目录", comment: "")
                                    : NSLocalizedString("子目录", comment: "")),
                                bytes: file.bytes)
                        }
                        if group.files.count > 30 {
                            Text(String(format: NSLocalizedString("还有 %lld 个未显示。", comment: ""),
                                        group.files.count - 30))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if !summary.hasRootReadme {
                Text("根目录没有 README：别人打开仓库时看不到项目介绍。")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个文档文件在第三方目录里，未计入（不是本项目自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("文档文件清单")
        } footer: {
            Text("按约定文件名与扩展名识别 README、贡献指南、更新日志、docs 目录与文档站点配置，只看文件树不判断内容质量；同名普通文件可能误认。")
        }
    }

    private func docCategoryTitle(
        _ category: RepoDocTestFilesLogic.DocCategory
    ) -> String {
        switch category {
        case .readme: return "README"
        case .guide: return NSLocalizedString("社区与指南", comment: "")
        case .changelog: return NSLocalizedString("更新日志", comment: "")
        case .docsDir: return NSLocalizedString("文档目录", comment: "")
        case .site: return NSLocalizedString("文档站点配置", comment: "")
        case .other: return NSLocalizedString("其它文档", comment: "")
        }
    }

    private func testFilesSection() -> some View {
        let summary = RepoDocTestFilesLogic.summarizeTests(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现测试文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个测试文件", comment: ""),
                           summary.fileCount),
                    value: summary.percent.map {
                        String(format: NSLocalizedString("占全部文件 %lld%%", comment: ""), $0)
                    } ?? "")
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(testKindTitle(group.kind))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(formatBytes(group.totalBytes))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files.prefix(30)) { file in
                            treeFileRow(
                                path: file.path,
                                detail: file.frameworkHint ?? "",
                                bytes: file.bytes)
                        }
                        if group.files.count > 30 {
                            Text(String(format: NSLocalizedString("还有 %lld 个未显示。", comment: ""),
                                        group.files.count - 30))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if !summary.hasTests {
                Text("没发现测试文件：改代码时没有自动检查兜底（也可能测试在别处或命名不合约定）。")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个测试文件在第三方目录里，未计入（不是本项目自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("测试文件清单")
        } footer: {
            Text("按测试目录与各语言约定命名识别（XCTest、pytest、Jest 等只是痕迹提示），只看文件树不判断覆盖率与能否跑过；单元与集成测试分不清时不硬分。")
        }
    }

    private func imageFilesSection() -> some View {
        let summary = RepoImageFilesLogic.summarize(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现图片资源。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个图片文件", comment: ""),
                           summary.fileCount),
                    value: summary.percentOfProject.map {
                        String(format: NSLocalizedString("占仓库体积 %lld%%", comment: ""), $0)
                    } ?? formatBytes(summary.totalBytes))
                if summary.over1MBCount > 0 {
                    Text(String(format: NSLocalizedString("%lld 张图片超过 1 MB（其中 %lld 张超过 5 MB），克隆与下载会变慢，可考虑压缩或改用 WebP。", comment: ""),
                                summary.over1MBCount, summary.over5MBCount))
                        .font(.footnote).foregroundStyle(.orange)
                }
                if summary.retinaVariantCount > 0
                    || summary.screenshotCount > 0
                    || summary.assetCatalogCount > 0 {
                    Text(String(format: NSLocalizedString("高清变体 @2x/@3x %lld 个 · 截图 %lld 张 · 资产目录内 %lld 个", comment: ""),
                                summary.retinaVariantCount,
                                summary.screenshotCount,
                                summary.assetCatalogCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("." + group.format)
                                .font(.subheadline.weight(.medium))
                            Text(imageCategoryTitle(group.category))
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: NSLocalizedString("%lld 个 · %@", comment: ""),
                                        group.files.count,
                                        formatBytes(group.totalBytes)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files.prefix(20)) { file in
                            treeFileRow(
                                path: file.path,
                                detail: file.scale.map { "@\($0)x" } ?? "",
                                bytes: file.bytes)
                        }
                        if group.files.count > 20 {
                            Text(String(format: NSLocalizedString("还有 %lld 个未显示。", comment: ""),
                                        group.files.count - 20))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if summary.unknownSizeCount > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个图片大小未知，未计入体积合计。", comment: ""),
                            summary.unknownSizeCount))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个图片在第三方目录里，未计入（不是本项目自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("图片资源清单")
        } footer: {
            Text("按扩展名识别位图、矢量图、图标与设计源文件，只看文件树不判断像素尺寸；LFS 图片在文件树里只是指针，真实体积看不到。")
        }
    }

    private func mediaFilesSection() -> some View {
        let summary = RepoMediaFilesLogic.summarize(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现二进制/媒体文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个二进制/媒体文件", comment: ""),
                           summary.fileCount),
                    value: summary.percentOfProject.map {
                        String(format: NSLocalizedString("占仓库体积 %lld%%", comment: ""), $0)
                    } ?? formatBytes(summary.totalBytes))
                if summary.over10MBCount > 0 {
                    Text(String(format: NSLocalizedString("%lld 个文件超过 10 MB（其中 %lld 个超过 50 MB），克隆会明显变慢，可考虑 Git LFS 或移出仓库。", comment: ""),
                                summary.over10MBCount, summary.over50MBCount))
                        .font(.footnote).foregroundStyle(.orange)
                }
                if summary.executableCount > 0 || summary.archiveCount > 0 {
                    Text(String(format: NSLocalizedString("可执行文件与库 %lld 个 · 压缩包 %lld 个", comment: ""),
                                summary.executableCount, summary.archiveCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("." + group.format)
                                .font(.subheadline.weight(.medium))
                            Text(mediaCategoryTitle(group.category))
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: NSLocalizedString("%lld 个 · %@", comment: ""),
                                        group.files.count,
                                        formatBytes(group.totalBytes)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files.prefix(20)) { file in
                            treeFileRow(path: file.path, detail: "",
                                        bytes: file.bytes)
                        }
                        if group.files.count > 20 {
                            Text(String(format: NSLocalizedString("还有 %lld 个未显示。", comment: ""),
                                        group.files.count - 20))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if summary.unknownSizeCount > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个文件大小未知，未计入体积合计。", comment: ""),
                            summary.unknownSizeCount))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个文件在第三方目录里，未计入（不是本项目自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("二进制/媒体文件清单")
        } footer: {
            Text("按扩展名识别视频、音频、压缩包、可执行文件与库、安装包与镜像、3D 模型、数据库与 PDF 等二进制文档；图片与字体在各自清单里不重复计。无扩展名的可执行文件认不出来，LFS 文件在文件树里只是指针，真实体积看不到。")
        }
    }

    private func mediaCategoryTitle(
        _ category: RepoMediaFilesLogic.Category
    ) -> String {
        switch category {
        case .video: return NSLocalizedString("视频", comment: "")
        case .audio: return NSLocalizedString("音频", comment: "")
        case .archive: return NSLocalizedString("压缩包", comment: "")
        case .executable: return NSLocalizedString("可执行文件与库", comment: "")
        case .package: return NSLocalizedString("安装包与镜像", comment: "")
        case .model3d: return NSLocalizedString("3D 模型", comment: "")
        case .database: return NSLocalizedString("数据库", comment: "")
        case .document: return NSLocalizedString("二进制文档", comment: "")
        }
    }

    private func fontFilesSection() -> some View {
        let summary = RepoFontFilesLogic.summarize(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现字体文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个字体文件 · 约 %lld 个字体族", comment: ""),
                           summary.fileCount, summary.familyCount),
                    value: summary.percentOfProject.map {
                        String(format: NSLocalizedString("占仓库体积 %lld%%", comment: ""), $0)
                    } ?? formatBytes(summary.totalBytes))
                if summary.over1MBCount > 0 {
                    Text(String(format: NSLocalizedString("%lld 个字体超过 1 MB，网页或移动端可考虑子集化或改用 woff2。", comment: ""),
                                summary.over1MBCount))
                        .font(.footnote).foregroundStyle(.orange)
                }
                if summary.variableCount > 0 || summary.webFontCount > 0 {
                    Text(String(format: NSLocalizedString("可变字体 %lld 个 · 网页字体 %lld 个", comment: ""),
                                summary.variableCount, summary.webFontCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("." + group.format)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(String(format: NSLocalizedString("%lld 个 · %@", comment: ""),
                                        group.files.count,
                                        formatBytes(group.totalBytes)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files.prefix(20)) { file in
                            treeFileRow(
                                path: file.path,
                                detail: file.isVariable
                                    ? "\(file.family) · \(NSLocalizedString("可变", comment: ""))"
                                    : file.family,
                                bytes: file.bytes)
                        }
                        if group.files.count > 20 {
                            Text(String(format: NSLocalizedString("还有 %lld 个未显示。", comment: ""),
                                        group.files.count - 20))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if summary.unknownSizeCount > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个字体大小未知，未计入体积合计。", comment: ""),
                            summary.unknownSizeCount))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if summary.vendoredExcluded > 0 {
                Text(String(format: NSLocalizedString("另有 %lld 个字体在第三方目录里，未计入（不是本项目自己的）。", comment: ""),
                            summary.vendoredExcluded))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("字体文件清单")
        } footer: {
            Text("按扩展名识别 ttf/otf/woff/woff2 等字体，字体族按文件名剥掉字重与斜体后缀近似估算，不解析字体内部信息；这里不判断授权条款，商用前请自己核对字体许可证。")
        }
    }

    private func imageCategoryTitle(
        _ category: RepoImageFilesLogic.Category
    ) -> String {
        switch category {
        case .raster: return NSLocalizedString("位图", comment: "")
        case .vector: return NSLocalizedString("矢量图", comment: "")
        case .icon: return NSLocalizedString("图标", comment: "")
        case .design: return NSLocalizedString("设计源文件", comment: "")
        }
    }

    private func testKindTitle(
        _ kind: RepoDocTestFilesLogic.TestKind
    ) -> String {
        switch kind {
        case .e2e: return NSLocalizedString("端到端测试", comment: "")
        case .snapshot: return NSLocalizedString("快照测试", comment: "")
        case .fixture: return NSLocalizedString("测试数据", comment: "")
        case .helper: return NSLocalizedString("测试辅助", comment: "")
        case .unit: return NSLocalizedString("单元与集成测试", comment: "")
        }
    }

    private func configCategoryTitle(
        _ category: RepoConfigFilesLogic.Category
    ) -> String {
        switch category {
        case .versionControl: return NSLocalizedString("版本控制", comment: "")
        case .editor: return NSLocalizedString("编辑器", comment: "")
        case .formatLint: return NSLocalizedString("格式化与检查", comment: "")
        case .buildContainer: return NSLocalizedString("构建与容器", comment: "")
        case .versionPin: return NSLocalizedString("版本钉选", comment: "")
        case .environment: return NSLocalizedString("环境变量", comment: "")
        case .github: return "GitHub"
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
