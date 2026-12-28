import Foundation
import Combine

/// 深链接 / GitHub 链接识别的纯逻辑（可单测，不碰 UI 与网络）。
///
/// 支持两种入口，最终都归一成 `DeepLinkTarget`：
/// 1. App 自己的 `pocketcommit://` 链接（在 project.yml 注册了 URL scheme）：
///    - `pocketcommit://repo/owner/name`
///    - `pocketcommit://owner/name`（简写，等同 repo）
///    - `pocketcommit://file/owner/name/path/to/file.swift?branch=main&line=10`
///    - `pocketcommit://issue/owner/name/123`
///    - `pocketcommit://pull/owner/name/123`
///    - `pocketcommit://user/login`
/// 2. GitHub 网页链接（剪贴板里复制的、别人分享的）：
///    - `https://github.com/owner/name`
///    - `https://github.com/owner/name/blob/<branch>/<path>#L10-L20`
///    - `https://github.com/owner/name/tree/<branch>[/<path>]`
///    - `https://github.com/owner/name/issues/123` / `pull/123`
///    - `https://github.com/login`（个人主页；保留路径如 settings 不认）
///    - `https://raw.githubusercontent.com/owner/name/<branch>/<path>`
///
/// 分支名可以含斜杠，blob/tree 链接里「分支到哪结束、路径从哪开始」光看
/// URL 分不出来：这里先把第一段当分支、其余当路径存进
/// `branchPathSegments`，真正打开时用仓库分支列表做最长前缀匹配
/// （`splitBranchPath`），匹配不上再退回第一段。
enum DeepLinkTarget: Equatable, Hashable, Identifiable {
    case repository(fullName: String)
    /// branchPathSegments 为 blob/tree 后面的全部段；branch 已知时
    /// （pocketcommit://file 带 ?branch=）segments 只含路径段。
    case file(fullName: String, branch: String?, branchPathSegments: [String], line: Int?)
    case issue(fullName: String, number: Int, isPullRequest: Bool?)
    case user(login: String)

    var id: String {
        switch self {
        case .repository(let fullName):
            return "repo:" + fullName
        case .file(let fullName, let branch, let segments, let line):
            return "file:" + fullName + "@" + (branch ?? "")
                + "/" + segments.joined(separator: "/")
                + (line.map { "#L\($0)" } ?? "")
        case .issue(let fullName, let number, let isPR):
            return "issue:" + fullName + "#\(number):\(isPR.map(String.init) ?? "?")"
        case .user(let login):
            return "user:" + login
        }
    }

    /// 展示用的一行描述（本地化在界面层做，这里只给原始标识）。
    var displayText: String {
        switch self {
        case .repository(let fullName):
            return fullName
        case .file(let fullName, _, let segments, let line):
            let path = segments.joined(separator: "/")
            return fullName + "/" + path + (line.map { " · L\($0)" } ?? "")
        case .issue(let fullName, let number, _):
            return fullName + " #\(number)"
        case .user(let login):
            return "@" + login
        }
    }
}

enum DeepLinkParser {
    /// github.com 根路径下不是用户名的保留段（单段时不认成个人主页）。
    static let reservedTopLevel: Set<String> = [
        "about", "account", "apps", "codespaces", "collections", "contact",
        "dashboard", "enterprise", "events", "explore", "features",
        "gist", "gists", "home", "issues", "join", "login", "logout",
        "marketplace", "new", "notifications", "orgs", "organizations",
        "pricing", "pulls", "search", "security", "settings", "signup",
        "site", "sponsors", "topics", "trending", "users"
    ]

