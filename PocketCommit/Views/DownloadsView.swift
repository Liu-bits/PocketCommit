import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// 下载页：进行中下载（进度/暂停/继续/取消）+ 下载记录（分享给 SideStore）。
struct DownloadsView: View {
    @EnvironmentObject var downloads: DownloadManager
    @State private var showFolderPicker = false
    @State private var confirmClear = false
    @State private var showExport = false
    @State private var exportData: Data?
    @State private var exportFilename = "downloads.md"
    @State private var exportType: UTType = .plainText
    @State private var shareItem: DownloadShareItem?
    @State private var exportMessage: String?
    @State private var notice: String?
    @State private var filter: DownloadFilter = .all

    enum DownloadFilter: Hashable {
        case all, active, records
    }

    struct DownloadShareItem: Identifiable {
        let url: URL
        var id: String { url.path }
    }

    private var exportItems: [DownloadExportItem] {
        DownloadExportLogic.items(records: downloads.records) {
            FileManager.default.fileExists(atPath: $0)
        }
    }

    private var markdownExport: String {
        let items = exportItems
        let summary = DownloadExportLogic.summary(items)
        return DownloadExportLogic.markdown(
            title: NSLocalizedString("下载记录", comment: ""),
            countLabel: String(
                format: NSLocalizedString("共 %lld 条 · %@", comment: ""),
                summary.count, formatBytes(summary.totalBytes)),
            missingLabel: NSLocalizedString("文件已移动", comment: ""),
            items: items)
    }

    var body: some View {
        List {
            Section {
                Picker("下载", selection: $filter) {
                    Text("全部").tag(DownloadFilter.all)
                    Text("正在下载").tag(DownloadFilter.active)
                    Text("下载记录").tag(DownloadFilter.records)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16,
                                          bottom: 4, trailing: 16))
            }

            if filter != .records {
                Section("正在下载") {
                    if downloads.active.isEmpty {
                        Text("没有")
                            .foregroundStyle(Theme.textSecondary)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(downloads.active) { item in
                        ActiveDownloadRow(item: item)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16,
                                                      bottom: 6, trailing: 16))
                    }
                }
            }

            if filter != .active {
                Section {
                    if let notice {
                        Text(notice).foregroundStyle(Theme.green).font(.subheadline)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    if !downloads.records.isEmpty {
                        let summary = DownloadExportLogic.summary(exportItems)
                        Text(String(
                            format: NSLocalizedString("共 %lld 条 · %@", comment: ""),
                            summary.count, formatBytes(summary.totalBytes)))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    if downloads.records.isEmpty {
                        Text("还没有下载记录。在 Actions 产物或 Release 里点下载，文件会保存到你选的文件夹。")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(downloads.records) { record in
                        Group {
                            if record.fileName.lowercased().hasSuffix(".zip"),
                               FileManager.default.fileExists(atPath: record.savedPath) {
                                NavigationLink {
                                    ZipBrowseView(record: record)
                                } label: {
                                    RecordRow(record: record)
                                }
                            } else {
                                RecordRow(record: record)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16,
                                                  bottom: 6, trailing: 16))
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                downloads.removeRecord(record)
                            } label: {
                                Label("删除记录", systemImage: "trash")
                            }
                        }
                    }
                    if !downloads.records.isEmpty {
                        Text("导出只含记录列表（文件名、来源、大小、保存路径），不打包已下载文件本身。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                } header: {
                    HStack {
                        Text("下载记录")
                        Spacer()
                        if !downloads.records.isEmpty {
                            Button("清空记录") { confirmClear = true }
                                .font(.caption)
                        }
                    }
                }
            }

            // 演示图底部存储卡：真实记录总量 + 保存路径，不编造配额
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: "internaldrive.fill")
                            .font(.title3)
                            .foregroundStyle(Color.white)
                            .frame(width: 42, height: 42)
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
                            Text("数据与存储")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                            let summary = DownloadExportLogic.summary(exportItems)
                            Text(String(
                                format: NSLocalizedString("共 %lld 条 · %@", comment: ""),
                                summary.count, formatBytes(summary.totalBytes)))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                    }
                    HStack {
                        Label("保存路径", systemImage: "folder")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(downloads.destinationName ?? NSLocalizedString("App 文档目录", comment: ""))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    Button {
                        showFolderPicker = true
                    } label: {
                        Label("选择保存文件夹（文件 App / iCloud Drive）",
                              systemImage: "folder.badge.gearshape")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 2)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }
                .padding(14)
                .cardStyle(cornerRadius: 20)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16,
                                          bottom: 6, trailing: 16))
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("下载")
        .toolbar {
            if !downloads.records.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            UIPasteboard.general.string = markdownExport
                            notice = NSLocalizedString("已复制下载记录",
                                                       comment: "")
                        } label: {
                            Label("复制 Markdown", systemImage: "doc.on.doc")
                        }
                        Button { startExport(kind: .markdown) } label: {
                            Label("保存 Markdown 文件",
                                  systemImage: "square.and.arrow.down")
                        }
                        Button { startExport(kind: .json) } label: {
                            Label("保存 JSON 文件",
                                  systemImage: "square.and.arrow.down")
                        }
                        Button { startExport(kind: .csv) } label: {
                            Label("保存 CSV 文件",
                                  systemImage: "square.and.arrow.down")
                        }
                        Button { startShare() } label: {
                            Label("分享 Markdown 文件",
                                  systemImage: "square.and.arrow.up")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .frame(width: 36, height: 36)
                            .glassEffect(.regular, in: Circle())
                            .contentShape(Circle())
                    }
                    .iconButtonAccessibility("导出下载记录")
                }
            }
        }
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
        .alert("导出下载记录", isPresented: Binding(
            get: { exportMessage != nil },
            set: { if !$0 { exportMessage = nil } })) {
            Button("好", role: .cancel) { exportMessage = nil }
        } message: {
            Text(exportMessage ?? "")
        }
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker { url in downloads.setDestination(url) }
        }
        .confirmationDialog("清空下载记录？", isPresented: $confirmClear,
                            titleVisibility: .visible) {
            Button("清空记录", role: .destructive) { downloads.clearRecords() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删记录列表，已经下载的文件还在原处。")
        }
    }
}

