import Foundation

/// 分享/克隆/草稿分组的纯逻辑（可单测，不碰 UI 与网络）。
enum ShareTools {
    /// GitHub 文件永久链接：https://github.com/{owner}/{repo}/blob/{branch}/{path}#L{a}-L{b}
    /// branch/path 逐段百分号编码（分支名含 / 时 GitHub 网页同样按段处理，保留斜杠）。
    static func filePermalink(repoFullName: String, branch: String, path: String,
                              startLine: Int? = nil, endLine: Int? = nil) -> URL? {
        let branchPart = encodeSegments(branch)
        let pathPart = encodeSegments(path)
        guard repoWebURL(repoFullName: repoFullName) != nil,
              !branchPart.isEmpty, !pathPart.isEmpty else { return nil }
        var string = "https://github.com/\(encodeSegments(repoFullName))/blob/\(branchPart)/\(pathPart)"
        if let startLine, startLine > 0 {
            if let endLine, endLine > startLine {
                string += "#L\(startLine)-L\(endLine)"
            } else {
                string += "#L\(startLine)"
            }
        }
        return URL(string: string)
    }

    static func repoWebURL(repoFullName: String) -> URL? {
        let parts = repoFullName.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        return URL(string: "https://github.com/\(encodeSegments(repoFullName))")
    }

    static func httpsCloneURL(repoFullName: String) -> String {
        "https://github.com/\(repoFullName).git"
    }

    static func sshCloneURL(repoFullName: String) -> String {
        "git@github.com:\(repoFullName).git"
    }

    /// 把用户选的行号范围夹到 [1, lineCount] 并保证 start <= end。
    static func clampLineRange(start: Int, end: Int, lineCount: Int) -> (Int, Int) {
        let maxLine = max(1, lineCount)
        let a = min(max(1, start), maxLine)
        let b = min(max(1, end), maxLine)
        return (min(a, b), max(a, b))
    }

    /// 截取行号范围内的代码（1 起，含端点）。
    static func snippet(source: String, start: Int, end: Int) -> String {
        let lines = source.components(separatedBy: "\n")
        let (a, b) = clampLineRange(start: start, end: end, lineCount: lines.count)
        return lines[(a - 1)...(b - 1)].joined(separator: "\n")
    }

    /// 分享卡文本：标题行 + 代码块 + 链接，粘到聊天/文档里都好看。
    static func shareCardText(repoFullName: String, path: String, branch: String,
                              start: Int, end: Int, code: String, link: URL?) -> String {
        var parts = ["\(repoFullName) · \(path) (\(branch)) L\(start)-L\(end)",
                     "```", code, "```"]
        if let link { parts.append(link.absoluteString) }
        return parts.joined(separator: "\n")
    }

    private static func encodeSegments(_ value: String) -> String {
        value.split(separator: "/", omittingEmptySubsequences: false)
            .map { segment in
                segment.addingPercentEncoding(
                    withAllowedCharacters: .urlPathAllowed) ?? String(segment)
            }
            .joined(separator: "/")
    }
}

/// 草稿按 仓库+分支 分组（草稿箱页用）。
struct DraftGroup: Identifiable {
    let repoFullName: String
    let branch: String
    let changes: [DraftChange]
    var id: String { "\(repoFullName)@\(branch)" }
    var latestUpdate: Date { changes.map(\.updatedAt).max() ?? .distantPast }
}

enum DraftGrouping {
    static func groups(from changes: [DraftChange]) -> [DraftGroup] {
        let grouped = Dictionary(grouping: changes) { "\($0.repoFullName)@\($0.branch)" }
        return grouped.values.compactMap { items -> DraftGroup? in
            guard let first = items.first else { return nil }
            return DraftGroup(repoFullName: first.repoFullName, branch: first.branch,
                              changes: items.sorted { $0.path < $1.path })
        }
        .sorted { $0.latestUpdate > $1.latestUpdate }
    }
}
