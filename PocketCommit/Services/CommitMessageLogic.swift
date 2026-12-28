import Foundation

/// 提交信息模板（Conventional Commits）+ 规范检查纯逻辑。
/// 检查只提醒不拦截：仓库没要求规范时普通一句话也完全可以提交。

enum CommitType: String, CaseIterable, Identifiable {
    case feat, fix, docs, style, refactor, perf, test, build, ci, chore, revert
    var id: String { rawValue }
    var title: String {
        switch self {
        case .feat: return NSLocalizedString("新功能", comment: "")
        case .fix: return NSLocalizedString("修 bug", comment: "")
        case .docs: return NSLocalizedString("文档", comment: "")
        case .style: return NSLocalizedString("格式", comment: "")
        case .refactor: return NSLocalizedString("重构", comment: "")
        case .perf: return NSLocalizedString("性能", comment: "")
        case .test: return NSLocalizedString("测试", comment: "")
        case .build: return NSLocalizedString("构建", comment: "")
        case .ci: return NSLocalizedString("持续集成", comment: "")
        case .chore: return NSLocalizedString("杂项", comment: "")
        case .revert: return NSLocalizedString("回滚", comment: "")
        }
    }
}

struct CommitLintIssue: Identifiable, Hashable {
    enum Kind: Hashable {
        case emptySubject
        case subjectTooLong(Int)
        case subjectEndsWithPeriod
        case unknownType(String)
        case missingBlankLineAfterSubject
        case bodyLineTooLong(Int)
        case wipSubject
        case breakingWithoutFooter
    }
    let kind: Kind
    var id: String { "\(kind)" }
}

enum CommitMessageLogic {
    static let subjectLimit = 72
    static let bodyLineLimit = 100

