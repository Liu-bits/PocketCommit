//
//  ArchiveSlot.swift
//  PocketCommit
//
//  从 MiniXcode main（commit 95b1ad6）搬入的工具链槽位模型，按 PocketCommit 适配。
//  来源：https://github.com/Liu-bits/MiniXcode （AGPL-3.0，与本项目许可一致）
//
//  槽位制核心模型：App 本身不携带任何 Apple 材料，用户自备官方
//  Xcode .aea / .xip，App 解析后只提取需要的部分填入槽位。
//
//  本文件只依赖 Foundation，可独立编译（iOS 16+）。
//  UI 层直接使用这里的 ArchiveSlotKind / ArchiveSlotState / ArchiveSlot，
//  不再有第二套平行槽位模型。
//

import Foundation

// MARK: - 来源格式

/// 用户上传的 Xcode 安装包格式。
public enum ArchiveSourceFormat: String, Codable, Equatable, Sendable, CaseIterable {
    /// Apple Encrypted Archive。Xcode 27.3 起的主线格式，
    /// 官方包是 profile 0（签名、未加密），内层是 Apple Archive (AA01)。
    case aea
    /// 旧格式：xar 容器 -> Content (pbzx) -> cpio。Xcode 27.3 是最后一个 .xip 版本。
    case xip
    case unknown

    public var displayName: String {
        switch self {
        case .aea: return "Xcode .aea"
        case .xip: return "Xcode .xip"
        case .unknown: return "未知格式"
        }
    }

    /// 仅按扩展名判断；真正的格式确认以文件头 magic 为准
    /// （见 XcodeArchive.inspect，它不信任扩展名）。
    public static func fromFileExtension(_ pathExtension: String) -> ArchiveSourceFormat {
        switch pathExtension.lowercased() {
        case "aea": return .aea
        case "xip": return .xip
        default: return .unknown
        }
    }

    public static func from(url: URL) -> ArchiveSourceFormat {
        fromFileExtension(url.pathExtension)
    }
}

// MARK: - 槽位种类

/// 工具链槽位（UI 与核心共用这一套）。sdk / frameworks /
/// swiftStandardLibrary 由同一次 iPhoneOS.sdk 提取填充，
/// signingTools 由签名材料登记填充。
public enum ArchiveSlotKind: String, Codable, Equatable, Hashable, Sendable, CaseIterable, Identifiable {
    /// iPhoneOS.sdk：头文件、.tbd、SDKSettings.json 等。
    case sdk
    /// Swift 标准库与运行时（libswiftCore 等 .dylib / .swiftmodule）。
    case swiftStandardLibrary
    /// 系统框架（UIKit / SwiftUI / Foundation 等 .framework 与 .tbd）。
    /// 物理上位于 iPhoneOS.sdk/System/Library/Frameworks，是 sdk 的子槽。
    case frameworks
    /// 签名相关材料槽：证书、描述文件、entitlements 模板等。
    ///
    /// 诚实说明：Xcode 包里的 codesign / ld64 等是 macOS 可执行文件，
    /// 在 iOS 上无法直接运行；本槽位只登记签名材料与工具接口状态，
    /// 真正的签名动作必须由 App 内部库实现（见 CompilerBridge），
    /// 不能假装把 Mac 二进制搬进来就能用。
    case signingTools

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sdk: return "iPhoneOS SDK"
        case .swiftStandardLibrary: return "Swift 标准库"
        case .frameworks: return "系统框架"
        case .signingTools: return "签名工具"
        }
    }

    public var detail: String {
        switch self {
        case .sdk:
            return "从用户上传的 Xcode .aea/.xip 中提取 iPhoneOS.sdk"
        case .swiftStandardLibrary:
            return "Swift 运行时与标准库模块，链接进 App 或随包分发"
        case .frameworks:
            return "iPhoneOS.sdk 内的系统框架接口（.tbd / .swiftinterface）"
        case .signingTools:
            return "证书与描述文件等签名材料；Mac 版 codesign 不能在 iOS 运行"
        }
    }

    /// 没有这个槽位就不能本地编译。
    public var isRequiredForCompile: Bool {
        switch self {
        case .sdk, .swiftStandardLibrary, .frameworks: return true
        case .signingTools: return false
        }
    }

    /// 没有这个槽位就不能签名打包出可安装 IPA。
    public var isRequiredForSigning: Bool {
        self == .signingTools
    }

    /// 在提取出的 Xcode 树（或槽位根目录）下，这个槽位可能出现的位置，
    /// 按优先级排列。解析时逐个探测，第一个存在的即为命中；
    /// 不写死单一路径，是为了兼容不同 Xcode 版本的目录布局。
    public var relativePathCandidates: [String] {
        switch self {
        case .sdk:
            return [
                "Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk",
                "SDKs/iPhoneOS.sdk",
                "iPhoneOS.sdk",
            ]
        case .swiftStandardLibrary:
            return [
                "Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/iphoneos",
                "usr/lib/swift/iphoneos",
                "iPhoneOS.sdk/usr/lib/swift",
                "Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/usr/lib/swift",
            ]
        case .frameworks:
            return [
                "iPhoneOS.sdk/System/Library/Frameworks",
                "Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/System/Library/Frameworks",
                "System/Library/Frameworks",
            ]
        case .signingTools:
            return [
                "Signing",
                "usr/bin",
                "Toolchains/XcodeDefault.xctoolchain/usr/bin",
            ]
        }
    }

    /// 槽位就绪的标志性文件（相对槽位根目录）。探测时至少命中一个才算真就绪，
    /// 避免目录存在但内容为空时误报 ready。
    public var markerRelativePaths: [String] {
        switch self {
        case .sdk:
            return ["SDKSettings.json", "SDKSettings.plist", "usr/include/stdio.h"]
        case .swiftStandardLibrary:
            return ["libswiftCore.dylib", "libswiftCore.tbd", "Swift.swiftmodule", "arm64/Swift.swiftmodule"]
        case .frameworks:
            return ["UIKit.framework", "Foundation.framework", "SwiftUI.framework"]
        case .signingTools:
            return ["embedded.mobileprovision", "certificate.cer", "entitlements.plist"]
        }
    }
}

