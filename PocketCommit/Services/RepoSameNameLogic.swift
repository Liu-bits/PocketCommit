import Foundation

/// 同名文件分布纯逻辑：只看已拉到的文件树，不下载内容。
/// 两种口径分开报：大小写敏感的同名组（README.md 与
/// README.md），和大小写折叠后撞名的冲突组（Readme.md 与
/// README.md 折叠后同名，在大小写不敏感的文件系统上会互相
/// 覆盖）。同名不等于内容重复，内容相同看重复文件段，
/// 界面页脚明说。常见约定名（index/README/__init__.py 等）
/// 只标记不豁免，照样进清单。第三方目录单独标记计数。
enum RepoSameNameLogic {

    struct FileItem: Identifiable, Hashable {
        let path: String
        /// 大小未知为 nil，不计入合计；负数已钳到 0
        let bytes: Int64?
        let vendored: Bool
        var id: String { path }
    }

    struct Group: Identifiable, Hashable {
        /// 敏感口径是文件名原样；折叠冲突组是折叠后的名字
        let name: String
        /// 组内出现过的不同拼写（敏感组恒为 [name]，
        /// 折叠冲突组至少两种）
        let variantNames: [String]
        /// 组内文件，大在前、大小未知排最后
        let files: [FileItem]
        var count: Int { files.count }
        /// 已知大小合计，大小未知的另报数
        let totalBytes: Int64
        let unknownSizeCount: Int
        /// 所在目录数，根目录算一个
        let directoryCount: Int
        /// 最大一份的路径；全部大小未知时为 nil，不猜
        let largestPath: String?
        let vendoredCount: Int
        /// 常见约定名只标记，不豁免
        let isCommonName: Bool
        /// 敏感组是否另有大小写变体（折叠冲突组恒 true）
        let hasCaseVariant: Bool
        var id: String { name }
    }

    struct Summary: Hashable {
        var totalFiles = 0
        /// 大小写敏感同名组（出现 ≥2 次），份数再总大小排序
        var groups: [Group] = []
        /// 大小写折叠冲突组（折叠后同名但拼写不止一种）
        var caseConflicts: [Group] = []
        /// 敏感同名组涉及的文件总数
        var groupedFileCount = 0
        var conflictFileCount = 0
        var vendoredInGroups = 0
        var commonGroupCount = 0
        var submoduleCount = 0
        var directoryCount = 0
    }

    /// 常见约定名（小写比对）：只标记不豁免
    static let commonNames: Set<String> = [
        "readme", "readme.md", "readme.txt", "readme.rst",
        "license", "licence", "license.md", "licence.md",
        "copying", "changelog.md", "contributing.md",
        "__init__.py", "conftest.py", "setup.py",
        "mod.rs", "lib.rs", "main.rs", "main.go", "main.py",
        "main.swift", "main.c", "main.cpp", "main.java",
        "package.json", "tsconfig.json", ".gitignore",
        ".gitkeep", "makefile", "dockerfile", "go.mod",
        "cargo.toml", "podfile", "gemfile",
        "requirements.txt", "styles.css", "style.css",
    ]

    /// index./main./readme./license./utils. 等前缀也算约定名
    static let commonPrefixes = [
        "index.", "main.", "readme.", "license.", "licence.",
        "utils.", "helpers.", "types.", "constants.", "config.",
        "app.",
    ]

    static func isCommonName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if commonNames.contains(lower) { return true }
        return commonPrefixes.contains { lower.hasPrefix($0) }
    }

    private struct Raw {
        var files: [FileItem] = []
        var directories: Set<String> = []
        var variantNames: Set<String> = []
    }

    private static func makeGroup(name: String, raw: Raw,
                                  hasCaseVariant: Bool) -> Group {
        let files = raw.files.sorted { a, b in
            switch (a.bytes, b.bytes) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.path < b.path
            }
        }
        return Group(
            name: name,
            variantNames: raw.variantNames.sorted(),
            files: files,
            totalBytes: files.reduce(0) { $0 + ($1.bytes ?? 0) },
            unknownSizeCount: files.filter { $0.bytes == nil }.count,
            directoryCount: raw.directories.count,
            largestPath: files.first { $0.bytes != nil }?.path,
            vendoredCount: files.filter(\.vendored).count,
            isCommonName: isCommonName(name),
            hasCaseVariant: hasCaseVariant)
    }

    private static func groupOrder(_ a: Group, _ b: Group) -> Bool {
        if a.count != b.count { return a.count > b.count }
        if a.totalBytes != b.totalBytes {
            return a.totalBytes > b.totalBytes
        }
        return a.name < b.name
    }

    static func analyze(entries: [TreeEntry]) -> Summary {
        var result = Summary()
        var seenPaths: Set<String> = []
        var exact: [String: Raw] = [:]
        var folded: [String: Raw] = [:]

        for entry in entries {
            guard seenPaths.insert(entry.path).inserted else {
                continue
            }
            let mode = entry.mode?
                .trimmingCharacters(in: .whitespaces)
            if entry.isDirectory || mode == "040000" {
                result.directoryCount += 1
                continue
            }
            if entry.type == "commit" || mode == "160000" {
                result.submoduleCount += 1
                continue
            }
            // 只认 blob：其它 type 不算文件
            guard entry.type == "blob" else { continue }
            let name = (entry.path as NSString).lastPathComponent
            guard !name.isEmpty, name != "/" else { continue }
            result.totalFiles += 1
            let item = FileItem(
                path: entry.path,
                bytes: entry.size.map { Int64(max($0, 0)) },
                vendored: RepoModeFilesLogic.isVendored(entry.path))
            let directory = (entry.path as NSString)
                .deletingLastPathComponent
            func add(to table: inout [String: Raw], key: String) {
                var raw = table[key] ?? Raw()
                raw.files.append(item)
                raw.directories.insert(directory)
                raw.variantNames.insert(name)
                table[key] = raw
            }
            add(to: &exact, key: name)
            add(to: &folded, key: name.lowercased())
        }

        // 折叠冲突：折叠后同名且拼写不止一种
        result.caseConflicts = folded
            .filter { $0.value.variantNames.count >= 2 }
            .map { makeGroup(name: $0.key, raw: $0.value,
                             hasCaseVariant: true) }
            .sorted(by: groupOrder)
        result.conflictFileCount = result.caseConflicts
            .reduce(0) { $0 + $1.count }
        let conflictNames = Set(result.caseConflicts
            .flatMap(\.variantNames))

        result.groups = exact
            .filter { $0.value.files.count >= 2 }
            .map { makeGroup(
                name: $0.key, raw: $0.value,
                hasCaseVariant: conflictNames.contains($0.key)) }
            .sorted(by: groupOrder)
        result.groupedFileCount = result.groups
            .reduce(0) { $0 + $1.count }
        result.vendoredInGroups = result.groups
            .reduce(0) { $0 + $1.vendoredCount }
        result.commonGroupCount = result.groups
            .filter(\.isCommonName).count
        return result
    }
}
