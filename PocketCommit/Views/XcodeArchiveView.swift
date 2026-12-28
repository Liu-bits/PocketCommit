import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// Xcode 归档导入（二级工具页入口）：.aea 为主线、.xip 兼容。
/// Xcode 27.3 是最后一版 .xip，之后只有 .aea（签名不加密，
/// Mac 上用 archiveutil extractXcodeAEA 解）。
///
/// 当前真接通：选文件 → 读头判格式 → AEA profile/auth data/证书主体、
/// xip 目录与 pbzx 分块表扫描 → 提取路径规划。
/// 未接通（如实标注，不放假按钮）：iOS 本地真提取 SDK。
struct XcodeArchiveView: View {
    @State private var showImporter = false
    @State private var scanning = false
    @State private var progress: Double = 0
    @State private var phase = ""
    @State private var report: XcodeArchiveReport?
    @State private var errorMessage: String?
    @State private var copiedCommand = false

    private var allowedTypes: [UTType] {
        [UTType(filenameExtension: "aea"), UTType(filenameExtension: "xip")]
            .compactMap { $0 }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Xcode 归档导入（.aea 主线）",
                          systemImage: "shippingbox")
                        .font(.headline)
                    Text("选官方下载的 Xcode .aea 文件（27.3 起的新格式，签名不加密、不用密码）；旧的 .xip 也能选，27.3 是最后一版 .xip。这里先解析文件头、签名信息和目录结构，并规划 SDK 提取路径。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                    Button {
                        showImporter = true
                    } label: {
                        Label(scanning ? "正在扫描…" : "选择 .aea / .xip 文件",
                              systemImage: "doc.badge.plus")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(scanning)
                    if scanning {
                        ProgressView(value: progress)
                        Text(phase)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(Theme.red)
                    }
                }
                .padding(.vertical, 4)
            }

            if let report {
                fileSection(report)
                if report.format == .aea { aeaSection(report) }
                if report.format == .xip { xipSection(report) }
                planSection(report)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("Xcode 归档")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: allowedTypes,
                      allowsMultipleSelection: false) { result in
            handleImport(result)
        }
    }

    // MARK: - 各段

    private func fileSection(_ report: XcodeArchiveReport) -> some View {
        Section("文件") {
            LabeledContent("文件名", value: report.fileName)
            LabeledContent("大小", value: ByteCountFormatter.string(
                fromByteCount: report.fileSize, countStyle: .file))
            LabeledContent("格式", value: report.format.rawValue)
            LabeledContent("Xcode 版本（按文件名）",
                           value: report.version ?? "未知（文件名里没认出版本号）")
            ForEach(report.notes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.orange)
            }
        }
    }

    private func aeaSection(_ report: XcodeArchiveReport) -> some View {
        Section("AEA 签名与元数据") {
            if let header = report.aeaHeader {
                LabeledContent("Profile",
                               value: "\(header.profile) · \(header.profileName)")
                LabeledContent("加密", value: header.isEncrypted
                    ? "是（需要密钥/密码）" : "否（签名不加密）")
                LabeledContent("签名", value: header.isSigned
                    ? "ECDSA P-256" : "无")
                LabeledContent("Auth data",
                               value: ByteCountFormatter.string(
                                   fromByteCount: Int64(header.authDataLength),
                                   countStyle: .file))
            }
            ForEach(report.authKeys, id: \.self) { key in
                LabeledContent("Auth 键", value: key)
                    .font(.caption.monospaced())
            }
            if report.certificateSubjects.isEmpty {
                Text("没扫到可解析的签名证书。")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(report.certificateSubjects, id: \.self) { subject in
                    Label(subject, systemImage: "checkmark.seal")
                        .font(.subheadline)
                }
                Text("上面是文件内证书链的主体，只证明文件带着这些证书；还没验证它是否链回 Apple 根证书，也没校验分段签名，不能当「已确认是 Apple 官方包」。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let marker = report.payloadMarker {
                LabeledContent("载荷标记", value: marker)
            }
        }
    }

    private func xipSection(_ report: XcodeArchiveReport) -> some View {
        Section("XIP 目录（xar TOC）") {
            if let header = report.xarHeader {
                LabeledContent("xar 版本", value: "\(header.version)")
                LabeledContent("目录大小", value: ByteCountFormatter.string(
                    fromByteCount: Int64(header.tocUncompressedLength),
                    countStyle: .file))
            }
            ForEach(report.xarEntries) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.subheadline.monospaced())
                    Text("存 \(ByteCountFormatter.string(fromByteCount: Int64(entry.length), countStyle: .file)) · 解开 \(ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file))\(entry.encoding.isEmpty ? "" : " · \(entry.encoding)")")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if let chunks = report.pbzxChunkCount {
                LabeledContent("pbzx 分块", value: "\(chunks) 块")
            }
            if let total = report.pbzxDecompressedTotal {
                LabeledContent("解压后总量（cpio）",
                               value: ByteCountFormatter.string(
                                   fromByteCount: total, countStyle: .file))
            }
        }
    }

    private func planSection(_ report: XcodeArchiveReport) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("规划落点：App 文档目录/XcodeSDK/\(report.version ?? "未知版本")/")
                    .font(.subheadline.monospaced())
                Text("提取后要找的 SDK（相对 Xcode.app，未真解包核对）：")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                ForEach(XcodeArchiveLogic.expectedSDKPaths, id: \.self) { path in
                    Text(path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("iOS 本地真提取还没接通", systemImage: "hammer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.orange)
                Text(report.format == .aea
                     ? "iPhone 上没有 macOS 的 archiveutil。AEA profile 0 的分段 HMAC/签名校验、LZFSE 解压和 Apple Archive 解包还没做完，也没拿真 Xcode .aea 实测过，所以这里不放「开始提取」假按钮。Mac 上可直接解："
                     : ".xip 的 LZMA 分块解压和 cpio 解包还没做完，也没拿真 Xcode .xip 实测过，所以这里不放「开始提取」假按钮。Mac 上可直接解：")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                Text(macCommand(report))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = macCommand(report)
                    copiedCommand = true
                } label: {
                    Label(copiedCommand ? "已复制命令" : "复制 Mac 解包命令",
                          systemImage: copiedCommand ? "checkmark" : "doc.on.doc")
                }
            }
        } header: {
            Text("SDK 提取路径规划")
        } footer: {
            Text("选文件时只读文件头和目录，不会把几 GB 的归档复制进 App。真提取接通后会先让你确认落点和可用空间再动手。")
        }
    }

    private func macCommand(_ report: XcodeArchiveReport) -> String {
        report.format == .xip
            ? "xip --expand \(report.fileName)"
            : "archiveutil extractXcodeAEA \(report.fileName)"
    }

    // MARK: - 导入

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            scanning = true
            progress = 0
            phase = "准备扫描…"
            errorMessage = nil
            copiedCommand = false
            Task {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let scanned = try await XcodeArchiveScanner.scan(url: url) {
                        value, text in
                        Task { @MainActor in
                            progress = value
                            phase = text
                        }
                    }
                    report = scanned
                } catch {
                    if !error.isCancellationError {
                        errorMessage = (error as? LocalizedError)?.errorDescription
                            ?? error.localizedDescription
                    }
                }
                scanning = false
            }
        }
    }
}
