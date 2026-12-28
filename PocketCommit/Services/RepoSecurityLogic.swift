import Foundation

// MARK: - 赞助（FUNDING.yml + GitHub Sponsors）

/// FUNDING.yml 里的一条赞助链接。platform 是文件里的原始键名，
/// url 按 GitHub 官方 FUNDING.yml 规则拼；不认识的平台不编链接。
struct FundingLink: Identifiable, Hashable {
    let platform: String
    let value: String

    var id: String { platform + "|" + value }

    var url: URL? { FundingParser.url(platform: platform, value: value) }

    /// 平台展示名（专有名词不翻译；custom/未知平台原样显示键名）
    var platformDisplayName: String {
        FundingParser.platformNames[platform] ?? platform
    }
}

enum FundingParser {
    static let platformNames: [String: String] = [
        "github": "GitHub Sponsors",
        "patreon": "Patreon",
        "open_collective": "Open Collective",
        "ko_fi": "Ko-fi",
        "tidelift": "Tidelift",
        "community_bridge": "Community Bridge",
        "liberapay": "Liberapay",
        "issuehunt": "IssueHunt",
        "otechie": "Otechie",
        "lfx_crowdfunding": "LFX Crowdfunding",
        "polar": "Polar",
        "buy_me_a_coffee": "Buy Me a Coffee",
        "thanks_dev": "thanks.dev",
        "custom": "Custom"
    ]

