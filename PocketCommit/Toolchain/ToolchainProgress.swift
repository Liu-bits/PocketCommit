//
//  ToolchainProgress.swift
//  PocketCommit
//
//  从 MiniXcode main（commit 95b1ad6）的 ProjectModels.swift 搬入的提取辅助类型，
//  只保留跨线程取消标记与进度节流两个纯逻辑类（无 SwiftUI 依赖）。
//  来源：https://github.com/Liu-bits/MiniXcode （AGPL-3.0，与本项目许可一致）
//

import Foundation

/// 跨线程取消标记（提取在后台线程跑，取消按钮在主线程）。
final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

/// 提取进度节流：扫描/写出会回调成千上万次，不能每次都刷主线程。
/// 阶段切换必报；同一阶段内进度推进 ≥0.5% 或距上次 ≥0.25 秒才放行，
/// 避免主线程被频繁刷新卡住。
final class ExtractionProgressReporter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastPhase: ArchiveExtractionPhase?
    private var lastFraction = -1.0
    private var lastScannedEntryCount = -1
    private var lastReportTime: TimeInterval = 0

    func shouldReport(_ progress: ArchiveExtractionProgress) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date().timeIntervalSinceReferenceDate
        if lastPhase != progress.phase {
            lastPhase = progress.phase
            lastFraction = progress.fraction
            lastScannedEntryCount = progress.scannedEntryCount
            lastReportTime = now
            return true
        }
        guard progress.fraction >= lastFraction else {
            // 同一阶段进度不应回退；万一发生也放行，避免界面停在旧值。
            lastFraction = progress.fraction
            lastReportTime = now
            return true
        }
        let finished = progress.fraction >= 1 && lastFraction < 1
        let changed = progress.fraction > lastFraction
            || progress.scannedEntryCount != lastScannedEntryCount
        guard changed else { return false }
        if finished
            || progress.fraction - lastFraction >= 0.005
            || now - lastReportTime >= 0.25 {
            lastFraction = progress.fraction
            lastScannedEntryCount = progress.scannedEntryCount
            lastReportTime = now
            return true
        }
        return false
    }
}
