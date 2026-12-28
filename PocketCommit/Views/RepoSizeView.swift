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
    @State private var sizeHistory: [RepoSizeHistoryLogic.Snapshot] = []
    @State private var showClearHistory = false
    @State private var navSelectedID: String?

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
        ScrollViewReader { proxy in
        List {
            controlSection.id(RepoSizeNavLogic.topID)
            if let analysis {
                navigationSection(proxy: proxy)
                summarySection(analysis).id("repo-size-summary")
                sizeHistorySection().id("repo-size-history")
                exportSection().id("repo-size-export")
                slimmingSection().id("repo-size-slimming")
                largestSection(analysis).id("repo-size-largest")
                largeFilesSection(analysis).id("repo-size-large")
                duplicatesSection().id("repo-size-duplicates")
                dependencyFilesSection().id("repo-size-dependency")
                ciConfigSection().id("repo-size-ci")
                licenseFilesSection().id("repo-size-license")
                configFilesSection().id("repo-size-config")
                docFilesSection().id("repo-size-doc")
                testFilesSection().id("repo-size-test")
                imageFilesSection().id("repo-size-image")
                mediaFilesSection().id("repo-size-media")
                fontFilesSection().id("repo-size-font")
                dataFilesSection().id("repo-size-data")
                localeFilesSection().id("repo-size-locale")
                pathSection().id("repo-size-path")
                fileTypeSection().id("repo-size-file-type")
                directoryVolumeSection().id("repo-size-directory")
                directorySection(analysis).id("repo-size-top-directory")
                extensionVolumeSection().id("repo-size-extension")
                generatedFilesSection().id("repo-size-generated")
                histogramSection().id("repo-size-histogram")
                tinyFilesSection().id("repo-size-tiny")
                modeFilesSection().id("repo-size-mode")
                sameNameSection().id("repo-size-same-name")
                submoduleSection().id("repo-size-submodule")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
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
    }

    /// 段落导航：体积页有二十多段，横向 chips 点哪段跳哪段，
    /// 顺序与页面段落顺序一致；标题复用各段 header 的文案。
    private func navigationSection(proxy: ScrollViewProxy) -> some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    navChip(title: NSLocalizedString("回到顶部", comment: ""),
                            id: RepoSizeNavLogic.topID, proxy: proxy)
                    ForEach(RepoSizeNavLogic.items) { item in
                        navChip(
                            title: NSLocalizedString(item.titleKey, comment: ""),
                            id: item.id, proxy: proxy)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 12,
                                      bottom: 4, trailing: 12))
        } header: {
            Text("段落导航")
        } footer: {
            Text("点一段直接跳过去，不用从头滑。共 \(RepoSizeNavLogic.items.count) 段。")
        }
    }

    private func navChip(title: String, id: String,
                         proxy: ScrollViewProxy) -> some View {
        let selected = navSelectedID == id
        return Button {
            navSelectedID = id
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo(id, anchor: .top)
            }
        } label: {
            Text(title)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? Color.accentColor.opacity(0.18)
                                     : Color.secondary.opacity(0.12),
                            in: Capsule())
                .overlay(Capsule().stroke(
                    selected ? Color.accentColor.opacity(0.6)
                             : Color.secondary.opacity(0.25)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(
            format: NSLocalizedString("跳转到%@", comment: ""), title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 大小历史快照：分析成功自动记一条（同分支同状态不重复记），
    /// 与上次同分支快照比涨跌；只存本机，可清除。
    private func sizeHistorySection() -> some View {
        let branchName = analyzedBranch.isEmpty ? branch : analyzedBranch
        let mine = RepoSizeHistoryLogic.snapshots(
            repository: repo.fullName, branch: branchName,
            in: sizeHistory)
        let otherBranches = RepoSizeHistoryLogic.snapshots(
            repository: repo.fullName, in: sizeHistory).count - mine.count
        return Section {
            if mine.isEmpty {
                Text("还没有历史快照，分析成功后会自动记一条，下次打开就能看到涨跌。")
                    .foregroundStyle(.secondary)
                if otherBranches > 0 {
                    Text(String(format: NSLocalizedString(
                        "其它分支还有 %lld 条快照，切到对应分支查看。",
                        comment: ""), otherBranches))
                        .font(.footnote).foregroundStyle(.secondary)
                    clearHistoryButton()
                }
            } else {
                if mine.count >= 2 {
                    let delta = RepoSizeHistoryLogic.delta(
                        of: mine[0], from: mine[1])
                    LabeledContent(
                        "与上次分析相比",
                        value: signedBytes(delta.bytes)
                            + (delta.share.map {
                                String(format: "（%+.1f%%）", $0 * 100)
                            } ?? ""))
                    if delta.files != 0 {
                        LabeledContent(
                            "文件数变化",
                            value: String(format: "%+lld", delta.files))
                    }
                    if mine[0].treeTruncated != mine[1].treeTruncated {
                        Text("两次里有一次文件树被截断，合计口径不一致，涨跌只能参考。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } else {
                    Text("这是本分支第一条快照，下次分析后就能看到涨跌。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let trend = RepoSizeHistoryLogic.trend(
                    repository: repo.fullName, branch: branchName,
                    in: sizeHistory), trend.count >= 2 {
                    LabeledContent(
                        String(format: NSLocalizedString(
                            "本分支 %lld 条快照", comment: ""),
                            trend.count),
                        value: String(format: NSLocalizedString(
                            "净变化 %@", comment: ""),
                            signedBytes(trend.netBytes)))
                    LabeledContent(
                        "期间最小 / 最大",
                        value: "\(formatBytes(trend.minBytes)) / \(formatBytes(trend.maxBytes))")
                }
                ForEach(Array(mine.prefix(10).enumerated()),
                        id: \.element.id) { index, snapshot in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(snapshot.recordedAt,
                                 format: .dateTime.year().month().day()
                                    .hour().minute())
                                .font(.subheadline)
                            if index == 0 {
                                Text("最新")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if snapshot.treeTruncated {
                                Text("文件树截断")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            Text(formatBytes(snapshot.totalBytes))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(String(format: NSLocalizedString(
                            "%lld 个文件 · %lld 个目录", comment: ""),
                            snapshot.fileCount,
                            snapshot.directoryCount))
                            .font(.caption2).foregroundStyle(.secondary)
                        if index + 1 < mine.count {
                            let delta = RepoSizeHistoryLogic.delta(
                                of: snapshot, from: mine[index + 1])
                            if delta.bytes != 0 {
                                Text(String(format: NSLocalizedString(
                                    "比上一条 %@", comment: ""),
                                    signedBytes(delta.bytes)))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                if mine.count > 10 {
                    Text(String(format: NSLocalizedString(
                        "另有 %lld 条更早的快照未显示。", comment: ""),
                        mine.count - 10))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if otherBranches > 0 {
                    Text(String(format: NSLocalizedString(
                        "其它分支还有 %lld 条快照，切到对应分支查看。",
                        comment: ""), otherBranches))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                clearHistoryButton()
            }
        } header: {
            Text("大小历史快照")
        } footer: {
            Text("每次分析成功在本机记一条（同分支同提交同合计不重复记），只存仓库、分支、提交与合计，不存账号。合计是文件树大小，不含 Git 历史，LFS 只算指针；文件树被截断的快照会标出来，与完整快照比涨跌会失真。")
        }
    }

    private func clearHistoryButton() -> some View {
        Button(role: .destructive) {
            showClearHistory = true
        } label: {
            Label("清除本仓库大小历史", systemImage: "trash")
        }
        .confirmationDialog(
            "清除本仓库大小历史？",
            isPresented: $showClearHistory,
            titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                sizeHistory = RepoSizeHistoryStore.clear(
                    repository: repo.fullName)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只清本机记录，不影响 GitHub 上的任何数据。")
        }
    }

    private func signedBytes(_ bytes: Int64) -> String {
        if bytes == 0 {
            return NSLocalizedString("没有变化", comment: "")
        }
        return (bytes > 0 ? "+" : "−") + formatBytes(abs(bytes))
    }

    /// 瘦身建议汇总：各专项清单汇总成按可省体积排序的行动清单，
    /// 同一文件只算一次；只给建议不自动删，代表文件可点开确认。
    private func slimmingSection() -> some View {
        let summary = RepoSlimmingLogic.summarize(entries: entries)
        return Section {
            if summary.clean {
                Label("没有发现明显的瘦身空间，仓库已经很精简。",
                      systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    "瘦身空间",
                    value: slimmingGradeText(summary.gradeCode))
                if summary.directBytes > 0 {
                    LabeledContent(
                        "删掉即可省",
                        value: formatBytes(summary.directBytes))
                }
                if summary.processBytes > 0 {
                    LabeledContent(
                        "移出/压缩后可能再省",
                        value: String(format: NSLocalizedString(
                            "最多约 %@", comment: ""),
                            formatBytes(summary.processBytes)))
                }
                if summary.potentialBytes > 0 {
                    LabeledContent(
                        "全部做完预计",
                        value: String(format: NSLocalizedString(
                            "%@ → %@（省 %@）", comment: ""),
                            formatBytes(summary.totalBytes),
                            formatBytes(summary.projectedBytes),
                            summary.potentialShare.map(percent) ?? "—"))
                }
                if summary.overLimitCount > 0 {
                    Label(
                        String(format: NSLocalizedString(
                            "有 %lld 个文件超过 GitHub 100 MB 上限，不移走推不上去。",
                            comment: ""), summary.overLimitCount),
                        systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                ForEach(summary.actions) { action in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(slimmingActionTitle(action.code))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            if action.reclaimableBytes > 0 {
                                Text(String(format: NSLocalizedString(
                                    "可省 %@", comment: ""),
                                    formatBytes(action.reclaimableBytes)))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text(slimmingActionDetail(action))
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(action.samplePaths, id: \.self) { path in
                            treeFileRow(path: path, detail: "",
                                        bytes: nil)
                        }
                    }
                    .padding(.vertical, 2)
                }
                Button {
                    UIPasteboard.general.string =
                        slimmingPlanText(summary)
                    notice = NSLocalizedString("已复制瘦身清单",
                                                comment: "")
                } label: {
                    Label("复制瘦身清单", systemImage: "doc.on.doc")
                }
            }
            if summary.unknownSizeCount > 0 {
                Text(String(format: NSLocalizedString(
                    "另有 %lld 个文件大小未知，未计入建议。",
                    comment: ""), summary.unknownSizeCount))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("瘦身建议")
        } footer: {
            Text("把生成文件、重复副本、超大文件、压缩包与安装包、超大图片与字体、空文件噪音汇总成行动清单，按可省体积排序，同一文件只算一次不重复计。「删掉即可省」是删掉就省的体积；「移出/压缩后可能再省」是移 LFS/Release、压缩图片、子集化字体后的上限估计（图片与字体只算超过 1 MB 的部分），不是保证值。只给建议不自动删，删之前逐个确认是不是故意提交的；文件树被截断时只覆盖返回部分。")
        }
    }

    private func slimmingGradeText(_ code: String) -> String {
        switch code {
        case "blocked":
            return NSLocalizedString("有文件超上限，先处理", comment: "")
        case "lean":
            return NSLocalizedString("很精简", comment: "")
        case "light":
            return NSLocalizedString("轻微（可省不到 1%）", comment: "")
        case "moderate":
            return NSLocalizedString("中等（可省 1%–10%）", comment: "")
        case "heavy":
            return NSLocalizedString("明显（可省 10%–30%）", comment: "")
        case "veryHeavy":
            return NSLocalizedString("很大（可省 30% 以上）", comment: "")
        default:
            return NSLocalizedString("无法判断", comment: "")
        }
    }

    private func slimmingActionTitle(
        _ code: RepoSlimmingLogic.ActionCode) -> String {
        switch code {
        case .deleteGenerated:
            return NSLocalizedString("删除生成文件与系统垃圾", comment: "")
        case .removeDuplicateCopies:
            return NSLocalizedString("删除重复文件的多余副本", comment: "")
        case .moveOversizeToLFS:
            return NSLocalizedString("超大文件移 LFS 或 Release", comment: "")
        case .moveArchivesPackages:
            return NSLocalizedString("压缩包/安装包/可执行文件移出仓库",
                                     comment: "")
        case .compressImages:
            return NSLocalizedString("压缩超过 1 MB 的图片", comment: "")
        case .subsetFonts:
            return NSLocalizedString("子集化超过 1 MB 的字体", comment: "")
        case .cleanEmptyNoise:
            return NSLocalizedString("清理空文件噪音", comment: "")
        }
    }

    private func slimmingActionDetail(
        _ action: RepoSlimmingLogic.Action) -> String {
        let effort: String
        switch action.effort {
        case .easy: effort = NSLocalizedString("容易", comment: "")
        case .medium: effort = NSLocalizedString("中等", comment: "")
        case .hard: effort = NSLocalizedString("较难", comment: "")
        }
        if action.code == .cleanEmptyNoise {
            return String(format: NSLocalizedString(
                "%lld 个 · 不占体积 · 难度 %@", comment: ""),
                action.files, effort)
        }
        return String(format: NSLocalizedString(
            "%lld 个文件 · 涉及 %@ · 难度 %@", comment: ""),
            action.files, formatBytes(action.bytes), effort)
    }

    private func slimmingPlanText(
        _ summary: RepoSlimmingLogic.Summary) -> String {
        var lines = [String(format: NSLocalizedString(
            "仓库瘦身清单（%@ · %@）", comment: ""),
            repo.fullName,
            analyzedBranch.isEmpty ? branch : analyzedBranch)]
        for action in summary.actions {
            var line = "- \(slimmingActionTitle(action.code))："
                + slimmingActionDetail(action)
            if action.reclaimableBytes > 0 {
                line += String(format: NSLocalizedString(
                    " · 可省 %@", comment: ""),
                    formatBytes(action.reclaimableBytes))
            }
            lines.append(line)
            for path in action.samplePaths {
                lines.append("  - \(path)")
            }
        }
        lines.append(String(format: NSLocalizedString(
            "合计可省最多约 %@，预计 %@ → %@。只给建议，删之前逐个确认。",
            comment: ""),
            formatBytes(summary.potentialBytes),
            formatBytes(summary.totalBytes),
            formatBytes(summary.projectedBytes)))
        return lines.joined(separator: "\n")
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

    private func dataFilesSection() -> some View {
        let summary = RepoDataFilesLogic.summarize(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现数据文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个数据文件", comment: ""),
                           summary.fileCount),
                    value: summary.percentOfProject.map {
                        String(format: NSLocalizedString("占仓库体积 %lld%%", comment: ""), $0)
                    } ?? formatBytes(summary.totalBytes))
                if summary.over1MBCount > 0 {
                    Text(String(format: NSLocalizedString("%lld 个数据文件超过 1 MB（其中 %lld 个超过 10 MB），大文件进仓库会让克隆变慢，可考虑 Git LFS 或移出仓库。", comment: ""),
                                summary.over1MBCount, summary.over10MBCount))
                        .font(.footnote).foregroundStyle(.orange)
                }
                if summary.tabularCount > 0 {
                    Text(String(format: NSLocalizedString("表格数据 %lld 个", comment: ""),
                                summary.tabularCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("." + group.format)
                                .font(.subheadline.weight(.medium))
                            Text(dataCategoryTitle(group.category))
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
            Text("数据文件清单")
        } footer: {
            Text("按扩展名识别表格、结构化文本、地理、列式、SQL 转储与数据笔记本；.json 既可能是数据也可能是配置，这里按数据报数，本地化目录里的 json 在本地化清单里不重复计。LFS 文件在文件树里只是指针，真实体积看不到。")
        }
    }

    private func dataCategoryTitle(
        _ category: RepoDataFilesLogic.Category
    ) -> String {
        switch category {
        case .tabular: return NSLocalizedString("表格数据", comment: "")
        case .structured: return NSLocalizedString("结构化文本", comment: "")
        case .geo: return NSLocalizedString("地理数据", comment: "")
        case .columnar: return NSLocalizedString("列式数据", comment: "")
        case .dump: return NSLocalizedString("SQL 转储", comment: "")
        case .notebook: return NSLocalizedString("数据笔记本", comment: "")
        }
    }

    private func localeFilesSection() -> some View {
        let summary = RepoLocaleFilesLogic.summarize(entries: entries)
        return Section {
            if summary.groups.isEmpty {
                Text("没有发现本地化文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个本地化文件 · %lld 种语言", comment: ""),
                           summary.fileCount, summary.localeCount),
                    value: summary.percentOfProject.map {
                        String(format: NSLocalizedString("占仓库体积 %lld%%", comment: ""), $0)
                    } ?? formatBytes(summary.totalBytes))
                if !summary.locales.isEmpty {
                    Text(summary.locales.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if summary.unknownLocaleCount > 0 {
                    Text(String(format: NSLocalizedString("%lld 个文件没能从路径看出语言（默认语言或命名不合约定），只报文件不猜。", comment: ""),
                                summary.unknownLocaleCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(group.format == "android-xml"
                                 ? "Android strings.xml"
                                 : "." + group.format)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(String(format: NSLocalizedString("%lld 个 · %@", comment: ""),
                                        group.files.count,
                                        formatBytes(group.totalBytes)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(group.files.prefix(20)) { file in
                            treeFileRow(path: file.path,
                                        detail: file.locale ?? "",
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
            Text("本地化文件清单")
        } footer: {
            Text("按约定扩展名与目录识别 xcstrings、strings、po、arb、resx、xliff、Android strings.xml、messages properties 与 locales 目录 json；语言代码从路径近似提取，不读内容、不判断翻译完成度。")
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

    private func fileTypeSection() -> some View {
        let summary = RepoFileTypeLogic.summarize(entries: entries)
        return Section {
            if summary.categories.isEmpty {
                Text("没有文件可统计。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString("%lld 个文件 · %lld 类", comment: ""),
                           summary.fileCount, summary.categories.count),
                    value: formatBytes(summary.totalBytes))
                Text(String(format: NSLocalizedString("源码与标记样式占全部文件的 %lld%%。", comment: ""),
                            Int((summary.codeFileShare * 100).rounded())))
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(summary.categories) { category in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(fileTypeTitle(category.category))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(String(format: NSLocalizedString("%lld 个 · %@", comment: ""),
                                        category.files,
                                        formatBytes(category.bytes)))
                                .font(.caption).foregroundStyle(.secondary)
                            if let percent = summary.percent(of: category) {
                                Text("\(percent)%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(
                            value: RepoSizeLogic.share(
                                part: category.bytes,
                                total: summary.totalBytes))
                        Text(category.extensions.prefix(5).map {
                            ($0.ext.isEmpty
                                ? NSLocalizedString("无扩展名", comment: "")
                                : "." + $0.ext) + " ×\($0.files)"
                        }.joined(separator: " · "))
                            .font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(2)
                        if category.extensions.count > 5 {
                            Text(String(format: NSLocalizedString("另有 %lld 种扩展名未显示。", comment: ""),
                                        category.extensions.count - 5))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        if let largest = category.largestPath,
                           category.files > 1 {
                            treeFileRow(
                                path: largest,
                                detail: NSLocalizedString("类内最大", comment: ""),
                                bytes: category.largestBytes)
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
            Text("文件类型分布")
        } footer: {
            Text("按扩展名把每个文件归入一类（图片、媒体、字体与上面的专项清单同口径），只看文件树不读内容；JSON/YAML 等既可能是数据也可能是配置，统一算数据，XML 算标记与样式，无扩展名文件不猜用途。")
        }
    }

    private func fileTypeTitle(
        _ category: RepoFileTypeLogic.Category) -> String {
        switch category {
        case .source: return NSLocalizedString("源码", comment: "")
        case .markup: return NSLocalizedString("标记与样式", comment: "")
        case .data: return NSLocalizedString("数据", comment: "")
        case .docs: return NSLocalizedString("文档", comment: "")
        case .image: return NSLocalizedString("图片", comment: "")
        case .media: return NSLocalizedString("媒体与二进制文档", comment: "")
        case .archive: return NSLocalizedString("压缩包", comment: "")
        case .binary: return NSLocalizedString("二进制与安装包", comment: "")
        case .font: return NSLocalizedString("字体", comment: "")
        case .other: return NSLocalizedString("其它", comment: "")
        case .noExtension: return NSLocalizedString("无扩展名", comment: "")
        }
    }

    private func directoryVolumeSection() -> some View {
        let summary = RepoDirectoryLogic.summarize(entries: entries)
        // 根目录子树就是全仓，单列汇总行；列表只列非根目录，
        // 不然根目录永远第一、占比条没有信息量。
        let listed = summary.directories.filter { !$0.path.isEmpty }
        return Section {
            if listed.isEmpty {
                Text("没有目录可统计。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString(
                        "%lld 个目录 · 最深 %lld 层", comment: ""),
                        summary.directoryCount, summary.maxDepth),
                    value: formatBytes(summary.totalBytes))
                if let root = summary.root, root.directFiles > 0 {
                    Text(String(format: NSLocalizedString(
                        "根目录直属 %lld 个文件 · %@。", comment: ""),
                        root.directFiles, formatBytes(root.directBytes)))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(listed.prefix(20)) { directory in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(directory.path + "/")
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if directory.isVendored {
                                Text("第三方目录")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            Text(formatBytes(directory.subtreeBytes))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if let percent = summary.percent(of: directory) {
                                Text("\(percent)%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(
                            value: RepoSizeLogic.share(
                                part: directory.subtreeBytes,
                                total: summary.totalBytes))
                        Text(String(format: NSLocalizedString(
                            "直属 %lld 个 · 子树 %lld 个 · 子目录 %lld 个",
                            comment: ""),
                            directory.directFiles,
                            directory.subtreeFiles,
                            directory.childDirectoryCount))
                            .font(.caption2).foregroundStyle(.secondary)
                        if directory.isEmpty {
                            Text("空目录")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else if let largest = directory.largestPath,
                                  directory.subtreeFiles > 1 {
                            treeFileRow(
                                path: largest,
                                detail: NSLocalizedString(
                                    "子树内最大", comment: ""),
                                bytes: directory.largestBytes)
                        }
                        if directory.subtreeUnknownSizeCount > 0 {
                            Text(String(format: NSLocalizedString(
                                "另有 %lld 个文件大小未知，未计入体积合计。",
                                comment: ""),
                                directory.subtreeUnknownSizeCount))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if listed.count > 20 {
                    Text(String(format: NSLocalizedString(
                        "另有 %lld 个目录未显示。", comment: ""),
                        listed.count - 20))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if summary.emptyDirectoryCount > 0 {
                    Text(String(format: NSLocalizedString(
                        "有 %lld 个空目录。", comment: ""),
                        summary.emptyDirectoryCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if summary.vendoredFiles > 0 {
                    Text(String(format: NSLocalizedString(
                        "第三方目录里有 %lld 个文件 · %@，已计入上面的分布。",
                        comment: ""),
                        summary.vendoredFiles,
                        formatBytes(summary.vendoredBytes)))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("目录体积分布")
        } footer: {
            Text("每个目录的体积是它整个子树（含子目录）的合计，直属个数只算直接放在该目录里的文件；第三方目录不排除、单独标记，正好能看它占了多少。只看文件树大小不下载内容，大小未知不计入合计，空目录靠文件树条目发现。")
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

    private func extensionVolumeSection() -> some View {
        let summary = RepoExtensionLogic.summarize(entries: entries)
        return Section {
            if summary.extensions.isEmpty {
                Text("没有文件可统计。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString(
                        "%lld 个文件 · %lld 种扩展名", comment: ""),
                        summary.fileCount, summary.extensionCount),
                    value: formatBytes(summary.totalBytes))
                if summary.extensionCount > 5,
                   let top5 = summary.topShare(5) {
                    Text(String(format: NSLocalizedString(
                        "体积前 5 种扩展名占全部体积的 %lld%%。",
                        comment: ""),
                        Int((top5 * 100).rounded())))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(summary.extensions.prefix(20)) { total in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(total.ext.isEmpty
                                    ? NSLocalizedString(
                                        "无扩展名", comment: "")
                                    : "." + total.ext)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: NSLocalizedString(
                                "%lld 个 · %@", comment: ""),
                                total.files,
                                formatBytes(total.bytes)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let percent = summary.percent(of: total) {
                                Text("\(percent)%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(
                            value: RepoSizeLogic.share(
                                part: total.bytes,
                                total: summary.totalBytes))
                        if let mean = total.meanBytes {
                            Text(String(format: NSLocalizedString(
                                "平均 %@ · %lld 个目录", comment: ""),
                                formatBytes(mean), total.directoryCount))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(String(format: NSLocalizedString(
                                "%lld 个目录", comment: ""),
                                total.directoryCount))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if total.uppercaseCount > 0 {
                            Text(String(format: NSLocalizedString(
                                "其中 %lld 个是大写扩展名写法（如 .JPG），已与小写合并。",
                                comment: ""),
                                total.uppercaseCount))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if total.vendoredFiles > 0 {
                            Text(String(format: NSLocalizedString(
                                "其中 %lld 个在第三方目录里 · %@。",
                                comment: ""),
                                total.vendoredFiles,
                                formatBytes(total.vendoredBytes)))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if total.unknownSizeCount > 0 {
                            Text(String(format: NSLocalizedString(
                                "另有 %lld 个文件大小未知，未计入体积合计。",
                                comment: ""),
                                total.unknownSizeCount))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let largest = total.largestPath,
                           total.files > 1 {
                            treeFileRow(
                                path: largest,
                                detail: NSLocalizedString(
                                    "该扩展名最大", comment: ""),
                                bytes: total.largestBytes)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if summary.extensions.count > 20 {
                    Text(String(format: NSLocalizedString(
                        "另有 %lld 种扩展名未显示。", comment: ""),
                        summary.extensions.count - 20))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if summary.singletonCount > 0 {
                    Text(String(format: NSLocalizedString(
                        "有 %lld 种扩展名只有 1 个文件。", comment: ""),
                        summary.singletonCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if summary.dotfileCount > 0 {
                    Text(String(format: NSLocalizedString(
                        "有 %lld 个点文件（如 .gitignore），没有扩展名的归在无扩展名组。",
                        comment: ""),
                        summary.dotfileCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if summary.vendoredFiles > 0 {
                    Text(String(format: NSLocalizedString(
                        "第三方目录里有 %lld 个文件 · %@，已计入上面的分布。",
                        comment: ""),
                        summary.vendoredFiles,
                        formatBytes(summary.vendoredBytes)))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("扩展名体积分布")
        } footer: {
            Text("按文件扩展名分组（大小写不敏感，.JPG 与 .jpg 同组；tar.gz 等复合压缩包按双扩展名整组），只看文件树大小不下载内容。第三方目录不排除、单独标记，大小未知的文件计数但不计入体积合计，平均大小只算已知大小的文件。")
        }
    }

    private func generatedTitle(
        _ category: RepoGeneratedFilesLogic.Category) -> String {
        switch category {
        case .systemJunk:
            return NSLocalizedString("系统垃圾", comment: "")
        case .pythonCache:
            return NSLocalizedString("Python 缓存", comment: "")
        case .buildOutput:
            return NSLocalizedString("构建中间产物", comment: "")
        case .tempBackup:
            return NSLocalizedString("临时/备份/日志", comment: "")
        case .coverage:
            return NSLocalizedString("覆盖率产物", comment: "")
        case .editorState:
            return NSLocalizedString("编辑器状态文件", comment: "")
        }
    }

    private func generatedFilesSection() -> some View {
        let summary = RepoGeneratedFilesLogic.summarize(entries: entries)
        return Section {
            if summary.fileCount == 0 {
                Text("没有文件可统计。")
                    .foregroundStyle(.secondary)
            } else if summary.clean {
                Text("没有发现 .DS_Store、缓存或构建中间产物等生成文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    String(format: NSLocalizedString(
                        "%lld 个生成文件", comment: ""),
                        summary.generatedCount),
                    value: formatBytes(summary.generatedBytes))
                if let share = summary.generatedShare, share > 0 {
                    Text(String(format: NSLocalizedString(
                        "占全部已知体积的 %lld%%，通常可以删掉并加进 .gitignore。",
                        comment: ""),
                        Int((share * 100).rounded())))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(generatedTitle(group.category))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(String(format: NSLocalizedString(
                                "%lld 个 · %@", comment: ""),
                                group.files, formatBytes(group.bytes)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if group.vendoredFiles > 0 {
                            Text(String(format: NSLocalizedString(
                                "其中 %lld 个在第三方目录里 · %@。",
                                comment: ""),
                                group.vendoredFiles,
                                formatBytes(group.vendoredBytes)))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if group.unknownSizeCount > 0 {
                            Text(String(format: NSLocalizedString(
                                "另有 %lld 个文件大小未知，未计入体积合计。",
                                comment: ""),
                                group.unknownSizeCount))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(group.paths.prefix(5), id: \.self) { path in
                            treeFileRow(
                                path: path,
                                detail: generatedTitle(group.category),
                                bytes: path == group.largestPath
                                    ? group.largestBytes : nil)
                        }
                        if group.files > 5 {
                            Text(String(format: NSLocalizedString(
                                "另有 %lld 个未显示。", comment: ""),
                                group.files - 5))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("生成文件与系统垃圾")
        } footer: {
            Text("按文件名识别 .DS_Store、Thumbs.db、__pycache__、.pyc、.class、临时/备份/日志等通常不该提交的生成物，只看文件树不下载内容。个别文件可能是故意提交的（如测试夹具里的日志），先确认再删；第三方目录里的也计入、单独标记。")
        }
    }

    /// 文件大小分布直方图：对数分档，条长按文件数，
    /// 每档同时报体积与累计占比；百分位与集中度在上方。
    /// 空文件与极小文件：占位/包标记与该清理的分开报，
    /// 只给建议不自动删（删除走文件页逐个确认）。
    private func tinyFilesSection() -> some View {
        let summary = RepoTinyFilesLogic.analyze(entries: entries)
        return Section {
            if summary.knownFiles == 0 {
                Text("没有已知大小的文件可统计。")
                    .foregroundStyle(.secondary)
            } else if summary.emptyFiles == 0 && summary.tinyFiles == 0 {
                Text("没有空文件，也没有 64 字节以内的极小文件。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    "空文件",
                    value: String(format: NSLocalizedString(
                        "%lld 个 · 占文件数 %@", comment: ""),
                        summary.emptyFiles,
                        summary.emptyShare.map(percent) ?? "—"))
                if summary.tinyFiles > 0 {
                    LabeledContent(
                        "极小文件（64 字节以内）",
                        value: String(format: NSLocalizedString(
                            "%lld 个 · 合计 %@", comment: ""),
                            summary.tinyFiles,
                            formatBytes(summary.tinyBytes)))
                }
                ForEach(summary.adviceCodes, id: \.self) { code in
                    Text(tinyAdviceText(code, summary: summary))
                        .font(.footnote).foregroundStyle(.orange)
                }
                if let directory = summary.busiestEmptyDirectory,
                   summary.busiestEmptyCount >= 3 {
                    Text(String(format: NSLocalizedString(
                        "空文件最集中的目录：%@（%lld 个）。",
                        comment: ""),
                        directory.isEmpty
                            ? NSLocalizedString("根目录", comment: "")
                            : directory,
                        summary.busiestEmptyCount))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(summary.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(tinyKindTitle(group.kind))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(String(format: NSLocalizedString(
                                "%lld 个", comment: ""), group.files))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if group.vendoredFiles > 0 {
                            Text(String(format: NSLocalizedString(
                                "其中 %lld 个在第三方目录里。",
                                comment: ""), group.vendoredFiles))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(group.paths.prefix(5), id: \.self) { path in
                            treeFileRow(
                                path: path,
                                detail: tinyKindTitle(group.kind),
                                bytes: 0)
                        }
                        if group.files > 5 {
                            Text(String(format: NSLocalizedString(
                                "另有 %lld 个未显示。", comment: ""),
                                group.files - 5))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                ForEach(summary.tinyDuplicates) { duplicate in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: NSLocalizedString(
                            "同名同大小的极小文件：%@（%@，%lld 个）",
                            comment: ""), duplicate.name,
                            formatBytes(duplicate.bytes),
                            duplicate.paths.count))
                            .font(.subheadline.weight(.medium))
                        ForEach(duplicate.paths.prefix(5), id: \.self) {
                            path in
                            treeFileRow(
                                path: path, detail: duplicate.name,
                                bytes: duplicate.bytes)
                        }
                        if duplicate.paths.count > 5 {
                            Text(String(format: NSLocalizedString(
                                "另有 %lld 个未显示。", comment: ""),
                                duplicate.paths.count - 5))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if summary.unknownSizeCount > 0 {
                    Text(String(format: NSLocalizedString(
                        "另有 %lld 个文件大小未知，未计入。",
                        comment: ""), summary.unknownSizeCount))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("空文件与极小文件")
        } footer: {
            Text("空文件不占体积，清理是为减少噪音：.gitkeep 占位在目录已有其它文件时多余、空 README/LICENSE 多半是残留；__init__.py 等包标记空着正常，不要删。极小文件多为版本号/开关配置，本身正常，只提示同名同大小的疑似复制。只看文件树不下载内容，删除前逐个确认；文件树被截断时只覆盖返回部分。")
        }
    }

    private func tinyKindTitle(
        _ kind: RepoTinyFilesLogic.EmptyKind) -> String {
        switch kind {
        case .placeholder:
            return NSLocalizedString("占位文件（目录为空，有用）",
                                     comment: "")
        case .redundantPlaceholder:
            return NSLocalizedString("多余的占位文件", comment: "")
        case .packageMarker:
            return NSLocalizedString("包标记（空着正常）", comment: "")
        case .emptyImportantDoc:
            return NSLocalizedString("空的重要文档", comment: "")
        case .other:
            return NSLocalizedString("其它空文件", comment: "")
        }
    }

    private func tinyAdviceText(
        _ code: String,
        summary: RepoTinyFilesLogic.Summary) -> String {
        switch code {
        case "redundantPlaceholders":
            return String(format: NSLocalizedString(
                "有 %lld 个 .gitkeep 所在目录已有其它文件，占位已多余，可以删掉。",
                comment: ""), summary.redundantPlaceholders)
        case "emptyImportantDocs":
            return String(format: NSLocalizedString(
                "有 %lld 个 README/LICENSE 等重要文档是空的，补内容或删掉。",
                comment: ""), summary.emptyImportantDocs)
        case "manyEmptyFiles":
            return String(format: NSLocalizedString(
                "空文件有 %lld 个，偏多，建议逐类看看是不是占位残留。",
                comment: ""), summary.emptyFiles)
        default:
            return NSLocalizedString(
                "有同名同大小的极小文件，看看是不是复制出来的配置，能不能合并。",
                comment: "")
        }
    }

    /// 可执行文件与符号链接：按文件树 mode 真实属性分，
    /// 脚本/二进制只按文件名粗分并明说；符号链接点开看到
    /// 的是目标路径文本，不是目标文件内容。
    private func modeFilesSection() -> some View {
        let summary = RepoModeFilesLogic.analyze(entries: entries)
        return Section {
            if summary.executables.isEmpty
                && summary.symlinks.isEmpty {
                Text("没有可执行文件，也没有符号链接。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(
                    "可执行文件",
                    value: String(format: NSLocalizedString(
                        "%lld 个 · 合计 %@", comment: ""),
                        summary.executables.count,
                        formatBytes(summary.executableBytes)))
                if !summary.executables.isEmpty {
                    Text(String(format: NSLocalizedString(
                        "疑似脚本 %lld 个 · 疑似二进制 %lld 个 · 其它 %lld 个（只按文件名猜，不读内容）。",
                        comment: ""),
                        summary.scriptCount, summary.binaryCount,
                        summary.otherExecCount))
                        .font(.footnote).foregroundStyle(.secondary)
                    if summary.vendoredExecutables > 0 {
                        Text(String(format: NSLocalizedString(
                            "其中 %lld 个在第三方目录里。",
                            comment: ""),
                            summary.vendoredExecutables))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(summary.executables.prefix(20)) { file in
                        treeFileRow(
                            path: file.path,
                            detail: execGuessTitle(file.guess),
                            bytes: file.bytes)
                    }
                    if summary.executables.count > 20 {
                        Text(String(format: NSLocalizedString(
                            "另有 %lld 个未显示。", comment: ""),
                            summary.executables.count - 20))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if summary.executableUnknownSize > 0 {
                        Text(String(format: NSLocalizedString(
                            "另有 %lld 个可执行文件大小未知，未计入合计。",
                            comment: ""),
                            summary.executableUnknownSize))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent(
                    "符号链接",
                    value: String(format: NSLocalizedString(
                        "%lld 个 · 目标路径合计 %@", comment: ""),
                        summary.symlinks.count,
                        formatBytes(summary.symlinkBytes)))
                if !summary.symlinks.isEmpty {
                    if summary.vendoredSymlinks > 0 {
                        Text(String(format: NSLocalizedString(
                            "其中 %lld 个在第三方目录里。",
                            comment: ""),
                            summary.vendoredSymlinks))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(summary.symlinks.prefix(20)) { file in
                        treeFileRow(
                            path: file.path,
                            detail: NSLocalizedString(
                                "符号链接", comment: ""),
                            bytes: file.bytes)
                    }
                    if summary.symlinks.count > 20 {
                        Text(String(format: NSLocalizedString(
                            "另有 %lld 个未显示。", comment: ""),
                            summary.symlinks.count - 20))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if summary.symlinkUnknownSize > 0 {
                        Text(String(format: NSLocalizedString(
                            "另有 %lld 个符号链接大小未知，未计入合计。",
                            comment: ""),
                            summary.symlinkUnknownSize))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if summary.missingModeCount > 0
                || summary.unknownModeCount > 0 {
                Text(String(format: NSLocalizedString(
                    "另有 %lld 个文件没有 mode 信息、%lld 个 mode 无法识别，分不出是不是可执行或符号链接，未计入上面两类。",
                    comment: ""),
                    summary.missingModeCount,
                    summary.unknownModeCount))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if summary.submoduleCount > 0 {
                Text(String(format: NSLocalizedString(
                    "另有 %lld 个子模块，不算文件，未计入。",
                    comment: ""), summary.submoduleCount))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("可执行文件与符号链接")
        } footer: {
            Text("按 Git 记录的 mode 分：100755 是可执行、120000 是符号链接、100644 是普通文件，不是按扩展名猜的；只有「疑似脚本/疑似二进制」是按文件名粗分，不读内容、不看 shebang，可能猜错。符号链接的大小是目标路径文本的长度，不是目标文件的体积，点开看到的也是那段路径文本。第三方目录里的单独标记；文件树被截断时只覆盖返回部分。")
        }
    }

    private func submoduleSection() -> some View {
        let summary = RepoSubmoduleLogic.analyze(entries: entries)
        return Section {
            if summary.submodules.isEmpty {
                Text("没有子模块。")
                    .foregroundStyle(.secondary)
                if summary.staleGitmodules {
                    Text("根目录有 .gitmodules 却没有子模块，多半是删子模块后留下的残留，可以考虑删掉。")
                        .font(.footnote).foregroundStyle(.orange)
                }
            } else {
                LabeledContent(
                    "子模块",
                    value: String(format: NSLocalizedString(
                        "%lld 个 · 最深 %lld 层", comment: ""),
                        summary.submodules.count, summary.maxDepth))
                if summary.missingGitmodules {
                    Text("有子模块却没有根目录 .gitmodules，克隆下来会拉不到子模块地址，建议补上。")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if summary.vendoredCount > 0 {
                    Text(String(format: NSLocalizedString(
                        "其中 %lld 个在第三方目录里。",
                        comment: ""), summary.vendoredCount))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(summary.submodules.prefix(30)) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.path)
                            .font(.subheadline)
                            .lineLimit(2)
                        Text(item.sha.isEmpty
                            ? NSLocalizedString(
                                "钉住提交未知", comment: "")
                            : String(format: NSLocalizedString(
                                "钉住提交 %@", comment: ""),
                                item.shortSHA))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if summary.submodules.count > 30 {
                    Text(String(format: NSLocalizedString(
                        "另有 %lld 个未显示。", comment: ""),
                        summary.submodules.count - 30))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if !summary.duplicatePins.isEmpty {
                    Text(String(format: NSLocalizedString(
                        "有 %lld 个提交被钉在多处，可能是同一子模块重复引入。",
                        comment: ""),
                        summary.duplicatePins.count))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !summary.strayGitmodules.isEmpty {
                Text(String(format: NSLocalizedString(
                    "另有 %lld 个 .gitmodules 在子目录里，Git 只认根目录那份，不生效。",
                    comment: ""), summary.strayGitmodules.count))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("子模块清单")
        } footer: {
            Text("按文件树里的 commit 条目（mode 160000）识别，只看路径和钉住的提交，不下载 .gitmodules 内容，所以这里没有子模块的远程地址。子模块内部文件不在本仓库文件树里，它的体积不计入仓库合计，克隆时要另外拉取。文件树被截断时只覆盖返回部分。")
        }
    }

    /// 同名文件分布：大小写敏感组与折叠冲突组分开报，
    /// 复用已拉文件树不重拉；同名不等于内容重复。
    private func sameNameSection() -> some View {
        let summary = RepoSameNameLogic.analyze(entries: entries)
        return Section {
            if summary.groups.isEmpty
                && summary.caseConflicts.isEmpty {
                Text("没有同名文件，每个文件名都只出现一次。")
                    .foregroundStyle(.secondary)
            } else {
                Text(String(format: NSLocalizedString(
                    "同名组 %lld 组 · 涉及 %lld 个文件 · 大小写折叠冲突 %lld 组",
                    comment: ""),
                    summary.groups.count,
                    summary.groupedFileCount,
                    summary.caseConflicts.count))
                if summary.commonGroupCount > 0 {
                    Text(String(format: NSLocalizedString(
                        "其中 %lld 组是常见约定名（如 index、README），只标记不豁免。",
                        comment: ""), summary.commonGroupCount))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if summary.vendoredInGroups > 0 {
                    Text(String(format: NSLocalizedString(
                        "同名组里有 %lld 个文件在第三方目录里。",
                        comment: ""), summary.vendoredInGroups))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(summary.groups.prefix(20)) { group in
                    sameNameGroupRows(group)
                }
                if summary.groups.count > 20 {
                    Text(String(format: NSLocalizedString(
                        "另有 %lld 组未显示。", comment: ""),
                        summary.groups.count - 20))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if !summary.caseConflicts.isEmpty {
                    Text("大小写折叠冲突")
                        .font(.subheadline).bold()
                    ForEach(summary.caseConflicts.prefix(20)) {
                        group in
                        sameNameGroupRows(group, isConflict: true)
                    }
                    if summary.caseConflicts.count > 20 {
                        Text(String(format: NSLocalizedString(
                            "另有 %lld 组未显示。", comment: ""),
                            summary.caseConflicts.count - 20))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if summary.submoduleCount > 0 {
                Text(String(format: NSLocalizedString(
                    "另有 %lld 个子模块，不算文件，未计入。",
                    comment: ""), summary.submoduleCount))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("同名文件分布")
        } footer: {
            Text("同名不等于内容重复：这里只按文件名分组，内容是否相同看上面的「重复文件」段。大小写敏感组是拼写完全相同；折叠冲突组是只差大小写，在大小写不敏感的文件系统上检出会互相覆盖。常见约定名（如 index、README、__init__.py）只标记不豁免；第三方目录单独标记；文件树被截断时只覆盖返回部分。")
        }
    }

    @ViewBuilder
    private func sameNameGroupRows(
        _ group: RepoSameNameLogic.Group,
        isConflict: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(group.name).font(.subheadline).bold()
                    .lineLimit(1).truncationMode(.middle)
                if group.isCommonName {
                    Text("常见约定名").font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if group.hasCaseVariant && !isConflict {
                    Text("含大小写变体").font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text(String(format: NSLocalizedString(
                "%lld 份 · 合计 %@ · 分布在 %lld 个目录",
                comment: ""),
                group.count, formatBytes(group.totalBytes),
                group.directoryCount))
                .font(.caption).foregroundStyle(.secondary)
            if isConflict {
                Text(String(format: NSLocalizedString(
                    "拼写有 %lld 种：%@", comment: ""),
                    group.variantNames.count,
                    group.variantNames.joined(separator: " / ")))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let largest = group.largestPath {
                Text(String(format: NSLocalizedString(
                    "最大一份：%@", comment: ""), largest))
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            if group.unknownSizeCount > 0 {
                Text(String(format: NSLocalizedString(
                    "另有 %lld 份大小未知，未计入合计。",
                    comment: ""), group.unknownSizeCount))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if group.vendoredCount > 0 {
                Text(String(format: NSLocalizedString(
                    "其中 %lld 个在第三方目录里。", comment: ""),
                    group.vendoredCount))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        ForEach(group.files.prefix(5)) { file in
            treeFileRow(path: file.path, detail: "",
                        bytes: file.bytes)
        }
        if group.files.count > 5 {
            Text(String(format: NSLocalizedString(
                "组内另有 %lld 份未显示。", comment: ""),
                group.files.count - 5))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func execGuessTitle(
        _ guess: RepoModeFilesLogic.ExecGuess?) -> String {
        switch guess {
        case .script:
            return NSLocalizedString("疑似脚本", comment: "")
        case .binary:
            return NSLocalizedString("疑似二进制", comment: "")
        case .other, nil:
            return NSLocalizedString("可执行", comment: "")
        }
    }

    private func histogramSection() -> some View {
        let histogram = RepoSizeHistogramLogic.histogram(entries: entries)
        let maxFiles = max(histogram.buckets.map(\.files).max() ?? 0, 1)
        return Section {
            if histogram.knownFiles == 0 {
                Text("没有已知大小的文件，无法画分布。")
                    .foregroundStyle(.secondary)
            } else {
                if let p50 = histogram.p50, let p90 = histogram.p90,
                   let p99 = histogram.p99 {
                    LabeledContent(
                        "文件大小百分位",
                        value: String(format: NSLocalizedString(
                            "一半不超过 %@ · 90%% 不超过 %@ · 99%% 不超过 %@",
                            comment: ""),
                            formatBytes(p50), formatBytes(p90),
                            formatBytes(p99)))
                }
                if let small = histogram.smallFileShare {
                    LabeledContent(
                        "不超过 10 KB 的文件",
                        value: percent(small))
                }
                if histogram.largeFiles > 0 {
                    LabeledContent(
                        "至少 1 MB 的文件",
                        value: String(format: NSLocalizedString(
                            "%lld 个 · 占体积 %@", comment: ""),
                            histogram.largeFiles,
                            histogram.largeByteShare.map(percent) ?? "—"))
                }
                if let top = histogram.topOnePercentShare {
                    LabeledContent(
                        "最大的 1% 文件占体积",
                        value: percent(top))
                }
                ForEach(histogram.buckets) { bucket in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(histogramBucketTitle(bucket))
                                .font(.subheadline)
                            if bucket.lowerBound
                                == histogram.modalLowerBound {
                                Text("文件最多")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if bucket.lowerBound
                                == histogram.heaviestLowerBound {
                                Text("体积最重")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            Text(String(format: NSLocalizedString(
                                "%lld 个 · %@", comment: ""),
                                bucket.files, formatBytes(bucket.bytes)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(
                            value: Double(bucket.files),
                            total: Double(maxFiles))
                        Text(histogramBucketDetail(bucket))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                if histogram.unknownSizeCount > 0 {
                    Text(String(format: NSLocalizedString(
                        "另有 %lld 个文件大小未知，未计入分布。",
                        comment: ""), histogram.unknownSizeCount))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("文件大小分布")
        } footer: {
            Text("对数分档，空文件单列，条长按文件数（不是体积）；每档下方是文件占比、体积占比与累计文件占比。百分位按最近秩法：90% 不超过某值表示九成文件不大于它。大小未知的文件不计入，LFS 文件只算指针大小，文件树被截断时只覆盖返回部分。")
        }
    }

    private func histogramBucketTitle(
        _ bucket: RepoSizeHistogramLogic.Bucket) -> String {
        switch bucket.lowerBound {
        case 0:
            return NSLocalizedString("空文件（0 字节）", comment: "")
        case 1:
            return NSLocalizedString("1 – 99 字节", comment: "")
        case 100:
            return NSLocalizedString("100 字节 – 1 KB", comment: "")
        case 512_000:
            return "500 KB – 1 MB"
        case 5_242_880:
            return "5 MB – 10 MB"
        case 52_428_800:
            return "50 MB – 100 MB"
        case 104_857_600:
            return NSLocalizedString("100 MB 以上", comment: "")
        default:
            let upper = bucket.upperBound.map(formatBytes) ?? ""
            return "\(formatBytes(bucket.lowerBound)) – \(upper)"
        }
    }

    private func histogramBucketDetail(
        _ bucket: RepoSizeHistogramLogic.Bucket) -> String {
        guard bucket.files > 0 else {
            return NSLocalizedString("无文件", comment: "")
        }
        return String(format: NSLocalizedString(
            "文件 %@ · 体积 %@ · 累计文件 %@",
            comment: ""),
            bucket.fileShare.map(percent) ?? "—",
            bucket.byteShare.map(percent) ?? "—",
            bucket.cumulativeFileShare.map(percent) ?? "—")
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
            sizeHistory = RepoSizeHistoryStore.record(
                RepoSizeHistoryLogic.makeSnapshot(
                    repository: repo.fullName, branch: targetBranch,
                    headSHA: sha, entries: response.tree,
                    treeTruncated: response.truncated))
        } catch is CancellationError {
            // 离开页面取消，不刷错误
        } catch {
            self.error = error.localizedDescription
        }
    }
}
