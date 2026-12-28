import Foundation

// MARK: - 符号大纲筛选

/// 大纲筛选/统计纯逻辑：搜索多词 AND、按类型筛选、类型计数。
enum OutlineLogic {
    struct KindCount: Identifiable, Equatable {
        let kind: SymbolItem.Kind
        let count: Int
        var id: String { kind.rawValue }
    }

    /// 出现过的类型及个数，按首次出现顺序（界面 chips 顺序稳定）。
    static func kindCounts(_ symbols: [SymbolItem]) -> [KindCount] {
        var order: [SymbolItem.Kind] = []
        var counts: [SymbolItem.Kind: Int] = [:]
        for symbol in symbols {
            if counts[symbol.kind] == nil { order.append(symbol.kind) }
            counts[symbol.kind, default: 0] += 1
        }
        return order.map { KindCount(kind: $0, count: counts[$0] ?? 0) }
    }

    /// 按类型 + 关键词筛选。关键词多词 AND，匹配名字/父级/声明行，
    /// 大小写不敏感；空关键词只按类型筛。
    static func filtered(_ symbols: [SymbolItem], query: String,
                         kind: SymbolItem.Kind?) -> [SymbolItem] {
        let words = query.lowercased()
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return symbols.filter { symbol in
            if let kind, symbol.kind != kind { return false }
            guard !words.isEmpty else { return true }
            let haystack = [symbol.name, symbol.parentName ?? "", symbol.detail]
                .joined(separator: " ").lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    /// 某行所在的最近一个声明（行号不大于该行的最后一个符号）；
    /// 第一个符号之前返回 nil，不编造。
    static func symbol(atLine line: Int, in symbols: [SymbolItem]) -> SymbolItem? {
        symbols.last { $0.line <= line }
    }
}

// MARK: - 编辑器书签

/// 一条编辑器书签：记仓库/分支/路径/行号，另存该行代码片段，
/// 文件改动后靠片段重定位；只存本机，不含账号与令牌。
struct EditorBookmark: Codable, Identifiable, Equatable {
    let id: UUID
    let repoFullName: String
    let branch: String
    let path: String
    var line: Int
    var note: String
    var snippet: String
    let createdAt: Date

    var fileName: String { (path as NSString).lastPathComponent }
}

enum BookmarkLogic {
    static let limit = 500
    static let noteLimit = 200
    static let snippetLimit = 120

    static func normalizedNote(_ note: String) -> String {
        String(note.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(noteLimit))
    }

    static func normalizedSnippet(_ snippet: String) -> String {
        let firstLine = snippet.components(separatedBy: "\n").first ?? ""
        return String(firstLine.trimmingCharacters(in: .whitespaces)
            .prefix(snippetLimit))
    }

    /// 某文件第 line 行的片段（行号越界返回空，不编造）。
    static func snippet(atLine line: Int, in text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard line >= 1, line <= lines.count else { return "" }
        return normalizedSnippet(lines[line - 1])
    }

    static func isSameSpot(_ bookmark: EditorBookmark, repoFullName: String,
                           branch: String, path: String, line: Int) -> Bool {
        bookmark.repoFullName == repoFullName && bookmark.branch == branch
            && bookmark.path == path && bookmark.line == line
    }

    /// 新增或更新同一位置的书签（同位置不重复存，备注/片段以新的为准）；
    /// 行号非法原样返回；总数超上限丢最旧的。
    static func adding(repoFullName: String, branch: String, path: String,
                       line: Int, note: String, snippet: String,
                       to list: [EditorBookmark],
                       now: Date = Date()) -> [EditorBookmark] {
        guard line >= 1, !repoFullName.isEmpty, !path.isEmpty else { return list }
        var result = list
        if let index = result.firstIndex(where: {
            isSameSpot($0, repoFullName: repoFullName, branch: branch,
                       path: path, line: line)
        }) {
            result[index].note = normalizedNote(note)
            let cleaned = normalizedSnippet(snippet)
            if !cleaned.isEmpty { result[index].snippet = cleaned }
            return result
        }
        result.insert(EditorBookmark(
            id: UUID(), repoFullName: repoFullName, branch: branch, path: path,
            line: line, note: normalizedNote(note),
            snippet: normalizedSnippet(snippet), createdAt: now), at: 0)
        // 上限丢最旧：按创建时间排序再截，不靠数组恰好新在前
        // （旧版本存的数据顺序不可靠时也不会误删新书签）
        return Array(result.sorted { $0.createdAt > $1.createdAt }.prefix(limit))
    }

    static func removingSpot(repoFullName: String, branch: String, path: String,
                             line: Int, from list: [EditorBookmark])
        -> [EditorBookmark] {
        list.filter {
            !isSameSpot($0, repoFullName: repoFullName, branch: branch,
                        path: path, line: line)
        }
    }

    static func containsSpot(repoFullName: String, branch: String, path: String,
                             line: Int, in list: [EditorBookmark]) -> Bool {
        list.contains {
            isSameSpot($0, repoFullName: repoFullName, branch: branch,
                       path: path, line: line)
        }
    }

    /// 某文件的书签，按行号升序。
    static func forFile(repoFullName: String, branch: String, path: String,
                        in list: [EditorBookmark]) -> [EditorBookmark] {
        list.filter {
            $0.repoFullName == repoFullName && $0.branch == branch && $0.path == path
        }.sorted { $0.line < $1.line }
    }

    /// 靠片段在当前文本里重定位：找修剪后与片段完全一致的行，
    /// 多处命中取离原行号最近的；片段为空或找不到返回 nil（界面退回原行号）。
    static func relocatedLine(of bookmark: EditorBookmark,
                              in text: String) -> Int? {
        let target = normalizedSnippet(bookmark.snippet)
        guard !target.isEmpty else { return nil }
        var best: Int?
        for (index, raw) in text.components(separatedBy: "\n").enumerated() {
            // 片段存时截断到 snippetLimit，长行修剪后更长：
            // 按片段长度比前缀，否则长行书签永远重定位不到
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard String(trimmed.prefix(target.count)) == target,
                  trimmed.count == target.count || target.count >= snippetLimit
            else { continue }
            let candidate = index + 1
            if let current = best {
                if abs(candidate - bookmark.line) < abs(current - bookmark.line) {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }
        return best
    }
}

@MainActor
final class BookmarkStore: ObservableObject {
    static let shared = BookmarkStore()
    @Published private(set) var items: [EditorBookmark] = []

    private let defaults: UserDefaults
    private let key = "editorBookmarks.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([EditorBookmark].self, from: data) {
            items = decoded
        }
    }

    func add(repoFullName: String, branch: String, path: String,
             line: Int, note: String, snippet: String) {
        items = BookmarkLogic.adding(
            repoFullName: repoFullName, branch: branch, path: path, line: line,
            note: note, snippet: snippet, to: items)
        persist()
    }

    /// 同位置已有书签则删掉，没有则加上；返回操作后该位置是否有书签。
    @discardableResult
    func toggleSpot(repoFullName: String, branch: String, path: String,
                    line: Int, snippet: String) -> Bool {
        if BookmarkLogic.containsSpot(repoFullName: repoFullName, branch: branch,
                                      path: path, line: line, in: items) {
            items = BookmarkLogic.removingSpot(
                repoFullName: repoFullName, branch: branch, path: path,
                line: line, from: items)
            persist()
            return false
        }
        add(repoFullName: repoFullName, branch: branch, path: path,
            line: line, note: "", snippet: snippet)
        return true
    }

    func remove(_ bookmark: EditorBookmark) {
        items.removeAll { $0.id == bookmark.id }
        persist()
    }

    func clear() {
        items = []
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - 编辑器撤销/重做提示

/// 撤销历史提示纯逻辑：只根据系统 UndoManager 的 canUndo/canRedo
/// 与动作名拼提示，不编造步数（系统不公开撤销栈深度）。
enum EditorUndoLogic {
    struct State: Equatable {
        let canUndo: Bool
        let canRedo: Bool
        let undoActionName: String
        let redoActionName: String
    }

    /// 提示文案的本地化 key：四种组合各一句，界面直接显示。
    static func hintKey(_ state: State) -> String {
        switch (state.canUndo, state.canRedo) {
        case (true, true): return "可撤销，也可重做"
        case (true, false): return "可撤销上一步编辑"
        case (false, true): return "可重做已撤销的编辑"
        case (false, false): return "暂无可撤销的编辑"
        }
    }

    /// 按钮无障碍标签 key（带动作名时界面用 %@ 拼，如「撤销 输入」）。
    static func undoLabelKey(_ state: State) -> String {
        state.undoActionName.isEmpty ? "撤销" : "撤销 %@"
    }

    static func redoLabelKey(_ state: State) -> String {
        state.redoActionName.isEmpty ? "重做" : "重做 %@"
    }
}
