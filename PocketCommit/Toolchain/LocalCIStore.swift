//
//  LocalCIStore.swift
//  PocketCommit
//
//  本地CI 状态与工具链管理：导入 .aea/.xip → 真解析 → 只提取 iPhoneOS.sdk →
//  核对并登记槽位。底层完整性逻辑全部走 Toolchain/XcodeArchive（从 MiniXcode
//  main 95b1ad6 搬入），本文件只负责状态机、运行记录、日志、产物与回滚登记。
//
//  诚实边界：本阶段构建链（编译器/链接器/签名）尚未接入，这里只准备工具链，
//  不编译、不链接、不产出 IPA；界面不得把「工具链已就绪」说成「能出 IPA」。
//

import Foundation
import Combine

/// 当前安装包处理状态（解析 / 提取 / 清空）。
enum LocalCIArchiveState: Equatable {
    case idle
    case inspecting(fileName: String)
    /// 已解析出安装包信息，尚未开始或等待重试提取。
    case inspected
    case extracting(progress: ArchiveExtractionProgress)
    case failed(message: String)

    var isBusy: Bool {
        switch self {
        case .inspecting, .extracting: return true
        case .idle, .inspected, .failed: return false
        }
    }
}

struct LocalCIFailure: Error, Sendable {
    let message: String
    let isCancelled: Bool
}

@MainActor
final class LocalCIStore: ObservableObject {
    @Published private(set) var archiveSlots: [ArchiveSlot]
    @Published private(set) var runs: [LocalCIRun]
    @Published private(set) var archiveState: LocalCIArchiveState = .idle
    @Published private(set) var archiveInfo: XcodeArchiveInfo?
    @Published private(set) var extractionPlan: ArchiveExtractionPlan?
    @Published private(set) var lastError: String?
    @Published private(set) var notice: String?

    /// 工具链根目录：提取结果在 <root>/iPhoneOS.sdk/...，清单在 <root>/manifest.json，
    /// 本地CI 运行记录在 <root>/local-ci-runs.json。
    let toolchainRoot: URL

    private let manifestURL: URL
    private let runsURL: URL
    private var archiveURL: URL?
    private var archiveAccessGranted = false
    private var archiveTemporaryURL: URL?
    private var extractionCancellation: CancellationFlag?
    /// 重新提取前的工具链状态：取消或失败时恢复，不丢原来已就绪的工具链。
    private var slotsBeforeExtraction: [ArchiveSlot]?
    private var activeRunID: UUID?
    private var lastPhase: ArchiveExtractionPhase?
    private var importRepoFullName: String?
    private var importBranch: String?

