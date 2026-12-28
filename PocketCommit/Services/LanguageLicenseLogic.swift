import Foundation

/// 语言探索：按编程语言找仓库 + 已加载结果的统计。
/// GitHub 搜索支持 language: 限定符；语言名含符号（C++、C#）要加引号。
enum LanguagesLogic {
    /// 常用语言目录（点选直达，不用手输）。顺序按常用程度人工排，
    /// 不是 GitHub 官方语言榜（无公开接口，不冒充）。
    static let popular: [String] = [
        "Swift", "Kotlin", "TypeScript", "JavaScript", "Python", "Go",
        "Rust", "Java", "C++", "C#", "C", "PHP",
        "Ruby", "Dart", "HTML", "CSS", "Vue", "Shell",
        "Objective-C", "Scala", "Lua", "Haskell", "R", "Perl"
    ]

    /// 常见语言名的规范写法：用户手输大小写不对也认。
    private static let canonical: [String: String] = [
        "swift": "Swift", "kotlin": "Kotlin", "typescript": "TypeScript",
        "javascript": "JavaScript", "python": "Python", "go": "Go",
        "golang": "Go", "rust": "Rust", "java": "Java", "c++": "C++",
        "cpp": "C++", "c#": "C#", "csharp": "C#", "c": "C",
        "php": "PHP", "ruby": "Ruby", "dart": "Dart", "html": "HTML",
        "css": "CSS", "vue": "Vue", "shell": "Shell",
        "objective-c": "Objective-C", "objc": "Objective-C",
        "scala": "Scala", "lua": "Lua", "haskell": "Haskell",
        "r": "R", "perl": "Perl", "f#": "F#",
        "jupyter notebook": "Jupyter Notebook",
        "powershell": "PowerShell", "dockerfile": "Dockerfile",
        "makefile": "Makefile", "assembly": "Assembly",
        "vim script": "Vim Script", "emacs lisp": "Emacs Lisp"
    ]

    /// 规范化用户输入：去空白、合并连续空格、认常见别名与大小写。
    /// 不认识的语言保留用户原写法（GitHub 语言名大小写不敏感）。
    static func normalize(_ raw: String) -> String {
        let collapsed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return canonical[collapsed.lowercased()] ?? collapsed
    }

    /// 是否像一个语言名：非空、≤30 字符、含字母，
    /// 只允许字母/数字/空格/+/#/-/（如 C++、Objective-C、F#）。
    static func isValid(_ raw: String) -> Bool {
        let s = normalize(raw)
        guard !s.isEmpty, s.count <= 30 else { return false }
        guard s.contains(where: { $0.isLetter }) else { return false }
        return s.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == " " || $0 == "+"
                || $0 == "#" || $0 == "-" || $0 == "."
        }
    }

    /// 搜索查询：language:xxx，可叠加星标下限。
    static func query(language: String, minStars: Int = 0) -> String {
        let name = normalize(language)
        var parts: [String] = []
        // C++/C#/含空格的语言名要加引号，否则搜索解析会出错
        if name.allSatisfy({ $0.isLetter || $0.isNumber }) {
            parts.append("language:\(name)")
        } else {
            parts.append("language:\"\(name)\"")
        }
        if minStars > 0 {
            parts.append("stars:>=\(minStars)")
        }
        return parts.joined(separator: " ")
    }
}

/// 已加载仓库的统计（只算已加载页，界面要明说口径）。
struct LanguageRepoStats: Equatable {
    let count: Int
    let totalStars: Int
    let totalForks: Int
    let averageStars: Double
    let medianStars: Double
    /// 主语言分布（按仓库数降序）；主语言缺失的仓库不计入。
    let primaryLanguages: [LanguageCount]

    struct LanguageCount: Equatable, Identifiable {
        let name: String
        let count: Int
        var id: String { name }
    }

