import SwiftUI

/// 下载页：进行中下载（进度/暂停/继续/取消）+ 下载记录（分享给 SideStore）。
struct DownloadsView: View {
    @EnvironmentObject var downloads: DownloadManager
    @State private var showFolderPicker = false

    var body: some View {
        List {
            Section {
                HStack {
                    Label("保存路径", systemImage: "folder")
                    Spacer()
                    Text(downloads.destinationName ?? NSLocalizedString("App 文档目录", comment: ""))
                        .foregroundStyle(Theme.textSecondary)
                }
                Button {
                    showFolderPicker = true
                } label: {
                    Label("选择保存文件夹（文件 App / iCloud Drive）",
                          systemImage: "folder.badge.gearshape")
                }
            }

            if !downloads.active.isEmpty {
                Section("正在下载") {
                    ForEach(downloads.active) { item in
                        ActiveDownloadRow(item: item)
                    }
                }
            }

            Section {
                if downloads.records.isEmpty {
                    Text("还没有下载记录。在 Actions 产物或 Release 里点下载，文件会保存到你选的文件夹。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
                ForEach(downloads.records) { record in
                    RecordRow(record: record)
                }
            } header: {
                HStack {
                    Text("下载记录")
                    Spacer()
                    if !downloads.records.isEmpty {
                        Button("清空记录") { downloads.clearRecords() }
                            .font(.caption)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("下载")
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker { url in downloads.setDestination(url) }
        }
    }
}

private struct ActiveDownloadRow: View {
    let item: ActiveDownload
    @EnvironmentObject var downloads: DownloadManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName).lineLimit(1)
                    Text(item.sourceDescription)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("\(Int(item.progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            ProgressView(value: item.progress)
            HStack(spacing: 8) {
                Text(item.bytesExpected > 0
                     ? "\(formatBytes(item.bytesWritten)) / \(formatBytes(item.bytesExpected))"
                     : formatBytes(item.bytesWritten))
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                if item.isPaused {
                    Button {
                        downloads.resume(item.id)
                    } label: {
                        Label("继续", systemImage: "play.fill")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                } else {
                    Button {
                        downloads.pause(item.id)
                    } label: {
                        Label("暂停", systemImage: "pause.fill")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
                Button(role: .destructive) {
                    downloads.cancel(item.id)
                } label: {
                    Label("取消", systemImage: "xmark")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                }
                }
            }
            if let error = item.errorMessage {
                Text(error).font(.caption).foregroundStyle(Theme.red)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct RecordRow: View {
    let record: DownloadRecord

    private var fileURL: URL { URL(fileURLWithPath: record.savedPath) }
    private var exists: Bool { FileManager.default.fileExists(atPath: record.savedPath) }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: record.fileName.lowercased().hasSuffix(".ipa")
                  ? "app.badge.fill" : "doc.fill")
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.fileName).lineLimit(1)
                Text("\(record.sourceDescription) · \(formatBytes(record.sizeBytes))")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Text(record.finishedAt, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if exists {
                ShareLink(item: fileURL) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            } else {
                StatusBadge(text: "文件已移动", color: Theme.orange)
            }
        }
        .padding(.vertical, 2)
    }
}