// MARK: - 槽位状态

public enum ArchiveSlotState: Codable, Equatable, Sendable {
    /// 还没有填，用户需要上传 .aea/.xip。
    case empty
    /// 正在复制/导入用户选中的安装包。progress 为 0...1。
    case importing(progress: Double)
    /// 正在从安装包提取到槽位。progress 为 0...1。
    case extracting(progress: Double)
    /// 提取完成，正在核对版本与完整性。
    case verifying
    /// 可用。
    case ready
    /// 有内容，但版本与当前 Xcode 包不一致或已过期，建议重新提取。
    case stale(reason: String)
    /// 提取或校验失败，reason 必须是可以直接展示给用户看的原因。
    case failed(reason: String)

    public var isReady: Bool { self == .ready }

    public var isBusy: Bool {
        switch self {
        case .importing, .extracting, .verifying: return true
        case .empty, .ready, .stale, .failed: return false
        }
    }

    /// 0...1；非进度状态返回 nil。
    public var progress: Double? {
        switch self {
        case .importing(let value), .extracting(let value):
            return min(max(value, 0), 1)
        case .empty, .verifying, .ready, .stale, .failed:
            return nil
        }
    }

    public var displayText: String {
        switch self {
        case .empty: return "未填充"
        case .importing(let value): return "导入中 \(Int(min(max(value, 0), 1) * 100))%"
        case .extracting(let value): return "提取中 \(Int(min(max(value, 0), 1) * 100))%"
        case .verifying: return "校验中"
        case .ready: return "已就绪"
        case .stale(let reason): return "需更新：\(reason)"
        case .failed(let reason): return "失败：\(reason)"
        }
    }
}

// MARK: - 槽位

/// 一个槽位的完整登记信息。可 Codable 持久化为 manifest JSON，
/// App 重启后凭它恢复槽位状态，不需要重新扫描整个安装包。
public struct ArchiveSlot: Identifiable, Codable, Equatable, Sendable {
    public var kind: ArchiveSlotKind
    public var state: ArchiveSlotState
    /// 槽位内容版本，例如 SDK 的 "27.3"。来自 SDKSettings.json 等真文件，
    /// 不从安装包文件名猜。
    public var version: String?
    /// Xcode build 号，例如 "27C47"。拿不到就为 nil，不编造。
    public var build: String?
    /// 来源安装包文件名（只存文件名，不存用户完整路径）。
    public var sourceArchiveName: String?
    public var sourceFormat: ArchiveSourceFormat
    /// 槽位内容在槽位根目录下的相对路径，例如 "iPhoneOS.sdk"。
    /// 必须是相对路径且不含 ".."，见 isSafeRelativePath。
    public var installedRelativePath: String?
    public var installedAt: Date?
    /// 提取出的总字节数与文件数，用于展示与完整性粗查。
    public var byteCount: UInt64
    public var fileCount: Int
    /// 槽位清单（相对路径+大小列表）的 SHA-256 十六进制摘要，可选。
    public var manifestSHA256Hex: String?
    /// 备注，例如签名校验是否已完成。未校验必须明说，不能默认当已校验。
    public var notes: String?

