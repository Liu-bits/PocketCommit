import Foundation

// MARK: - 仓库健康文件检查

/// 一项健康检查：README / LICENSE / 行为准则这类仓库门面文件有没有。
/// 判定只看文件树路径（大小写不敏感），不读文件内容；
/// 组织级默认健康文件（owner/.github 仓库）这里查不到，界面如实说明。
struct HealthCheckItem: Identifiable, Hashable {
    enum Importance: String, Hashable {
        case essential    // 没有会明显扣分：README / LICENSE
        case recommended  // 认真维护的仓库该有
        case optional     // 有了更好
    }

    let id: String
    /// 标题文案 key（中文原文，界面用 LocalizedStringKey 显示）
    let titleKey: String
    /// 说明文案 key：这个文件是干什么的、缺了会怎样
    let detailKey: String
    let importance: Importance
    /// 实际找到的路径，nil = 没找到
    let foundPath: String?
    /// 没找到时建议放的位置（界面提示照着建）
    let suggestedPath: String

    var isPresent: Bool { foundPath != nil }
    var weight: Int {
        switch importance {
        case .essential: return 20
        case .recommended: return 10
        case .optional: return 5
        }
    }
}

enum RepoHealthLogic {
    /// 全部检查项定义：id / 标题 / 说明 / 重要程度 / 候选路径（小写）/ 建议位置。
    /// 候选路径按 GitHub 实际认的位置写：根目录、.github/、docs/ 三处。
    private struct Definition {
        let id: String
        let titleKey: String
        let detailKey: String
        let importance: HealthCheckItem.Importance
        let candidates: [String]
        /// 目录型候选（前缀匹配），如 Issue 模板目录
        let directoryPrefixes: [String]
        let suggestedPath: String
    }

    private static func variants(_ base: String,
                                 extensions: [String]) -> [String] {
        let dirs = ["", ".github/", "docs/"]
        return dirs.flatMap { dir in
            extensions.map { dir + base + $0 }
        }
    }

    private static let definitions: [Definition] = [
        Definition(
            id: "readme", titleKey: "README",
            detailKey: "仓库首页的门面：介绍项目是干什么的、怎么装、怎么用。没有 README，访客打开仓库只看到一堆文件。",
            importance: .essential,
            candidates: variants("readme",
                                 extensions: [".md", ".rst", ".txt", ""]),
            directoryPrefixes: [], suggestedPath: "README.md"),
        Definition(
            id: "license", titleKey: "LICENSE（许可证）",
            detailKey: "说明别人能不能用、改、分发你的代码。没有许可证默认保留全部权利，别人不敢用。",
            importance: .essential,
            candidates: variants("license",
                                 extensions: [".md", ".txt", ""])
                + variants("licence", extensions: [".md", ".txt", ""])
                + variants("copying", extensions: [".md", ".txt", ""]),
            directoryPrefixes: [], suggestedPath: "LICENSE"),
        Definition(
            id: "contributing", titleKey: "CONTRIBUTING（贡献指南）",
            detailKey: "告诉想帮忙的人怎么提 Issue、怎么发 PR、代码风格有什么要求，GitHub 会在新建 Issue/PR 时提示它。",
            importance: .recommended,
            candidates: variants("contributing",
                                 extensions: [".md", ".rst", ".txt", ""]),
            directoryPrefixes: [], suggestedPath: ".github/CONTRIBUTING.md"),
        Definition(
            id: "code-of-conduct", titleKey: "CODE_OF_CONDUCT（行为准则）",
            detailKey: "社区相处规则和违规处理方式。GitHub 健康度检查和很多开源项目都会要求它。",
            importance: .recommended,
            candidates: variants("code_of_conduct",
                                 extensions: [".md", ".txt", ""])
                + variants("code-of-conduct",
                           extensions: [".md", ".txt", ""]),
            directoryPrefixes: [],
            suggestedPath: ".github/CODE_OF_CONDUCT.md"),
        Definition(
            id: "security", titleKey: "SECURITY（安全策略）",
            detailKey: "告诉发现漏洞的人怎么私下报告，而不是直接公开。GitHub 安全页会展示它。",
            importance: .recommended,
            candidates: variants("security",
                                 extensions: [".md", ".txt", ""]),
            directoryPrefixes: [], suggestedPath: ".github/SECURITY.md"),
        Definition(
            id: "issue-templates", titleKey: "Issue 模板",
            detailKey: "新建 Issue 时让报告者按格式填（复现步骤、期望结果），省去来回追问。",
            importance: .recommended,
            candidates: [".github/issue_template.md", "issue_template.md",
                         "docs/issue_template.md"],
            directoryPrefixes: [".github/issue_template/"],
            suggestedPath: ".github/ISSUE_TEMPLATE/bug_report.md"),
        Definition(
            id: "pr-template", titleKey: "PR 模板",
            detailKey: "新建 Pull Request 时自动带出说明格式（改了什么、怎么测的），审查更省事。",
            importance: .recommended,
            candidates: [".github/pull_request_template.md",
                         "pull_request_template.md",
                         "docs/pull_request_template.md"],
            directoryPrefixes: [".github/pull_request_template/"],
            suggestedPath: ".github/pull_request_template.md"),
        Definition(
            id: "codeowners", titleKey: "CODEOWNERS（代码所有者）",
            detailKey: "指定各目录归谁管，改动时 GitHub 自动请求对应的人审查。",
            importance: .optional,
            candidates: ["codeowners", ".github/codeowners",
                         "docs/codeowners"],
            directoryPrefixes: [], suggestedPath: ".github/CODEOWNERS"),
        Definition(
            id: "support", titleKey: "SUPPORT（支持说明）",
            detailKey: "告诉用户遇到问题去哪求助（讨论区、文档、邮箱），减少 Issue 里混入提问。",
            importance: .optional,
            candidates: variants("support",
                                 extensions: [".md", ".txt", ""]),
            directoryPrefixes: [], suggestedPath: ".github/SUPPORT.md"),
        Definition(
            id: "changelog", titleKey: "CHANGELOG（更新日志）",
            detailKey: "记录每个版本改了什么。没有它，用户只能翻提交历史猜新版有什么变化。",
            importance: .optional,
            candidates: variants("changelog",
                                 extensions: [".md", ".rst", ".txt", ""])
                + variants("history", extensions: [".md", ".txt", ""])
                + variants("news", extensions: [".md", ".txt", ""]),
            directoryPrefixes: [], suggestedPath: "CHANGELOG.md"),
        Definition(
            id: "funding", titleKey: "FUNDING（赞助链接）",
            detailKey: "在仓库页显示 Sponsor 按钮，告诉想支持项目的人去哪赞助。",
            importance: .optional,
            candidates: [".github/funding.yml", ".github/funding.yaml"],
            directoryPrefixes: [], suggestedPath: ".github/FUNDING.yml"),
        Definition(
            id: "gitignore", titleKey: ".gitignore",
            detailKey: "告诉 Git 哪些文件不要提交（构建产物、本地配置），防止仓库被垃圾文件污染。",
            importance: .optional,
            candidates: [".gitignore"],
            directoryPrefixes: [], suggestedPath: ".gitignore")
    ]

