import Foundation

// MARK: - 收藏的全局搜索

/// 一条收藏的全局搜索（范围 + 关键词），只存本机。
struct SavedSearch: Codable, Identifiable, Hashable {
    let id: UUID
    let scope: GlobalSearchScope
    let query: String
    let createdAt: Date

    var scopeTitleKey: String {
        switch scope {
        case .repositories: return "仓库"
        case .users: return "用户"
        case .issues: return "Issue/PR"
        case .code: return "代码"
        }
    }
}

enum SavedSearchLogic {
    static let limit = 50

    /// 同范围同关键词（忽略大小写与首尾空白）视为同一条，重复收藏置顶不重复存。
    static func adding(scope: GlobalSearchScope, query: String,
                       to list: [SavedSearch],
                       now: Date = Date()) -> [SavedSearch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        var result = list.filter {
            !($0.scope == scope
              && $0.query.caseInsensitiveCompare(trimmed) == .orderedSame)
        }
        result.insert(SavedSearch(id: UUID(), scope: scope, query: trimmed,
                                  createdAt: now), at: 0)
        return Array(result.prefix(limit))
    }

    static func contains(scope: GlobalSearchScope, query: String,
                         in list: [SavedSearch]) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return list.contains {
            $0.scope == scope
                && $0.query.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    static func removing(scope: GlobalSearchScope, query: String,
                         from list: [SavedSearch]) -> [SavedSearch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return list.filter {
            !($0.scope == scope
              && $0.query.caseInsensitiveCompare(trimmed) == .orderedSame)
        }
    }
}

@MainActor
final class SavedSearchStore: ObservableObject {
    static let shared = SavedSearchStore()
    @Published private(set) var items: [SavedSearch] = []

    private let defaults: UserDefaults
    private let key = "savedSearches.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([SavedSearch].self, from: data) {
            items = decoded
        }
    }

    func toggle(scope: GlobalSearchScope, query: String) {
        if SavedSearchLogic.contains(scope: scope, query: query, in: items) {
            items = SavedSearchLogic.removing(scope: scope, query: query, from: items)
        } else {
            items = SavedSearchLogic.adding(scope: scope, query: query, to: items)
        }
        persist()
    }

    func remove(_ item: SavedSearch) {
        items.removeAll { $0.id == item.id }
        persist()
    }

    func clear() {
        items = []
        defaults.removeObject(forKey: key)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - 搜索结果导出

/// 导出的一条结果：四种范围统一成标题/副标题/链接，不编造没有的字段。
struct SearchExportItem: Codable, Hashable {
    let title: String
    let subtitle: String?
    let url: String?
}

enum SearchExportLogic {
    static func items(repos: [Repository]) -> [SearchExportItem] {
        repos.map { repo in
            var parts: [String] = []
            if let language = repo.language, !language.isEmpty { parts.append(language) }
            parts.append("★ \(repo.stargazersCount)")
            if let description = repo.description, !description.isEmpty {
                parts.append(description)
            }
            return SearchExportItem(
                title: repo.fullName,
                subtitle: parts.joined(separator: " · "),
                url: repo.htmlUrl?.absoluteString
                    ?? "https://github.com/\(repo.fullName)")
        }
    }

    static func items(users: [GitHubUser]) -> [SearchExportItem] {
        users.map { user in
            SearchExportItem(
                title: user.name.flatMap { $0.isEmpty ? nil : $0 } ?? user.login,
                subtitle: "@\(user.login)",
                url: user.htmlUrl?.absoluteString
                    ?? "https://github.com/\(user.login)")
        }
    }

    static func items(issues: [GlobalIssueSearchItem]) -> [SearchExportItem] {
        issues.map { item in
            let repo = item.repoFullName ?? ""
            return SearchExportItem(
                title: item.title,
                subtitle: "\(repo) #\(item.number) · \(item.state)",
                url: item.htmlUrl?.absoluteString)
        }
    }

    static func items(code: [CodeSearchItem]) -> [SearchExportItem] {
        code.map { item in
            SearchExportItem(
                title: item.path,
                subtitle: item.repository.fullName,
                url: item.htmlUrl?.absoluteString)
        }
    }

    /// Markdown 导出：标题/关键词/条数在前，每条一行链接。
    /// 标题里的 [] 与换行转义/压平，免得把链接语法撑坏。
    static func markdown(scopeTitle: String, query: String,
                         items: [SearchExportItem],
                         date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        var lines = [
            "# \(scopeTitle): \(oneLine(query))",
            "",
            "\(items.count) · \(formatter.string(from: date))",
            "",
        ]
        for item in items {
            let title = escapeLinkText(oneLine(item.title))
            var line: String
            if let url = item.url, !url.isEmpty {
                line = "- [\(title)](\(escapeLinkURL(url)))"
            } else {
                line = "- \(title)"
            }
            if let subtitle = item.subtitle, !subtitle.isEmpty {
                line += " — \(oneLine(subtitle))"
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private struct Bundle: Codable {
        let format: String
        let version: Int
        let scope: String
        let query: String
        let exportedAt: Date
        let items: [SearchExportItem]
    }

    static func json(scope: GlobalSearchScope, query: String,
                     items: [SearchExportItem],
                     date: Date = Date()) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(Bundle(
            format: "pocketcommit-search-results", version: 1,
            scope: scope.rawValue, query: query, exportedAt: date,
            items: items))
    }

    /// 导出文件名：范围-关键词摘要.扩展名，非法字符换成 -，截断防过长。
    static func fileName(scope: GlobalSearchScope, query: String,
                         fileExtension: String) -> String {
        let slug = query.lowercased().map { char -> Character in
            char.isLetter || char.isNumber ? char : "-"
        }
        var name = String(slug)
        while name.contains("--") { name = name.replacingOccurrences(of: "--", with: "-") }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if name.count > 40 { name = String(name.prefix(40)) }
        if name.isEmpty { name = "search" }
        return "pocketcommit-\(scope.rawValue)-\(name).\(fileExtension)"
    }

    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// 链接地址里的空格与括号会撑坏 Markdown 链接语法，百分号编码。
    static func escapeLinkURL(_ url: String) -> String {
        url.replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    static func escapeLinkText(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "(", with: "\\(")
            .replacingOccurrences(of: ")", with: "\\)")
    }
}
