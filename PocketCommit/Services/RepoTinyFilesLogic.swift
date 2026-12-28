import Foundation

/// 空文件与极小文件清理建议纯逻辑：只看文件树路径与大小，
/// 不下载内容。空文件不占体积，清理价值在减少噪音与
/// 发现占位残留；很多空文件是故意的（.gitkeep 占位、
/// Python 包标记 __init__.py、py.typed），必须与
/// 「该看看的」分开报，绝不一刀切建议删除。
/// 同目录已有其它文件时 .gitkeep 占位已多余，可删；
/// 空 README/LICENSE 多半是建仓残留，值得提醒补内容或删。
/// 极小文件（1...64 字节）多为版本号/开关类配置，
/// 本身正常，只报数量与同名同大小的疑似复制。
enum RepoTinyFilesLogic {

    /// 极小文件上限（含）；版本号、开关类配置多在此内
    static let tinyLimit: Int64 = 64
    /// 空文件多到这个数才报「偏多」建议
    static let manyEmptyThreshold = 20

    enum EmptyKind: String, CaseIterable, Hashable {
        /// .gitkeep/.keep 占位，且目录里没有其它文件（有用）
        case placeholder
        /// .gitkeep/.keep 占位，但目录已有其它文件（多余）
        case redundantPlaceholder
        /// __init__.py / py.typed 等包标记（空着正常）
        case packageMarker
        /// 空 README/LICENSE 等重要文档（多半残留）
        case emptyImportantDoc
        /// 其它空文件（逐个看看）
        case other
    }

    struct Group: Identifiable, Hashable {
        let kind: EmptyKind
        var id: EmptyKind { kind }
        var files = 0
        var vendoredFiles = 0
        /// 该类路径，按路径排序，上限 20
        var paths: [String] = []
    }

    /// 同名同大小的极小文件组（疑似复制粘贴的配置）
    struct TinyDuplicate: Identifiable, Hashable {
        var id: String { "\(name)-\(bytes)" }
        let name: String
        let bytes: Int64
        var paths: [String] = []
    }

    struct Summary: Hashable {
        var groups: [Group] = []
        var knownFiles = 0
        var emptyFiles = 0
        var tinyFiles = 0
        var tinyBytes: Int64 = 0
        var unknownSizeCount = 0
        var submoduleCount = 0
        var vendoredEmptyFiles = 0
        /// 空文件最多的目录（根目录记空串）与个数；无空文件为 nil
        var busiestEmptyDirectory: String?
        var busiestEmptyCount = 0
        /// 同名同大小极小文件组，按个数降序
        var tinyDuplicates: [TinyDuplicate] = []
        /// 稳定建议代码，界面负责翻译；无建议为空
        var adviceCodes: [String] = []

        var emptyShare: Double? {
            guard knownFiles > 0 else { return nil }
            return Double(emptyFiles) / Double(knownFiles)
        }
        var redundantPlaceholders: Int {
            groups.first { $0.kind == .redundantPlaceholder }?.files ?? 0
        }
        var emptyImportantDocs: Int {
            groups.first { $0.kind == .emptyImportantDoc }?.files ?? 0
        }
    }

    private static let placeholderNames: Set<String> = [
        ".gitkeep", ".keep", ".gitignore.keep",
    ]
    private static let packageMarkerNames: Set<String> = [
        "__init__.py", "py.typed", "__init__.pyi",
    ]
    private static let importantDocNames: Set<String> = [
        "readme", "readme.md", "readme.txt", "readme.rst",
        "license", "license.md", "license.txt", "licence",
        "copying", "changelog", "changelog.md", "contributing.md",
        "code_of_conduct.md", "security.md",
    ]

