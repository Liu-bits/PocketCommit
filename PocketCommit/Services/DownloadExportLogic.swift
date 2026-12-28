import Foundation

/// 切片52：下载记录导出（Markdown / JSON / CSV）。
/// 只导出记录本身（文件名/来源/大小/保存路径/完成时间/文件是否还在），
/// 不打包已下载文件本身，界面如实说明。

struct DownloadExportItem: Codable, Hashable {
    let fileName: String
    let source: String
    let sizeBytes: Int64
    let savedPath: String
    let finishedAt: Date
    let fileExists: Bool
}

enum DownloadExportLogic {
    /// 记录转导出项；fileExists 由调用方按真实文件系统判定，
    /// 逻辑本身不碰磁盘，方便测试。大小负数钳到 0 不编造。
    static func items(records: [DownloadRecord],
                      fileExists: (String) -> Bool) -> [DownloadExportItem] {
        records.map { record in
            DownloadExportItem(
                fileName: record.fileName,
                source: record.sourceDescription,
                sizeBytes: max(record.sizeBytes, 0),
                savedPath: record.savedPath,
                finishedAt: record.finishedAt,
                fileExists: fileExists(record.savedPath))
        }
    }

    /// 汇总：条数、总大小、文件已不在的条数。
    static func summary(_ items: [DownloadExportItem])
        -> (count: Int, totalBytes: Int64, missingCount: Int) {
        (items.count,
         items.reduce(0) { $0 + max($1.sizeBytes, 0) },
         items.filter { !$0.fileExists }.count)
    }

    /// Markdown 导出。标题/条数文案由界面本地化传入，
    /// missingLabel 标在文件已不在的记录后。
    static func markdown(title: String, countLabel: String,
                         missingLabel: String,
                         items: [DownloadExportItem],
                         date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        var lines = [
            "# \(SearchExportLogic.oneLine(title))",
            "",
            "\(countLabel) · \(formatter.string(from: date))",
            "",
        ]
        for item in items {
            let name = SearchExportLogic.escapeLinkText(
                SearchExportLogic.oneLine(item.fileName))
            let source = SearchExportLogic.escapeLinkText(
                SearchExportLogic.oneLine(item.source))
            var line = "- **\(name)** — \(source)"
            line += " · \(formatBytes(item.sizeBytes))"
            line += " · \(formatter.string(from: item.finishedAt))"
            if !item.fileExists { line += " · \(missingLabel)" }
            lines.append(line)
            lines.append("  `\(codeSpan(item.savedPath))`")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private struct ExportBundle: Codable {
        let format: String
        let version: Int
        let exportedAt: Date
        let items: [DownloadExportItem]
    }

    static func json(items: [DownloadExportItem],
                     date: Date = Date()) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(ExportBundle(
            format: "pocketcommit-download-records", version: 1,
            exportedAt: date, items: items))
    }

    /// CSV 导出：表头固定英文机器可读，字段含逗号/引号/换行时
    /// 按 RFC 4180 双引号包裹、内部引号翻倍。时间 ISO8601 UTC。
    static func csv(items: [DownloadExportItem]) -> String {
        let formatter = ISO8601DateFormatter()
        var lines = ["file_name,source,size_bytes,saved_path,finished_at,file_exists"]
        for item in items {
            lines.append([
                csvField(item.fileName),
                csvField(item.source),
                String(max(item.sizeBytes, 0)),
                csvField(item.savedPath),
                formatter.string(from: item.finishedAt),
                item.fileExists ? "true" : "false",
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    static func csvField(_ text: String) -> String {
        // 防电子表格公式注入：以 = + - @ 或制表符开头的字段
        // 在 Excel/Sheets 打开会被当公式执行，前置单引号按文本显示。
        var value = text
        if let first = value.first, "=+-@\t\r".contains(first) {
            value = "'" + value
        }
        guard value.contains(",") || value.contains("\"")
                || value.contains("\n") || value.contains("\r") else {
            return value
        }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// 路径放进 Markdown 代码段：反引号与换行会撑坏，替换掉。
    static func codeSpan(_ text: String) -> String {
        SearchExportLogic.oneLine(text)
            .replacingOccurrences(of: "`", with: "'")
    }

    /// 导出文件名带 UTC 时间戳，同一分钟多次导出靠秒区分。
    static func fileName(fileExtension: String, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let safeExtension = fileExtension.filter { $0.isLetter || $0.isNumber }
        return "pocketcommit-downloads-\(formatter.string(from: date)).\(safeExtension.isEmpty ? "txt" : safeExtension)"
    }
}
