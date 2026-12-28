import Foundation

/// 生成文件/系统垃圾清单纯逻辑：只看文件树路径与大小，
/// 不下载内容。识别的是「通常不该提交进仓库」的生成物：
/// 系统垃圾（.DS_Store/Thumbs.db）、Python 缓存、构建中间
/// 产物、临时/备份文件、覆盖率与编辑器状态文件。
/// 口径如实：这是按名字猜的，个别文件可能是故意提交的
/// （如测试夹具里的 .log、故意保留的 .pdb），界面明说
/// 先确认再删；第三方目录里的也计入但单独标记；
/// 大小未知计数不计体积；同路径去重、子模块不算文件。
enum RepoGeneratedFilesLogic {

    enum Category: String, CaseIterable, Hashable {
        case systemJunk
        case pythonCache
        case buildOutput
        case tempBackup
        case coverage
        case editorState
    }

    struct Group: Identifiable, Hashable {
        let category: Category
        var id: Category { category }
        var files = 0
        var bytes: Int64 = 0
        var unknownSizeCount = 0
        var vendoredFiles = 0
        var vendoredBytes: Int64 = 0
        var largestPath: String?
        var largestBytes: Int64 = 0
        /// 该类文件路径，按大小降序（未知大小排后），上限 20
        var paths: [String] = []
    }

    struct Summary: Hashable {
        /// 有文件的类别，按体积降序、同体积按文件数再按类别定序
        var groups: [Group] = []
        var fileCount = 0
        var generatedCount = 0
        var totalBytes: Int64 = 0
        var generatedBytes: Int64 = 0
        var unknownSizeCount = 0
        var submoduleCount = 0
        var vendoredFiles = 0
        var vendoredBytes: Int64 = 0

        /// 生成物占全部已知体积的比例；总量为 0 时 nil 不编造
        var generatedShare: Double? {
            guard totalBytes > 0 else { return nil }
            return min(1, Double(generatedBytes) / Double(totalBytes))
        }
        var clean: Bool { generatedCount == 0 }
    }

    static let systemNames: Set<String> = [
        ".ds_store", "thumbs.db", "ehthumbs.db", "desktop.ini",
        ".appledouble", ".lsoverride", ".spotlight-v100",
        ".trashes", ".fseventsd", ".documentrevisions-v100",
        ".temporaryitems", ".apdisk",
    ]
    static let systemDirs: Set<String> = [
        "$recycle.bin", "system volume information",
    ]
    static let pythonDirs: Set<String> = [
        "__pycache__", ".pytest_cache", ".mypy_cache",
        ".ruff_cache", ".tox",
    ]
    static let buildDirs: Set<String> = [
        ".build", "deriveddata", ".next", ".nuxt", ".turbo",
        ".parcel-cache", ".gradle", ".cxx", ".angular",
        ".svelte-kit", ".astro",
    ]
    static let coverageDirs: Set<String> = [
        "htmlcov", ".nyc_output",
    ]
    static let editorDirs: Set<String> = [".vs"]

    /// 文件属于哪类生成物；不属于返回 nil。
    /// 目录段命中按目录类别算，文件名/扩展名命中同理；
    /// 优先级：系统 > Python > 覆盖率 > 构建 > 编辑器 > 临时，
    /// 避免 __pycache__/x.pyc 这类双命中重复计。
    static func category(path: String) -> Category? {
        let segments = path.split(separator: "/").map(String.init)
        guard let name = segments.last else { return nil }
        let lowerName = name.lowercased()
        let dirs = segments.dropLast().map { $0.lowercased() }

        if systemNames.contains(lowerName)
            || dirs.contains(where: { systemDirs.contains($0) })
            || lowerName.hasPrefix("._") {
            return .systemJunk
        }
        if dirs.contains(where: { pythonDirs.contains($0) })
            || [".pyc", ".pyo", ".pyd"].contains(
                where: { lowerName.hasSuffix($0) }) {
            return .pythonCache
        }
        if dirs.contains(where: { coverageDirs.contains($0) })
            || lowerName == ".coverage"
            || lowerName.hasPrefix(".coverage.") {
            return .coverage
        }
        if dirs.contains(where: { buildDirs.contains($0) })
            || dirs.contains(where: { $0.hasSuffix(".dsym") })
            || [".class", ".o", ".obj", ".ilk", ".exp", ".pdb",
                ".idb", ".pch", ".gch"].contains(
                where: { lowerName.hasSuffix($0) }) {
            return .buildOutput
        }
        if dirs.contains(where: { editorDirs.contains($0) })
            || [".suo", ".user", ".swp", ".swo", ".swn"].contains(
                where: { lowerName.hasSuffix($0) }) {
            return .editorState
        }
        if [".tmp", ".temp", ".bak", ".backup", ".old", ".orig",
            ".rej", ".log"].contains(
                where: { lowerName.hasSuffix($0) })
            || lowerName.hasSuffix("~") {
            return .tempBackup
        }
        return nil
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        var byCategory: [Category: Group] = [:]
        var pathsByCategory: [Category: [(path: String, bytes: Int64?)]] = [:]
        var seenFiles: Set<String> = []
        var seenSubmodules: Set<String> = []

        for entry in entries {
            if entry.isDirectory { continue }
            guard entry.type == "blob" else {
                if seenSubmodules.insert(entry.path).inserted {
                    summary.submoduleCount += 1
                }
                continue
            }
            guard seenFiles.insert(entry.path).inserted else { continue }
            summary.fileCount += 1
            let bytes = entry.size.map { Int64(max($0, 0)) }
            if let bytes { summary.totalBytes += bytes }
            guard let category = category(path: entry.path) else {
                continue
            }
            summary.generatedCount += 1
            var group = byCategory[category] ?? Group(category: category)
            group.files += 1
            let vendored = entry.path.split(separator: "/")
                .dropLast().contains {
                    RepoCodeScanLogic.vendoredDirs
                        .contains($0.lowercased())
                }
            if vendored {
                group.vendoredFiles += 1
                summary.vendoredFiles += 1
            }
            if let bytes {
                group.bytes += bytes
                summary.generatedBytes += bytes
                if vendored {
                    group.vendoredBytes += bytes
                    summary.vendoredBytes += bytes
                }
                if group.largestPath == nil
                    || bytes > group.largestBytes {
                    group.largestPath = entry.path
                    group.largestBytes = bytes
                }
            } else {
                group.unknownSizeCount += 1
                summary.unknownSizeCount += 1
            }
            pathsByCategory[category, default: []]
                .append((entry.path, bytes))
            byCategory[category] = group
        }

        summary.groups = byCategory.values.map { group in
            var group = group
            group.paths = (pathsByCategory[group.category] ?? [])
                .sorted {
                    switch ($0.bytes, $1.bytes) {
                    case let (a?, b?) where a != b: return a > b
                    case (_?, nil): return true
                    case (nil, _?): return false
                    default: return $0.path < $1.path
                    }
                }
                .prefix(20).map(\.path)
            return group
        }.sorted {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            if $0.files != $1.files { return $0.files > $1.files }
            return $0.category.rawValue < $1.category.rawValue
        }
        return summary
    }
}