    /// 范围名校验：可空；非空时不含括号/冒号/换行，长度 ≤ 30。
    static func isValidScope(_ scope: String) -> Bool {
        let s = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return true }
        guard s.count <= 30 else { return false }
        return !s.contains(where: { "()!：:\n\r".contains($0) })
    }

    /// 按模板拼提交信息：type(scope)!: subject，空行，正文，空行，页脚。
    /// subject 为空或 scope 不合法返回 nil，不拼假信息。
    static func build(type: CommitType, scope: String, breaking: Bool,
                      subject: String, body: String = "",
                      footer: String = "") -> String? {
        let subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty, isValidScope(scope) else { return nil }
        var header = type.rawValue
        if !scope.isEmpty { header += "(\(scope))" }
        if breaking { header += "!" }
        header += ": \(subject)"
        var parts = [header]
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { parts.append(body) }
        let footer = footer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !footer.isEmpty { parts.append(footer) }
        return parts.joined(separator: "\n\n")
    }

    /// 解析 Conventional Commits 头行。不是该格式返回 nil（普通信息不算错）。
    static func parseHeader(_ message: String)
        -> (type: String, scope: String?, breaking: Bool, subject: String)? {
        let first = message.components(separatedBy: "\n").first ?? ""
        guard let colon = first.range(of: ": ") else { return nil }
        let head = String(first[..<colon.lowerBound])
        let subject = String(first[colon.upperBound...])
        guard !subject.isEmpty else { return nil }
        var rest = head
        var breaking = false
        if rest.hasSuffix("!") { breaking = true; rest = String(rest.dropLast()) }
        var scope: String?
        if let open = rest.firstIndex(of: "("), rest.hasSuffix(")") {
            scope = String(rest[rest.index(after: open)..<rest.index(before: rest.endIndex)])
            // feat(): / feat(a(b)): 不是合法头行，不认（build 也拼不出这种）
            guard let scope, isValidScope(scope), !scope.isEmpty else { return nil }
            rest = String(rest[..<open])
        }
        // type 必须是纯小写字母，否则是普通句子里的冒号，不认
        guard !rest.isEmpty,
              rest.allSatisfy({ $0.isASCII && $0.isLowercase && $0.isLetter })
        else { return nil }
        return (rest, scope, breaking, subject)
    }

    /// 规范检查：只挑真问题，普通一句话信息最多提醒长度/WIP，不强推格式。
    static func lint(_ message: String) -> [CommitLintIssue] {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return [CommitLintIssue(kind: .emptySubject)]
        }
        let lines = trimmed.components(separatedBy: "\n")
        let subject = lines[0].trimmingCharacters(in: .whitespaces)
        var issues: [CommitLintIssue] = []
        if subject.count > subjectLimit {
            issues.append(.init(kind: .subjectTooLong(subject.count)))
        }
        if subject.hasSuffix(".") || subject.hasSuffix("。") {
            issues.append(.init(kind: .subjectEndsWithPeriod))
        }
        let lower = subject.lowercased()
        if lower == "wip" || lower.hasPrefix("wip:") || lower.hasPrefix("wip ") {
            issues.append(.init(kind: .wipSubject))
        }
        if let parsed = parseHeader(trimmed) {
            if CommitType(rawValue: parsed.type) == nil {
                issues.append(.init(kind: .unknownType(parsed.type)))
            }
            if parsed.breaking,
               !trimmed.contains("BREAKING CHANGE:"),
               !trimmed.contains("BREAKING-CHANGE:") {
                issues.append(.init(kind: .breakingWithoutFooter))
            }
        }
        if lines.count > 1,
           !lines[1].trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(.init(kind: .missingBlankLineAfterSubject))
        }
        for line in lines.dropFirst() where line.count > bodyLineLimit {
            issues.append(.init(kind: .bodyLineTooLong(line.count)))
            break
        }
        return issues
    }

    /// 按改动文件猜类型：全是文档→docs，全是测试→test，
    /// 全是工作流→ci，全是构建配置→build；混杂返回 nil 不乱猜。
    static func suggestType(paths: [String]) -> CommitType? {
        guard !paths.isEmpty else { return nil }
        let lower = paths.map { $0.lowercased() }
        func all(_ test: (String) -> Bool) -> Bool { lower.allSatisfy(test) }
        if all({ $0.hasSuffix(".md") || $0.hasSuffix(".rst")
            || $0.hasPrefix("docs/") || $0.contains("/docs/") }) {
            return .docs
        }
        if paths.allSatisfy(isTestPath) { return .test }
        if all({ $0.hasPrefix(".github/workflows/") }) { return .ci }
        if all({ ["package.swift", "project.yml", "package.json", "cargo.toml",
                  "go.mod", "pom.xml", "build.gradle", "makefile",
                  "dockerfile"].contains(($0 as NSString).lastPathComponent)
            || $0.hasSuffix(".xcodeproj/project.pbxproj") }) {
            return .build
        }
        return nil
    }

    /// 测试文件判定按路径段/文件名前后缀，不做子串包含：
    /// 否则 src/latest.swift（含 test）、special.swift（含 spec）
    /// 会被误判成测试文件，提交类型预选就错了。
    static func isTestPath(_ path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        let dirs = components.dropLast().map { $0.lowercased() }
        if dirs.contains(where: {
            ["test", "tests", "__tests__", "spec", "specs", "testing"].contains($0)
        }) { return true }
        guard let file = components.last else { return false }
        let lower = file.lowercased()
        if lower.hasPrefix("test_") || lower.hasPrefix("test-")
            || lower.contains(".test.") || lower.contains(".spec.")
            || lower.contains("_test.") || lower.contains("-test.") {
            return true
        }
        // FooTests.swift / FooSpec.kt 这类驼峰后缀（保留大小写判定，
        // latest.swift 的小写 test 结尾不算）
        let stem = (file as NSString).deletingPathExtension
        return ["Tests", "Test", "Specs", "Spec"].contains {
            stem.hasSuffix($0) && stem.count > $0.count
        }
    }
}
