import SwiftUI
import UniformTypeIdentifiers

struct RunDetailView: View {
    let repo: Repository
    @State var run: WorkflowRun
    @EnvironmentObject var downloads: DownloadManager

    @State private var jobs: [WorkflowJob] = []
    @State private var artifacts: [Artifact] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var showLogs = false
    @State private var showFolderPicker = false
    @State private var pendingArtifact: Artifact?
    @State private var performing = false
    /// 耗时统计缓存：load 时算一次，body/滚动不再重算
    @State private var timing: RunTiming?
    @State private var showTiming = false

    var body: some View {
        // 演示图卡片式 + LazyVStack：步骤再多也只渲染可见行
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                runHeaderCard
                if !artifacts.isEmpty { artifactsCard }
                stepsCards
                if let timing, !jobs.isEmpty { timingCard(timing) }
            }
            .padding(16)
        }
        .appBackground()
        .navigationTitle("运行 #\(run.runNumber)")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task {
            await load()
            // 运行中自动刷新状态/步骤，不用用户一直下拉
            while run.isRunning && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                await load()
            }
        }
        .sheet(isPresented: $showLogs) {
            LogsView(repo: repo, run: run)
        }
        .sheet(isPresented: $showFolderPicker, onDismiss: { pendingArtifact = nil }) {
            FolderPicker { url in
                if downloads.setDestination(url), let artifact = pendingArtifact {
                    beginDownload(artifact)
                }
                pendingArtifact = nil
            }
        }
    }

    private var runStatusColor: Color {
        if run.isRunning { return Color.blue }
        switch run.conclusion {
        case "success": return Theme.green
        case "cancelled", "skipped", "neutral": return Theme.textSecondary
        case "action_required": return Theme.orange
        default: return Theme.red
        }
    }

    /// 演示图状态卡：标题/元信息 + 蓝色 Re-run（运行中为 Cancel），
    /// 只重跑失败、查看日志收进 … 菜单。
    private var runHeaderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .strokeBorder(runStatusColor.opacity(0.6), lineWidth: 2)
                        .frame(width: 40, height: 40)
                    if run.isRunning {
                        ProgressView().controlSize(.small).tint(.blue)
                    } else {
                        Image(systemName: run.conclusion == "success"
                              ? "checkmark" : "xmark")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(runStatusColor)
                    }
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(run.displayTitle)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    Text(verbatim: "#\(run.runNumber) · \(run.headBranch ?? "-") · \(run.event)")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    if !run.isRunning {
                        Text(verbatim: RunTimingLogic.formatSeconds(
                            run.updatedAt.timeIntervalSince(run.createdAt)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                Text(verbatim: run.statusText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(runStatusColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(runStatusColor.opacity(0.14), in: Capsule())
            }
            HStack(spacing: 10) {
                if run.isRunning {
                    Button(role: .destructive) {
                        Task { await perform { try await GitHubAPI.shared.cancelRun(repo: repo, runID: run.id) } }
                    } label: {
                        Label("取消运行", systemImage: "stop.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.red)
                    .controlSize(.large)
                } else {
                    Button {
                        Task { await perform { try await GitHubAPI.shared.rerun(repo: repo, runID: run.id) } }
                    } label: {
                        Label("重新运行", systemImage: "arrow.clockwise")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.blue)
                    .controlSize(.large)
                }
                Menu {
                    if !run.isRunning && run.conclusion == "failure" {
                        Button {
                            Task { await perform { try await GitHubAPI.shared.rerunFailedJobs(repo: repo, runID: run.id) } }
                        } label: {
                            Label("只重跑失败", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    Button { showLogs = true } label: {
                        Label("查看日志", systemImage: "doc.text.magnifyingglass")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular, in: Circle())
                        .contentShape(Circle())
                }
                .foregroundStyle(Theme.textPrimary)
                .iconButtonAccessibility("更多操作")
            }
            .disabled(performing)
            if let notice {
                Text(notice).font(.caption).foregroundStyle(Theme.green)
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(Theme.red)
            }
        }
        .padding(16)
        .cardStyle()
    }

    /// 演示图 IPA 下载卡：图标方块 + 产物名/大小/时间 + 蓝色下载大按钮，
    /// 选保存路径走现有 FolderPicker（没选过时点下载也会先弹）。
    private var artifactsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("产物（下载选路径，IPA 自动解压）")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            ForEach(Array(artifacts.enumerated()), id: \.element.id) { index, artifact in
                if index > 0 { Divider() }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: "app.badge.fill")
                            .font(.title3)
                            .foregroundStyle(Color.white)
                            .frame(width: 44, height: 44)
                            .background(
                                LinearGradient(
                                    colors: [Color.blue,
                                             Color.blue.opacity(0.65)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12,
                                                     style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(artifact.name)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text("\(formatBytes(Int64(artifact.sizeInBytes))) · \(artifact.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        if artifact.expired {
                            StatusBadge(text: "已过期", color: Theme.red)
                        }
                    }
                    if !artifact.expired {
                        Button {
                            startDownload(artifact)
                        } label: {
                            Label("下载", systemImage: "arrow.down.circle.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.blue)
                        .controlSize(.large)
                    }
                }
            }
            Button {
                pendingArtifact = nil
                showFolderPicker = true
            } label: {
                Label("选择保存文件夹（文件 App / iCloud Drive）",
                      systemImage: "folder")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            if let destinationName = downloads.destinationName {
                Text(verbatim: destinationName)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .cardStyle()
    }

    /// 演示图步骤清单：每个 Job 一张卡，步骤逐行打勾/标红/转圈
    @ViewBuilder
    private var stepsCards: some View {
        if loading && jobs.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("正在加载步骤…").foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .cardStyle()
        } else if jobs.isEmpty {
            Text(run.isRunning ? "运行还没开始，步骤稍后出现" : "这个运行没有步骤记录")
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .cardStyle()
        } else {
            ForEach(jobs) { job in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: jobIcon(job))
                            .foregroundStyle(jobColor(job))
                        Text(job.name)
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        if let steps = job.steps, !steps.isEmpty {
                            Text(verbatim: "\(steps.filter { $0.status == "completed" }.count)/\(steps.count)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Theme.surface, in: Capsule())
                        }
                        if let seconds = RunTimingLogic.jobSeconds(job) {
                            Text(RunTimingLogic.formatSeconds(seconds))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                        if let runner = job.runnerName, !runner.isEmpty {
                            Text(runner)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.bottom, 8)
                    if let steps = job.steps, !steps.isEmpty {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            if index > 0 { Divider().padding(.leading, 30) }
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    stepIcon(step).frame(width: 20)
                                    Text(step.name)
                                        .font(.subheadline.weight(
                                            step.status == "in_progress"
                                                ? .semibold : .regular))
                                        .foregroundStyle(step.conclusion == "failure"
                                                         ? Theme.red
                                                         : Theme.textPrimary)
                                        .lineLimit(2)
                                    Spacer()
                                    if let seconds = RunTimingLogic.stepSeconds(step) {
                                        Text(RunTimingLogic.formatSeconds(seconds))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Text(stepStatus(step))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(step.status == "in_progress"
                                                         ? Color.blue
                                                         : Theme.textSecondary)
                                }
                                if step.status == "in_progress" {
                                    ProgressView()
                                        .progressViewStyle(.linear)
                                        .tint(.blue)
                                        .padding(.leading, 30)
                                }
                            }
                            .padding(.vertical, 7)
                            .padding(.horizontal, step.status == "in_progress" ? 8 : 0)
                            .background(step.status == "in_progress"
                                        ? Color.blue.opacity(0.12) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 12,
                                                             style: .continuous))
                        }
                    } else {
                        Text(job.status).foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(16)
                .cardStyle()
            }
        }
    }

    /// 耗时明细收进可折叠二级区，默认不占首屏
    private func timingCard(_ timing: RunTiming) -> some View {
        DisclosureGroup(isExpanded: $showTiming) {
            VStack(spacing: 8) {
                if let queue = timing.queueSeconds {
                    timingRow("排队等待", RunTimingLogic.formatSeconds(queue))
                }
                if let execution = timing.executionSeconds {
                    timingRow("执行", RunTimingLogic.formatSeconds(execution))
                }
                if let total = timing.totalSeconds {
                    timingRow("总时长", RunTimingLogic.formatSeconds(total))
                }
                if let fraction = RunTimingLogic.queueFraction(timing) {
                    timingRow("排队占比", "\(Int((fraction * 100).rounded()))%")
                }
                if let name = timing.slowestJobName,
                   let seconds = timing.slowestJobSeconds {
                    timingRow("最慢的 Job",
                              "\(name) · \(RunTimingLogic.formatSeconds(seconds))")
                }
                if let name = timing.slowestStepName,
                   let seconds = timing.slowestStepSeconds {
                    timingRow("最慢的步骤",
                              "\(name) · \(RunTimingLogic.formatSeconds(seconds))")
                }
                Text("排队等待按第一个 Job 开始时间近似；并行 Job 的耗时合计会重复计算。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 10)
        } label: {
            Label("耗时", systemImage: "timer")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(16)
        .cardStyle()
    }

    private func timingRow(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(value).foregroundStyle(Theme.textSecondary)
        }
        .font(.subheadline)
    }

    @ViewBuilder
    private func stepIcon(_ step: JobStep) -> some View {
        if step.status == "in_progress" {
            ProgressView().controlSize(.mini)
        } else if step.status != "completed" {
            Image(systemName: "clock")
                .foregroundStyle(Theme.textSecondary)
        } else {
            ZStack {
                Circle()
                    .strokeBorder((step.conclusion == "success" ? Theme.green
                                   : step.conclusion == "skipped"
                                       ? Theme.textSecondary : Theme.red)
                        .opacity(0.6), lineWidth: 1.4)
                    .frame(width: 19, height: 19)
                Image(systemName: step.conclusion == "success"
                      ? "checkmark"
                      : step.conclusion == "skipped" ? "minus" : "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(step.conclusion == "success" ? Theme.green
                                     : step.conclusion == "skipped"
                                         ? Theme.textSecondary : Theme.red)
            }
        }
    }

    private func stepStatus(_ step: JobStep) -> String {
        switch (step.status, step.conclusion) {
        case ("completed", "success"): return NSLocalizedString("成功", comment: "")
        case ("completed", "failure"): return NSLocalizedString("失败", comment: "")
        case ("completed", "skipped"): return NSLocalizedString("跳过", comment: "")
        case ("completed", "cancelled"): return NSLocalizedString("取消", comment: "")
        case ("in_progress", _): return NSLocalizedString("运行中", comment: "")
        default: return step.status
        }
    }

    private func jobIcon(_ job: WorkflowJob) -> String {
        if job.status != "completed" { return "clock" }
        switch job.conclusion {
        case "success": return "checkmark.circle.fill"
        case "skipped", "cancelled", "neutral": return "minus.circle.fill"
        default: return "xmark.circle.fill"
        }
    }

    private func jobColor(_ job: WorkflowJob) -> Color {
        if job.status != "completed" { return Theme.orange }
        switch job.conclusion {
        case "success": return Theme.green
        case "skipped", "cancelled", "neutral": return Theme.textSecondary
        default: return Theme.red
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let r = GitHubAPI.shared.run(repo: repo, runID: run.id)
            async let j = GitHubAPI.shared.jobs(repo: repo, runID: run.id)
            async let a = GitHubAPI.shared.artifacts(repo: repo, runID: run.id)
            run = try await r
            jobs = try await j
            artifacts = try await a
            timing = RunTimingLogic.timing(run: run, jobs: jobs)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func perform(_ action: () async throws -> Void) async {
        guard !performing else { return }
        performing = true
        defer { performing = false }
        errorMessage = nil
        notice = nil
        do {
            try await action()
            notice = NSLocalizedString("操作已提交，下拉刷新看最新状态", comment: "")
            await load()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func startDownload(_ artifact: Artifact) {
        // 没选过保存路径就先让用户选（文件 App / iCloud Drive）
        if !downloads.hasDestination {
            pendingArtifact = artifact
            showFolderPicker = true
        } else {
            beginDownload(artifact)
        }
    }

    private func beginDownload(_ artifact: Artifact) {
        do {
            let request = try GitHubAPI.shared.artifactDownloadRequest(
                repo: repo, artifactID: artifact.id)
            downloads.start(request: request,
                            fileName: artifact.name + ".zip",
                            source: String(format: NSLocalizedString("Actions 产物 · %@ #%lld", comment: ""), repo.name, run.runNumber),
                            extractIPA: true)
            notice = String(format: NSLocalizedString("开始下载 %@，到「下载」页看进度；解压后只保存 IPA", comment: ""), artifact.name)
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct LogsView: View {
    let repo: Repository
    let run: WorkflowRun
    @Environment(\.dismiss) var dismiss
    @State private var logs = ""
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var search = ""
    @State private var copied = false
    @State private var onlyMatching = true
    @State private var showExporter = false
    @State private var exportError: String?
    /// 日志行只切一次；可见行/命中数也缓存，body 与滚动不再全量扫描大日志
    @State private var allLines: [String] = []
    @State private var visibleLines: [String] = []
    @State private var matchCount = 0
    @State private var shareItem: ShareLogItem?

    struct ShareLogItem: Identifiable { let url: URL; var id: String { url.path } }

    private func refreshLogFilter() {
        if search.isEmpty {
            visibleLines = allLines
            matchCount = 0
            return
        }
        matchCount = LogSearch.matchCount(lines: allLines, query: search)
        visibleLines = onlyMatching
            ? LogSearch.matchingLineIndexes(lines: allLines, query: search)
                .map { allLines[$0] }
            : allLines
    }

    private var logFileName: String {
        "\(repo.name)-run\(run.runNumber).log"
    }

    /// 错误段落：含 error/fail 的行及上下文
    private var errorExcerpt: String {
        let lines = logs.components(separatedBy: "\n")
        var picked: [String] = []
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            if lower.contains("error") || lower.contains("##[error]") || lower.contains("fatal") {
                let start = max(0, index - 2)
                let end = min(lines.count - 1, index + 2)
                picked.append(contentsOf: lines[start...end])
                picked.append("----")
            }
        }
        return picked.isEmpty ? NSLocalizedString("日志里没找到明显的 error 行", comment: "") : picked.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在下载日志…").foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ErrorRetryView(message: errorMessage, title: "日志加载失败",
                                   icon: "doc.text") {
                        Task { await load() }
                    }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(visibleLines.enumerated()), id: \.offset) { _, line in
                                highlightedLine(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !search.isEmpty, !loading {
                    HStack(spacing: 12) {
                        Text(String(format: NSLocalizedString(
                            "命中 %lld 处", comment: ""), matchCount))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        Toggle("只看命中行", isOn: $onlyMatching)
                            .font(.caption)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                }
            }
            .appBackground()
            .navigationTitle("运行日志")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "搜索日志")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Menu {
                        Button {
                            showExporter = true
                        } label: {
                            Label("保存日志到文件", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            if let url = tempLogURL() {
                                shareItem = ShareLogItem(url: url)
                            }
                        } label: {
                            Label("分享日志文件", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            UIPasteboard.general.string = logs
                        } label: {
                            Label("复制全部日志", systemImage: "doc.on.doc")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .disabled(loading || logs.isEmpty)
                    Button {
                        UIPasteboard.general.string = errorExcerpt
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制错误段落",
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .disabled(loading || logs.isEmpty)
                }
            }
            .fileExporter(isPresented: $showExporter,
                          document: LogTextDocument(text: logs),
                          contentType: .plainText,
                          defaultFilename: logFileName) { result in
                if case .failure(let error) = result {
                    exportError = error.localizedDescription
                }
            }
            .alert("保存日志失败", isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } })) {
                Button("好", role: .cancel) { exportError = nil }
            } message: {
                Text(exportError ?? "")
            }
            .task { await load() }
            .task(id: search) {
                // 打字防抖：停 250ms 才全量扫日志，不逐字扫
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                refreshLogFilter()
            }
            .onChange(of: onlyMatching) { _, _ in refreshLogFilter() }
            .sheet(item: $shareItem) { item in
                DraftShareSheet(url: item.url)
            }
        }
    }

    /// 命中片段黄底高亮，其余按行类型上色。
    private func highlightedLine(_ line: String) -> Text {
        let display = line.isEmpty ? " " : line
        var attributed = AttributedString(display)
        attributed.foregroundColor = lineColor(line)
        for range in LogSearch.highlightRanges(in: display, query: search) {
            if let lower = AttributedString.Index(range.lowerBound, within: attributed),
               let upper = AttributedString.Index(range.upperBound, within: attributed) {
                attributed[lower..<upper].backgroundColor = .yellow.opacity(0.55)
                attributed[lower..<upper].foregroundColor = .black
            }
        }
        return Text(attributed)
    }

    /// 分享用临时文件（内容与当前日志一致）。
    private func tempLogURL() -> URL? {
        guard !logs.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(logFileName)
        do {
            try logs.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private func lineColor(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("##[error]") { return Theme.red }
        if lower.contains("warning") || lower.contains("##[warning]") { return Theme.orange }
        if line.hasPrefix("=====") { return Theme.accent }
        return Theme.textPrimary
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            logs = try await GitHubAPI.shared.runLogs(repo: repo, runID: run.id)
            allLines = logs.components(separatedBy: "\n")
            refreshLogFilter()
            errorMessage = nil
            copied = false
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// 日志导出文档（纯文本），供 fileExporter 保存到文件 App / iCloud Drive。
struct LogTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(),
                      as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
