import SwiftUI
import UniformTypeIdentifiers

/// 本地CI 页：导入 Xcode 安装包（.aea/.xip）真解析并只提取 iPhoneOS.sdk，
/// 仿照 Actions 展示运行列表、状态、阶段日志与产物区。
///
/// 诚实边界：本阶段构建链（编译器/链接器/签名）尚未接入，本页只准备工具链，
/// 不能在本机编译或导出 IPA；界面不会出现假的「本地出包成功」。
/// 不提取工具链不影响 PocketCommit 正常使用（浏览仓库、编辑提交、Actions 照常）。
struct LocalCIView: View {
    let repo: Repository
    let branch: String

    @EnvironmentObject var store: LocalCIStore
    @State private var showImporter = false
    @State private var importError: String?
    @State private var selectedRunID: UUID?
    @State private var showClearToolchain = false
    @State private var showClearRuns = false

    private static let logTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                banners
                toolchainCard
                runsCard
                if let run = selectedRun {
                    runStepsCard(run)
                    runLogsCard(run)
                    runArtifactsCard(run)
                }
            }
            .padding(16)
        }
        .appBackground()
        .navigationTitle("本地CI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 清空类操作收进「…」菜单，页面只留导入/取消/重试这些主操作
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        showClearToolchain = true
                    } label: {
                        Label("清空工具链", systemImage: "trash")
                    }
                    .disabled(!store.hasToolchainRecords || store.archiveState.isBusy)
                    Button(role: .destructive) {
                        showClearRuns = true
                    } label: {
                        Label("清空运行记录", systemImage: "list.bullet.rectangle")
                    }
                    .disabled(store.runs.isEmpty || store.archiveState.isBusy)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 36, height: 36)
                        .glassEffect(.regular, in: Circle())
                        .contentShape(Circle())
                }
                .iconButtonAccessibility("更多操作")
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .alert("导入失败", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("好", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        .confirmationDialog(
            "清空已提取的工具链？",
            isPresented: $showClearToolchain,
            titleVisibility: .visible
        ) {
            Button("清空工具链文件", role: .destructive) {
                store.clearToolchain()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("会删除本机已提取的 iPhoneOS.sdk 与提取记录；本地运行历史保留。之后需重新导入安装包提取。")
        }
        .confirmationDialog(
            "清空本地运行记录？",
            isPresented: $showClearRuns,
            titleVisibility: .visible
        ) {
            Button("清空运行记录", role: .destructive) {
                store.clearRuns()
                selectedRunID = nil
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("只删除运行列表、阶段日志与产物记录，不会删除已提取的工具链文件。")
        }
        .onChange(of: store.runs.map(\.id)) { _, ids in
            if let selectedRunID, !ids.contains(selectedRunID) {
                self.selectedRunID = ids.first
            }
        }
    }

    // MARK: - 提示条

    @ViewBuilder
    private var banners: some View {
        if let notice = store.notice {
            banner(notice, icon: "checkmark.circle.fill", color: Theme.green)
        }
        if let error = store.lastError {
            banner(error, icon: "exclamationmark.triangle.fill", color: Theme.red)
        }
    }

    private func banner(_ text: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .decorativeAccessibility()
            Text(verbatim: text)
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(color.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(color.opacity(0.35), lineWidth: 0.7)
        }
    }

    // MARK: - 工具链状态卡

    private var toolchainCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: toolchainIcon)
                    .font(.title3)
                    .foregroundStyle(toolchainColor)
                    .frame(width: 42, height: 42)
                    .glassEffect(
                        .regular.tint(toolchainColor.opacity(0.22)),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                    .decorativeAccessibility()
                VStack(alignment: .leading, spacing: 3) {
                    Text(toolchainTitle)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(verbatim: toolchainSubtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            switch store.archiveState {
            case .inspecting(let fileName):
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(String(format: NSLocalizedString("正在解析 %@…", comment: ""), fileName))
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            case .extracting(let progress):
                extractionProgress(progress)
            case .idle, .inspected, .failed:
                idleActions
            }

            honestyNote
        }
        .padding(16)
        .cardStyle()
    }

    private var toolchainIcon: String {
        if store.archiveState.isBusy { return "shippingbox.fill" }
        return store.toolchainReady ? "checkmark.seal.fill" : "shippingbox"
    }

    private var toolchainColor: Color {
        if store.archiveState.isBusy { return Color.blue }
        return store.toolchainReady ? Theme.green : Theme.orange
    }

    private var toolchainTitle: LocalizedStringKey {
        switch store.archiveState {
        case .inspecting: return "正在解析安装包"
        case .extracting: return "正在提取 iPhoneOS.sdk"
        case .idle, .inspected, .failed:
            return store.toolchainReady ? "工具链已就绪" : "工具链尚未就绪"
        }
    }

    private var toolchainSubtitle: String {
        switch store.archiveState {
        case .inspecting:
            return NSLocalizedString("只读文件头与目录，不解压整包。", comment: "")
        case .extracting:
            return NSLocalizedString("只提取 iPhoneOS.sdk，其余内容只计数不落盘。", comment: "")
        case .idle, .inspected, .failed:
            if store.toolchainReady {
                let slot = store.sdkSlot
                return LocalCILogic.sdkVersionText(
                    version: slot?.version, build: slot?.build
                )
            }
            return NSLocalizedString("导入 Xcode 的 .aea 或 .xip 安装包，在本机解析并只提取 iPhoneOS.sdk。", comment: "")
        }
    }

    @ViewBuilder
    private var idleActions: some View {
        if store.toolchainReady {
            if let slot = store.sdkSlot {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: LocalCILogic.sdkVersionText(
                        version: slot.version, build: slot.build
                    ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(verbatim: readyDetailText(slot))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button {
                showImporter = true
            } label: {
                Label("更换安装包并重新提取", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .tint(.blue)
            .controlSize(.large)
        } else if let info = store.archiveInfo {
            VStack(alignment: .leading, spacing: 4) {
                Label(info.fileName, systemImage: "archivebox.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: LocalCILogic.archiveSummary(info))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 10) {
                Button {
                    store.extractArchive()
                } label: {
                    Label("重新提取", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glassProminent)
                .tint(.blue)
                .controlSize(.large)
                Button {
                    showImporter = true
                } label: {
                    Label("更换安装包", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        } else {
            Text("导入 Apple 官方 Xcode 安装包（.aea 或 .xip），在本机解析并只提取 iPhoneOS.sdk。其余内容只计数、不落盘。")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showImporter = true
            } label: {
                Label("导入 .aea / .xip", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .tint(.blue)
            .controlSize(.large)
        }
    }

    private func readyDetailText(_ slot: ArchiveSlot) -> String {
        var parts: [String] = []
        if slot.fileCount > 0 || slot.byteCount > 0 {
            parts.append(String(
                format: NSLocalizedString("%lld 个文件 · %@", comment: ""),
                Int64(slot.fileCount),
                LocalCILogic.formatBytes(slot.byteCount)
            ))
        }
        if let source = slot.sourceArchiveName, !source.isEmpty {
            parts.append(String(format: NSLocalizedString("来源：%@", comment: ""), source))
        }
        if let date = slot.installedAt {
            parts.append(String(
                format: NSLocalizedString("提取于 %@", comment: ""),
                date.formatted(date: .abbreviated, time: .shortened)
            ))
        }
        return parts.isEmpty
            ? NSLocalizedString("SDK 文件已在本机核对存在", comment: "")
            : parts.joined(separator: " · ")
    }

    private func extractionPhaseText(_ phase: ArchiveExtractionPhase) -> String {
        switch phase {
        case .scanning: return NSLocalizedString("扫描内层条目", comment: "")
        case .extracting: return NSLocalizedString("写出 SDK 文件", comment: "")
        case .verifying: return NSLocalizedString("核对提取结果", comment: "")
        }
    }

    private func extractionProgress(_ progress: ArchiveExtractionProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: String(
                    format: NSLocalizedString("%@… %lld%%", comment: ""),
                    extractionPhaseText(progress.phase),
                    Int64((progress.fraction * 100).rounded())
                ))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Button(role: .destructive) {
                    store.cancelExtraction()
                } label: {
                    Label("取消提取", systemImage: "stop.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            ProgressView(value: progress.fraction)
                .tint(Theme.accent)
                .accessibilityLabel("提取进度")
                .accessibilityValue(AccessibilityText.percent(progress.fraction))
            Text(verbatim: String(
                format: NSLocalizedString("阶段：%@", comment: ""),
                extractionPhaseText(progress.phase)
            ))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            Text(verbatim: String(
                format: NSLocalizedString("已扫描 %lld 条 · 已处理 %@ / %@", comment: ""),
                Int64(progress.scannedEntryCount),
                LocalCILogic.formatBytes(progress.processedByteCount),
                LocalCILogic.formatBytes(progress.totalByteCount)
            ))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            if progress.phase != .scanning || progress.extractedFileCount > 0 {
                Text(verbatim: String(
                    format: NSLocalizedString("已写出 %lld 个文件 · %@ / %@", comment: ""),
                    Int64(progress.extractedFileCount),
                    LocalCILogic.formatBytes(progress.extractedByteCount),
                    LocalCILogic.formatBytes(progress.totalMatchedByteCount)
                ))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
            Text(verbatim: progress.currentPath)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .truncationMode(.middle)
            Text("提取过程只写出 iPhoneOS.sdk；取消会清理临时文件并保留原有工具链。")
                .font(.caption2)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var honestyNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(Theme.orange)
                .decorativeAccessibility()
            Text("构建链尚未接入：当前本地CI只能解析安装包并提取 iPhoneOS.sdk，不能在本机编译或导出 IPA。不提取工具链也不影响 PocketCommit 正常使用：浏览仓库、编辑提交、使用 GitHub Actions 都照常。")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.orange.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    // MARK: - 运行列表

    private var selectedRun: LocalCIRun? {
        if let selectedRunID,
           let run = store.runs.first(where: { $0.id == selectedRunID }) {
            return run
        }
        return store.runs.first
    }

    private var runsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("本地运行")
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if !store.runs.isEmpty {
                    Text(verbatim: "\(store.runs.count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Theme.surface, in: Capsule())
                }
            }
            if store.runs.isEmpty {
                Text("还没有本地运行记录。导入安装包后，解析与提取过程会记录在这里。")
                    .foregroundStyle(Theme.textSecondary)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(store.runs.enumerated()), id: \.element.id) { index, run in
                    if index > 0 { Divider() }
                    runRow(run)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func runRow(_ run: LocalCIRun) -> some View {
        let isSelected = selectedRun?.id == run.id
        return Button {
            selectedRunID = run.id
        } label: {
            HStack(spacing: 12) {
                runStatusIcon(run)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: LocalCILogic.runTitle(for: run))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: runMetaText(run))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(verbatim: LocalCILogic.statusText(for: run.status))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(runStatusColor(run.status))
                    if run.status != .running {
                        Text(verbatim: LocalCILogic.durationText(run.duration))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.caption)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary.opacity(0.5))
                    .decorativeAccessibility()
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func runMetaText(_ run: LocalCIRun) -> String {
        var parts: [String] = []
        if let repoName = run.repoFullName, !repoName.isEmpty {
            parts.append(run.branch.map { "\(repoName)@\($0)" } ?? repoName)
        }
        parts.append(run.createdAt.formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }

    private func runStatusKey(_ status: LocalCIRunStatus) -> LocalizedStringKey {
        switch status {
        case .running: return "运行中"
        case .success: return "成功"
        case .failure: return "失败"
        case .cancelled: return "已取消"
        }
    }

    private func runStatusColor(_ status: LocalCIRunStatus) -> Color {
        switch status {
        case .running: return Color.blue
        case .success: return Theme.green
        case .failure: return Theme.red
        case .cancelled: return Theme.textSecondary
        }
    }

    @ViewBuilder
    private func runStatusIcon(_ run: LocalCIRun) -> some View {
        let color = runStatusColor(run.status)
        ZStack {
            Circle()
                .strokeBorder(color.opacity(0.55), lineWidth: 1.6)
                .frame(width: 30, height: 30)
            if run.status == .running {
                ProgressView().controlSize(.mini).tint(.blue)
            } else {
                Image(systemName: run.status == .success
                      ? "checkmark" : (run.status == .cancelled ? "minus" : "xmark"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(color)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - 阶段

    private func runStepsCard(_ run: LocalCIRun) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("阶段")
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                StatusBadge(text: runStatusKey(run.status), color: runStatusColor(run.status))
            }
            ForEach(Array(run.steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 { Divider() }
                stepRow(step, isActiveRun: run.id == store.activeRun?.id)
            }
            if let error = run.errorMessage, !error.isEmpty {
                Text(verbatim: error)
                    .font(.caption)
                    .foregroundStyle(Theme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .cardStyle()
    }

    @ViewBuilder
    private func stepRow(_ step: LocalCIRunStep, isActiveRun: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            stepIcon(step, isActiveRun: isActiveRun)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(verbatim: LocalCILogic.stepTitle(for: step.kind))
                        .font(.subheadline.weight(step.status == .running ? .semibold : .regular))
                        .foregroundStyle(step.status == .failure ? Theme.red : Theme.textPrimary)
                    Spacer(minLength: 8)
                    Text(verbatim: LocalCILogic.stepStatusText(for: step.status))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(stepStatusColor(step.status))
                }
                if let detail = step.detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if step.status == .running, isActiveRun,
                   case .extracting(let progress) = store.archiveState {
                    ProgressView(value: progress.fraction)
                        .tint(.blue)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func stepIcon(_ step: LocalCIRunStep, isActiveRun: Bool) -> some View {
        if step.status == .running && isActiveRun {
            ProgressView().controlSize(.mini)
        } else if step.status == .pending || step.status == .running {
            Image(systemName: "clock")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        } else {
            ZStack {
                Circle()
                    .strokeBorder(stepStatusColor(step.status).opacity(0.6), lineWidth: 1.4)
                    .frame(width: 19, height: 19)
                Image(systemName: stepStatusIconName(step.status))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(stepStatusColor(step.status))
            }
        }
    }

    private func stepStatusIconName(_ status: LocalCIStepStatus) -> String {
        switch status {
        case .success: return "checkmark"
        case .failure: return "xmark"
        case .cancelled, .skipped: return "minus"
        case .pending, .running: return "clock"
        }
    }

    private func stepStatusColor(_ status: LocalCIStepStatus) -> Color {
        switch status {
        case .success: return Theme.green
        case .failure: return Theme.red
        case .running: return Color.blue
        case .cancelled, .skipped, .pending: return Theme.textSecondary
        }
    }

    // MARK: - 阶段日志

    private func runLogsCard(_ run: LocalCIRun) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("阶段日志")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            if run.logs.isEmpty {
                Text("还没有日志。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(run.logs) { line in
                        logLine(line)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func logLine(_ line: LocalCILogLine) -> some View {
        let color = logColor(line.level)
        return HStack(alignment: .top, spacing: 8) {
            Text(verbatim: Self.logTimeFormatter.string(from: line.timestamp))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
            Text(verbatim: "[\(line.level.rawValue)]")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(color)
            Text(verbatim: line.message)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(color)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func logColor(_ level: LocalCILogLevel) -> Color {
        switch level {
        case .error: return Theme.red
        case .warning: return Theme.orange
        case .success: return Theme.green
        case .info: return Theme.textPrimary
        }
    }

    // MARK: - 产物

    private func runArtifactsCard(_ run: LocalCIRun) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("产物")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            if run.artifacts.isEmpty {
                Text("本次运行没有产物。构建链尚未接入，本地不能产出 IPA。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(run.artifacts) { artifact in
                    artifactRow(artifact)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func artifactRow(_ artifact: LocalCIArtifact) -> some View {
        let present = FileManager.default.fileExists(
            atPath: store.toolchainRoot.appendingPathComponent(artifact.relativePath).path
        )
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "shippingbox.fill")
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(
                    LinearGradient(
                        colors: [Color.blue, Color.blue.opacity(0.65)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .decorativeAccessibility()
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: artifact.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(verbatim: LocalCILogic.sdkVersionText(
                    version: artifact.version, build: artifact.build
                ))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text(verbatim: String(
                    format: NSLocalizedString("%lld 个文件 · %@", comment: ""),
                    Int64(artifact.fileCount),
                    LocalCILogic.formatBytes(artifact.byteCount)
                ))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text("只有头文件、.tbd 与 SDK 元数据，不含编译器、链接器与签名材料；不会生成 IPA。")
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if present {
                    Text("产物保存在本机工具链目录。")
                        .font(.caption2)
                        .foregroundStyle(Theme.green)
                } else {
                    Text("产物文件已不在本机（可能已清空工具链）。")
                        .font(.caption2)
                        .foregroundStyle(Theme.orange)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 文件导入

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled {
                importError = error.localizedDescription
            }
        case .success(let urls):
            guard let url = urls.first else { return }
            store.importArchive(url: url, repoFullName: repo.fullName, branch: branch)
            if let error = store.lastError {
                importError = error
                store.clearMessages()
            }
        }
    }
}
