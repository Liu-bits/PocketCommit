import Foundation

/// 仓库体检报告导出纯逻辑：把体积分析页已算出的各清单汇总成
/// 一份可复制/保存/分享的 Markdown 或 JSON。
/// 口径如实：只基于文件树路径与大小，不下载内容、不判断代码质量；
/// 文件树被截断、大小缺失、第三方目录排除都会写进报告，不冒充全仓结论；
/// 提醒项是文件名/大小信号，不是评分，也不代表一定要改。
enum RepoHealthReportLogic {

    struct Section: Codable, Hashable {
        /// 稳定代码，界面/报告按它本地化，不随语言变化
        let code: String
        let fileCount: Int
        let totalBytes: Int64
        let unknownSizeCount: Int
        let vendoredExcluded: Int
    }

    struct LargestFile: Codable, Hashable {
        let path: String
        let bytes: Int64
    }

    struct Finding: Codable, Hashable {
        /// 稳定代码，如 missingRootLicense / envSecretRisk
        let code: String
        let count: Int
        /// 相关体积（可省/超大合计等），没有为 nil 不编造
        let bytes: Int64?
    }

    struct Report: Codable, Hashable {
        let format: String
        let version: Int
        let repository: String
        let branch: String
        let generatedAt: Date
        let treeTruncated: Bool
        let fileCount: Int
        let directoryCount: Int
        let submoduleCount: Int
        let totalBytes: Int64
        let unknownSizeCount: Int
        let emptyFileCount: Int
        let medianBytes: Int64
        let meanBytes: Int64
        let binaryBytes: Int64
        let vendoredBytes: Int64
        let sections: [Section]
        let largestFiles: [LargestFile]
        let findings: [Finding]
    }

    static func makeReport(repository: String, branch: String,
                           entries: [TreeEntry], treeTruncated: Bool,
                           date: Date = Date()) -> Report {
        let size = RepoSizeLogic.analyze(entries: entries)
        let large = RepoLargeDuplicateLogic.largeFiles(
            entries: entries, threshold: RepoLargeDuplicateLogic.gitHubWarningBytes)
        let duplicates = RepoLargeDuplicateLogic.duplicates(entries: entries)
        let dependencies = RepoDependencyFilesLogic.summarize(entries: entries)
        let ci = RepoCIConfigLogic.summarize(entries: entries)
        let licenses = RepoLicenseFilesLogic.summarize(entries: entries)
        let config = RepoConfigFilesLogic.summarize(entries: entries)
        let docs = RepoDocTestFilesLogic.summarizeDocs(entries: entries)
        let tests = RepoDocTestFilesLogic.summarizeTests(entries: entries)
        let images = RepoImageFilesLogic.summarize(entries: entries)
        let media = RepoMediaFilesLogic.summarize(entries: entries)
        let fonts = RepoFontFilesLogic.summarize(entries: entries)
        let path = RepoPathLogic.summarize(entries: entries)

        func section(_ code: String, _ count: Int, _ bytes: Int64,
                     _ unknown: Int = 0, _ vendored: Int = 0) -> Section {
            Section(code: code, fileCount: count, totalBytes: bytes,
                    unknownSizeCount: unknown, vendoredExcluded: vendored)
        }
        let sections = [
            section("dependencies", dependencies.fileCount,
                    dependencies.groups.reduce(0) { $0 + $1.totalBytes },
                    dependencies.groups.flatMap(\.files)
                        .filter { $0.bytes == nil }.count,
                    dependencies.vendoredExcluded),
            section("ci", ci.fileCount,
                    ci.groups.reduce(0) { $0 + $1.totalBytes },
                    ci.groups.flatMap(\.files)
                        .filter { $0.bytes == nil }.count,
                    ci.vendoredExcluded),
            section("licenses", licenses.files.count,
                    licenses.files.compactMap(\.bytes).reduce(0, +),
                    licenses.files.filter { $0.bytes == nil }.count,
                    licenses.vendoredExcluded),
            section("config", config.fileCount,
                    config.groups.reduce(0) { $0 + $1.totalBytes },
                    config.groups.flatMap(\.files)
                        .filter { $0.bytes == nil }.count,
                    config.vendoredExcluded),
            section("docs", docs.fileCount,
                    docs.groups.reduce(0) { $0 + $1.totalBytes },
                    docs.groups.flatMap(\.files)
                        .filter { $0.bytes == nil }.count,
                    docs.vendoredExcluded),
            section("tests", tests.fileCount,
                    tests.groups.reduce(0) { $0 + $1.totalBytes },
                    tests.groups.flatMap(\.files)
                        .filter { $0.bytes == nil }.count,
                    tests.vendoredExcluded),
            section("images", images.fileCount, images.totalBytes,
                    images.unknownSizeCount, images.vendoredExcluded),
            section("media", media.fileCount, media.totalBytes,
                    media.unknownSizeCount, media.vendoredExcluded),
            section("fonts", fonts.fileCount, fonts.totalBytes,
                    fonts.unknownSizeCount, fonts.vendoredExcluded),
        ]

        var findings: [Finding] = []
        func add(_ code: String, _ count: Int, _ bytes: Int64? = nil) {
            if count > 0 {
                findings.append(Finding(code: code, count: count, bytes: bytes))
            }
        }
        if treeTruncated { add("treeTruncated", 1) }
        add("unknownSizes", size.unknownSizeCount)
        if licenses.missingRootLicense { add("missingRootLicense", 1) }
        if licenses.multipleRootLicenses {
            add("multipleRootLicenses", licenses.rootLicenseCount)
        }
        if !docs.hasRootReadme { add("missingRootReadme", 1) }
        if !tests.hasTests { add("noTests", 1) }
        add("manifestWithoutLock", dependencies.ecosystemsWithoutLock.count)
        add("envSecretRisk", config.secretRiskCount)
        add("overGitHubLimit", large.overLimitCount)
        add("overGitHubWarning",
            large.overWarningCount - large.overLimitCount)
        add("duplicateFiles", duplicates.duplicateFileCount,
            duplicates.wastedBytes)
        add("pathProblems", path.problemCount)
        add("oversizedImages", images.over5MBCount)
        add("oversizedMedia", media.over50MBCount)
        add("oversizedFonts", fonts.over1MBCount)

        return Report(
            format: "pocketcommit-repo-health", version: 1,
            repository: repository, branch: branch, generatedAt: date,
            treeTruncated: treeTruncated,
            fileCount: size.fileCount, directoryCount: size.directoryCount,
            submoduleCount: size.submoduleCount, totalBytes: size.totalBytes,
            unknownSizeCount: size.unknownSizeCount,
            emptyFileCount: size.emptyFileCount,
            medianBytes: size.medianBytes, meanBytes: size.meanBytes,
            binaryBytes: size.binaryBytes, vendoredBytes: size.vendoredBytes,
            sections: sections,
            largestFiles: size.largestFiles.map {
                LargestFile(path: $0.path, bytes: $0.bytes)
            },
            findings: findings)
    }

