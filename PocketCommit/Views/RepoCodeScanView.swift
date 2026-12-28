import SwiftUI
import UIKit

/// 仓库代码扫描：文件行数统计（按语言/最大文件）+ TODO/FIXME 标记扫描。
/// 逐个文件拉取（上限 300 个、单文件 256 KB），进度可见可取消；
/// 跳过的大文件/二进制/第三方目录如实报数，不假装全仓扫完。
struct RepoCodeScanView: View {
    let repo: Repository

    @State private var branch: String
    @State private var branches: [String] = []
    @State private var headSHA = ""
    @State private var scanning = false
    @State private var progressDone = 0
    @State private var progressTotal = 0
    @State private var selection: RepoCodeScanLogic.Selection?
    @State private var treeTruncated = false
    @State private var fileStats: [RepoCodeScanLogic.FileStats] = []
    @State private var hits: [RepoCodeScanLogic.MarkerHit] = []
    @State private var failedFiles = 0
    @State private var error: String?
    @State private var markerFilter: RepoCodeScanLogic.Marker?
    @State private var query = ""
    @State private var scanTask: Task<Void, Never>?
    /// 结果对应的分支：扫描后切换 Picker 不能让文件链接串到新分支
    @State private var scannedBranch = ""
    @State private var scanCancelled = false
    @State private var copiedReport = false

    init(repo: Repository) {
        self.repo = repo
        _branch = State(initialValue: repo.defaultBranch)
    }

