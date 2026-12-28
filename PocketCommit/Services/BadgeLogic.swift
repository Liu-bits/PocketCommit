import Foundation

/// README 徽章生成：拼 shields.io 的 GitHub 徽章地址，
/// 输出可直接粘进 README 的 Markdown / HTML。
/// 徽章图片由 shields.io 实时生成，App 只拼地址不代发请求造假数据；
/// 私有仓库 shields.io 读不到，徽章会显示错误，界面要明说。
enum BadgeKind: String, CaseIterable, Identifiable {
    case stars
    case forks
    case watchers
    case issues
    case pullRequests
    case contributors
    case lastCommit
    case release
    case license
    case topLanguage
    case repoSize
    case workflow

    var id: String { rawValue }

    /// 界面显示名（本地化 key）。
    var titleKey: String {
        switch self {
        case .stars: return "星标数"
        case .forks: return "Fork 数"
        case .watchers: return "Watch 数"
        case .issues: return "开放 Issue 数"
        case .pullRequests: return "开放 PR 数"
        case .contributors: return "贡献者数"
        case .lastCommit: return "最近提交"
        case .release: return "最新 Release"
        case .license: return "许可证"
        case .topLanguage: return "主要语言"
        case .repoSize: return "仓库大小"
        case .workflow: return "工作流状态"
        }
    }

    /// Markdown 图片的 alt 文本（惯例用英文，贴进任何 README 都成立）。
    var altText: String {
        switch self {
        case .stars: return "GitHub stars"
        case .forks: return "GitHub forks"
        case .watchers: return "GitHub watchers"
        case .issues: return "GitHub issues"
        case .pullRequests: return "GitHub pull requests"
        case .contributors: return "GitHub contributors"
        case .lastCommit: return "Last commit"
        case .release: return "Latest release"
        case .license: return "License"
        case .topLanguage: return "Top language"
        case .repoSize: return "Repo size"
        case .workflow: return "Workflow status"
        }
    }

    /// 默认勾选的常用徽章。
    var defaultSelected: Bool {
        switch self {
        case .stars, .forks, .lastCommit, .license: return true
        default: return false
        }
    }
}

/// shields.io 徽章样式。
enum BadgeStyle: String, CaseIterable, Identifiable {
    case flat
    case flatSquare = "flat-square"
    case plastic
    case forTheBadge = "for-the-badge"
    case social

    var id: String { rawValue }
}

/// 粘贴格式。
enum BadgeFormat: String, CaseIterable, Identifiable {
    case markdown
    case html

    var id: String { rawValue }

    var title: String {
        switch self {
        case .markdown: return "Markdown"
        case .html: return "HTML"
        }
    }
}