    static func json(report: Report) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(report)
    }

    static func fileName(repository: String, fileExtension: String,
                         date: Date = Date()) -> String {
        let slug = repository.lowercased().map {
            $0.isLetter || $0.isNumber ? $0 : "-"
        }
        let name = String(slug).trimmingCharacters(
            in: CharacterSet(charactersIn: "-"))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let ext = fileExtension.lowercased().filter {
            $0.isLetter || $0.isNumber
        }
        return "\(name.isEmpty ? "repository" : name)-health-"
            + "\(formatter.string(from: date)).\(ext.isEmpty ? "txt" : ext)"
    }

    /// Markdown 表格/行内安全：换行压平、竖线与反引号转义，
    /// 路径里的 | 不会撑坏表格。
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    static func sectionTitle(_ code: String) -> String {
        switch code {
        case "dependencies":
            return NSLocalizedString("依赖文件清单", comment: "")
        case "ci":
            return NSLocalizedString("CI 配置文件清单", comment: "")
        case "licenses":
            return NSLocalizedString("许可证文件", comment: "")
        case "config":
            return NSLocalizedString("配置文件清单", comment: "")
        case "docs":
            return NSLocalizedString("文档文件清单", comment: "")
        case "tests":
            return NSLocalizedString("测试文件清单", comment: "")
        case "images":
            return NSLocalizedString("图片资源清单", comment: "")
        case "media":
            return NSLocalizedString("二进制/媒体文件清单", comment: "")
        case "fonts":
            return NSLocalizedString("字体文件清单", comment: "")
        default:
            return code
        }
    }

    static func findingText(_ finding: Finding) -> String {
        let count = finding.count
        switch finding.code {
        case "treeTruncated":
            return NSLocalizedString(
                "文件树被 GitHub 截断，报告只覆盖返回的部分。", comment: "")
        case "unknownSizes":
            return String(format: NSLocalizedString(
                "有 %lld 个文件 GitHub 没给大小，未计入合计。", comment: ""),
                count)
        case "missingRootLicense":
            return NSLocalizedString(
                "根目录没有许可证文件，默认保留全部权利。", comment: "")
        case "multipleRootLicenses":
            return String(format: NSLocalizedString(
                "根目录有 %lld 份许可证文件，可能是双重许可，请人工确认。",
                comment: ""), count)
        case "missingRootReadme":
            return NSLocalizedString("根目录没有 README。", comment: "")
        case "noTests":
            return NSLocalizedString("没有发现测试文件。", comment: "")
        case "manifestWithoutLock":
            return String(format: NSLocalizedString(
                "有 %lld 个生态有清单文件但未发现锁文件。", comment: ""),
                count)
        case "envSecretRisk":
            return String(format: NSLocalizedString(
                "有 %lld 个 .env 文件可能含密钥，不要分享。", comment: ""),
                count)
        case "overGitHubLimit":
            return String(format: NSLocalizedString(
                "有 %lld 个文件超过 GitHub 100 MB 上限。", comment: ""),
                count)
        case "overGitHubWarning":
            return String(format: NSLocalizedString(
                "有 %lld 个文件超过 GitHub 50 MB 警告线。", comment: ""),
                count)
        case "duplicateFiles":
            return String(format: NSLocalizedString(
                "有 %lld 个重复文件，只留一份约可省 %@。", comment: ""),
                count, formatBytes(finding.bytes ?? 0))
        case "pathProblems":
            return String(format: NSLocalizedString(
                "有 %lld 个路径问题（大小写冲突/Windows 保留名/结尾点或空格/很长路径）。",
                comment: ""), count)
        case "oversizedImages":
            return String(format: NSLocalizedString(
                "有 %lld 张图片超过 5 MB。", comment: ""), count)
        case "oversizedMedia":
            return String(format: NSLocalizedString(
                "有 %lld 个二进制/媒体文件超过 50 MB。", comment: ""), count)
        case "oversizedFonts":
            return String(format: NSLocalizedString(
                "有 %lld 个字体超过 1 MB。", comment: ""), count)
        default:
            return finding.code
        }
    }

    static func markdown(report: Report) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        var lines = [
            "# \(escape(report.repository)) · "
                + NSLocalizedString("仓库体检报告", comment: ""),
            "",
            String(format: NSLocalizedString(
                "分支 %@ · 生成于 %@ · 只基于文件树路径与大小，不下载内容。",
                comment: ""),
                escape(report.branch),
                formatter.string(from: report.generatedAt)),
            "",
            "## " + NSLocalizedString("汇总", comment: ""),
            "",
            "- " + String(format: NSLocalizedString(
                "文件 %lld 个 · 目录 %lld 个 · 合计 %@",
                comment: ""),
                report.fileCount, report.directoryCount,
                formatBytes(report.totalBytes)),
            "- " + String(format: NSLocalizedString(
                "单个文件大小中位数 %@ · 平均 %@",
                comment: ""),
                formatBytes(report.medianBytes),
                formatBytes(report.meanBytes)),
        ]
        if report.binaryBytes > 0 {
            lines.append("- " + String(format: NSLocalizedString(
                "二进制文件 %@", comment: ""),
                formatBytes(report.binaryBytes)))
        }
        if report.vendoredBytes > 0 {
            lines.append("- " + String(format: NSLocalizedString(
                "第三方目录 %@", comment: ""),
                formatBytes(report.vendoredBytes)))
        }
        lines += ["", "## " + NSLocalizedString("提醒项", comment: ""), ""]
        if report.findings.isEmpty {
            lines.append("- " + NSLocalizedString(
                "没有发现需要提醒的项目。", comment: ""))
        } else {
            for finding in report.findings {
                lines.append("- \(escape(findingText(finding)))")
            }
        }
        lines += ["", "## " + NSLocalizedString("分类清单", comment: ""), "",
                  "| " + NSLocalizedString("分类", comment: "")
                    + " | " + NSLocalizedString("文件数", comment: "")
                    + " | " + NSLocalizedString("合计", comment: "")
                    + " | " + NSLocalizedString("大小未知", comment: "")
                    + " | " + NSLocalizedString("第三方目录排除", comment: "")
                    + " |",
                  "| --- | ---: | ---: | ---: | ---: |"]
        for section in report.sections {
            lines.append("| \(escape(sectionTitle(section.code))) "
                + "| \(section.fileCount) "
                + "| \(formatBytes(section.totalBytes)) "
                + "| \(section.unknownSizeCount) "
                + "| \(section.vendoredExcluded) |")
        }
        if !report.largestFiles.isEmpty {
            lines += ["", "## " + NSLocalizedString("最大的文件", comment: ""),
                      ""]
            for file in report.largestFiles {
                lines.append("- `\(escape(file.path))` · "
                    + formatBytes(file.bytes))
            }
        }
        lines += ["", NSLocalizedString(
            "说明：按文件名与扩展名识别，同名普通文件可能误认；第三方目录里的文件未计入分类清单；Git LFS 文件在文件树里只是指针，真实体积不在内；提醒项是信号不是评分。",
            comment: ""), ""]
        return lines.joined(separator: "\n")
    }
}