    /// 用文件树路径评估。existingPaths 是仓库全部文件路径（任意大小写）。
    /// 目录型候选要求目录下至少有一个文件才算有（空目录 Git 里不存在，
    /// 但树里可能只有 config.yml——那也算配了模板目录，GitHub 认）。
    static func evaluate(existingPaths: [String]) -> [HealthCheckItem] {
        var byLowercased: [String: String] = [:]
        for path in existingPaths {
            let key = path.lowercased()
            if byLowercased[key] == nil { byLowercased[key] = path }
        }
        return definitions.map { definition in
            var found: String?
            for candidate in definition.candidates {
                if let actual = byLowercased[candidate] {
                    found = actual
                    break
                }
            }
            if found == nil {
                for prefix in definition.directoryPrefixes {
                    // 目录下第一个文件（按路径排序取稳定结果）
                    let inside = existingPaths
                        .filter { $0.lowercased().hasPrefix(prefix) }
                        .sorted()
                    if let first = inside.first {
                        found = first
                        break
                    }
                }
            }
            return HealthCheckItem(
                id: definition.id, titleKey: definition.titleKey,
                detailKey: definition.detailKey,
                importance: definition.importance, foundPath: found,
                suggestedPath: definition.suggestedPath)
        }
    }

    /// 健康分 0–100：按权重算已有占比。没有检查项时 0 分（防除零）。
    static func score(items: [HealthCheckItem]) -> Int {
        let total = items.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return 0 }
        let earned = items.filter(\.isPresent).reduce(0) { $0 + $1.weight }
        return Int((Double(earned) / Double(total) * 100).rounded())
    }

    /// 分数档位文案 key。
    static func gradeKey(score: Int) -> String {
        switch score {
        case 90...: return "很完整"
        case 70..<90: return "不错"
        case 40..<70: return "还可以补"
        default: return "缺得比较多"
        }
    }

    /// 缺失项按重要程度排（必需在前），界面「先补这些」用。
    static func missingByPriority(items: [HealthCheckItem])
        -> [HealthCheckItem] {
        let rank: [HealthCheckItem.Importance: Int] = [
            .essential: 0, .recommended: 1, .optional: 2
        ]
        return items.filter { !$0.isPresent }
            .sorted { (rank[$0.importance] ?? 9) < (rank[$1.importance] ?? 9) }
    }
}

// MARK: - 模板预览

