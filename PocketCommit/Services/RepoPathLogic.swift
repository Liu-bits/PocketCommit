import Foundation

/// 路径与命名体检纯逻辑：只看文件树路径，不下载内容。
/// 查的是克隆到 Windows / macOS 时真会出事的问题：
/// 大小写只差大小写的路径在不区分大小写的文件系统上会互相覆盖；
/// CON/PRN/AUX/NUL/COM1-9/LPT1-9 是 Windows 保留名，根本建不出来；
/// 组件以点或空格结尾在 Windows 上会被悄悄改名。
/// 其余（深路径、长路径、隐藏文件、空格与非 ASCII）只是事实统计，不冒充问题。
enum RepoPathLogic {

    struct PathItem: Identifiable, Hashable {
        var id: String { path }
        let path: String
        /// 目录层数：根目录文件为 0
        let depth: Int
        let bytes: Int64?
    }

    struct Summary: Hashable {
        var fileCount = 0
        var maxDepth = 0
        var deepestFiles: [PathItem] = []
        var longestPaths: [PathItem] = []
        var hiddenCount = 0
        var spaceCount = 0
        var nonASCIICount = 0
        /// 大小写折叠后撞车的路径组，每组至少 2 条，组内排序稳定
        var caseCollisionGroups: [[String]] = []
        var caseCollisionFileCount = 0
        /// Windows 保留名文件（任一路径组件命中）
        var reservedNameFiles: [String] = []
        /// 组件以点或空格结尾的文件
        var trailingDotOrSpaceFiles: [String] = []
        /// 单组件超过 100 字符或全路径超过 240 字符（旧工具/Windows 长路径风险）
        var veryLongPaths: [String] = []

        var problemCount: Int {
            caseCollisionFileCount + reservedNameFiles.count
                + trailingDotOrSpaceFiles.count
        }
    }

    static let windowsReservedNames: Set<String> = {
        var names: Set<String> = ["CON", "PRN", "AUX", "NUL"]
        for i in 1...9 {
            names.insert("COM\(i)")
            names.insert("LPT\(i)")
        }
        return names
    }()

    static func isReservedComponent(_ component: String) -> Bool {
        // Windows 按第一个点之前的部分判定：con.txt、aux.tar.gz 都算保留名
        let stem = component.split(separator: ".", maxSplits: 1,
                                   omittingEmptySubsequences: false)
            .first.map(String.init) ?? component
        // Windows 会剥掉组件结尾的点与空格再判定，CON .txt / CON. 同样建不出来
        let trimmed = stem.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return windowsReservedNames.contains(trimmed.uppercased())
    }

    static func hasTrailingDotOrSpace(_ path: String) -> Bool {
        path.split(separator: "/").contains { component in
            guard let last = component.last else { return false }
            // "." 与 ".." 不是真实文件名组件，不算
            if component == "." || component == ".." { return false }
            return last == "." || last == " "
        }
    }

    static func summarize(entries: [TreeEntry], limit: Int = 10) -> Summary {
        var summary = Summary()
        var items: [PathItem] = []
        var byFolded: [String: [String]] = [:]
        var seen: Set<String> = []

        for entry in entries where entry.type == "blob" {
            // 同路径重复条目只算一次，防计数与问题清单重复
            guard seen.insert(entry.path).inserted else { continue }
            let path = entry.path
            let components = path.split(separator: "/").map(String.init)
            guard !components.isEmpty else { continue }
            summary.fileCount += 1
            let depth = components.count - 1
            summary.maxDepth = max(summary.maxDepth, depth)
            items.append(PathItem(path: path, depth: depth,
                                  bytes: entry.size.map { Int64(max(0, $0)) }))
            if components.contains(where: { $0.hasPrefix(".") && $0.count > 1 }) {
                summary.hiddenCount += 1
            }
            if path.contains(" ") { summary.spaceCount += 1 }
            if path.unicodeScalars.contains(where: { $0.value > 127 }) {
                summary.nonASCIICount += 1
            }
            byFolded[path.lowercased(), default: []].append(path)
            if components.contains(where: isReservedComponent) {
                summary.reservedNameFiles.append(path)
            }
            if hasTrailingDotOrSpace(path) {
                summary.trailingDotOrSpaceFiles.append(path)
            }
            if path.count > 240 || components.contains(where: { $0.count > 100 }) {
                summary.veryLongPaths.append(path)
            }
        }

        summary.deepestFiles = Array(items.sorted {
            $0.depth != $1.depth ? $0.depth > $1.depth : $0.path < $1.path
        }.prefix(max(0, limit)))
        summary.longestPaths = Array(items.sorted {
            $0.path.count != $1.path.count
                ? $0.path.count > $1.path.count : $0.path < $1.path
        }.prefix(max(0, limit)))

        summary.caseCollisionGroups = byFolded.values
            .filter { Set($0).count > 1 }
            .map { Array(Set($0)).sorted() }
            .sorted { ($0.first ?? "") < ($1.first ?? "") }
        summary.caseCollisionFileCount = summary.caseCollisionGroups
            .reduce(0) { $0 + $1.count }
        summary.reservedNameFiles.sort()
        summary.trailingDotOrSpaceFiles.sort()
        summary.veryLongPaths.sort()
        return summary
    }
}
