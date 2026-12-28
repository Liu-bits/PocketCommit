import Foundation

/// 仓库代码扫描纯逻辑：文件行数统计 + TODO/FIXME 标记扫描。
/// 只做筛选/计数/汇总，不发请求；拉取在界面层逐个文件进行，可取消。
/// 口径如实：注释行按行首符号近似（不解析块注释内部/字符串），
/// 大文件、二进制、第三方目录跳过并报跳过数，不假装全仓扫完。
enum RepoCodeScanLogic {

    // MARK: - 文件筛选

    static let maxFileBytes = 256 * 1024
    static let maxFiles = 300

    static let binaryExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "ico", "icns",
        "pdf", "zip", "gz", "tar", "xz", "7z", "rar", "dmg", "ipa", "apk",
        "mp3", "mp4", "mov", "wav", "m4a", "ttf", "otf", "woff", "woff2",
        "eot", "class", "jar", "so", "dylib", "dll", "exe", "bin", "dat",
        "db", "sqlite", "pyc", "o", "a", "framework", "car", "storyboardc",
    ]

    static let vendoredDirs: Set<String> = [
        "node_modules", "pods", ".git", "vendor", "dist", "build",
        ".build", "deriveddata", ".next", "target", "__pycache__",
    ]

    static let lockFiles: Set<String> = [
        "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "podfile.lock",
        "cargo.lock", "gemfile.lock", "composer.lock", "poetry.lock",
    ]

    enum SkipReason: String, CaseIterable {
        case tooLarge, binary, vendored, lockFile, minified
    }

    struct Selection {
        var candidates: [TreeEntry] = []
        var skipped: [SkipReason: Int] = [:]
        /// 候选超过上限被截掉的数量
        var overLimit = 0
        var totalBlobs = 0
    }

    static func skipReason(for entry: TreeEntry) -> SkipReason? {
        let path = entry.path
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (path as NSString).pathExtension.lowercased()
        let dirs = path.split(separator: "/").dropLast().map { $0.lowercased() }
        if dirs.contains(where: { vendoredDirs.contains($0) }) { return .vendored }
        if lockFiles.contains(name) { return .lockFile }
        if name.contains(".min.") { return .minified }
        if binaryExtensions.contains(ext) { return .binary }
        if let size = entry.size, size > maxFileBytes { return .tooLarge }
        return nil
    }

    static func select(from entries: [TreeEntry]) -> Selection {
        var result = Selection()
        let blobs = entries.filter { $0.type == "blob" } // tree/commit（子模块）不扫
        result.totalBlobs = blobs.count
        for entry in blobs.sorted(by: { $0.path < $1.path }) {
            if let reason = skipReason(for: entry) {
                result.skipped[reason, default: 0] += 1
            } else if result.candidates.count < maxFiles {
                result.candidates.append(entry)
            } else {
                result.overLimit += 1
            }
        }
        return result
    }

    // MARK: - 行数统计

    struct FileStats: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let language: String
        let totalLines: Int
        let blankLines: Int
        let commentLines: Int
        var codeLines: Int { max(0, totalLines - blankLines - commentLines) }
    }

    /// 注释行首符号按语言族近似；未知语言只认 // 与 #。
    static func commentPrefixes(language: String) -> [String] {
        switch language {
        case "markdown", "text", "json":
            return [] // 无行注释语言，列表符 * 等不能误算注释
        case "python", "ruby", "shell", "yaml", "toml", "perl", "r",
             "makefile", "dockerfile", "terraform", "elixir":
            return ["#"]
        case "php":
            return ["//", "#", "/*", "* ", "*/"]
        case "html", "vue":
            return ["<!--"]
        case "css":
            return ["/*", "* ", "*/"]
        case "sql", "haskell", "lua":
            return ["--"]
        case "erlang", "clojure":
            return ["%", ";"]
        default:
            return ["//", "/*", "* ", "*/"]
        }
    }

    /// CRLF/CR 统一成 LF，否则空行带 \r 会被误算代码行。
    static func normalizedLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    static func stats(path: String, text: String) -> FileStats {
        let language = SyntaxHighlighter.language(forPath: path)
        let prefixes = commentPrefixes(language: language)
        var total = 0, blank = 0, comment = 0
        // 末尾换行不额外算一行；空文件 0 行
        var lines = normalizedLines(text)
        if lines.last == "" { lines.removeLast() }
        for raw in lines {
            total += 1
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                blank += 1
            } else if prefixes.contains(where: { line.hasPrefix($0) }) {
                comment += 1
            }
        }
        return FileStats(path: path, language: language, totalLines: total,
                         blankLines: blank, commentLines: comment)
    }

    struct LanguageTotal: Identifiable {
        var id: String { language }
        let language: String
        var files = 0
        var totalLines = 0
        var codeLines = 0
        var blankLines = 0
        var commentLines = 0
    }

    static func languageTotals(_ files: [FileStats]) -> [LanguageTotal] {
        var byLang: [String: LanguageTotal] = [:]
        for file in files {
            var total = byLang[file.language] ?? LanguageTotal(language: file.language)
            total.files += 1
            total.totalLines += file.totalLines
            total.codeLines += file.codeLines
            total.blankLines += file.blankLines
            total.commentLines += file.commentLines
            byLang[file.language] = total
        }
        return byLang.values.sorted {
            $0.codeLines != $1.codeLines ? $0.codeLines > $1.codeLines
                                         : $0.language < $1.language
        }
    }

    static func largestFiles(_ files: [FileStats], limit: Int = 20) -> [FileStats] {
        Array(files.sorted {
            $0.totalLines != $1.totalLines ? $0.totalLines > $1.totalLines
                                           : $0.path < $1.path
        }.prefix(limit))
    }

    // MARK: - TODO / FIXME 扫描

    enum Marker: String, CaseIterable {
        case todo = "TODO"
        case fixme = "FIXME"
        case hack = "HACK"
        case xxx = "XXX"
    }

    struct MarkerHit: Identifiable, Hashable {
        var id: String { "\(path):\(line):\(marker.rawValue)" }
        let path: String
        let line: Int
        let marker: Marker
        let text: String
    }

    /// 标记须独立成词：前后不能是字母/数字/下划线，
    /// TODOLIST、myTODO 不算；大小写敏感（小写 todo 多为普通词，不报）。
    static func markerHits(path: String, text: String) -> [MarkerHit] {
        var hits: [MarkerHit] = []
        let lines = normalizedLines(text)
        for (index, raw) in lines.enumerated() {
            for marker in Marker.allCases {
                var searchStart = raw.startIndex
                while let range = raw.range(of: marker.rawValue,
                                             range: searchStart..<raw.endIndex) {
                    let beforeOK = range.lowerBound == raw.startIndex
                        || !isWordChar(raw[raw.index(before: range.lowerBound)])
                    let afterOK = range.upperBound == raw.endIndex
                        || !isWordChar(raw[range.upperBound])
                    if beforeOK && afterOK {
                        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        hits.append(MarkerHit(path: path, line: index + 1,
                                              marker: marker,
                                              text: String(trimmed.prefix(160))))
                        break // 同一行同标记只报一次
                    }
                    searchStart = range.upperBound
                }
            }
        }
        return hits.sorted { ($0.line, $0.marker.rawValue) < ($1.line, $1.marker.rawValue) }
    }

    private static func isWordChar(_ char: Character) -> Bool {
        // 只认 ASCII 词字符：中文紧贴 TODO（如「修复TODO」）仍应报出
        char.isASCII && (char.isLetter || char.isNumber || char == "_")
    }

    static func markerCounts(_ hits: [MarkerHit]) -> [Marker: Int] {
        var counts: [Marker: Int] = [:]
        for hit in hits { counts[hit.marker, default: 0] += 1 }
        return counts
    }

    static func filteredHits(_ hits: [MarkerHit], marker: Marker?,
                             query: String) -> [MarkerHit] {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        return hits.filter { hit in
            (marker == nil || hit.marker == marker)
                && (trimmed.isEmpty
                    || hit.path.lowercased().contains(trimmed)
                    || hit.text.lowercased().contains(trimmed))
        }
    }

    // MARK: - 扫描报告导出

    struct ReportLabels {
        let title: String
        let branch: String
        let summary: String
        let scannedFiles: String
        let codeLines: String
        let commentLines: String
        let blankLines: String
        let totalLines: String
        let byLanguage: String
        let largestFiles: String
        let markers: String
        let note: String
    }

    /// Markdown 报告：路径/标记文本转义竖线与换行，防撑坏表格与列表。
    static func markdownReport(repoFullName: String, branch: String,
                               files: [FileStats], hits: [MarkerHit],
                               labels: ReportLabels) -> String {
        func esc(_ value: String) -> String {
            value.replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
        }
        var out: [String] = []
        out.append("# \(labels.title) — \(esc(repoFullName))")
        out.append("")
        out.append("- \(labels.branch): `\(esc(branch))`")
        out.append("")
        out.append("## \(labels.summary)")
        out.append("")
        out.append("- \(labels.scannedFiles): \(files.count)")
        out.append("- \(labels.codeLines): \(files.reduce(0) { $0 + $1.codeLines })")
        out.append("- \(labels.commentLines): \(files.reduce(0) { $0 + $1.commentLines })")
        out.append("- \(labels.blankLines): \(files.reduce(0) { $0 + $1.blankLines })")
        out.append("- \(labels.totalLines): \(files.reduce(0) { $0 + $1.totalLines })")
        let totals = languageTotals(files)
        if !totals.isEmpty {
            out.append("")
            out.append("## \(labels.byLanguage)")
            out.append("")
            for total in totals {
                out.append("- \(esc(total.language)): \(total.codeLines) (\(total.files))")
            }
        }
        let largest = largestFiles(files, limit: 10)
        if !largest.isEmpty {
            out.append("")
            out.append("## \(labels.largestFiles)")
            out.append("")
            for file in largest {
                out.append("- `\(esc(file.path))`: \(file.totalLines)")
            }
        }
        out.append("")
        out.append("## \(labels.markers) (\(hits.count))")
        out.append("")
        for hit in hits {
            out.append("- **\(hit.marker.rawValue)** `\(esc(hit.path)):\(hit.line)` — \(esc(hit.text))")
        }
        out.append("")
        out.append("> \(labels.note)")
        return out.joined(separator: "\n")
    }
}