enum BadgeLogic {
    /// 路径段编码：只保留字母数字与 -._~，其余百分号编码
    /// （分支名里的 / 必须编码，否则 shields.io 路径解析会错位）。
    static func encodeSegment(_ s: String) -> String {
        // 只放行 ASCII：CharacterSet.alphanumerics 含中文等非 ASCII 字母，
        // 分支名带中文时原样进 Markdown 链接会断，必须百分号编码。
        let allowed = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// 工作流文件名是否合法：.yml/.yaml 结尾、不含路径分隔符。
    static func isValidWorkflowFile(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100 else { return false }
        guard !name.contains("/"), !name.contains("\\"),
              !name.contains(" ") else { return false }
        let lower = name.lowercased()
        guard lower.hasSuffix(".yml") || lower.hasSuffix(".yaml") else { return false }
        // ".yml" 这种只有扩展名、没有文件名的不算工作流文件
        let stem = lower.hasSuffix(".yaml") ? String(lower.dropLast(5))
                                             : String(lower.dropLast(4))
        return !stem.isEmpty && stem != "." && stem != ".."
    }

    /// 单个徽章的图片地址。工作流徽章文件名不合法时返回 nil，
    /// 界面据此禁用复制，不拼假地址。
    static func badgeURL(kind: BadgeKind, fullName: String, branch: String,
                         workflowFile: String = "",
                         style: BadgeStyle) -> String? {
        let parts = fullName.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty
        else { return nil }
        let owner = encodeSegment(String(parts[0]))
        let repo = encodeSegment(String(parts[1]))
        let base = "https://img.shields.io/github"
        let path: String
        switch kind {
        case .stars: path = "\(base)/stars/\(owner)/\(repo)"
        case .forks: path = "\(base)/forks/\(owner)/\(repo)"
        case .watchers: path = "\(base)/watchers/\(owner)/\(repo)"
        case .issues: path = "\(base)/issues/\(owner)/\(repo)"
        case .pullRequests: path = "\(base)/issues-pr/\(owner)/\(repo)"
        case .contributors: path = "\(base)/contributors/\(owner)/\(repo)"
        case .lastCommit:
            let b = branch.trimmingCharacters(in: .whitespacesAndNewlines)
            path = b.isEmpty
                ? "\(base)/last-commit/\(owner)/\(repo)"
                : "\(base)/last-commit/\(owner)/\(repo)/\(encodeSegment(b))"
        case .release: path = "\(base)/v/release/\(owner)/\(repo)"
        case .license: path = "\(base)/license/\(owner)/\(repo)"
        case .topLanguage: path = "\(base)/languages/top/\(owner)/\(repo)"
        case .repoSize: path = "\(base)/repo-size/\(owner)/\(repo)"
        case .workflow:
            let file = workflowFile
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidWorkflowFile(file) else { return nil }
            path = "https://github.com/\(owner)/\(repo)/actions/workflows/"
                + "\(encodeSegment(file))/badge.svg"
            // GitHub 官方工作流徽章支持 ?branch= 与 event 过滤，不带 style
            let b = branch.trimmingCharacters(in: .whitespacesAndNewlines)
            return b.isEmpty ? path
                : path + "?branch=" + encodeSegment(b)
        }
        return path + "?style=" + style.rawValue
    }

    /// 点徽章跳到哪里：仓库对应页面，跳不过去的回仓库主页。
    static func linkURL(kind: BadgeKind, fullName: String,
                        workflowFile: String = "") -> String {
        let parts = fullName.split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return "https://github.com" }
        let owner = encodeSegment(String(parts[0]))
        let repo = encodeSegment(String(parts[1]))
        let home = "https://github.com/\(owner)/\(repo)"
        switch kind {
        case .stars, .forks, .watchers, .topLanguage, .repoSize:
            return home
        case .issues: return home + "/issues"
        case .pullRequests: return home + "/pulls"
        case .contributors: return home + "/graphs/contributors"
        case .lastCommit: return home + "/commits"
        case .release: return home + "/releases"
        case .license: return home + "/blob/HEAD/LICENSE"
        case .workflow:
            let file = workflowFile
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return isValidWorkflowFile(file)
                ? home + "/actions/workflows/" + encodeSegment(file)
                : home + "/actions"
        }
    }

    /// 单个徽章的粘贴文本；地址拼不出（工作流文件名不合法）返回 nil。
    static func snippet(kind: BadgeKind, fullName: String, branch: String,
                        workflowFile: String = "", style: BadgeStyle,
                        format: BadgeFormat) -> String? {
        guard let image = badgeURL(kind: kind, fullName: fullName,
                                   branch: branch,
                                   workflowFile: workflowFile,
                                   style: style) else { return nil }
        let link = linkURL(kind: kind, fullName: fullName,
                           workflowFile: workflowFile)
        switch format {
        case .markdown:
            return "[![\(kind.altText)](\(image))](\(link))"
        case .html:
            return "<a href=\"\(link)\"><img src=\"\(image)\" "
                + "alt=\"\(kind.altText)\"></a>"
        }
    }

    /// 一批徽章拼成一行（README 顶部惯例），拼不出的跳过。
    static func combinedSnippet(kinds: [BadgeKind], fullName: String,
                                branch: String, workflowFile: String = "",
                                style: BadgeStyle,
                                format: BadgeFormat) -> String {
        kinds.compactMap {
            snippet(kind: $0, fullName: fullName, branch: branch,
                    workflowFile: workflowFile, style: style,
                    format: format)
        }.joined(separator: " ")
    }
}