    /// 解析任意 URL：pocketcommit:// 或 github.com / raw.githubusercontent.com。
    /// 认不出来返回 nil，界面如实提示，不猜。
    static func parse(_ url: URL) -> DeepLinkTarget? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "pocketcommit" {
            return parsePocketCommit(url)
        }
        guard scheme == "https" || scheme == "http" else { return nil }
        let host = url.host?.lowercased() ?? ""
        if host == "github.com" || host == "www.github.com" {
            return parseGitHubWeb(url)
        }
        if host == "raw.githubusercontent.com" {
            let segments = pathSegments(url)
            guard segments.count >= 4, isValidFullName(segments[0], segments[1])
            else { return nil }
            return .file(fullName: "\(segments[0])/\(segments[1])",
                         branch: nil,
                         branchPathSegments: Array(segments.dropFirst(2)),
                         line: lineNumber(fromFragment: url.fragment))
        }
        return nil
    }

    /// 从一段文本（剪贴板内容、分享过来的文字）里找第一个能打开的链接。
    /// 找不到链接时，若整段文本正好是 `owner/repo`，也认成仓库。
    static func extract(fromText text: String) -> DeepLinkTarget? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 先按空白切词逐个试，词尾的标点/括号剥掉再试
        let trimSet = CharacterSet(charactersIn: "<>\"'()[]{}，。；、！？")
        for token in trimmed.split(whereSeparator: { $0.isWhitespace }) {
            let candidate = String(token).trimmingCharacters(in: trimSet)
            if let url = URL(string: candidate),
               let target = parse(url) {
                return target
            }
            // 没带 scheme 的 github.com/... 也认
            if candidate.lowercased().hasPrefix("github.com/"),
               let url = URL(string: "https://" + candidate),
               let target = parse(url) {
                return target
            }
        }
        // 整段就是 owner/repo（可带 .git 后缀）
        var bare = trimmed
        if bare.hasSuffix(".git") { bare = String(bare.dropLast(4)) }
        let parts = bare.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count == 2, isValidFullName(String(parts[0]), String(parts[1])) {
            return .repository(fullName: bare)
        }
        return nil
    }

    /// 生成 pocketcommit:// 链接（分享给装了 PocketCommit 的人点开直达）。
    static func url(for target: DeepLinkTarget) -> URL? {
        switch target {
        case .repository(let fullName):
            return URL(string: "pocketcommit://repo/\(encodeSegments(fullName))")
        case .file(let fullName, let branch, let segments, let line):
            var string = "pocketcommit://file/\(encodeSegments(fullName))/"
                + segments.map(encodeSegment).joined(separator: "/")
            var query: [String] = []
            if let branch, !branch.isEmpty {
                query.append("branch=" + encodeSegment(branch))
            }
            if let line, line > 0 { query.append("line=\(line)") }
            if !query.isEmpty { string += "?" + query.joined(separator: "&") }
            return URL(string: string)
        case .issue(let fullName, let number, let isPR):
            let kind = isPR == true ? "pull" : "issue"
            return URL(string: "pocketcommit://\(kind)/\(encodeSegments(fullName))/\(number)")
        case .user(let login):
            return URL(string: "pocketcommit://user/\(encodeSegment(login))")
        }
    }

    /// blob/tree 链接的分支/路径切分：拿仓库真实分支列表做最长前缀匹配
    /// （分支名含斜杠时只有这样才分得对）；一个都匹配不上时第一段当分支。
    /// segments 至少要剩一段路径，切不出来返回 nil。
    static func splitBranchPath(segments: [String], branches: [String])
        -> (branch: String, path: String)? {
        guard segments.count >= 2 else { return nil }
        var best: (branch: String, consumed: Int)?
        for branch in branches {
            let branchSegments = branch.split(separator: "/").map(String.init)
            guard !branchSegments.isEmpty,
                  branchSegments.count < segments.count,
                  Array(segments.prefix(branchSegments.count)) == branchSegments
            else { continue }
            if best == nil || branchSegments.count > best!.consumed {
                best = (branch, branchSegments.count)
            }
        }
        if let best {
            return (best.branch,
                    segments.dropFirst(best.consumed).joined(separator: "/"))
        }
        return (segments[0], segments.dropFirst().joined(separator: "/"))
    }

    // MARK: - 内部解析

    private static func parsePocketCommit(_ url: URL) -> DeepLinkTarget? {
        // pocketcommit://repo/owner/name —— 第一段在 host 位置；
        // 简写 pocketcommit://owner/name —— 第一段是 owner。
        // URL.host 会把大小写归一化，owner 名大小写会丢，
        // 所以从原始字符串切段保真（GitHub 虽不区分大小写，展示要准）。
        let raw = url.absoluteString
        guard let schemeEnd = raw.range(of: "://") else { return nil }
        var pathPart = String(raw[schemeEnd.upperBound...])
        if let cut = pathPart.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            pathPart = String(pathPart[..<cut])
        }
        let segments = pathPart.split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).removingPercentEncoding ?? String($0) }
        guard let head = segments.first?.lowercased() else { return nil }
        let rest = Array(segments.dropFirst())
        switch head {
        case "repo":
            guard rest.count == 2, isValidFullName(rest[0], rest[1]) else { return nil }
            return .repository(fullName: "\(rest[0])/\(rest[1])")
        case "file":
            guard rest.count >= 3, isValidFullName(rest[0], rest[1]) else { return nil }
            let query = queryItems(url)
            let branch = query["branch"]
            let line = query["line"].flatMap(Int.init)
                ?? lineNumber(fromFragment: url.fragment)
            return .file(fullName: "\(rest[0])/\(rest[1])",
                         branch: (branch?.isEmpty == false) ? branch : nil,
                         branchPathSegments: Array(rest.dropFirst(2)),
                         line: line)
        case "issue", "pull":
            guard rest.count == 3, isValidFullName(rest[0], rest[1]),
                  let number = Int(rest[2]), number > 0 else { return nil }
            return .issue(fullName: "\(rest[0])/\(rest[1])", number: number,
                          isPullRequest: head == "pull")
        case "user":
            guard rest.count == 1, isValidLogin(rest[0]) else { return nil }
            return .user(login: rest[0])
        default:
            // 简写：pocketcommit://owner/name
            guard segments.count == 2,
                  isValidFullName(segments[0], segments[1]) else { return nil }
            return .repository(fullName: "\(segments[0])/\(segments[1])")
        }
    }

    private static func parseGitHubWeb(_ url: URL) -> DeepLinkTarget? {
        let segments = pathSegments(url)
        if segments.count == 1 {
            let login = segments[0]
            guard !reservedTopLevel.contains(login.lowercased()),
                  isValidLogin(login) else { return nil }
            return .user(login: login)
        }
        guard segments.count >= 2 else { return nil }
        var repoName = segments[1]
        if repoName.hasSuffix(".git") { repoName = String(repoName.dropLast(4)) }
        guard isValidFullName(segments[0], repoName) else { return nil }
        let fullName = "\(segments[0])/\(repoName)"
        guard segments.count > 2 else { return .repository(fullName: fullName) }
        switch segments[2].lowercased() {
        case "blob", "tree":
            // tree 只带分支没路径时进仓库页即可，不硬开文件
            guard segments.count >= 5 else { return .repository(fullName: fullName) }
            return .file(fullName: fullName, branch: nil,
                         branchPathSegments: Array(segments.dropFirst(3)),
                         line: lineNumber(fromFragment: url.fragment))
        case "issues", "pull":
            guard segments.count >= 4, let number = Int(segments[3]), number > 0
            else { return .repository(fullName: fullName) }
            return .issue(fullName: fullName, number: number,
                          isPullRequest: segments[2].lowercased() == "pull")
        default:
            // actions/releases/settings 等仓库子页：先打开仓库本身
            return .repository(fullName: fullName)
        }
    }

    /// URL path 段（已百分号解码，去空段）。
    static func pathSegments(_ url: URL) -> [String] {
        url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
    }

    private static func queryItems(_ url: URL) -> [String: String] {
        var result: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems ?? [] {
            result[item.name] = item.value
        }
        return result
    }

    /// `#L10` / `#L10-L20` 取起始行；别的 fragment 返回 nil。
    static func lineNumber(fromFragment fragment: String?) -> Int? {
        guard let fragment, fragment.hasPrefix("L") else { return nil }
        let digits = fragment.dropFirst().prefix(while: { $0.isNumber })
        guard let line = Int(digits), line > 0 else { return nil }
        return line
    }

    static func isValidLogin(_ login: String) -> Bool {
        // GitHub 用户名：字母数字与连字符，不以连字符开头/结尾，≤39
        guard !login.isEmpty, login.count <= 39,
              !login.hasPrefix("-"), !login.hasSuffix("-") else { return false }
        return login.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    static func isValidFullName(_ owner: String, _ repo: String) -> Bool {
        guard isValidLogin(owner) else { return false }
        guard !repo.isEmpty, repo.count <= 100,
              repo != ".", repo != ".." else { return false }
        return repo.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "."
        }
    }

    private static func encodeSegment(_ segment: String) -> String {
        segment.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? segment
    }

    private static func encodeSegments(_ path: String) -> String {
        path.split(separator: "/").map { encodeSegment(String($0)) }
            .joined(separator: "/")
    }
}