    var body: some View {
        List {
            controlSection
            if selection != nil {
                summarySection
                languageSection
                largestSection
                markerSection
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("行数与待办扫描")
        .searchable(text: $query, prompt: "搜索标记内容或路径")
        .task { await loadBranches() }
        .onDisappear { scanTask?.cancel() }
    }

    // MARK: - 控制

    private var controlSection: some View {
        Section {
            if branches.count > 1 {
                Picker("分支", selection: $branch) {
                    ForEach(branches, id: \.self) { Text($0).tag($0) }
                }
                .disabled(scanning)
            } else {
                LabeledContent("分支", value: branch)
            }
            if scanning {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(progressDone),
                                 total: Double(max(progressTotal, 1)))
                    Text("正在扫描 \(progressDone)/\(progressTotal) 个文件…")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("取消扫描", role: .destructive) { scanTask?.cancel() }
            } else {
                Button {
                    scanTask = Task { await scan() }
                } label: {
                    Label(selection == nil ? "开始扫描" : "重新扫描",
                          systemImage: "text.magnifyingglass")
                }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if scanCancelled, selection == nil, !scanning {
                Text("扫描已取消，以下是已扫部分的结果。")
                    .font(.footnote).foregroundStyle(.orange)
            }
        } footer: {
            Text("逐个拉取文本文件统计（最多 300 个、单文件 256 KB），大文件、二进制与第三方目录会跳过并报数；注释行按行首符号近似。")
        }
    }

    // MARK: - 汇总

    private var summarySection: some View {
        Section("汇总") {
            if let selection {
                if scanCancelled {
                    Text("扫描已取消，以下是已扫部分的结果。")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if !scannedBranch.isEmpty, scannedBranch != branch {
                    LabeledContent("已扫描分支", value: scannedBranch)
                }
                LabeledContent("已扫描文件", value: "\(fileStats.count)")
                LabeledContent("代码行", value: "\(fileStats.reduce(0) { $0 + $1.codeLines })")
                LabeledContent("注释行", value: "\(fileStats.reduce(0) { $0 + $1.commentLines })")
                LabeledContent("空行", value: "\(fileStats.reduce(0) { $0 + $1.blankLines })")
                LabeledContent("总行数", value: "\(fileStats.reduce(0) { $0 + $1.totalLines })")
                let skippedTotal = selection.skipped.values.reduce(0, +)
                if skippedTotal > 0 || selection.overLimit > 0 || failedFiles > 0 {
                    Text(skipSummary(selection))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if treeTruncated {
                    Text("仓库文件树被 GitHub 截断，统计只覆盖返回的部分。")
                        .font(.footnote).foregroundStyle(.orange)
                }
                Button {
                    UIPasteboard.general.string = markdownReport
                    copiedReport = true
                } label: {
                    Label(copiedReport ? "已复制扫描报告" : "复制扫描报告",
                          systemImage: copiedReport ? "checkmark" : "doc.on.doc")
                }
                .disabled(scanning)
                ShareLink(item: markdownReport) {
                    Label("分享扫描报告", systemImage: "square.and.arrow.up")
                }
                .disabled(scanning)
            }
        }
    }

    private func skipSummary(_ selection: RepoCodeScanLogic.Selection) -> String {
        var parts: [String] = []
        let labels: [(RepoCodeScanLogic.SkipReason, String)] = [
            (.tooLarge, NSLocalizedString("大文件", comment: "")),
            (.binary, NSLocalizedString("二进制", comment: "")),
            (.vendored, NSLocalizedString("第三方目录", comment: "")),
            (.lockFile, NSLocalizedString("锁文件", comment: "")),
            (.minified, NSLocalizedString("压缩文件", comment: "")),
        ]
        for (reason, label) in labels {
            if let count = selection.skipped[reason], count > 0 {
                parts.append("\(label) \(count)")
            }
        }
        if selection.overLimit > 0 {
            parts.append(String(format: NSLocalizedString("超过上限未扫 %lld", comment: ""),
                                selection.overLimit))
        }
        if failedFiles > 0 {
            parts.append(String(format: NSLocalizedString("拉取失败 %lld", comment: ""),
                                failedFiles))
        }
        return String(format: NSLocalizedString("跳过：%@", comment: ""),
                      parts.joined(separator: " · "))
    }

    // MARK: - 按语言

    private var languageSection: some View {
        Section("按语言（代码行）") {
            let totals = RepoCodeScanLogic.languageTotals(fileStats)
            if totals.isEmpty {
                Text("没有扫到文本文件。").foregroundStyle(.secondary)
            }
            ForEach(totals) { total in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(total.language).font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(total.codeLines)").font(.subheadline.monospacedDigit())
                    }
                    Text(String(format: NSLocalizedString("%lld 个文件 · 共 %lld 行 · 注释 %lld · 空行 %lld", comment: ""),
                                total.files, total.totalLines,
                                total.commentLines, total.blankLines))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 最大文件

    private var largestSection: some View {
        Section("行数最多的文件") {
            ForEach(RepoCodeScanLogic.largestFiles(fileStats)) { file in
                NavigationLink {
                    FileView(repo: repo, branch: scannedBranch.isEmpty ? branch : scannedBranch, path: file.path,
                             headSHA: headSHA)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.path).font(.subheadline).lineLimit(1)
                            .truncationMode(.middle)
                        Text(String(format: NSLocalizedString("共 %lld 行 · 代码 %lld · 注释 %lld", comment: ""),
                                    file.totalLines, file.codeLines, file.commentLines))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - 标记

    private var markerSection: some View {
        Section {
            let counts = RepoCodeScanLogic.markerCounts(hits)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    markerChip(title: NSLocalizedString("全部", comment: ""),
                               count: hits.count, marker: nil)
                    ForEach(RepoCodeScanLogic.Marker.allCases, id: \.self) { marker in
                        markerChip(title: marker.rawValue,
                                   count: counts[marker] ?? 0, marker: marker)
                    }
                }
            }
            .listRowSeparator(.hidden)
            let shown = RepoCodeScanLogic.filteredHits(hits, marker: markerFilter,
                                                       query: query)
            if shown.isEmpty {
                Text(hits.isEmpty ? "已扫描文件里没有 TODO / FIXME 等标记。"
                                  : "没有符合筛选的标记。")
                    .foregroundStyle(.secondary)
            }
            ForEach(shown) { hit in
                NavigationLink {
                    FileView(repo: repo, branch: scannedBranch.isEmpty ? branch : scannedBranch, path: hit.path,
                             headSHA: headSHA, initialLine: hit.line)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(hit.marker.rawValue)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(hit.marker == .fixme ? .red : .orange)
                            Text("\(hit.path):\(hit.line)")
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Text(hit.text).font(.subheadline).lineLimit(2)
                    }
                }
            }
        } header: {
            Text("待办标记")
        } footer: {
            Text("只认大写独立成词的 TODO / FIXME / HACK / XXX，点一条打开文件对应行。")
        }
    }

    private func markerChip(title: String, count: Int,
                            marker: RepoCodeScanLogic.Marker?) -> some View {
        Button {
            markerFilter = marker
        } label: {
            Text("\(title) \(count)")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(markerFilter == marker
                            ? Color.accentColor.opacity(0.2)
                            : Color.secondary.opacity(0.12),
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var markdownReport: String {
        RepoCodeScanLogic.markdownReport(
            repoFullName: repo.fullName,
            branch: scannedBranch.isEmpty ? branch : scannedBranch,
            files: fileStats, hits: hits,
            labels: .init(
                title: NSLocalizedString("行数与待办扫描", comment: ""),
                branch: NSLocalizedString("分支", comment: ""),
                summary: NSLocalizedString("汇总", comment: ""),
                scannedFiles: NSLocalizedString("已扫描文件", comment: ""),
                codeLines: NSLocalizedString("代码行", comment: ""),
                commentLines: NSLocalizedString("注释行", comment: ""),
                blankLines: NSLocalizedString("空行", comment: ""),
                totalLines: NSLocalizedString("总行数", comment: ""),
                byLanguage: NSLocalizedString("按语言（代码行）", comment: ""),
                largestFiles: NSLocalizedString("行数最多的文件", comment: ""),
                markers: NSLocalizedString("待办标记", comment: ""),
                note: NSLocalizedString("逐个拉取文本文件统计（最多 300 个、单文件 256 KB），大文件、二进制与第三方目录会跳过并报数；注释行按行首符号近似。", comment: "")))
    }

    // MARK: - 扫描

    private func loadBranches() async {
        if let fetched = try? await GitHubAPI.shared.branches(repo: repo) {
            branches = fetched.map(\.name)
            if !branches.contains(branch) { branch = repo.defaultBranch }
        }
    }

    private func scan() async {
        scanning = true
        error = nil
        fileStats = []
        hits = []
        failedFiles = 0
        progressDone = 0
        progressTotal = 0
        scanCancelled = false
        copiedReport = false
        scannedBranch = branch
        defer { scanning = false }
        do {
            headSHA = try await GitHubAPI.shared.branchHeadSHA(repo: repo, branch: branch)
            let tree = try await GitHubAPI.shared.tree(repo: repo, branch: branch)
            treeTruncated = tree.truncated
            let selected = RepoCodeScanLogic.select(from: tree.tree)
            selection = selected
            progressTotal = selected.candidates.count
            for entry in selected.candidates {
                if Task.isCancelled { scanCancelled = true; break }
                do {
                    let file = try await GitHubAPI.shared.fileContent(
                        repo: repo, path: entry.path, branch: branch)
                    if let text = file.decodedText {
                        fileStats.append(RepoCodeScanLogic.stats(path: entry.path,
                                                                 text: text))
                        hits.append(contentsOf: RepoCodeScanLogic.markerHits(
                            path: entry.path, text: text))
                    } else {
                        failedFiles += 1
                    }
                } catch {
                    if error.isCancellationError { scanCancelled = true; break }
                    failedFiles += 1
                }
                progressDone += 1
            }
            hits.sort { ($0.path, $0.line) < ($1.path, $1.line) }
        } catch {
            if error.isCancellationError {
                scanCancelled = true
            } else {
                self.error = error.localizedDescription
            }
        }
    }
}