    public var id: ArchiveSlotKind { kind }

    public init(
        kind: ArchiveSlotKind,
        state: ArchiveSlotState = .empty,
        version: String? = nil,
        build: String? = nil,
        sourceArchiveName: String? = nil,
        sourceFormat: ArchiveSourceFormat = .unknown,
        installedRelativePath: String? = nil,
        installedAt: Date? = nil,
        byteCount: UInt64 = 0,
        fileCount: Int = 0,
        manifestSHA256Hex: String? = nil,
        notes: String? = nil
    ) {
        self.kind = kind
        self.state = state
        self.version = version
        self.build = build
        self.sourceArchiveName = sourceArchiveName
        self.sourceFormat = sourceFormat
        self.installedRelativePath = installedRelativePath
        self.installedAt = installedAt
        self.byteCount = byteCount
        self.fileCount = fileCount
        self.manifestSHA256Hex = manifestSHA256Hex
        self.notes = notes
    }

    public static func empty(_ kind: ArchiveSlotKind) -> ArchiveSlot {
        ArchiveSlot(kind: kind)
    }

    public var isReady: Bool { state.isReady }

    /// 相对路径是否安全：非空、不以 "/" 开头、不含 ".." 或空组件。
    /// 提取与落盘前必须过这一关，防止归档内路径穿越写出沙盒。
    public static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// 在槽位根目录下解析出槽位内容的实际 URL。路径不安全或未登记时返回 nil。
    public func resolvedURL(under root: URL) -> URL? {
        guard let relative = installedRelativePath,
              ArchiveSlot.isSafeRelativePath(relative) else { return nil }
        return root.appendingPathComponent(relative)
    }

    /// 探测槽位在磁盘上是否真的有标志性文件。
    /// state 说 ready 但文件不在时，调用方应把状态降级为 failed/stale，
    /// 而不是继续相信 manifest。
    public func verifyOnDisk(under root: URL) -> Bool {
        guard let base = resolvedURL(under: root) else { return false }
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: base.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return false }
        return kind.markerRelativePaths.contains { marker in
            fileManager.fileExists(atPath: base.appendingPathComponent(marker).path)
        }
    }

    /// 版本展示文本，例如 "27.3 (27C47)"；缺什么显示什么，都缺显示 "—"。
    public var versionDisplayText: String {
        switch (version, build) {
        case let (version?, build?): return "\(version) (\(build))"
        case let (version?, nil): return version
        case let (nil, build?): return build
        case (nil, nil): return "—"
        }
    }
}

// MARK: - 就绪度汇总

/// 一组槽位对「能不能编译 / 能不能签名」的汇总判断。
public struct ArchiveSlotReadiness: Equatable, Sendable {
    public var readyKinds: [ArchiveSlotKind]
    public var missingForCompile: [ArchiveSlotKind]
    public var missingForSigning: [ArchiveSlotKind]
    public var busyKinds: [ArchiveSlotKind]
    public var failedKinds: [ArchiveSlotKind]

    public var canCompile: Bool { missingForCompile.isEmpty && busyKinds.isEmpty }
    public var canSign: Bool { canCompile && missingForSigning.isEmpty }

    public var summary: String {
        if canSign { return "工具链与签名齐全，可以编译并签名打包" }
        if canCompile {
            let missing = missingForSigning.map(\.displayName).joined(separator: "、")
            return "可以编译，但还不能签名：缺 \(missing)"
        }
        if !busyKinds.isEmpty {
            let busy = busyKinds.map(\.displayName).joined(separator: "、")
            return "工具链处理中：\(busy)"
        }
        let missing = missingForCompile.map(\.displayName).joined(separator: "、")
        return "还不能编译：缺 \(missing)"
    }
}

public enum ArchiveSlotCatalog {
    /// 四个槽位的初始空状态，顺序即 UI 展示顺序。
    public static func defaultSlots() -> [ArchiveSlot] {
        ArchiveSlotKind.allCases.map { ArchiveSlot.empty($0) }
    }