/// 快捷搜索的模糊匹配打分（纯逻辑）：子序列匹配 + 前缀/词首加分。
/// 分数只用来排序，匹配不上返回 nil。
enum FuzzyMatch {
    static func score(query: String, in candidate: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !q.isEmpty else { return 0 }
        let c = Array(candidate.lowercased())
        var qi = 0
        var score = 0
        var previousMatched = false
        for (index, char) in c.enumerated() {
            guard qi < q.count else { break }
            if char == q[qi] {
                score += 10
                if previousMatched { score += 15 }          // 连续命中
                if index == 0 { score += 20 }               // 开头命中
                else if "/-_ .".contains(c[index - 1]) {
                    score += 12                             // 词首命中
                }
                qi += 1
                previousMatched = true
            } else {
                previousMatched = false
            }
        }
        guard qi == q.count else { return nil }
        // 候选越短越靠前（同分时短名字优先）
        return score - min(candidate.count, 60) / 6
    }

    /// 按分数从高到低排，匹配不上的滤掉；同分保持原序（稳定）。
    static func ranked<T>(_ items: [T], query: String,
                          text: (T) -> String) -> [T] {
        items.enumerated()
            .compactMap { index, item -> (item: T, score: Int, index: Int)? in
                guard let score = score(query: query, in: text(item))
                else { return nil }
                return (item, score, index)
            }
            .sorted {
                $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index
            }
            .map(\.item)
    }
}

/// 快捷搜索历史（纯逻辑 + UserDefaults 存储）：去重置顶、上限截断。
enum SearchHistoryLogic {
    static let limit = 12

    static func recording(_ query: String, into list: [String],
                          limit: Int = limit) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        var result = list.filter {
            $0.caseInsensitiveCompare(trimmed) != .orderedSame
        }
        result.insert(trimmed, at: 0)
        return Array(result.prefix(max(limit, 0)))
    }
}

@MainActor
final class SearchHistoryStore: ObservableObject {
    static let shared = SearchHistoryStore()
    @Published private(set) var items: [String] = []

    private let defaults: UserDefaults
    private let key = "quickSearchHistory.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = defaults.stringArray(forKey: key) ?? []
    }

    func record(_ query: String) {
        items = SearchHistoryLogic.recording(query, into: items)
        defaults.set(items, forKey: key)
    }

    func clear() {
        items = []
        defaults.removeObject(forKey: key)
    }
}
