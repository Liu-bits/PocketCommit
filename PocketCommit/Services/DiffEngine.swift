import Foundation

struct DiffLine: Identifiable {
    enum Kind { case context, added, removed }
    let id = UUID()
    let kind: Kind
    let text: String
}

/// 行级 diff（LCS），大文件自动降级为整段增删，避免卡死。
enum DiffEngine {
    /// 空字符串是 0 行（空文件），不是 1 行空行；nil 同样 0 行。
    private static func lines(of text: String?) -> [String] {
        guard let text, !text.isEmpty else { return [] }
        return text.components(separatedBy: "\n")
    }

    static func diff(original: String?, new: String?) -> [DiffLine] {
        // 空文件（nil 或 ""）是 0 行：两边都空直接无 diff，
        // 一边空另一边非空整段增/删，不走 LCS 以免空行变 context。
        if (original ?? "").isEmpty && (new ?? "").isEmpty { return [] }
        let oldLines = lines(of: original)
        let newLines = lines(of: new)
        if oldLines.isEmpty {
            return newLines.map { DiffLine(kind: .added, text: $0) }
        }
        if newLines.isEmpty {
            return oldLines.map { DiffLine(kind: .removed, text: $0) }
        }
        if original == nil {
            return newLines.map { DiffLine(kind: .added, text: $0) }
        }
        if new == nil {
            return oldLines.map { DiffLine(kind: .removed, text: $0) }
        }
        guard oldLines.count * newLines.count <= 400_000 else {
            return oldLines.map { DiffLine(kind: .removed, text: $0) }
                + newLines.map { DiffLine(kind: .added, text: $0) }
        }
        // LCS 动态规划
        let n = oldLines.count, m = newLines.count
        var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i][j] = oldLines[i] == newLines[j]
                    ? dp[i + 1][j + 1] + 1
                    : max(dp[i + 1][j], dp[i][j + 1])
            }
        }
        var result: [DiffLine] = []
        var i = 0, j = 0
        while i < n && j < m {
            if oldLines[i] == newLines[j] {
                result.append(DiffLine(kind: .context, text: oldLines[i])); i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                result.append(DiffLine(kind: .removed, text: oldLines[i])); i += 1
            } else {
                result.append(DiffLine(kind: .added, text: newLines[j])); j += 1
            }
        }
        while i < n { result.append(DiffLine(kind: .removed, text: oldLines[i])); i += 1 }
        while j < m { result.append(DiffLine(kind: .added, text: newLines[j])); j += 1 }
        // 只保留变更附近 3 行上下文，中间折叠
        return collapse(result, context: 3)
    }

    private static func collapse(_ lines: [DiffLine], context: Int) -> [DiffLine] {
        let changed = lines.indices.filter { lines[$0].kind != .context }
        guard !changed.isEmpty else { return [] }
        var keep = Set<Int>()
        for idx in changed {
            for k in max(0, idx - context)...min(lines.count - 1, idx + context) { keep.insert(k) }
        }
        var result: [DiffLine] = []
        var lastKept = -2
        for idx in lines.indices where keep.contains(idx) {
            if idx > lastKept + 1 {
                result.append(DiffLine(kind: .context, text: String(format: NSLocalizedString("⋯ 省略 %lld 行 ⋯", comment: ""), idx - lastKept - 1)))
            }
            result.append(lines[idx])
            lastKept = idx
        }
        return result
    }

    static func stats(original: String?, new: String?) -> (added: Int, removed: Int) {
        let lines = diff(original: original, new: new)
        return (lines.filter { $0.kind == .added }.count,
                lines.filter { $0.kind == .removed }.count)
    }
}