    /// 解析 .github/FUNDING.yml。格式很简单：每行 `平台: 值`，
    /// 值可以是单个用户名、`[a, b]` 列表，或下一行起 `- 值` 列表。
    /// 注释行、空行跳过；值两端的引号去掉；同平台同值去重保序。
    static func parse(_ content: String) -> [FundingLink] {
        var links: [FundingLink] = []
        var seen: Set<String> = []
        var currentPlatform: String?

        func add(platform: String, rawValue: String) {
            let value = clean(rawValue)
            guard !value.isEmpty else { return }
            let link = FundingLink(platform: platform, value: value)
            if seen.insert(link.id).inserted { links.append(link) }
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("- ") || line == "-" {
                // 块列表项，归到上一个平台键下
                if let platform = currentPlatform {
                    add(platform: platform,
                        rawValue: String(line.dropFirst(min(2, line.count))))
                }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
                .trimmingCharacters(in: .whitespaces).lowercased()
            guard !key.isEmpty,
                  key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
            else { continue }
            currentPlatform = key
            var rest = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            // 行尾注释（值本身是 URL 时 # 可能是片段，只对非 URL 值剥）
            if !rest.contains("://"), let hash = rest.firstIndex(of: "#") {
                rest = String(rest[..<hash])
                    .trimmingCharacters(in: .whitespaces)
            }
            if rest.hasPrefix("[") && rest.hasSuffix("]") {
                for item in rest.dropFirst().dropLast()
                    .split(separator: ",") {
                    add(platform: key, rawValue: String(item))
                }
            } else if !rest.isEmpty {
                add(platform: key, rawValue: rest)
            }
        }
        return links
    }

    private static func clean(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.count >= 2,
           (value.hasPrefix("\"") && value.hasSuffix("\""))
            || (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    /// 按 GitHub FUNDING.yml 文档把平台值拼成链接。
    /// custom 的值本身就是链接；未知平台不猜，返回 nil。
    static func url(platform: String, value: String) -> URL? {
        let v = value.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty else { return nil }
        if v.hasPrefix("https://") || v.hasPrefix("http://") {
            return URL(string: v)
        }
        let encoded = v.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? v
        switch platform {
        case "github": return URL(string: "https://github.com/sponsors/\(encoded)")
        case "patreon": return URL(string: "https://www.patreon.com/\(encoded)")
        case "open_collective": return URL(string: "https://opencollective.com/\(encoded)")
        case "ko_fi": return URL(string: "https://ko-fi.com/\(encoded)")
        case "tidelift":
            // 值形如 npm/package-name，路径两段都要保留
            return URL(string: "https://tidelift.com/funding/github/\(encoded)")
        case "community_bridge":
            return URL(string: "https://funding.communitybridge.org/projects/\(encoded)")
        case "liberapay": return URL(string: "https://liberapay.com/\(encoded)/donate")
        case "issuehunt": return URL(string: "https://issuehunt.io/r/\(encoded)")
        case "otechie": return URL(string: "https://otechie.com/\(encoded)")
        case "lfx_crowdfunding":
            return URL(string: "https://crowdfunding.lfx.linuxfoundation.org/projects/\(encoded)")
        case "polar": return URL(string: "https://polar.sh/\(encoded)")
        case "buy_me_a_coffee":
            return URL(string: "https://www.buymeacoffee.com/\(encoded)")
        case "thanks_dev": return URL(string: "https://thanks.dev/u/gh/\(encoded)")
        default: return nil
        }
    }
}

/// GraphQL sponsorshipsAsMaintainer 的一条赞助关系。
/// sponsorEntity 私密赞助时可能为 null，界面显示「私密赞助者」不吞掉。
struct SponsorshipEntry: Decodable, Identifiable, Hashable {
    let createdAt: Date?
    let privacyLevel: String?
    let isActive: Bool?
    let sponsorEntity: Entity?
    let tier: Tier?

    struct Entity: Decodable, Hashable {
        let login: String
        let avatarUrl: URL?
        let typename: String?
        enum CodingKeys: String, CodingKey {
            case login, avatarUrl
            case typename = "__typename"
        }
        var isOrganization: Bool { typename == "Organization" }
    }

    struct Tier: Decodable, Hashable {
        let name: String?
        let monthlyPriceInDollars: Int?
        let isOneTime: Bool?
    }

    var id: String {
        (sponsorEntity?.login ?? "private") + "|"
            + (createdAt.map { String($0.timeIntervalSince1970) } ?? "")
    }
    var isPrivate: Bool { privacyLevel == "PRIVATE" || sponsorEntity == nil }
}

/// 仓库所有者的赞助概况（GraphQL 拉，FUNDING.yml 之外补的）
struct SponsorInfo: Hashable {
    let isSponsorable: Bool
    let totalCount: Int
    let entries: [SponsorshipEntry]

    /// 只展示仍在生效的；isActive 缺失按生效算（老数据兜底）
    var activeEntries: [SponsorshipEntry] {
        entries.filter { $0.isActive != false }
    }
}

// MARK: - Dependabot 警报与安全公告

/// GET /repos/{}/dependabot/alerts 的一条警报。
/// 需要仓库管理员或安全权限，没权限 GitHub 回 403，界面如实说明。
struct DependabotAlert: Codable, Identifiable, Hashable {
    let number: Int
    let state: String                 // open / fixed / dismissed / auto_dismissed
    let dependency: Dependency?
    let securityAdvisory: Advisory?
    let securityVulnerability: Vulnerability?
    let htmlUrl: URL?
    let createdAt: Date?
    let fixedAt: Date?

    var id: Int { number }
    var isOpen: Bool { state == "open" }
    var severity: String {
        securityVulnerability?.severity ?? securityAdvisory?.severity ?? "unknown"
    }
    var packageName: String {
        securityVulnerability?.package?.name
            ?? dependency?.package?.name ?? ""
    }
    var ecosystem: String {
        securityVulnerability?.package?.ecosystem
            ?? dependency?.package?.ecosystem ?? ""
    }

    struct Dependency: Codable, Hashable {
        let package: Package?
        let manifestPath: String?
        let scope: String?            // runtime / development
        enum CodingKeys: String, CodingKey {
            case package, scope
            case manifestPath = "manifest_path"
        }
    }

    struct Package: Codable, Hashable {
        let ecosystem: String?
        let name: String?
    }

    struct Advisory: Codable, Hashable {
        let ghsaId: String?
        let cveId: String?
        let summary: String?
        let description: String?
        let severity: String?
        let cvss: CVSS?
        let publishedAt: Date?
        enum CodingKeys: String, CodingKey {
            case summary, description, severity, cvss
            case ghsaId = "ghsa_id"
            case cveId = "cve_id"
            case publishedAt = "published_at"
        }
    }

    struct Vulnerability: Codable, Hashable {
        let package: Package?
        let severity: String?
        let vulnerableVersionRange: String?
        let firstPatchedVersion: PatchedVersion?
        enum CodingKeys: String, CodingKey {
            case package, severity
            case vulnerableVersionRange = "vulnerable_version_range"
            case firstPatchedVersion = "first_patched_version"
        }
    }

    struct PatchedVersion: Codable, Hashable {
        let identifier: String?
    }

    struct CVSS: Codable, Hashable {
        let score: Double?
        let vectorString: String?
        enum CodingKeys: String, CodingKey {
            case score
            case vectorString = "vector_string"
        }
    }

    enum CodingKeys: String, CodingKey {
        case number, state, dependency
        case securityAdvisory = "security_advisory"
        case securityVulnerability = "security_vulnerability"
        case htmlUrl = "html_url"
        case createdAt = "created_at"
        case fixedAt = "fixed_at"
    }
}

/// GET /repos/{}/security-advisories 的一条仓库安全公告（GHSA）。
struct RepoSecurityAdvisory: Codable, Identifiable, Hashable {
    let ghsaId: String
    let cveId: String?
    let summary: String?
    let description: String?
    let severity: String?
    let state: String?                // published / draft / triage / closed / withdrawn
    let htmlUrl: URL?
    let publishedAt: Date?
    let updatedAt: Date?
    let cvss: DependabotAlert.CVSS?
    let vulnerabilities: [Vulnerability]?

    var id: String { ghsaId }
    var isPublished: Bool { state == "published" }

    struct Vulnerability: Codable, Identifiable, Hashable {
        let package: DependabotAlert.Package?
        let vulnerableVersionRange: String?
        let patchedVersions: String?
        var id: String {
            (package?.ecosystem ?? "") + "|" + (package?.name ?? "")
                + "|" + (vulnerableVersionRange ?? "")
        }
        enum CodingKeys: String, CodingKey {
            case package
            case vulnerableVersionRange = "vulnerable_version_range"
            case patchedVersions = "patched_versions"
        }
    }

    enum CodingKeys: String, CodingKey {
        case summary, description, severity, state, cvss, vulnerabilities
        case ghsaId = "ghsa_id"
        case cveId = "cve_id"
        case htmlUrl = "html_url"
        case publishedAt = "published_at"
        case updatedAt = "updated_at"
    }
}

/// 严重度与警报排序/计数的纯逻辑，可单测。
enum SecurityLogic {
    /// critical > high > medium > low > unknown；GitHub 也用 moderate 表示 medium
    static func severityRank(_ severity: String?) -> Int {
        switch severity?.lowercased() {
        case "critical": return 4
        case "high": return 3
        case "medium", "moderate": return 2
        case "low": return 1
        default: return 0
        }
    }

    /// 未关闭的排前面，同组内严重度高的在前，再按创建时间倒序
    static func sortedAlerts(_ alerts: [DependabotAlert]) -> [DependabotAlert] {
        alerts.sorted {
            if $0.isOpen != $1.isOpen { return $0.isOpen }
            let rankA = severityRank($0.severity)
            let rankB = severityRank($1.severity)
            if rankA != rankB { return rankA > rankB }
            return ($0.createdAt ?? .distantPast)
                > ($1.createdAt ?? .distantPast)
        }
    }

    static func openCount(_ alerts: [DependabotAlert]) -> Int {
        alerts.filter(\.isOpen).count
    }

    /// 未关闭警报里 critical+high 的数量（界面红字提醒用）
    static func urgentOpenCount(_ alerts: [DependabotAlert]) -> Int {
        alerts.filter { $0.isOpen && severityRank($0.severity) >= 3 }.count
    }

    static func sortedAdvisories(
        _ advisories: [RepoSecurityAdvisory]) -> [RepoSecurityAdvisory] {
        advisories.sorted {
            if $0.isPublished != $1.isPublished { return $0.isPublished }
            let rankA = severityRank($0.severity)
            let rankB = severityRank($1.severity)
            if rankA != rankB { return rankA > rankB }
            return ($0.publishedAt ?? $0.updatedAt ?? .distantPast)
                > ($1.publishedAt ?? $1.updatedAt ?? .distantPast)
        }
    }
}

// MARK: - 仓库规则集（Rulesets）

/// GET /repos/{}/rulesets 列表项（includes_parents=true 时含组织/企业继承的）。
struct RulesetSummary: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let target: String?               // branch / tag / push
    let sourceType: String?           // Repository / Organization / Enterprise
    let source: String?
    let enforcement: String?          // active / evaluate / disabled
    let nodeId: String?

    /// 不是本仓库建的 = 从组织/企业继承，界面要标出来
    var isInherited: Bool {
        guard let sourceType else { return false }
        return sourceType.lowercased() != "repository"
    }
    var isActive: Bool { enforcement == "active" }

    enum CodingKeys: String, CodingKey {
        case id, name, target, source, enforcement
        case sourceType = "source_type"
        case nodeId = "node_id"
    }
}

/// GET /repos/{}/rulesets/{id} 详情：条件 + 规则 + 可绕过名单。
struct RulesetDetail: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let target: String?
    let sourceType: String?
    let source: String?
    let enforcement: String?
    let conditions: Conditions?
    let rules: [RulesetRule]?
    let bypassActors: [BypassActor]?
    let currentUserCanBypass: String? // always / pull_requests_only / never
    let htmlUrl: URL?

    var isInherited: Bool {
        guard let sourceType else { return false }
        return sourceType.lowercased() != "repository"
    }

    struct Conditions: Codable, Hashable {
        let refName: RefName?
        let repositoryName: NamePattern?
        let repositoryId: RepositoryIds?
        enum CodingKeys: String, CodingKey {
            case refName = "ref_name"
            case repositoryName = "repository_name"
            case repositoryId = "repository_id"
        }
    }

    struct RefName: Codable, Hashable {
        let include: [String]?
        let exclude: [String]?
    }

    struct NamePattern: Codable, Hashable {
        let include: [String]?
        let exclude: [String]?
        let protected: Bool?
    }

    struct RepositoryIds: Codable, Hashable {
        let repositoryIds: [Int]?
        enum CodingKeys: String, CodingKey {
            case repositoryIds = "repository_ids"
        }
    }

    struct BypassActor: Codable, Identifiable, Hashable {
        let actorId: Int?
        let actorType: String?        // Integration / OrganizationAdmin / RepositoryRole / Team / DeployKey
        let bypassMode: String?       // always / pull_request / exempt
        var id: String {
            "\(actorType ?? "")|\(actorId ?? 0)|\(bypassMode ?? "")"
        }
        enum CodingKeys: String, CodingKey {
            case actorId = "actor_id"
            case actorType = "actor_type"
            case bypassMode = "bypass_mode"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, target, source, enforcement, conditions, rules
        case sourceType = "source_type"
        case bypassActors = "bypass_actors"
        case currentUserCanBypass = "current_user_can_bypass"
        case htmlUrl = "html_url"
        // 详情接口把链接放在 _links.html.href，html_url 不一定有
        case links = "_links"
    }

    private struct Links: Codable, Hashable {
        struct Link: Codable, Hashable { let href: URL? }
        let html: Link?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        target = try c.decodeIfPresent(String.self, forKey: .target)
        sourceType = try c.decodeIfPresent(String.self, forKey: .sourceType)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        enforcement = try c.decodeIfPresent(String.self, forKey: .enforcement)
        conditions = try c.decodeIfPresent(Conditions.self, forKey: .conditions)
        rules = try c.decodeIfPresent([RulesetRule].self, forKey: .rules)
        bypassActors = try c.decodeIfPresent([BypassActor].self,
                                             forKey: .bypassActors)
        currentUserCanBypass = try c.decodeIfPresent(
            String.self, forKey: .currentUserCanBypass)
        let direct = try c.decodeIfPresent(URL.self, forKey: .htmlUrl)
        let nested = try c.decodeIfPresent(Links.self, forKey: .links)?
            .html?.href
        htmlUrl = direct ?? nested
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(target, forKey: .target)
        try c.encodeIfPresent(sourceType, forKey: .sourceType)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(enforcement, forKey: .enforcement)
        try c.encodeIfPresent(conditions, forKey: .conditions)
        try c.encodeIfPresent(rules, forKey: .rules)
        try c.encodeIfPresent(bypassActors, forKey: .bypassActors)
        try c.encodeIfPresent(currentUserCanBypass,
                              forKey: .currentUserCanBypass)
        try c.encodeIfPresent(htmlUrl, forKey: .htmlUrl)
    }
}

/// 规则集里的一条规则。parameters 各规则字段完全不同，
/// 用全可选字段兜住常用参数，未知参数不解码也不报错。
struct RulesetRule: Codable, Identifiable, Hashable {
    let type: String
    let parameters: Parameters?

    var id: String { type }

    struct Parameters: Codable, Hashable {
        // pull_request
        let requiredApprovingReviewCount: Int?
        let dismissStaleReviewsOnPush: Bool?
        let requireCodeOwnerReview: Bool?
        let requireLastPushApproval: Bool?
        let requiredReviewThreadResolution: Bool?
        let allowedMergeMethods: [String]?
        // required_status_checks
        let requiredStatusChecks: [StatusCheck]?
        let strictRequiredStatusChecksPolicy: Bool?
        let doNotEnforceOnCreate: Bool?
        // 模式类（commit_message_pattern 等）
        let name: String?
        let negate: Bool?
        let operatorName: String?
        let pattern: String?
        // 文件限制类
        let restrictedFilePaths: [String]?
        let maxFilePathLength: Int?
        let restrictedFileExtensions: [String]?
        let maxFileSize: Int?
        // required_deployments
        let requiredDeploymentEnvironments: [String]?
        // update（允许强制推送的名单在 bypass 里，这里是开关）
        let updateAllowsFetchAndMerge: Bool?

        struct StatusCheck: Codable, Identifiable, Hashable {
            let context: String
            let integrationId: Int?
            var id: String { context }
            enum CodingKeys: String, CodingKey {
                case context
                case integrationId = "integration_id"
            }
        }

        enum CodingKeys: String, CodingKey {
            case name, negate, pattern
            case requiredApprovingReviewCount = "required_approving_review_count"
            case dismissStaleReviewsOnPush = "dismiss_stale_reviews_on_push"
            case requireCodeOwnerReview = "require_code_owner_review"
            case requireLastPushApproval = "require_last_push_approval"
            case requiredReviewThreadResolution = "required_review_thread_resolution"
            case allowedMergeMethods = "allowed_merge_methods"
            case requiredStatusChecks = "required_status_checks"
            case strictRequiredStatusChecksPolicy = "strict_required_status_checks_policy"
            case doNotEnforceOnCreate = "do_not_enforce_on_create"
            case operatorName = "operator"
            case restrictedFilePaths = "restricted_file_paths"
            case maxFilePathLength = "max_file_path_length"
            case restrictedFileExtensions = "restricted_file_extensions"
            case maxFileSize = "max_file_size"
            case requiredDeploymentEnvironments = "required_deployment_environments"
            case updateAllowsFetchAndMerge = "update_allows_fetch_and_merge"
        }
    }
}

enum RulesetLogic {
    /// 生效中的排前面，评估中其次，已停用最后；同组按名字排
    static func sorted(_ rulesets: [RulesetSummary]) -> [RulesetSummary] {
        func rank(_ enforcement: String?) -> Int {
            switch enforcement {
            case "active": return 0
            case "evaluate": return 1
            default: return 2
            }
        }
        return rulesets.sorted {
            let a = rank($0.enforcement), b = rank($1.enforcement)
            if a != b { return a < b }
            return $0.name.localizedCompare($1.name) == .orderedAscending
        }
    }

    static func activeCount(_ rulesets: [RulesetSummary]) -> Int {
        rulesets.filter(\.isActive).count
    }
}

// MARK: - 依赖图（GraphQL dependencyGraphManifests）

/// 一个依赖清单文件（如 Package.swift、package-lock.json）及其依赖。
struct DependencyManifest: Decodable, Identifiable, Hashable {
    let filename: String?
    let blobPath: String?
    let dependenciesCount: Int?
    let dependencies: Connection?

    struct Connection: Decodable, Hashable {
        let totalCount: Int?
        let nodes: [DependencyEntry]?
    }

    var id: String { blobPath ?? filename ?? "" }
    var entries: [DependencyEntry] { dependencies?.nodes ?? [] }
    /// 接口只回前 100 条时如实标注截断
    var isTruncated: Bool {
        (dependenciesCount ?? 0) > entries.count
    }
}

struct DependencyEntry: Decodable, Identifiable, Hashable {
    let packageName: String?
    let requirements: String?
    let packageManager: String?
    let hasDependencies: Bool?
    let repository: RepoRef?

    struct RepoRef: Decodable, Hashable {
        let nameWithOwner: String?
        let url: URL?
    }

    var id: String {
        (packageManager ?? "") + "|" + (packageName ?? "")
            + "|" + (requirements ?? "")
    }
}

enum DependencyLogic {
    static func totalDependencies(_ manifests: [DependencyManifest]) -> Int {
        manifests.reduce(0) { $0 + ($1.dependenciesCount ?? $1.entries.count) }
    }

    /// 按包管理器计数（npm / SwiftPM / pip…），多的排前面
    static func managerCounts(
        _ manifests: [DependencyManifest]) -> [(manager: String, count: Int)] {
        var counts: [String: Int] = [:]
        for manifest in manifests {
            for entry in manifest.entries {
                let manager = entry.packageManager ?? "unknown"
                counts[manager, default: 0] += 1
            }
        }
        return counts.map { (manager: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.manager < $1.manager
            }
    }
}