    static func analyze(entries: [TreeEntry]) -> Summary {
        var result = Summary()
        var seenPaths: Set<String> = []
        var blobs: [(path: String, bytes: Int64)] = []
        // 每个目录直属文件数（判 .gitkeep 是否多余）
        var directoryFileCounts: [String: Int] = [:]

        for entry in entries {
            guard seenPaths.insert(entry.path).inserted else { continue }
            if entry.isDirectory { continue }
            guard entry.type == "blob" else {
                result.submoduleCount += 1
                continue
            }
            // 兄弟文件计数不看大小：大小未知的兄弟文件同样
            // 让 .gitkeep 占位变多余，不能漏算
            directoryFileCounts[directory(of: entry.path), default: 0] += 1
            guard let size = entry.size else {
                result.unknownSizeCount += 1
                continue
            }
            let bytes = Int64(max(size, 0))
            result.knownFiles += 1
            blobs.append((entry.path, bytes))
        }

        var groups: [EmptyKind: Group] = [:]
        var emptyByDirectory: [String: Int] = [:]
        var tinyByNameSize: [String: TinyDuplicate] = [:]

        for blob in blobs {
            let name = (blob.path as NSString).lastPathComponent
            let lower = name.lowercased()
            let vendored = isVendored(blob.path)
            if blob.bytes == 0 {
                result.emptyFiles += 1
                if vendored { result.vendoredEmptyFiles += 1 }
                emptyByDirectory[directory(of: blob.path), default: 0] += 1
                let kind: EmptyKind
                if placeholderNames.contains(lower) {
                    let siblings = directoryFileCounts[
                        directory(of: blob.path)] ?? 1
                    kind = siblings > 1
                        ? .redundantPlaceholder : .placeholder
                } else if packageMarkerNames.contains(lower) {
                    kind = .packageMarker
                } else if isImportantDoc(lower) {
                    kind = .emptyImportantDoc
                } else {
                    kind = .other
                }
                var group = groups[kind] ?? Group(kind: kind)
                group.files += 1
                if vendored { group.vendoredFiles += 1 }
                group.paths.append(blob.path)
                groups[kind] = group
            } else if blob.bytes <= tinyLimit {
                result.tinyFiles += 1
                result.tinyBytes += blob.bytes
                let key = "\(lower)-\(blob.bytes)"
                var duplicate = tinyByNameSize[key]
                    ?? TinyDuplicate(name: name, bytes: blob.bytes)
                duplicate.paths.append(blob.path)
                tinyByNameSize[key] = duplicate
            }
        }

        result.groups = EmptyKind.allCases.compactMap { kind in
            guard var group = groups[kind], group.files > 0 else {
                return nil
            }
            // 先排序再截断，保证展示的是路径序前 20 个，
            // 不是文件树返回顺序里先到的 20 个
            group.paths = Array(group.paths.sorted().prefix(20))
            return group
        }
        if let busiest = emptyByDirectory.max(by: {
            $0.value != $1.value
                ? $0.value < $1.value : $0.key > $1.key
        }) {
            result.busiestEmptyDirectory = busiest.key
            result.busiestEmptyCount = busiest.value
        }
        result.tinyDuplicates = tinyByNameSize.values
            .filter { $0.paths.count >= 3 }
            .map { duplicate in
                var copy = duplicate
                copy.paths.sort()
                return copy
            }
            .sorted {
                if $0.paths.count != $1.paths.count {
                    return $0.paths.count > $1.paths.count
                }
                if $0.name != $1.name { return $0.name < $1.name }
                return $0.bytes < $1.bytes
            }

        if result.redundantPlaceholders > 0 {
            result.adviceCodes.append("redundantPlaceholders")
        }
        if result.emptyImportantDocs > 0 {
            result.adviceCodes.append("emptyImportantDocs")
        }
        if result.emptyFiles >= manyEmptyThreshold {
            result.adviceCodes.append("manyEmptyFiles")
        }
        if !result.tinyDuplicates.isEmpty {
            result.adviceCodes.append("tinyDuplicates")
        }
        return result
    }

    /// 空重要文档判定：精确名之外认语言变体与许可证后缀
    /// （README.zh-CN.md、LICENSE-MIT、CHANGELOG.rst），
    /// 但 readme.py、license-checker 这类源码/工具名不算。
    private static func isImportantDoc(_ lower: String) -> Bool {
        if importantDocNames.contains(lower) { return true }
        let sourceSuffixes = [".py", ".swift", ".js", ".ts", ".go",
                              ".rs", ".java", ".c", ".cpp", ".h",
                              ".sh", ".rb", ".php", ".json",
                              ".yml", ".yaml", ".toml"]
        if sourceSuffixes.contains(where: { lower.hasSuffix($0) }) {
            return false
        }
        for base in ["readme", "changelog", "contributing",
                     "code_of_conduct", "security"] {
            if lower.hasPrefix(base + ".")
                || lower.hasPrefix(base + "-") {
                return true
            }
        }
        for base in ["license", "licence", "copying"] {
            if lower.hasPrefix(base + ".") { return true }
            if lower.hasPrefix(base + "-") {
                let hint = String(lower.dropFirst(base.count + 1))
                let known = ["mit", "apache", "gpl", "agpl", "lgpl",
                             "mpl", "bsd", "epl", "unlicense", "cc0"]
                return known.contains { hint.hasPrefix($0) }
            }
        }
        return false
    }

    private static func directory(of path: String) -> String {
        let parts = path.split(separator: "/")
        guard parts.count > 1 else { return "" }
        return parts.dropLast().joined(separator: "/")
    }

    private static func isVendored(_ path: String) -> Bool {
        path.split(separator: "/").dropLast().contains {
            RepoCodeScanLogic.vendoredDirs.contains($0.lowercased())
        }
    }
}
