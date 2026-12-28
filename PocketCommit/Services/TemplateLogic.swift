import Foundation

/// 新建仓库时可选的 .gitignore / LICENSE 模板目录。
/// value 是 GitHub POST /user/repos 的 gitignore_template / license_template 取值，
/// 只能用 GitHub 官方模板名，写错会被 GitHub 拒绝，所以这里只放确认存在的。
struct RepoTemplateOption: Identifiable, Hashable {
    let value: String   // 传给 GitHub 的模板名，空字符串 = 不添加
    let name: String    // 界面显示名（专有名词，不本地化）

    var id: String { value }
}

enum RepoTemplateCatalog {
    static let gitignoreOptions: [RepoTemplateOption] = [
        "Swift", "Objective-C", "Xcode", "Android", "Kotlin", "Java",
        "Python", "Node", "Go", "Rust", "C", "C++", "CSharp", "Ruby",
        "PHP", "Dart", "Unity", "VisualStudio"
    ].map { RepoTemplateOption(value: $0, name: $0) }

    /// value 是 GitHub license 的 key（小写），name 是常用简称。
    static let licenseOptions: [RepoTemplateOption] = [
        RepoTemplateOption(value: "mit", name: "MIT"),
        RepoTemplateOption(value: "apache-2.0", name: "Apache-2.0"),
        RepoTemplateOption(value: "gpl-3.0", name: "GPL-3.0"),
        RepoTemplateOption(value: "agpl-3.0", name: "AGPL-3.0"),
        RepoTemplateOption(value: "lgpl-3.0", name: "LGPL-3.0"),
        RepoTemplateOption(value: "mpl-2.0", name: "MPL-2.0"),
        RepoTemplateOption(value: "bsd-3-clause", name: "BSD-3-Clause"),
        RepoTemplateOption(value: "bsd-2-clause", name: "BSD-2-Clause"),
        RepoTemplateOption(value: "epl-2.0", name: "EPL-2.0"),
        RepoTemplateOption(value: "bsl-1.0", name: "BSL-1.0"),
        RepoTemplateOption(value: "cc0-1.0", name: "CC0-1.0"),
        RepoTemplateOption(value: "unlicense", name: "Unlicense")
    ]

    static func isValidGitignore(_ value: String) -> Bool {
        value.isEmpty || gitignoreOptions.contains { $0.value == value }
    }

    static func isValidLicense(_ value: String) -> Bool {
        value.isEmpty || licenseOptions.contains { $0.value == value }
    }
}

/// 仓库里的一个 Issue 模板（.github/ISSUE_TEMPLATE/ 下的 .md 或 .yml 表单）。
struct IssueTemplate: Identifiable, Hashable {
    let path: String
    var name: String
    var about: String
    var titlePrefix: String
    var labels: [String]
    var assignees: [String]
    /// Markdown 模板的正文（去掉 frontmatter）；表单模板没有现成正文，为空。
    var body: String
    /// true = YAML 表单模板（.yml），App 内只能套用标题/标签/指派，
    /// 表单字段本身要在网页上填，界面需如实说明。
    var isForm: Bool

    var id: String { path }
}

enum IssueTemplateParser {
    /// 解析一个模板文件。path 决定是 Markdown 还是 YAML 表单。
    static func parse(path: String, content: String) -> IssueTemplate {
        let fileName = (path as NSString).lastPathComponent
        let fallbackName = (fileName as NSString).deletingPathExtension
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
        let lower = fileName.lowercased()
        if lower.hasSuffix(".yml") || lower.hasSuffix(".yaml") {
            let fields = topLevelFields(content)
            return IssueTemplate(
                path: path,
                name: fields["name"] ?? fallbackName,
                about: fields["description"] ?? fields["about"] ?? "",
                titlePrefix: fields["title"] ?? "",
                labels: splitList(fields["labels"]),
                assignees: splitList(fields["assignees"]),
                body: "",
                isForm: true)
        }
        let (frontmatter, body) = splitFrontmatter(content)
        return IssueTemplate(
            path: path,
            name: frontmatter["name"] ?? fallbackName,
            about: frontmatter["about"] ?? "",
            titlePrefix: frontmatter["title"] ?? "",
            labels: splitList(frontmatter["labels"]),
            assignees: splitList(frontmatter["assignees"]),
            body: body.trimmingCharacters(in: .whitespacesAndNewlines),
            isForm: false)
    }

    /// config.yml 里 blank_issues_enabled: false 表示仓库不许建空白 Issue。
    /// 没写这个字段时 GitHub 默认允许。
    static func blankIssuesEnabled(configContent: String) -> Bool {
        for line in configContent.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("blank_issues_enabled:") {
                let value = trimmed.dropFirst("blank_issues_enabled:".count)
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased()
                return value != "false"
            }
        }
        return true
    }

    /// 模板文件是不是该跳过的配置文件（config.yml 不是模板本身）。
    static func isTemplateFile(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name == "config.yml" || name == "config.yaml" { return false }
        return name.hasSuffix(".md") || name.hasSuffix(".yml")
            || name.hasSuffix(".yaml")
    }

    // MARK: - 内部解析

    /// 拆 Markdown frontmatter（文件头 --- ... ---），返回字段表和正文。
    static func splitFrontmatter(_ content: String) -> ([String: String], String) {
        let lines = content.components(separatedBy: "\n")
        guard let first = lines.first,
              first.trimmingCharacters(in: .whitespaces) == "---" else {
            return ([:], content)
        }
        for index in 1..<lines.count {
            if lines[index].trimmingCharacters(in: .whitespaces) == "---" {
                let fields = topLevelFields(
                    lines[1..<index].joined(separator: "\n"))
                let body = lines[(index + 1)...].joined(separator: "\n")
                return (fields, body)
            }
        }
        return ([:], content)
    }

    /// 只取顶层（无缩进）的 key: value，嵌套字段不算，避免表单 body 里的
    /// label 等字段污染。值去掉成对引号。
    static func topLevelFields(_ yaml: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in yaml.components(separatedBy: "\n") {
            guard let first = line.first, first != " ", first != "\t",
                  first != "#", first != "-" else { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
                .trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty,
                  key.allSatisfy({ $0.isLetter || $0 == "_" }) else { continue }
            var value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\"")) ||
               (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            fields[key] = value
        }
        return fields
    }

    /// labels 写法有三种：bug、'bug, help wanted'、[bug, "help wanted"]。
    static func splitList(_ raw: String?) -> [String] {
        guard var raw, !raw.isEmpty else { return [] }
        if raw.hasPrefix("[") && raw.hasSuffix("]") {
            raw = String(raw.dropFirst().dropLast())
        }
        return raw.split(separator: ",")
            .map {
                $0.trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
            .filter { !$0.isEmpty }
    }
}

