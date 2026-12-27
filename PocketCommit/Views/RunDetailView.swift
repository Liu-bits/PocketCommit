import SwiftUI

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

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        if run.isRunning {
                            ProgressView()
                        } else {
                            Image(systemName: run.conclusion == "success"
                                  ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(run.conclusion == "success"
                                                 ? Theme.green : Theme.red)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(run.displayTitle)
                                .font(.headline)
                                .foregroundStyle(Theme.textPrimary)
                            Text("#\(run.runNumber) · \(run.headBranch ?? "-") · \(run.event) · \(run.statusText)")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    HStack(spacing: 10) {
                        if run.isRunning {
                            Button(role: .destructive) {
                                Task { await perform { try await GitHubAPI.shared.cancelRun(repo: repo, runID: run.id) } }
                            } label: {
                                Label("取消运行", systemImage: "stop.circle")
                            }
                            .buttonStyle(.glass)
                        } else {
                            Button {
                                Task { await perform { try await GitHubAPI.shared.rerun(repo: repo, runID: run.id) } }
                            } label: {
                                Label("重新运行", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.glass)
                            if run.conclusion == "failure" {
                                Button {
                                    Task { await perform { try await GitHubAPI.shared.rerunFailedJobs(repo: repo, runID: run.id) } }
                                } label: {
                                    Label("只重跑失败", systemImage: "arrow.triangle.2.circlepath")
                                }
                                .buttonStyle(.glass)
                            }
                        }
                        Button {
                            showLogs = true
                        } label: {
                            Label("查看日志", systemImage: "doc.text.magnifyingglass")
                        }
                        .buttonStyle(.glass)
                    }
                    .controlSize(.small)
                    if let notice {
                        Text(notice).font(.caption).foregroundStyle(Theme.green)
                    }
                    if let errorMessage {
                        Text(errorMessage).font(.caption).foregroundStyle(Theme.red)
                    }
                }
                .padding(.vertical, 4)
            }

            if !artifacts.isEmpty {
                Section("产物（下载选路径，IPA 自动解压）") {
                    ForEach(artifacts) { artifact in
                        HStack(spacing: 12) {
                            Image(systemName: "shippingbox.fill")
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(artifact.name).foregroundStyle(Theme.textPrimary)
                                Text("\(formatBytes(Int64(artifact.sizeInBytes))) · \(artifact.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            if artifact.expired {
                                StatusBadge(text: "已过期", color: Theme.red)
                            } else {
                                Button("下载") { startDownload(artifact) }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }

            ForEach(jobs) { job in
                Section {
                    if let steps = job.steps, !steps.isEmpty {
                        ForEach(steps) { step in
                            HStack(spacing: 10) {
                                stepIcon(step)
                                Text(step.name)
                                    .font(.subheadline)
                                    .foregroundStyle(step.conclusion == "failure"
                                                     ? Theme.red : Theme.textPrimary)
                                Spacer()
                                Text(stepStatus(step))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    } else {
                        Text(job.status).foregroundStyle(Theme.textSecondary)
                    }
                } header: {
                    HStack(spacing: 8) {
                        Image(systemName: jobIcon(job))
                            .foregroundStyle(jobColor(job))
                        Text(job.name)
                    }
                }
            }

            if loading && jobs.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载步骤…").foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("运行 #\(run.runNumber)")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showLogs) {
            LogsView(repo: repo, run: run)
        }
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker { url in
                downloads.setDestination(url)
                if let artifact = pendingArtifact {
                    beginDownload(artifact)
                    pendingArtifact = nil
                }
            }
        }
    }

    @ViewBuilder
    private func stepIcon(_ step: JobStep) -> some View {
        if step.status != "completed" {
            ProgressView().controlSize(.mini)
        } else {
            Image(systemName: step.conclusion == "success"
                  ? "checkmark.circle.fill"
                  : step.conclusion == "skipped" ? "minus.circle" : "xmark.circle.fill")
                .foregroundStyle(step.conclusion == "success" ? Theme.green
                                 : step.conclusion == "skipped" ? Theme.textSecondary : Theme.red)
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
        return job.conclusion == "success" ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    private func jobColor(_ job: WorkflowJob) -> Color {
        if job.status != "completed" { return Theme.orange }
        return job.conclusion == "success" ? Theme.green : Theme.red
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let j = GitHubAPI.shared.jobs(repo: repo, runID: run.id)
            async let a = GitHubAPI.shared.artifacts(repo: repo, runID: run.id)
            jobs = try await j
            artifacts = try await a
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func perform(_ action: () async throws -> Void) async {
        errorMessage = nil
        notice = nil
        do {
            try await action()
            notice = NSLocalizedString("操作已提交，下拉刷新看最新状态", comment: "")
        } catch {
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

    private var visibleLines: [String] {
        let lines = logs.components(separatedBy: "\n")
        guard !search.isEmpty else { return lines }
        return lines.filter { $0.localizedCaseInsensitiveContains(search) }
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
                    EmptyStateView(icon: "doc.text", title: "日志加载失败",
                                   message: LocalizedStringKey(errorMessage))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(visibleLines.enumerated()), id: \.offset) { _, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(lineColor(line))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(12)
                    }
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
                ToolbarItem(placement: .confirmationAction) {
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
            .task { await load() }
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
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