    nonisolated static func defaultToolchainRoot() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("PocketCommit", isDirectory: true)
            .appendingPathComponent("Toolchain", isDirectory: true)
    }

    init(toolchainRoot: URL = LocalCIStore.defaultToolchainRoot()) {
        self.toolchainRoot = toolchainRoot
        self.manifestURL = toolchainRoot.appendingPathComponent("manifest.json")
        self.runsURL = toolchainRoot.appendingPathComponent("local-ci-runs.json")
        self.archiveSlots = Self.restoredSlots(under: toolchainRoot)
        self.runs = Self.loadRuns(from: runsURL)
        normalizeInterruptedRuns()
    }

    // MARK: - 只读投影

    var sdkSlot: ArchiveSlot? {
        ArchiveSlotCatalog.slot(.sdk, in: archiveSlots)
    }

    var sdkRootURL: URL {
        toolchainRoot.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
    }

    /// 工具链文件（iPhoneOS.sdk 及其框架/标准库）是否已在磁盘上核对就绪。
    /// 只表示「SDK 已提取」，不表示编译器/链接器已接入。
    var toolchainReady: Bool {
        let required: [ArchiveSlotKind] = [.sdk, .frameworks, .swiftStandardLibrary]
        return required.allSatisfy {
            ArchiveSlotCatalog.slot($0, in: archiveSlots)?.isReady == true
        }
    }

    /// 是否有可清空的工具链记录（就绪、过时或提取失败留下的槽位都算）。
    var hasToolchainRecords: Bool {
        archiveSlots.contains { $0.state != .empty }
    }

    var activeRun: LocalCIRun? {
        guard let activeRunID else { return nil }
        return runs.first { $0.id == activeRunID }
    }

    // MARK: - 导入与解析

    /// 选文件后调用：后台真解析文件头/TOC/segment 表（不看扩展名猜），
    /// 解析成功后自动开始提取 iPhoneOS.sdk；失败如实记进运行记录并报错。
    func importArchive(url: URL, repoFullName: String? = nil, branch: String? = nil) {
        guard !archiveState.isBusy else {
            lastError = NSLocalizedString("正在处理上一个安装包，请等它完成或先取消。", comment: "")
            return
        }
        let ext = url.pathExtension.lowercased()
        guard ext == "aea" || ext == "xip" else {
            let extText = ext.isEmpty
                ? NSLocalizedString("（无扩展名）", comment: "")
                : ext
            lastError = String(
                format: NSLocalizedString("请选择 Xcode 的 .aea 或 .xip 安装包，当前文件是 .%@。", comment: ""),
                extText
            )
            notice = nil
            return
        }
        lastError = nil
        notice = nil
        releaseArchiveAccess()
        archiveInfo = nil
        extractionPlan = nil
        importRepoFullName = repoFullName
        importBranch = branch
        archiveAccessGranted = url.startAccessingSecurityScopedResource()
        // 文件选择器给的地址偶尔直接读不到（例如沙盒/容器环境），
        // 读不到就复制一份到 App 临时目录再解析，不让用户“选了没反应”。
        var readableURL = url
        if (try? FileHandle(forReadingFrom: url)) == nil {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
                "pc-import-\(UUID().uuidString).\(ext)"
            )
            if (try? FileManager.default.copyItem(at: url, to: temp)) != nil {
                readableURL = temp
                archiveTemporaryURL = temp
                if archiveAccessGranted { url.stopAccessingSecurityScopedResource() }
                archiveAccessGranted = false
            } else {
                let message = String(
                    format: NSLocalizedString("打不开「%@」：文件选择器没有给读取权限，或临时空间不足。", comment: ""),
                    url.lastPathComponent
                )
                archiveState = .failed(message: message)
                lastError = message
                releaseArchiveAccess()
                archiveURL = nil
                return
            }
        }
        archiveURL = readableURL
        archiveState = .inspecting(fileName: url.lastPathComponent)
        let runID = beginRun(
            archiveName: url.lastPathComponent,
            sourceFormat: ArchiveSourceFormat.fromFileExtension(ext),
            repoFullName: repoFullName,
            branch: branch
        )
        appendLog(
            runID: runID,
            level: .info,
            message: String(
                format: NSLocalizedString("开始解析 %@（只读文件头与目录，不解压）…", comment: ""),
                url.lastPathComponent
            )
        )
        Task { @MainActor [weak self] in
            let result = await Self.inspectArchive(at: readableURL)
            self?.finishInspect(result, runID: runID)
        }
    }

    /// 移除当前安装包引用并释放安全作用域；已提取的工具链不受影响。
    func clearArchive() {
        guard !archiveState.isBusy else { return }
        releaseArchiveAccess()
        archiveURL = nil
        archiveInfo = nil
        extractionPlan = nil
        archiveState = .idle
        lastError = nil
    }

    func clearMessages() {
        lastError = nil
        notice = nil
    }

    private func finishInspect(_ result: Result<XcodeArchiveInfo, LocalCIFailure>, runID: UUID) {
        switch result {
        case .success(let info):
            archiveInfo = info
            extractionPlan = XcodeArchive.makeExtractionPlan(info: info)
            archiveState = .inspected
            let summary = LocalCILogic.archiveSummary(info)
            if let index = runs.firstIndex(where: { $0.id == runID }) {
                runs[index].sourceFormat = info.format
            }
            updateStep(runID: runID, kind: .inspect, status: .success, detail: summary)
            appendLog(
                runID: runID,
                level: .success,
                message: String(format: NSLocalizedString("解析完成：%@", comment: ""), summary)
            )
            saveRuns()
            // 与 MiniXcode main 一致：选中安装包解析成功后立即开始提取；
            // 提取可取消，已有工具链在取消/失败时保持不变。
            extractArchive(reusingRunID: runID)
        case .failure(let failure):
            archiveState = .failed(message: failure.message)
            lastError = failure.message
            updateStep(runID: runID, kind: .inspect, status: .failure, detail: failure.message)
            appendLog(
                runID: runID,
                level: .error,
                message: String(
                    format: NSLocalizedString("安装包解析失败：%@", comment: ""),
                    failure.message
                )
            )
            closeOpenSteps(runID: runID, runningStatus: .skipped)
            finishRun(runID: runID, status: .failure, errorMessage: failure.message)
            activeRunID = nil
            saveRuns()
            releaseArchiveAccess()
            archiveURL = nil
        }
    }

    // MARK: - 提取到工具链目录

    /// 开始提取当前已解析的安装包。导入自动触发时复用解析那一条运行记录；
    /// 取消/失败后重试时新建一条运行记录。
    func extractArchive(reusingRunID: UUID? = nil) {
        guard let url = archiveURL, let info = archiveInfo else {
            lastError = NSLocalizedString("先导入并解析一个 .aea / .xip 安装包再提取。", comment: "")
            return
        }
        guard !archiveState.isBusy else { return }
        let flag = CancellationFlag()
        extractionCancellation = flag
        lastError = nil
        notice = nil
        let runID: UUID
        if let reusingRunID, runs.contains(where: { $0.id == reusingRunID }) {
            runID = reusingRunID
            activeRunID = runID
        } else {
            runID = beginRun(
                archiveName: info.fileName,
                sourceFormat: info.format,
                repoFullName: importRepoFullName,
                branch: importBranch
            )
            let summary = LocalCILogic.archiveSummary(info)
            updateStep(runID: runID, kind: .inspect, status: .success, detail: summary)
            appendLog(
                runID: runID,
                level: .success,
                message: String(format: NSLocalizedString("解析完成：%@", comment: ""), summary)
            )
        }
        lastPhase = nil
        slotsBeforeExtraction = archiveSlots
        for kind in [ArchiveSlotKind.sdk, .frameworks, .swiftStandardLibrary] {
            updateSlot(ArchiveSlot(
                kind: kind,
                state: .extracting(progress: 0),
                sourceArchiveName: info.fileName,
                sourceFormat: info.format
            ))
        }
        archiveState = .extracting(progress: ArchiveExtractionProgress(
            phase: .scanning,
            currentPath: NSLocalizedString("准备扫描内层条目…", comment: ""),
            fraction: 0
        ))
        appendLog(
            runID: runID,
            level: .info,
            message: NSLocalizedString("开始提取 iPhoneOS.sdk（其余内容只计数不落盘）…", comment: "")
        )
        saveRuns()
        let root = toolchainRoot
        let reporter = ExtractionProgressReporter()
        Task { @MainActor [weak self] in
            let result = await Self.runExtraction(
                url: url,
                info: info,
                root: root,
                flag: flag,
                reporter: reporter
            ) { progress in
                Task { @MainActor [weak self] in
                    self?.apply(progress: progress, runID: runID)
                }
            }
            self?.finishExtraction(result, info: info, runID: runID)
        }
    }

    func cancelExtraction() {
        guard case .extracting = archiveState else { return }
        extractionCancellation?.cancel()
        notice = NSLocalizedString("正在取消提取…", comment: "")
        if let runID = activeRunID {
            appendLog(
                runID: runID,
                level: .info,
                message: NSLocalizedString("已请求取消，正在停止提取并清理临时文件…", comment: "")
            )
            saveRuns()
        }
    }

    private func apply(progress: ArchiveExtractionProgress, runID: UUID) {
        guard case .extracting = archiveState else { return }
        archiveState = .extracting(progress: progress)
        for kind in [ArchiveSlotKind.sdk, .frameworks, .swiftStandardLibrary] {
            if var slot = ArchiveSlotCatalog.slot(kind, in: archiveSlots) {
                slot.state = .extracting(progress: progress.fraction)
                updateSlot(slot)
            }
        }
        guard lastPhase != progress.phase else { return }
        lastPhase = progress.phase
        switch progress.phase {
        case .scanning:
            updateStep(runID: runID, kind: .scan, status: .running)
            appendLog(
                runID: runID,
                level: .info,
                message: NSLocalizedString("扫描内层条目…", comment: "")
            )
        case .extracting:
            updateStep(
                runID: runID,
                kind: .scan,
                status: .success,
                detail: String(
                    format: NSLocalizedString("已扫描 %lld 条", comment: ""),
                    Int64(progress.scannedEntryCount)
                )
            )
            updateStep(runID: runID, kind: .extract, status: .running)
            appendLog(
                runID: runID,
                level: .info,
                message: NSLocalizedString("开始写出 iPhoneOS.sdk 文件…", comment: "")
            )
        case .verifying:
            updateStep(
                runID: runID,
                kind: .extract,
                status: .success,
                detail: String(
                    format: NSLocalizedString("已写出 %lld 个文件 · %@", comment: ""),
                    Int64(progress.extractedFileCount),
                    LocalCILogic.formatBytes(progress.extractedByteCount)
                )
            )
            updateStep(runID: runID, kind: .verify, status: .running)
            appendLog(
                runID: runID,
                level: .info,
                message: NSLocalizedString("核对提取结果…", comment: "")
            )
        }
        saveRuns()
    }

    private func finishExtraction(
        _ result: Result<ArchiveExtractionReport, LocalCIFailure>,
        info: XcodeArchiveInfo,
        runID: UUID
    ) {
        extractionCancellation = nil
        let previousSlots = slotsBeforeExtraction
        slotsBeforeExtraction = nil
        activeRunID = nil
        lastPhase = nil
        switch result {
        case .success(let report):
            let probed = ArchiveSlotCatalog.probeInstalledPaths(under: toolchainRoot)
            let sdkVersion = XcodeArchive.readSDKVersion(sdkURL: sdkRootURL)
            var sdkVerified = true
            for kind in report.slotsFilled {
                var slot = ArchiveSlot(
                    kind: kind,
                    state: .ready,
                    version: sdkVersion.version,
                    build: sdkVersion.build,
                    sourceArchiveName: info.fileName,
                    sourceFormat: info.format,
                    installedRelativePath: probed[kind],
                    installedAt: Date(),
                    byteCount: kind == .sdk ? report.extractedByteCount : 0,
                    fileCount: kind == .sdk ? report.extractedFileCount : 0,
                    notes: String(format: NSLocalizedString("提取自 %@", comment: ""), info.fileName)
                )
                if probed[kind] == nil || !slot.verifyOnDisk(under: toolchainRoot) {
                    slot.state = .failed(
                        reason: NSLocalizedString("提取完成但关键文件未找到，工具链不算就绪", comment: "")
                    )
                    if kind == .sdk { sdkVerified = false }
                }
                updateSlot(slot)
            }
            saveManifest()
            let versionText = LocalCILogic.sdkVersionText(
                version: sdkVersion.version, build: sdkVersion.build
            )
            if sdkVerified, toolchainReady {
                let artifact = LocalCIArtifact(
                    id: "iphoneos-sdk",
                    kind: "sdk",
                    name: "iPhoneOS.sdk",
                    version: sdkVersion.version,
                    build: sdkVersion.build,
                    fileCount: report.extractedFileCount,
                    byteCount: report.extractedByteCount,
                    relativePath: probed[.sdk] ?? "iPhoneOS.sdk"
                )
                updateStep(runID: runID, kind: .verify, status: .success, detail: versionText)
                appendLog(
                    runID: runID,
                    level: .success,
                    message: String(
                        format: NSLocalizedString("提取完成：%lld 个文件，%@，跳过 %lld 条。", comment: ""),
                        Int64(report.extractedFileCount),
                        LocalCILogic.formatBytes(report.extractedByteCount),
                        Int64(report.skippedCount)
                    )
                )
                for warning in report.warnings {
                    appendLog(runID: runID, level: .warning, message: warning)
                }
                finishRun(
                    runID: runID,
                    status: .success,
                    errorMessage: nil,
                    artifact: artifact,
                    report: report
                )
                archiveState = .inspected
                lastError = nil
                notice = NSLocalizedString("工具链已就绪：iPhoneOS.sdk 提取完成。", comment: "")
            } else {
                let message = NSLocalizedString("提取完成但对关键文件的核对未通过，工具链不算就绪。", comment: "")
                updateStep(runID: runID, kind: .verify, status: .failure, detail: message)
                appendLog(runID: runID, level: .error, message: message)
                finishRun(
                    runID: runID,
                    status: .failure,
                    errorMessage: message,
                    artifact: nil,
                    report: report
                )
                archiveState = .failed(message: message)
                lastError = message
                notice = nil
            }
            saveRuns()
        case .failure(let failure):
            if failure.isCancelled {
                archiveSlots = previousSlots ?? ArchiveSlotCatalog.defaultSlots()
                saveManifest()
                appendLog(
                    runID: runID,
                    level: .info,
                    message: NSLocalizedString("提取已取消：已删除未完成的临时文件，原有工具链保持不变。", comment: "")
                )
                closeOpenSteps(runID: runID, runningStatus: .cancelled)
                finishRun(runID: runID, status: .cancelled, errorMessage: nil, artifact: nil, report: nil)
                archiveState = archiveInfo == nil ? .idle : .inspected
                lastError = nil
                notice = NSLocalizedString("提取已取消，已清理临时文件并保留原有工具链。", comment: "")
                saveRuns()
                return
            }
            let hadReadyToolchain = previousSlots?.contains { slot in
                slot.isReady && slot.kind != .signingTools
            } ?? false
            if let previousSlots, hadReadyToolchain {
                // 新包提取失败时原工具链文件没有被改动，保持原槽位可用。
                archiveSlots = previousSlots
            } else {
                for kind in [ArchiveSlotKind.sdk, .frameworks, .swiftStandardLibrary] {
                    updateSlot(ArchiveSlot(
                        kind: kind,
                        state: .failed(reason: failure.message),
                        sourceArchiveName: info.fileName,
                        sourceFormat: info.format
                    ))
                }
            }
            saveManifest()
            appendLog(
                runID: runID,
                level: .error,
                message: String(
                    format: NSLocalizedString("提取失败：%@", comment: ""),
                    failure.message
                )
            )
            closeOpenSteps(runID: runID, runningStatus: .failure)
            finishRun(runID: runID, status: .failure, errorMessage: failure.message, artifact: nil, report: nil)
            archiveState = .failed(message: failure.message)
            lastError = failure.message
            notice = nil
            saveRuns()
        }
    }

    // MARK: - 清空

    /// 清空已提取的工具链文件与 manifest（运行记录保留）。
    func clearToolchain() {
        guard !archiveState.isBusy else { return }
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: sdkRootURL)
        try? fileManager.removeItem(at: manifestURL)
        if let names = try? fileManager.contentsOfDirectory(atPath: toolchainRoot.path) {
            for name in names where name.hasPrefix(".pc-extract-staging-")
                || name.hasPrefix(".pc-extract-backup-") {
                try? fileManager.removeItem(at: toolchainRoot.appendingPathComponent(name))
            }
        }
        archiveSlots = ArchiveSlotCatalog.defaultSlots()
        releaseArchiveAccess()
        archiveURL = nil
        archiveInfo = nil
        extractionPlan = nil
        archiveState = .idle
        lastError = nil
        saveManifest()
        notice = NSLocalizedString("已清空已提取的工具链文件。", comment: "")
    }

    /// 清空本地CI 运行记录（不影响已提取的工具链）。
    func clearRuns() {
        guard !archiveState.isBusy else { return }
        runs = []
        activeRunID = nil
        lastError = nil
        notice = NSLocalizedString("已清空本地运行记录。", comment: "")
        saveRuns()
    }

    // MARK: - 后台解析 / 提取（非隔离，只碰传入的不可变值）

    private nonisolated static func inspectArchive(
        at url: URL
    ) async -> Result<XcodeArchiveInfo, LocalCIFailure> {
        await Task.detached(priority: .userInitiated) {
            do {
                return Result.success(try XcodeArchive.inspect(url: url))
            } catch {
                return Result.failure(LocalCIFailure(
                    message: error.localizedDescription,
                    isCancelled: false
                ))
            }
        }.value
    }

    private nonisolated static func runExtraction(
        url: URL,
        info: XcodeArchiveInfo,
        root: URL,
        flag: CancellationFlag,
        reporter: ExtractionProgressReporter,
        onProgress: @escaping @Sendable (ArchiveExtractionProgress) -> Void
    ) async -> Result<ArchiveExtractionReport, LocalCIFailure> {
        await Task.detached(priority: .userInitiated) {
            do {
                let report = try XcodeArchive.extract(
                    url: url,
                    info: info,
                    to: root,
                    isCancelled: { flag.isCancelled },
                    progress: { progress in
                        guard reporter.shouldReport(progress) else { return }
                        onProgress(progress)
                    }
                )
                return Result.success(report)
            } catch {
                return Result.failure(LocalCIFailure(
                    message: error.localizedDescription,
                    isCancelled: (error as? XcodeArchiveError) == .cancelled
                ))
            }
        }.value
    }

    // MARK: - 运行记录维护

    private func beginRun(
        archiveName: String,
        sourceFormat: ArchiveSourceFormat,
        repoFullName: String?,
        branch: String?
    ) -> UUID {
        let now = Date()
        var steps = LocalCILogic.makeSteps()
        if let index = steps.firstIndex(where: { $0.kind == .inspect }) {
            steps[index].status = .running
            steps[index].startedAt = now
        }
        let run = LocalCIRun(
            status: .running,
            repoFullName: repoFullName,
            branch: branch,
            archiveName: archiveName,
            sourceFormat: sourceFormat,
            createdAt: now,
            updatedAt: now,
            steps: steps
        )
        runs.insert(run, at: 0)
        if runs.count > LocalCILogic.maxStoredRuns {
            runs.removeLast(runs.count - LocalCILogic.maxStoredRuns)
        }
        activeRunID = run.id
        saveRuns()
        return run.id
    }

    private func appendLog(runID: UUID, level: LocalCILogLevel, message: String) {
        guard let index = runs.firstIndex(where: { $0.id == runID }) else { return }
        runs[index].logs.append(LocalCILogLine(timestamp: Date(), level: level, message: message))
        runs[index].updatedAt = Date()
    }

    private func updateStep(
        runID: UUID,
        kind: LocalCIStepKind,
        status: LocalCIStepStatus,
        detail: String? = nil
    ) {
        guard let runIndex = runs.firstIndex(where: { $0.id == runID }),
              let stepIndex = runs[runIndex].steps.firstIndex(where: { $0.kind == kind }) else {
            return
        }
        let now = Date()
        if status == .running, runs[runIndex].steps[stepIndex].startedAt == nil {
            runs[runIndex].steps[stepIndex].startedAt = now
        }
        runs[runIndex].steps[stepIndex].status = status
        if let detail {
            runs[runIndex].steps[stepIndex].detail = detail
        }
        switch status {
        case .success, .failure, .cancelled, .skipped:
            runs[runIndex].steps[stepIndex].finishedAt = now
        case .pending, .running:
            break
        }
        runs[runIndex].updatedAt = now
    }

    /// 把仍在进行/等待的步骤收尾：运行中的改成给定状态，等待中的记跳过。
    private func closeOpenSteps(runID: UUID, runningStatus: LocalCIStepStatus) {
        guard let runIndex = runs.firstIndex(where: { $0.id == runID }) else { return }
        let now = Date()
        for index in runs[runIndex].steps.indices {
            switch runs[runIndex].steps[index].status {
            case .running:
                runs[runIndex].steps[index].status = runningStatus
                runs[runIndex].steps[index].finishedAt = now
            case .pending:
                runs[runIndex].steps[index].status = .skipped
                runs[runIndex].steps[index].finishedAt = now
            default:
                break
            }
        }
        runs[runIndex].updatedAt = now
    }

    private func finishRun(
        runID: UUID,
        status: LocalCIRunStatus,
        errorMessage: String?,
        artifact: LocalCIArtifact?,
        report: ArchiveExtractionReport?
    ) {
        guard let index = runs.firstIndex(where: { $0.id == runID }) else { return }
        let now = Date()
        runs[index].status = status
        runs[index].errorMessage = errorMessage
        runs[index].updatedAt = now
        runs[index].logs.append(LocalCILogLine(
            timestamp: now,
            level: status == .success ? .success : (status == .cancelled ? .info : .error),
            message: String(
                format: NSLocalizedString("运行结束：%@", comment: ""),
                LocalCILogic.statusText(for: status)
            )
        ))
        if let artifact {
            runs[index].artifacts = [artifact]
        }
        if let report {
            runs[index].extractedFileCount = report.extractedFileCount
            runs[index].extractedByteCount = report.extractedByteCount
            runs[index].skippedCount = report.skippedCount
            runs[index].skippedByteCount = report.skippedByteCount
        }
    }

    /// 上次运行在应用退出时还没结束：恢复时如实标记为失败，不冒充成功。
    private func normalizeInterruptedRuns() {
        var changed = false
        let message = NSLocalizedString("上次运行未完成（应用已退出）", comment: "")
        for index in runs.indices where runs[index].status == .running {
            let now = Date()
            runs[index].status = .failure
            runs[index].errorMessage = message
            runs[index].updatedAt = now
            for stepIndex in runs[index].steps.indices {
                switch runs[index].steps[stepIndex].status {
                case .running:
                    runs[index].steps[stepIndex].status = .cancelled
                    runs[index].steps[stepIndex].finishedAt = now
                case .pending:
                    runs[index].steps[stepIndex].status = .skipped
                    runs[index].steps[stepIndex].finishedAt = now
                default:
                    break
                }
            }
            runs[index].logs.append(LocalCILogLine(timestamp: now, level: .error, message: message))
            changed = true
        }
        if changed { saveRuns() }
    }

    // MARK: - 槽位 / 清单 / 持久化

    private static func restoredSlots(under root: URL) -> [ArchiveSlot] {
        var slots = ArchiveSlotCatalog.defaultSlots()
        if let manifest = try? ArchiveSlotManifest.read(
            from: root.appendingPathComponent("manifest.json")
        ) {
            slots = ArchiveSlotKind.allCases.map { kind in
                manifest.slots.first { $0.kind == kind } ?? .empty(kind)
            }
        } else {
            // manifest 丢了但提取文件还在：探测候选路径恢复登记。
            let probed = ArchiveSlotCatalog.probeInstalledPaths(under: root)
            for (kind, path) in probed where kind != .signingTools {
                let candidate = ArchiveSlot(
                    kind: kind,
                    state: .ready,
                    installedRelativePath: path,
                    notes: NSLocalizedString("由磁盘探测恢复（manifest 缺失）", comment: "")
                )
                if candidate.verifyOnDisk(under: root) {
                    slots = ArchiveSlotCatalog.applying(candidate, to: slots)
                }
            }
        }
        // manifest 说 ready 但文件不在 → 降级，不继续冒充就绪。
        return slots.map { slot in
            guard slot.isReady, slot.kind != .signingTools,
                  !slot.verifyOnDisk(under: root) else { return slot }
            var downgraded = slot
            downgraded.state = .stale(
                reason: NSLocalizedString("已提取的文件不在本机，请重新提取", comment: "")
            )
            return downgraded
        }
    }

    private func updateSlot(_ slot: ArchiveSlot) {
        archiveSlots = ArchiveSlotCatalog.applying(slot, to: archiveSlots)
    }

    private func saveManifest() {
        let sdk = sdkSlot
        let manifest = ArchiveSlotManifest(
            xcodeVersion: sdk?.version,
            xcodeBuild: sdk?.build,
            slots: archiveSlots
        )
        do {
            try manifest.write(to: manifestURL)
        } catch {
            lastError = String(
                format: NSLocalizedString("工具链记录保存失败：%@", comment: ""),
                error.localizedDescription
            )
        }
    }

    private static func loadRuns(from url: URL) -> [LocalCIRun] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let decoded = try? decoder.decode([LocalCIRun].self, from: data) else {
            return []
        }
        return Array(decoded.prefix(LocalCILogic.maxStoredRuns))
    }

    private func saveRuns() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        do {
            try FileManager.default.createDirectory(
                at: toolchainRoot, withIntermediateDirectories: true
            )
            let data = try encoder.encode(runs)
            try data.write(to: runsURL, options: [.atomic])
        } catch {
            // 运行记录保存失败不打断提取；下一次动作仍会重试写盘。
        }
    }

    private func releaseArchiveAccess() {
        if archiveAccessGranted, let archiveURL {
            archiveURL.stopAccessingSecurityScopedResource()
        }
        archiveAccessGranted = false
        if let temporary = archiveTemporaryURL {
            try? FileManager.default.removeItem(at: temporary)
            archiveTemporaryURL = nil
        }
    }
}