/// CODEOWNERS 一行规则：路径模式 + 所有者（@用户 / @组织/团队 / 邮箱）。
struct CodeOwnerRule: Identifiable, Hashable {
    let pattern: String
    let owners: [String]
    let lineNumber: Int

    var id: Int { lineNumber }
}

enum CodeOwnersParser {
    static func parse(_ content: String) -> [CodeOwnerRule] {
        var rules: [CodeOwnerRule] = []
        for (index, rawLine) in content.components(separatedBy: "\n").enumerated() {
            // 行尾注释：GitHub 规定 # 后面是注释（模式本身不含 #）
            let withoutComment = rawLine.split(separator: "#", maxSplits: 1)
                .first.map(String.init) ?? ""
            let parts = withoutComment.split(whereSeparator: { $0 == " " || $0 == "\t" })
                .map(String.init)
            guard parts.count >= 2 else { continue }
            let owners = Array(parts.dropFirst()).filter(isValidOwner)
            guard !owners.isEmpty else { continue }
            rules.append(CodeOwnerRule(pattern: parts[0], owners: owners,
                                       lineNumber: index + 1))
        }
        return rules
    }

    /// 所有者只能是 @用户名、@组织/团队名 或邮箱，其他写法 GitHub 会忽略整行。
    static func isValidOwner(_ token: String) -> Bool {
        if token.hasPrefix("@") {
            let name = token.dropFirst()
            return !name.isEmpty && name.allSatisfy {
                $0.isLetter || $0.isNumber || $0 == "-" || $0 == "/"
                    || $0 == "_" || $0 == "."
            }
        }
        return token.contains("@") && token.contains(".")
            && !token.hasPrefix("@")
    }

    /// 某个文件路径最终归谁：GitHub 规则是最后一条匹配的规则生效。
    static func owners(forPath path: String, rules: [CodeOwnerRule]) -> [String] {
        var result: [String] = []
        for rule in rules where matches(pattern: rule.pattern, path: path) {
            result = rule.owners
        }
        return result
    }

    /// CODEOWNERS 模式匹配（gitignore 风格的简化版）：
    /// - `*` 匹配所有；`*.swift` 匹配任意目录下该扩展名
    /// - `/docs/` 只匹配根目录 docs 下；`docs/` 匹配任意层 docs 下
    /// - `/README.md` 只匹配根目录该文件；`README.md` 任意层同名
    /// - `**` 跨目录，`*` 不跨 `/`，`?` 单字符（不跨 /）
    static func matches(pattern rawPattern: String, path rawPath: String) -> Bool {
        var pattern = rawPattern
        let path = rawPath.hasPrefix("/") ? String(rawPath.dropFirst()) : rawPath
        var anchored = false
        if pattern.hasPrefix("/") {
            anchored = true
            pattern = String(pattern.dropFirst())
        }
        let directoryOnly = pattern.hasSuffix("/")
        if directoryOnly { pattern = String(pattern.dropLast()) }
        guard !pattern.isEmpty else { return false }
        if pattern.contains("/") { anchored = true }

        let regexBody = globToRegex(pattern)
        let full: String
        if directoryOnly {
            full = anchored ? "^\(regexBody)/.*$"
                            : "^(.*/)?\(regexBody)/.*$"
        } else if anchored {
            full = "^\(regexBody)$"
        } else {
            full = "^(.*/)?\(regexBody)$"
        }
        return path.range(of: full, options: .regularExpression) != nil
    }

    private static func globToRegex(_ glob: String) -> String {
        var result = ""
        var index = glob.startIndex
        while index < glob.endIndex {
            let char = glob[index]
            switch char {
            case "*":
                let next = glob.index(after: index)
                if next < glob.endIndex && glob[next] == "*" {
                    // ** 跨目录；**/ 还可以匹配零层目录
                    let after = glob.index(after: next)
                    if after < glob.endIndex && glob[after] == "/" {
                        result += "(.*/)?"
                        index = glob.index(after: after)
                    } else {
                        result += ".*"
                        index = after
                    }
                } else {
                    result += "[^/]*"
                    index = next
                }
            case "?":
                result += "[^/]"
                index = glob.index(after: index)
            case ".", "+", "(", ")", "|", "^", "$", "{", "}", "[", "]", "\\":
                result += "\\\(char)"
                index = glob.index(after: index)
            default:
                result.append(char)
                index = glob.index(after: index)
            }
        }
        return result
    }
}
