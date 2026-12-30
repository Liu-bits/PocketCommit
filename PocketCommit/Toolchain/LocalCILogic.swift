//
//  LocalCILogic.swift
//  PocketCommit
//
//  本地CI 的纯逻辑与数据模型：运行记录、阶段、日志、产物，以及状态文案拼装。
//  不做文件读写，便于单元测试；持久化与提取流程在 LocalCIStore。
//

import Foundation

// MARK: - 运行模型

enum LocalCIRunKind: String, Codable, Equatable, Sendable {
    /// 第一阶段只有「准备工具链」：解析安装包并提取 iPhoneOS.sdk。
    /// 构建链尚未接入，这里不提供假的构建运行。
    case prepareToolchain
}

enum LocalCIRunStatus: String, Codable, Equatable, Sendable {
    case running
    case success
    case failure
    case cancelled

    var isRunning: Bool { self == .running }
}

enum LocalCIStepKind: String, Codable, Equatable, CaseIterable, Sendable {
    case inspect
    case scan
    case extract
    case verify
}

enum LocalCIStepStatus: String, Codable, Equatable, Sendable {
    case pending
    case running
    case success
    case failure
    case cancelled
    case skipped
}

struct LocalCIRunStep: Codable, Equatable, Identifiable, Sendable {
    var kind: LocalCIStepKind
    var status: LocalCIStepStatus = .pending
    var detail: String? = nil
    var startedAt: Date? = nil
    var finishedAt: Date? = nil

    var id: String { kind.rawValue }
}

enum LocalCILogLevel: String, Codable, Equatable, Sendable {
    case info
    case success
    case warning
    case error
}

struct LocalCILogLine: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var timestamp: Date
    var level: LocalCILogLevel
    var message: String
}

struct LocalCIArtifact: Codable, Equatable, Identifiable, Hashable, Sendable {
    var id: String
    var kind: String
    var name: String
    var version: String?
    var build: String?
    var fileCount: Int
    var byteCount: UInt64
    /// 相对工具链根目录的路径，例如 "iPhoneOS.sdk"。
    var relativePath: String
}

struct LocalCIRun: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var kind: LocalCIRunKind = .prepareToolchain
    var status: LocalCIRunStatus
    var repoFullName: String?
    var branch: String?
    var archiveName: String
    var sourceFormat: ArchiveSourceFormat = .unknown
    var createdAt: Date
    var updatedAt: Date
    var steps: [LocalCIRunStep]
    var logs: [LocalCILogLine] = []
    var artifacts: [LocalCIArtifact] = []
    var errorMessage: String? = nil
    var extractedFileCount: Int? = nil
    var extractedByteCount: UInt64? = nil
    var skippedCount: Int? = nil
    var skippedByteCount: UInt64? = nil

    var duration: TimeInterval { max(0, updatedAt.timeIntervalSince(createdAt)) }
}

// MARK: - 状态文案与格式化

enum LocalCILogic {
    static let maxStoredRuns = 30

    static func makeSteps() -> [LocalCIRunStep] {
        LocalCIStepKind.allCases.map { LocalCIRunStep(kind: $0) }
    }

    static func runTitle(for run: LocalCIRun) -> String {
        String(format: NSLocalizedString("准备工具链 · %@", comment: ""), run.archiveName)
    }

    static func statusText(for status: LocalCIRunStatus) -> String {
        switch status {
        case .running: return NSLocalizedString("运行中", comment: "")
        case .success: return NSLocalizedString("成功", comment: "")
        case .failure: return NSLocalizedString("失败", comment: "")
        case .cancelled: return NSLocalizedString("已取消", comment: "")
        }
    }

    static func stepTitle(for kind: LocalCIStepKind) -> String {
        switch kind {
        case .inspect: return NSLocalizedString("解析安装包", comment: "")
        case .scan: return NSLocalizedString("扫描内层条目", comment: "")
        case .extract: return NSLocalizedString("写出 SDK 文件", comment: "")
        case .verify: return NSLocalizedString("核对 SDK 与工具链", comment: "")
        }
    }

    static func stepStatusText(for status: LocalCIStepStatus) -> String {
        switch status {
        case .pending: return NSLocalizedString("等待中", comment: "")
        case .running: return NSLocalizedString("进行中", comment: "")
        case .success: return NSLocalizedString("成功", comment: "")
        case .failure: return NSLocalizedString("失败", comment: "")
        case .cancelled: return NSLocalizedString("已取消", comment: "")
        case .skipped: return NSLocalizedString("已跳过", comment: "")
        }
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }

    static func durationText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total >= 3600 {
            return "\(total / 3600)h \((total % 3600) / 60)m"
        }
        if total >= 60 {
            return "\(total / 60)m \(total % 60)s"
        }
        return "\(total)s"
    }

    static func sdkVersionText(version: String?, build: String?) -> String {
        switch (version, build) {
        case let (version?, build?):
            return String(format: NSLocalizedString("SDK %@ (%@)", comment: ""), version, build)
        case let (version?, nil):
            return String(format: NSLocalizedString("SDK %@", comment: ""), version)
        case let (nil, build?):
            return String(format: NSLocalizedString("SDK 构建 %@", comment: ""), build)
        case (nil, nil):
            return NSLocalizedString("SDK 版本未知", comment: "")
        }
    }

    /// 存档解析摘要（用于日志与阶段详情），只陈述解析到的结构，不猜内容。
    static func archiveSummary(_ info: XcodeArchiveInfo) -> String {
        let size = formatBytes(info.fileSize)
        switch info.format {
        case .aea:
            if let root = info.aea?.rootHeader {
                let segments = Int64(info.aea?.segments.count ?? 0)
                return String(
                    format: NSLocalizedString("AEA 安装包 · %@ · %lld 个分段 · 解压后 %@", comment: ""),
                    size, segments, formatBytes(root.rawSize)
                )
            }
            let profile = info.aea?.profile.map {
                String(format: NSLocalizedString("profile %lld", comment: ""), Int64($0.rawValue))
            } ?? NSLocalizedString("未知 profile", comment: "")
            return String(
                format: NSLocalizedString("AEA 安装包 · %@ · %@", comment: ""),
                size, profile
            )
        case .xip:
            let entries = Int64(info.xar?.entries.count ?? 0)
            let chunks = Int64(info.pbzx?.chunks.count ?? 0)
            return String(
                format: NSLocalizedString("XIP 安装包 · %@ · %lld 个条目 · %lld 个分块", comment: ""),
                size, entries, chunks
            )
        case .unknown:
            return NSLocalizedString("未知格式的安装包", comment: "")
        }
    }
}