    public static func slot(_ kind: ArchiveSlotKind, in slots: [ArchiveSlot]) -> ArchiveSlot? {
        slots.first { $0.kind == kind }
    }

    /// 用新槽位替换同 kind 的旧槽位；不存在则追加。返回新数组，不改原数组。
    public static func applying(_ updated: ArchiveSlot, to slots: [ArchiveSlot]) -> [ArchiveSlot] {
        var result = slots
        if let index = result.firstIndex(where: { $0.kind == updated.kind }) {
            result[index] = updated
        } else {
            result.append(updated)
        }
        return result
    }

    public static func readiness(of slots: [ArchiveSlot]) -> ArchiveSlotReadiness {
        func isReady(_ kind: ArchiveSlotKind) -> Bool {
            slot(kind, in: slots)?.isReady ?? false
        }
        return ArchiveSlotReadiness(
            readyKinds: ArchiveSlotKind.allCases.filter(isReady),
            missingForCompile: ArchiveSlotKind.allCases.filter {
                $0.isRequiredForCompile && !isReady($0)
            },
            missingForSigning: ArchiveSlotKind.allCases.filter {
                $0.isRequiredForSigning && !isReady($0)
            },
            busyKinds: slots.filter { $0.state.isBusy }.map(\.kind),
            failedKinds: slots.compactMap { slot in
                if case .failed = slot.state { return slot.kind }
                return nil
            }
        )
    }

    /// 在提取出的目录树里为每个槽位找第一个存在的候选路径。
    /// 只做存在性探测，不读文件内容；版本识别由调用方读 SDKSettings.json 完成。
    public static func probeInstalledPaths(under root: URL) -> [ArchiveSlotKind: String] {
        let fileManager = FileManager.default
        var found: [ArchiveSlotKind: String] = [:]
        for kind in ArchiveSlotKind.allCases {
            for candidate in kind.relativePathCandidates {
                let url = root.appendingPathComponent(candidate)
                var isDirectory: ObjCBool = false
                if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                   isDirectory.boolValue {
                    found[kind] = candidate
                    break
                }
            }
        }
        return found
    }
}

// MARK: - 持久化清单

/// 槽位清单文件（JSON）。schemaVersion 用于将来迁移，读到更高版本时
/// 调用方应提示升级 App，而不是静默丢弃用户已提取的槽位登记。
public struct ArchiveSlotManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    /// 槽位内容来自的 Xcode 版本/build，拿不到为 nil。
    public var xcodeVersion: String?
    public var xcodeBuild: String?
    public var slots: [ArchiveSlot]
    public var updatedAt: Date

    public static let currentSchemaVersion = 1

    public init(
        schemaVersion: Int = ArchiveSlotManifest.currentSchemaVersion,
        xcodeVersion: String? = nil,
        xcodeBuild: String? = nil,
        slots: [ArchiveSlot] = ArchiveSlotCatalog.defaultSlots(),
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.xcodeVersion = xcodeVersion
        self.xcodeBuild = xcodeBuild
        self.slots = slots
        self.updatedAt = updatedAt
    }

    public var readiness: ArchiveSlotReadiness {
        ArchiveSlotCatalog.readiness(of: slots)
    }

    public func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decodedJSON(from data: Data) throws -> ArchiveSlotManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ArchiveSlotManifest.self, from: data)
    }

    /// 原子写到指定 URL（先写临时文件再替换，避免写一半崩溃丢清单）。
    public func write(to url: URL) throws {
        let data = try encodedJSON()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: [.atomic])
    }

    public static func read(from url: URL) throws -> ArchiveSlotManifest {
        try decodedJSON(from: Data(contentsOf: url))
    }
}

// MARK: - 版本号工具

/// 点分版本号比较："27.3" > "27.2.1"，"16" == "16.0"。
/// 非数字组件按 0 处理，绝不崩溃。
public enum ArchiveVersion {
    public static func components(of version: String) -> [Int] {
        version.split(separator: ".").map { part in
            Int(part.prefix(while: { $0.isNumber })) ?? 0
        }
    }

    /// 返回 -1 / 0 / 1。
    public static func compare(_ lhs: String, _ rhs: String) -> Int {
        let left = components(of: lhs)
        let right = components(of: rhs)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }

    public static func isValid(_ version: String) -> Bool {
        !version.isEmpty && version.allSatisfy { $0.isNumber || $0 == "." }
            && !version.hasPrefix(".") && !version.hasSuffix(".")
    }
}