extension DownloadsView {
    enum ExportKind { case markdown, json, csv }

    fileprivate func startExport(kind: ExportKind) {
        switch kind {
        case .markdown:
            exportData = Data(markdownExport.utf8)
            exportType = .plainText
            exportFilename = DownloadExportLogic.fileName(fileExtension: "md")
        case .json:
            guard let data = DownloadExportLogic.json(items: exportItems) else {
                exportMessage = NSLocalizedString("导出失败，请重试", comment: "")
                return
            }
            exportData = data
            exportType = .json
            exportFilename = DownloadExportLogic.fileName(fileExtension: "json")
        case .csv:
            exportData = Data(DownloadExportLogic.csv(items: exportItems).utf8)
            exportType = .commaSeparatedText
            exportFilename = DownloadExportLogic.fileName(fileExtension: "csv")
        }
        showExport = true
    }

    fileprivate func startShare() {
        let name = DownloadExportLogic.fileName(fileExtension: "md")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name)
        do {
            try Data(markdownExport.utf8).write(to: url, options: .atomic)
            shareItem = DownloadShareItem(url: url)
        } catch {
            exportMessage = error.localizedDescription
        }
    }
}

private struct ActiveDownloadRow: View {
    let item: ActiveDownload
    @EnvironmentObject var downloads: DownloadManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: item.fileName.lowercased().hasSuffix(".ipa")
                      ? "app.badge.fill" : "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.white)
                    .frame(width: 42, height: 42)
                    .background(
                        LinearGradient(
                            colors: [Color.blue, Color.blue.opacity(0.65)],
                            startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 12,
                                             style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(item.sourceDescription)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                // 演示图暂停/继续圆钮
                Button {
                    if item.isPaused {
                        downloads.resume(item.id)
                    } else {
                        downloads.pause(item.id)
                    }
                } label: {
                    Image(systemName: item.isPaused ? "play.fill" : "pause.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.isPaused ? "继续" : "暂停")
            }
            ProgressView(value: item.progress)
                .progressViewStyle(.linear)
                .tint(item.isPaused ? Theme.orange : Color.blue)
                .scaleEffect(x: 1, y: 1.6, anchor: .center)
                .accessibilityLabel("下载进度")
                .accessibilityValue(Text(verbatim:
                    AccessibilityText.percent(item.progress)))
            HStack(spacing: 8) {
                if item.isPaused {
                    Text("暂停")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.orange)
                } else {
                    Text(verbatim: AccessibilityText.percent(item.progress))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.blue)
                }
                Text(item.bytesExpected > 0
                     ? "\(formatBytes(item.bytesWritten)) / \(formatBytes(item.bytesExpected))"
                     : formatBytes(item.bytesWritten))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button(role: .destructive) {
                    downloads.cancel(item.id)
                } label: {
                    Label("取消", systemImage: "xmark")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            if let error = item.errorMessage {
                Text(error).font(.caption).foregroundStyle(Theme.red)
            }
        }
        .padding(14)
        .cardStyle(cornerRadius: 20)
    }
}

private struct RecordRow: View {
    let record: DownloadRecord

    private var fileURL: URL { URL(fileURLWithPath: record.savedPath) }
    private var exists: Bool { FileManager.default.fileExists(atPath: record.savedPath) }

