import Foundation

/// 数据文件清单纯逻辑：只看文件树路径与大小，不下载内容。
/// 配置文件（yaml/toml 等）与数据库二进制各有专门清单，这里不重复计。
/// 口径如实：按扩展名识别，改名文件会误认/漏认；.json 既可能是
/// 数据也可能是配置，只按数据报数并在界面明说；备份/文档后缀
/// （.csv.bak、data.md）不冒充数据文件；第三方目录单独计数；
/// 大小缺失不按 0；LFS 文件在树里只是指针，真实体积看不到。
enum RepoDataFilesLogic {

    enum Category: String, Hashable, CaseIterable {
        case tabular     // 表格数据
        case structured  // 结构化文本数据
        case geo         // 地理数据
        case columnar    // 列式/大数据格式
        case dump        // SQL 转储
        case notebook    // 数据笔记本
    }

    struct DataFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let category: Category
        let format: String
        let bytes: Int64?
    }

    struct FormatGroup: Identifiable, Hashable {
        var id: String { format }
        let format: String
        let category: Category
        var files: [DataFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
    }

    struct Summary: Hashable {
        var groups: [FormatGroup] = []
        var fileCount = 0
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        var projectBytes: Int64 = 0
        var vendoredExcluded = 0
        var tabularCount = 0
        /// 超过 1 MB / 10 MB 的数据文件数（只是提醒）
        var over1MBCount = 0
        var over10MBCount = 0
        var largest: [DataFile] = []

        var percentOfProject: Int? {
            guard projectBytes > 0 else { return nil }
            return Int(totalBytes * 100 / projectBytes)
        }
    }

    static let formatCategory: [String: Category] = [
        "csv": .tabular, "tsv": .tabular, "psv": .tabular,
        "json": .structured, "jsonl": .structured, "ndjson": .structured,
        "xml": .structured,
        "geojson": .geo, "kml": .geo, "gpx": .geo, "shp": .geo,
        "topojson": .geo,
        "parquet": .columnar, "avro": .columnar, "orc": .columnar,
        "feather": .columnar, "arrow": .columnar,
        "sql": .dump,
        "ipynb": .notebook,
    ]

    /// 备份/文档/模板后缀：data.csv.bak 这类不算数据文件
    static let rejectedSuffixes: Set<String> = [
        "bak", "old", "orig", "tmp", "txt", "md", "sample", "example",
        "template", "tmpl", "dist",
    ]

    static func classify(path: String) -> (Category, String)? {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        if rejectedSuffixes.contains(ext) { return nil }
        // 本地化目录里的 json 是翻译文件，归本地化清单不重复计
        if ext == "json",
           RepoLocaleFilesLogic.classify(path: path) != nil {
            return nil
        }
        guard let category = formatCategory[ext] else { return nil }
        return (category, ext)
    }

    static func summarize(entries: [TreeEntry],
                          largestLimit: Int = 10) -> Summary {
        var summary = Summary()
        var byFormat: [String: FormatGroup] = [:]
        var all: [DataFile] = []
        var seen: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard seen.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            let vendored = dirs.contains {
                RepoCodeScanLogic.vendoredDirs.contains($0)
            }
            if vendored {
                if classify(path: entry.path) != nil {
                    summary.vendoredExcluded += 1
                }
                continue
            }
            if let size = entry.size {
                summary.projectBytes += Int64(max(size, 0))
            }
            guard let (category, format) = classify(path: entry.path)
            else { continue }
            let file = DataFile(
                path: entry.path, category: category, format: format,
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byFormat[format]
                ?? FormatGroup(format: format, category: category)
            group.files.append(file)
            byFormat[format] = group
            all.append(file)
            summary.fileCount += 1
            if category == .tabular { summary.tabularCount += 1 }
            if let bytes = file.bytes {
                summary.totalBytes += bytes
                if bytes > 1_024 * 1_024 { summary.over1MBCount += 1 }
                if bytes > 10 * 1_024 * 1_024 { summary.over10MBCount += 1 }
            } else {
                summary.unknownSizeCount += 1
            }
        }
        summary.groups = byFormat.values.map { group in
            var group = group
            group.files.sort {
                ($0.bytes ?? -1) != ($1.bytes ?? -1)
                    ? ($0.bytes ?? -1) > ($1.bytes ?? -1)
                    : $0.path < $1.path
            }
            return group
        }.sorted {
            $0.totalBytes != $1.totalBytes
                ? $0.totalBytes > $1.totalBytes
                : $0.format < $1.format
        }
        summary.largest = Array(all.sorted {
            ($0.bytes ?? -1) != ($1.bytes ?? -1)
                ? ($0.bytes ?? -1) > ($1.bytes ?? -1)
                : $0.path < $1.path
        }.prefix(max(0, largestLimit)))
        return summary
    }
}