/// 一个 PR 模板（可能有多个，预览页全部列出，不只第一个）。
struct PullRequestTemplate: Identifiable, Hashable {
    let path: String
    let body: String
    var id: String { path }
    /// 显示名：文件名去掉扩展名，- 和 _ 换空格。
    var displayName: String {
        let file = (path as NSString).lastPathComponent
        return (file as NSString).deletingPathExtension
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
    }
}

enum TemplatePreviewLogic {
    /// Issue 模板预览里要展示的字段行（标签/指派/标题前缀），
    /// 空字段不展示。返回 (标题 key, 值) 列表。
    static func issueTemplateFields(_ template: IssueTemplate)
        -> [(titleKey: String, value: String)] {
        var fields: [(String, String)] = []
        if !template.titlePrefix.isEmpty {
            fields.append(("标题前缀", template.titlePrefix))
        }
        if !template.labels.isEmpty {
            fields.append(("自动标签", template.labels.joined(separator: ", ")))
        }
        if !template.assignees.isEmpty {
            fields.append(("自动指派",
                           template.assignees.joined(separator: ", ")))
        }
        return fields
    }

    /// 模板正文字数（预览页给个大概规模，表单模板正文为空返回 0）。
    static func bodyCharacterCount(_ body: String) -> Int {
        body.trimmingCharacters(in: .whitespacesAndNewlines).count
    }
}

// MARK: - 提交签名验证详情

/// commit.verification 的人话解释。GitHub reason 取值见官方文档
/// （valid/unsigned/unknown_key/bad_email/unverified_email/expired_key/
/// revoked_key/not_signing_key/malformed_signature/invalid/no_user/
/// unknown_signature_type/gpgverify_unavailable/gpgverify_error），
/// 没见过的 reason 原样显示，不吞不猜。
enum VerificationDetailLogic {
    enum Category: String, Hashable {
        case verified   // 签名有效
        case unsigned   // 根本没签名
        case problem    // 签了但验证不过
        case unknown    // GitHub 没给出可识别的原因
    }

    static func category(verified: Bool, reason: String) -> Category {
        if verified { return .verified }
        switch reason {
        case "unsigned": return .unsigned
        case "valid": return .verified
        case "unknown_key", "bad_email", "unverified_email",
             "expired_key", "revoked_key", "not_signing_key",
             "malformed_signature", "invalid", "no_user",
             "unknown_signature_type", "gpgverify_unavailable",
             "gpgverify_error", "bad_signature":
            return .problem
        default:
            return .unknown
        }
    }

    /// reason 的解释文案 key；未知 reason 返回 nil，界面原样显示 reason。
    static func explanationKey(reason: String) -> String? {
        switch reason {
        case "valid":
            return "签名有效：GitHub 用提交者账号上登记的公钥验证通过，提交内容没有被改过。"
        case "unsigned":
            return "这个提交没有签名。没签名不代表有问题，只是无法证明提交者身份。"
        case "unknown_key":
            return "签名用的密钥没有登记在提交者的 GitHub 账号上，GitHub 无从验证。"
        case "bad_email":
            return "签名里的邮箱和提交者邮箱对不上，GitHub 因此不认这个签名。"
        case "unverified_email":
            return "签名邮箱属于提交者账号，但那个邮箱还没有在 GitHub 上验证过。"
        case "expired_key":
            return "签名用的密钥已经过期。"
        case "revoked_key":
            return "签名用的密钥已经被吊销。"
        case "not_signing_key":
            return "这把密钥在 GitHub 上登记的用途不是签名（可能是加密或认证用途）。"
        case "malformed_signature":
            return "签名数据本身损坏或格式不对，GitHub 解析不了。"
        case "invalid", "bad_signature":
            return "签名验证失败：签名和提交内容对不上，内容可能在签名后被改过。"
        case "no_user":
            return "签名邮箱不属于任何 GitHub 账号，找不到提交者。"
        case "unknown_signature_type":
            return "GitHub 不认识这种签名类型。"
        case "gpgverify_unavailable":
            return "GitHub 的签名验证服务当时不可用，稍后再看可能就正常了。"
        case "gpgverify_error":
            return "GitHub 验证时内部出错，不是提交本身的问题，稍后再看。"
        default:
            return nil
        }
    }

    /// 从签名文本识别签名类型。识别不出返回 nil（界面不猜）。
    static func signatureType(signature: String?) -> String? {
        guard let signature, !signature.isEmpty else { return nil }
        if signature.contains("BEGIN PGP SIGNATURE")
            || signature.contains("BEGIN PGP MESSAGE") {
            return "GPG"
        }
        if signature.contains("BEGIN SSH SIGNATURE") {
            return "SSH"
        }
        if signature.contains("BEGIN PKCS7")
            || signature.contains("BEGIN SIGNED MESSAGE") {
            return "S/MIME"
        }
        return nil
    }

    /// 签名文本行数（详情页给规模感，不展示签名原文也能判断有没有）。
    static func signatureLineCount(signature: String?) -> Int {
        guard let signature, !signature.isEmpty else { return 0 }
        return signature.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
    }
}
