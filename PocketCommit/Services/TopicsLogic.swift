import Foundation

/// 仓库话题探索：按话题找仓库。
/// GitHub 搜索支持 topic: 限定符；话题名规则与 GitHub 一致：
/// 小写字母/数字/连字符，1–50 字符，不能以连字符开头或结尾。
enum TopicsLogic {
    /// 常用话题目录（点选直达，不用手输）。
    static let popular: [String] = [
        "swift", "ios", "swiftui", "android", "kotlin", "flutter",
        "react", "vue", "typescript", "javascript", "python", "go",
        "rust", "machine-learning", "artificial-intelligence", "llm",
        "self-hosted", "docker", "kubernetes", "cli", "game",
        "webassembly", "blockchain", "security", "devtools"
    ]

    /// 规范化用户输入：去空白、转小写、空格/下划线转连字符、合并连续连字符。
    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        s = s.replacingOccurrences(of: " ", with: "-")
        s = s.replacingOccurrences(of: "_", with: "-")
        while s.contains("--") {
            s = s.replacingOccurrences(of: "--", with: "-")
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// 是否合法话题名（规范化后判定）。
    static func isValid(_ raw: String) -> Bool {
        let s = normalize(raw)
        guard !s.isEmpty, s.count <= 50 else { return false }
        guard !s.hasPrefix("-"), !s.hasSuffix("-") else { return false }
        // 只认 ASCII：isLowercase/isNumber 会放行 ß、一 等非 ASCII 字符，
        // GitHub 话题名不接受，搜了也只会无结果。
        return s.allSatisfy {
            ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") || $0 == "-"
        }
    }

    /// 搜索查询：topic:xxx，可叠加语言与星标下限。
    static func query(topic: String, language: String? = nil,
                      minStars: Int = 0) -> String {
        var parts = ["topic:\(normalize(topic))"]
        if let language, !language.isEmpty {
            // C++/C# 等含符号的语言名要加引号，否则搜索解析会出错
            if language.allSatisfy({ $0.isLetter || $0.isNumber }) {
                parts.append("language:\(language)")
            } else {
                parts.append("language:\"\(language)\"")
            }
        }
        if minStars > 0 {
            parts.append("stars:>=\(minStars)")
        }
        return parts.joined(separator: " ")
    }

    /// 从一批仓库的话题里统计相关话题（排除当前话题），按出现次数排。
    static func relatedTopics(from repos: [Repository],
                              excluding current: String,
                              limit: Int = 12) -> [String] {
        let cur = normalize(current)
        var counts: [String: Int] = [:]
        for repo in repos {
            for topic in repo.topics ?? [] {
                let t = normalize(topic)
                guard t != cur, isValid(t) else { continue }
                counts[t, default: 0] += 1
            }
        }
        return counts.sorted {
            $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key
        }.prefix(limit).map(\.key)
    }

    /// 分页合并去重（按仓库 id）。
    static func merged(_ existing: [Repository],
                       _ new: [Repository]) -> [Repository] {
        var seen = Set(existing.map(\.id))
        var result = existing
        for repo in new where !seen.contains(repo.id) {
            seen.insert(repo.id)
            result.append(repo)
        }
        return result
    }
}