/// 本地化/翻译文件清单纯逻辑：按约定扩展名与目录识别，
/// 语言代码从路径近似提取（zh-Hans.lproj、values-zh-rCN、
/// messages_ja.properties、app_zh.arb、locales/en.json），
/// 提取不到就只报文件不猜语言。不读内容、不判断翻译完成度。
enum RepoLocaleFilesLogic {

    struct LocaleFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let format: String
        /// 从路径提取的语言代码，提取不到为 nil
        let locale: String?
        let bytes: Int64?
    }

    struct FormatGroup: Identifiable, Hashable {
        var id: String { format }
        let format: String
        var files: [LocaleFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
    }

    struct Summary: Hashable {
        var groups: [FormatGroup] = []
        var fileCount = 0
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        var projectBytes: Int64 = 0
        var vendoredExcluded = 0
        /// 提取到的语言代码（去重排序，大小写统一小写比较）
        var locales: [String] = []
        var unknownLocaleCount = 0
        var largest: [LocaleFile] = []

        var localeCount: Int { locales.count }
        var percentOfProject: Int? {
            guard projectBytes > 0 else { return nil }
            return Int(totalBytes * 100 / projectBytes)
        }
    }

    /// 专用本地化扩展名
    static let formats: Set<String> = [
        "xcstrings", "strings", "stringsdict", "po", "pot", "arb",
        "resx", "xliff", "xlf",
    ]

    /// 常见语言代码形态：2-3 字母，可带 -Hans/-CN/_CN/-419 等后缀
    static func isLocaleCode(_ raw: String) -> Bool {
        let parts = raw.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map(String.init)
        guard let first = parts.first, (2...3).contains(first.count),
              first.allSatisfy({ $0.isLetter && $0.isASCII }) else {
            return false
        }
        // en / zh-Hans / zh-CN / es-419 / pt-BR / zh-Hans-CN 认；
        // en-us-x 这类末段一位不认
        guard parts.count <= 3 else { return false }
        if parts.count >= 2 {
            let second = parts[1]
            let ok = (2...4).contains(second.count)
                && second.allSatisfy {
                    $0.isLetter && $0.isASCII || $0.isNumber
                }
            guard ok else { return false }
        }
        if parts.count == 3 {
            let third = parts[2]
            let ok = (third.count == 2
                        && third.allSatisfy { $0.isLetter && $0.isASCII })
                || (third.count == 3 && third.allSatisfy(\.isNumber))
            guard ok else { return false }
        }
        return true
    }

    static func classify(path: String) -> (format: String, locale: String?)? {
        let components = path.split(separator: "/").map(String.init)
        guard let name = components.last else { return nil }
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        let dirs = components.dropLast().map { $0.lowercased() }

        // Android：res/values-zh-rCN/strings.xml（values 本身是默认语言）
        if lower == "strings.xml" || lower == "plurals.xml" {
            for dir in dirs.reversed() where dir.hasPrefix("values") {
                if dir == "values" { return ("android-xml", nil) }
                if dir.hasPrefix("values-") {
                    let rest = String(dir.dropFirst("values-".count))
                    // values-zh-rCN → zh-CN；values-b+zh+Hans+CN
                    // 是 BCP47 写法 → zh-Hans-CN；values-night
                    // 这类限定符不算语言
                    let code: String
                    if rest.hasPrefix("b+") {
                        code = String(rest.dropFirst(2))
                            .replacingOccurrences(of: "+", with: "-")
                    } else {
                        code = rest.replacingOccurrences(
                            of: "-r", with: "-")
                    }
                    if isLocaleCode(code),
                       knownLanguages.contains(
                        String(code.split(separator: "-").first ?? "")) {
                        return ("android-xml", code)
                    }
                    return ("android-xml", nil)
                }
            }
            return nil
        }

        if formats.contains(ext) {
            return (ext, localeHint(path: path, name: name, dirs: dirs))
        }

        // Java messages_ja.properties / messages.properties
        if ext == "properties" {
            let stem = (lower as NSString).deletingPathExtension
            if stem == "messages" || stem.hasPrefix("messages_")
                || stem.hasPrefix("messages-") {
                return ("properties",
                        localeHint(path: path, name: name, dirs: dirs))
            }
            return nil
        }

        // locales/en.json、i18n/zh-Hans.json 这类目录约定
        if ext == "json" {
            let stem = (name as NSString).deletingPathExtension
            let inLocaleDir = dirs.contains {
                ["locales", "locale", "i18n", "l10n", "translations",
                 "lang", "langs"].contains($0)
            }
            if inLocaleDir, isLocaleCode(stem),
               knownLanguages.contains(
                String(stem.lowercased()
                    .split(whereSeparator: { $0 == "-" || $0 == "_" })
                    .first ?? "")) {
                return ("json", stem)
            }
            // locales/en/common.json：语言在目录段里
            if inLocaleDir {
                for dir in dirs.reversed()
                where isLocaleCode(dir)
                    && knownLanguages.contains(
                        String(dir.split(separator: "-").first ?? "")) {
                    return ("json", dir)
                }
            }
            return nil
        }
        return nil
    }

    /// 文件名后缀提取时认的常见语言代码，防 my_app.po 把 app 当语言
    static let knownLanguages: Set<String> = [
        "zh", "en", "ja", "ko", "fr", "de", "es", "pt", "ru", "it",
        "nl", "ar", "hi", "bn", "ta", "te", "mr", "ur", "fa", "tr",
        "pl", "uk", "cs", "sk", "hu", "ro", "bg", "el", "sv", "da",
        "fi", "nb", "nn", "no", "id", "ms", "th", "vi", "fil", "he",
        "ca", "hr", "sr", "sl", "lt", "lv", "et", "ga", "cy", "eu",
    ]

    static func localeHint(path: String, name: String,
                           dirs: [String]) -> String? {
        // zh-Hans.lproj/Localizable.strings
        for dir in dirs.reversed() where dir.hasSuffix(".lproj") {
            let code = String(dir.dropLast(".lproj".count))
            if code == "base" { return nil }
            if isLocaleCode(code),
               knownLanguages.contains(
                String(code.split(separator: "-").first ?? "")) {
                return code
            }
        }
        // app_zh.arb / messages_ja.properties / en.po / zh-Hans.xcstrings
        let stem = (name as NSString).deletingPathExtension
        // app.po/api.po 的 stem 是普通词不是语言，须是已知语言开头
        if isLocaleCode(stem),
           knownLanguages.contains(
            String(stem.lowercased()
                .split(whereSeparator: { $0 == "-" || $0 == "_" })
                .first ?? "")) {
            return stem
        }
        for separator in ["_", "-", "."] {
            if let range = stem.range(of: separator, options: .backwards) {
                let tail = String(stem[range.upperBound...])
                // app_zh_CN 先取最后两段 zh-CN，尾段 CN 不单独成码
                let head = String(stem[..<range.lowerBound])
                if let inner = head.range(of: separator,
                                          options: .backwards) {
                    let two = String(head[inner.upperBound...])
                        + "-" + tail
                    let lang = String(head[inner.upperBound...])
                        .lowercased()
                    if knownLanguages.contains(lang),
                       isLocaleCode(two) { return two }
                }
                if knownLanguages.contains(tail.lowercased()),
                   isLocaleCode(tail) { return tail }
            }
        }
        return nil
    }

    static func summarize(entries: [TreeEntry],
                          largestLimit: Int = 10) -> Summary {
        var summary = Summary()
        var byFormat: [String: FormatGroup] = [:]
        var all: [LocaleFile] = []
        var localeSet: Set<String> = []
        var seen: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard seen.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            let vendored = dirs.contains {
                RepoCodeScanLogic.vendoredDirs.contains($0)
            }
            if vendored {
                if classify(path: entry.path) != nil {
                    summary.vendoredExcluded += 1
                }
                continue
            }
            if let size = entry.size {
                summary.projectBytes += Int64(max(size, 0))
            }
            guard let (format, locale) = classify(path: entry.path)
            else { continue }
            let file = LocaleFile(
                path: entry.path, format: format, locale: locale,
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byFormat[format] ?? FormatGroup(format: format)
            group.files.append(file)
            byFormat[format] = group
            all.append(file)
            summary.fileCount += 1
            if let locale {
                localeSet.insert(locale.lowercased())
            } else {
                summary.unknownLocaleCount += 1
            }
            if let bytes = file.bytes {
                summary.totalBytes += bytes
            } else {
                summary.unknownSizeCount += 1
            }
        }
        summary.locales = localeSet.sorted()
        summary.groups = byFormat.values.map { group in
            var group = group
            group.files.sort {
                ($0.bytes ?? -1) != ($1.bytes ?? -1)
                    ? ($0.bytes ?? -1) > ($1.bytes ?? -1)
                    : $0.path < $1.path
            }
            return group
        }.sorted {
            $0.totalBytes != $1.totalBytes
                ? $0.totalBytes > $1.totalBytes
                : $0.format < $1.format
        }
        summary.largest = Array(all.sorted {
            ($0.bytes ?? -1) != ($1.bytes ?? -1)
                ? ($0.bytes ?? -1) > ($1.bytes ?? -1)
                : $0.path < $1.path
        }.prefix(max(0, largestLimit)))
        return summary
    }
}