    private var iconName: String {
        let name = record.fileName.lowercased()
        if name.hasSuffix(".ipa") { return "app.badge.fill" }
        if name.hasSuffix(".zip") { return "archivebox.fill" }
        return "doc.fill"
    }

    private var iconColor: Color {
        let name = record.fileName.lowercased()
        if name.hasSuffix(".ipa") { return Color.blue }
        if name.hasSuffix(".zip") { return Theme.orange }
        return Theme.accent
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.title3)
                .foregroundStyle(Color.white)
                .frame(width: 42, height: 42)
                .background(
                    LinearGradient(
                        colors: [iconColor, iconColor.opacity(0.65)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.fileName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text("\(record.sourceDescription) · \(formatBytes(record.sizeBytes))")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Text(record.finishedAt, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            if exists {
                ShareLink(item: fileURL) {
                    Label("分享", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.green)
                    .accessibilityHidden(true)
            } else {
                StatusBadge(text: "文件已移动", color: Theme.orange)
            }
        }
        .padding(14)
        .cardStyle(cornerRadius: 20)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// ZIP 解压查看：列出包内文件，点文本文件预览内容，可分享单个文件。
struct ZipBrowseView: View {
    let record: DownloadRecord
    @State private var entries: [ZipExtractor.Entry] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var preview: ZipExtractor.Entry?

    private var displayNames: [String: String] {
        ZipBrowse.displayNames(for: entries.map(\.name))
    }

    var body: some View {
        Group {
            if loading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ErrorRetryView(message: errorMessage) { Task { await load() } }
            } else if entries.isEmpty {
                EmptyStateView(icon: "archivebox", title: "压缩包是空的",
                               message: "这个 ZIP 里没有文件。")
            } else {
                List(Array(entries.enumerated()), id: \.offset) { _, entry in
                    Button {
                        preview = entry
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc")
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: displayNames[entry.name] ?? entry.name)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(formatBytes(Int64(entry.data.count)))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle(record.fileName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $preview) { entry in
            ZipEntryPreviewView(entry: entry)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let path = record.savedPath
        do {
            entries = try await Task.detached(priority: .userInitiated) {
                let data = try Data(contentsOf: URL(fileURLWithPath: path))
                return try ZipExtractor.extractAll(from: data)
                    .sorted { $0.name < $1.name }
            }.value
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

extension ZipExtractor.Entry: Identifiable {
    public var id: String { name }
}

/// ZIP 查看纯逻辑（可测）：去掉 GitHub zipball 的顶层目录前缀显示。
enum ZipBrowse {
    static func displayName(_ name: String) -> String {
        let parts = name.split(separator: "/", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : name
    }

    /// 只有全部文件共享同一顶层目录（GitHub zipball）时才剥掉它；
    /// 否则原样显示，避免把 a/b.txt 和 c.txt 显示成同层。
    static func displayNames(for names: [String]) -> [String: String] {
        let tops = Set(names.compactMap { name -> String? in
            let parts = name.split(separator: "/", maxSplits: 1)
            return parts.count == 2 ? String(parts[0]) : nil
        })
        guard tops.count == 1, names.allSatisfy({ $0.contains("/") }) else {
            return Dictionary(uniqueKeysWithValues: names.map { ($0, $0) })
        }
        return Dictionary(uniqueKeysWithValues: names.map { ($0, displayName($0)) })
    }
    static func isProbablyText(_ data: Data) -> Bool {
        !data.prefix(8192).contains(0)
    }
}

struct ZipEntryPreviewView: View {
    let entry: ZipExtractor.Entry
    @Environment(\.dismiss) private var dismiss

    /// 写临时文件供分享（保留原文件名）
    private var tempFileURL: URL? {
        let name = (ZipBrowse.displayName(entry.name) as NSString).lastPathComponent
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name.isEmpty ? "file" : name)
        do { try entry.data.write(to: url, options: [.atomic]); return url }
        catch { return nil }
    }

    var body: some View {
        NavigationStack {
            Group {
                if ZipBrowse.isProbablyText(entry.data),
                   let text = String(data: entry.data, encoding: .utf8) {
                    ScrollView([.vertical, .horizontal]) {
                        Text(verbatim: text)
                            .font(.caption.monospaced())
                            .foregroundStyle(Theme.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                } else {
                    EmptyStateView(icon: "doc.badge.ellipsis", title: "二进制文件",
                                   message: "这个文件不是文本，分享出去用其他 App 打开。")
                }
            }
            .appBackground()
            .navigationTitle(ZipBrowse.displayName(entry.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let url = tempFileURL {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .iconButtonAccessibility("分享")
                    }
                }
            }
        }
    }
}