    static func summarize(_ repos: [Repository]) -> LanguageRepoStats {
        guard !repos.isEmpty else {
            return LanguageRepoStats(count: 0, totalStars: 0, totalForks: 0,
                                     averageStars: 0, medianStars: 0,
                                     primaryLanguages: [])
        }
        let stars = repos.map(\.stargazersCount).sorted()
        let totalStars = stars.reduce(0, +)
        let median: Double
        let mid = stars.count / 2
        if stars.count % 2 == 1 {
            median = Double(stars[mid])
        } else {
            median = Double(stars[mid - 1] + stars[mid]) / 2
        }
        var counts: [String: Int] = [:]
        for repo in repos {
            if let language = repo.language, !language.isEmpty {
                counts[language, default: 0] += 1
            }
        }
        let primary = counts
            .sorted { $0.value != $1.value ? $0.value > $1.value
                                           : $0.key < $1.key }
            .map { LanguageCount(name: $0.key, count: $0.value) }
        return LanguageRepoStats(
            count: repos.count,
            totalStars: totalStars,
            totalForks: repos.reduce(0) { $0 + ($1.forksCount ?? 0) },
            averageStars: Double(totalStars) / Double(repos.count),
            medianStars: median,
            primaryLanguages: primary)
    }
}

// MARK: - 仓库许可证

/// 仓库对象里带的许可证摘要（列表/单仓库接口的 license 字段）。
struct RepoLicenseSummary: Codable, Hashable {
    let key: String?
    let name: String?
    let spdxId: String?
    let url: URL?
    let nodeId: String?

    enum CodingKeys: String, CodingKey {
        case key, name, url
        case spdxId = "spdx_id"
        case nodeId = "node_id"
    }

    /// GitHub 认不出的许可证 spdx_id 是 NOASSERTION，不能当真许可证名展示。
    var isRecognized: Bool {
        guard let spdxId, !spdxId.isEmpty else { return false }
        return spdxId != "NOASSERTION"
    }
}

/// GET /repos/{owner}/{repo}/license 的返回：许可证文件 + 摘要。
struct RepoLicenseFile: Codable, Hashable {
    let name: String?
    let path: String?
    let sha: String?
    let htmlUrl: URL?
    let downloadUrl: URL?
    let content: String?
    let encoding: String?
    let license: RepoLicenseSummary?

    enum CodingKeys: String, CodingKey {
        case name, path, sha, content, encoding, license
        case htmlUrl = "html_url"
        case downloadUrl = "download_url"
    }

    /// 许可证文件正文（base64 解码）；解不出返回 nil，不编造。
    var decodedText: String? {
        LicenseLogic.decodeContent(content, encoding: encoding)
    }
}

/// GET /licenses/{key} 的返回：许可证目录详情（权限/条件/限制/正文）。
struct LicenseCatalogEntry: Codable, Hashable {
    let key: String?
    let name: String?
    let spdxId: String?
    let description: String?
    let implementation: String?
    let permissions: [String]?
    let conditions: [String]?
    let limitations: [String]?
    let body: String?
    let htmlUrl: URL?
    let featured: Bool?

    enum CodingKeys: String, CodingKey {
        case key, name, description, implementation
        case permissions, conditions, limitations, body, featured
        case spdxId = "spdx_id"
        case htmlUrl = "html_url"
    }
}

enum LicenseLogic {
    /// base64 正文解码（GitHub 返回带换行）；非 base64 或解不出返回 nil。
    static func decodeContent(_ content: String?,
                              encoding: String?) -> String? {
        guard let content, !content.isEmpty else { return nil }
        if let encoding, encoding != "base64" { return nil }
        let cleaned = content.filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: cleaned),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return nil }
        return text
    }

    /// 许可证目录里 permissions/conditions/limitations 的词条人话 key；
    /// 认不出的返回 nil，界面原样显示英文词条，不猜。
    static func termKey(for term: String) -> String? {
        switch term {
        case "commercial-use": return "商业使用"
        case "modifications": return "修改"
        case "distribution": return "分发"
        case "private-use": return "私人使用"
        case "patent-use": return "专利使用"
        case "include-copyright": return "保留版权与许可证声明"
        case "document-changes": return "记录修改"
        case "disclose-source": return "公开源码"
        case "network-use-disclose": return "网络提供服务也要公开源码"
        case "same-license": return "衍生作品用相同许可证"
        case "same-license--file": return "修改的文件用相同许可证"
        case "same-license--library": return "库的衍生用相同许可证"
        case "liability": return "作者不承担责任"
        case "warranty": return "不提供担保"
        case "trademark-use": return "商标使用"
        case "patent-use--sublicense": return "专利再许可"
        default: return nil
        }
    }
}
