import Foundation

/// 克隆命令生成 + .gitignore 生成器的纯逻辑（可单测，不碰 UI 与网络）。

enum CloneMethod: String, CaseIterable, Identifiable {
    case https, ssh, gh
    var id: String { rawValue }
    var title: String {
        switch self {
        case .https: return "HTTPS"
        case .ssh: return "SSH"
        case .gh: return "GitHub CLI"
        }
    }
}

enum CloneCommandLogic {
    /// 仓库名部分（owner/repo 的 repo），拼不出返回 nil。
    static func repoName(fullName: String) -> String? {
        let parts = fullName.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        return String(parts[1])
    }

    /// 目标目录名校验：单段目录名，不含路径分隔符，
    /// 不以 - 开头（会被 git 当选项），不是 . / ..。
    static func isValidDirectory(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed == name else { return false }
        guard trimmed != ".", trimmed != ".." else { return false }
        guard !trimmed.hasPrefix("-") else { return false }
        return !trimmed.contains("/") && !trimmed.contains("\\")
            && trimmed.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0)
            }
    }

    /// shell 安全引用：安全字符不加引号，其余单引号包裹并转义内部单引号。
    static func shellQuote(_ value: String) -> String {
        let safe = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
        if !value.isEmpty,
           value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 生成克隆命令。branch 等于默认分支时不加 --branch（git 本来就克隆默认分支）；
    /// depth 为 nil 或 <=0 表示完整克隆；directory 等于仓库名时省略（git 默认就用仓库名）。
    /// 参数不合法（仓库名拼不出/分支名非法/目录名非法）返回 nil，不拼假命令。
    static func command(fullName: String, method: CloneMethod,
                        branch: String, defaultBranch: String,
                        depth: Int?, directory: String,
                        recurseSubmodules: Bool) -> String? {
        guard let name = repoName(fullName: fullName) else { return nil }
        let trimmedBranch = branch.trimmingCharacters(in: .whitespaces)
        if !trimmedBranch.isEmpty,
           !InputValidation.isValidBranchName(trimmedBranch) { return nil }
        let trimmedDir = directory.trimmingCharacters(in: .whitespaces)
        if !trimmedDir.isEmpty, !isValidDirectory(trimmedDir) { return nil }

        var gitFlags: [String] = []
        if !trimmedBranch.isEmpty, trimmedBranch != defaultBranch {
            gitFlags += ["--branch", shellQuote(trimmedBranch)]
        }
        if let depth, depth > 0 {
            gitFlags += ["--depth", String(min(depth, 10000))]
        }
        if recurseSubmodules {
            gitFlags.append("--recurse-submodules")
        }
        let dirPart = (trimmedDir.isEmpty || trimmedDir == name)
            ? [] : [shellQuote(trimmedDir)]

        switch method {
        case .https, .ssh:
            let url = method == .https
                ? ShareTools.httpsCloneURL(repoFullName: fullName)
                : ShareTools.sshCloneURL(repoFullName: fullName)
            return (["git", "clone"] + gitFlags + [url] + dirPart)
                .joined(separator: " ")
        case .gh:
            // gh repo clone <owner/repo> [目录] -- <git 参数>
            var parts = ["gh", "repo", "clone", fullName] + dirPart
            if !gitFlags.isEmpty {
                parts += ["--"] + gitFlags
            }
            return parts.joined(separator: " ")
        }
    }
}

/// 一个 .gitignore 模板（人工整理的常用忽略规则，非 GitHub 官方模板全文）。
struct GitignoreTemplate: Identifiable, Hashable {
    let id: String
    let title: String
    let patterns: [String]
}

enum GitignoreLogic {
    static let catalog: [GitignoreTemplate] = [
        GitignoreTemplate(id: "swift-xcode", title: "Swift / Xcode", patterns: [
            ".build/", "DerivedData/", "*.xcuserstate", "xcuserdata/",
            "*.xcodeproj/project.xcworkspace/", "*.xcworkspace/xcuserdata/",
            "Pods/", "Carthage/Build/", ".swiftpm/", "*.ipa", "*.dSYM.zip",
        ]),
        GitignoreTemplate(id: "node", title: "Node.js", patterns: [
            "node_modules/", "dist/", ".next/", ".nuxt/", ".cache/",
            "npm-debug.log*", "yarn-error.log*", ".env.local", "coverage/",
        ]),
        GitignoreTemplate(id: "python", title: "Python", patterns: [
            "__pycache__/", "*.py[cod]", ".venv/", "venv/", ".pytest_cache/",
            ".mypy_cache/", "*.egg-info/", "dist/", "build/", ".env",
        ]),
        GitignoreTemplate(id: "go", title: "Go", patterns: [
            "*.exe", "*.test", "*.out", "vendor/", "bin/", "coverage.out",
        ]),
        GitignoreTemplate(id: "rust", title: "Rust", patterns: [
            "target/", "Cargo.lock", "**/*.rs.bk",
        ]),
        GitignoreTemplate(id: "java", title: "Java", patterns: [
            "*.class", "target/", "build/", ".gradle/", "*.jar", "*.war",
        ]),
        GitignoreTemplate(id: "android-kotlin", title: "Android / Kotlin", patterns: [
            ".gradle/", "build/", "local.properties", "*.iml", ".idea/",
            "captures/", ".cxx/", "keystore.properties", "*.jks", "*.keystore",
        ]),
        GitignoreTemplate(id: "c-cpp", title: "C / C++", patterns: [
            "*.o", "*.obj", "*.a", "*.so", "*.dylib", "*.dll", "*.exe",
            "build/", "cmake-build-*/", ".cache/",
        ]),
        GitignoreTemplate(id: "csharp", title: "C# / .NET", patterns: [
            "bin/", "obj/", "*.user", ".vs/", "TestResults/", "*.nupkg",
        ]),
        GitignoreTemplate(id: "ruby", title: "Ruby", patterns: [
            "vendor/bundle/", ".bundle/", "log/", "tmp/", "*.gem",
            "coverage/", ".env",
        ]),
        GitignoreTemplate(id: "php", title: "PHP", patterns: [
            "vendor/", "composer.phar", ".env", "storage/logs/", "cache/",
        ]),
        GitignoreTemplate(id: "dart-flutter", title: "Dart / Flutter", patterns: [
            ".dart_tool/", ".packages", "build/", ".pub-cache/",
            "*.iml", ".flutter-plugins", ".flutter-plugins-dependencies",
        ]),
        GitignoreTemplate(id: "unity", title: "Unity", patterns: [
            "[Ll]ibrary/", "[Tt]emp/", "[Oo]bj/", "[Bb]uild/", "[Ll]ogs/",
            "[Uu]ser[Ss]ettings/", "*.csproj", "*.sln", "*.user",
        ]),
        GitignoreTemplate(id: "macos", title: "macOS", patterns: [
            ".DS_Store", ".AppleDouble", ".LSOverride", "._*", ".Spotlight-V100",
            ".Trashes", ".fseventsd",
        ]),
        GitignoreTemplate(id: "windows", title: "Windows", patterns: [
            "Thumbs.db", "ehthumbs.db", "Desktop.ini", "$RECYCLE.BIN/",
            "*.lnk", "*.cab", "*.msi",
        ]),
        GitignoreTemplate(id: "linux", title: "Linux", patterns: [
            "*~", ".fuse_hidden*", ".Trash-*/", ".nfs*",
        ]),
        GitignoreTemplate(id: "vscode", title: "VS Code", patterns: [
            ".vscode/*", "!.vscode/settings.json", "!.vscode/tasks.json",
            "!.vscode/launch.json", "!.vscode/extensions.json", "*.code-workspace",
        ]),
        GitignoreTemplate(id: "jetbrains", title: "JetBrains IDE", patterns: [
            ".idea/", "*.iml", "*.iws", "out/", ".idea_modules/",
        ]),
        GitignoreTemplate(id: "secrets-env",
                          title: NSLocalizedString("密钥与环境变量", comment: ""),
                          patterns: [
            ".env", ".env.*", "!.env.example", "*.pem", "*.key",
            "*.p12", "credentials.json", "secrets.json",
        ]),
    ]

    static func template(id: String) -> GitignoreTemplate? {
        catalog.first { $0.id == id }
    }

    /// 自定义行解析：逐行去空白、丢空行，注释行保留。
    static func parseCustom(_ text: String) -> [String] {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 生成 .gitignore 全文：按目录顺序输出所选模板（带注释头），
    /// 规则全局去重（先出现为准，注释行不去重），自定义行放最后一段。
    /// 什么都没选也没自定义时返回空串。
    static func generate(selectedIDs: Set<String>, customText: String) -> String {
        var seen: Set<String> = []
        var sections: [String] = []
        for template in catalog where selectedIDs.contains(template.id) {
            var lines = ["# \(template.title)"]
            for pattern in template.patterns where !seen.contains(pattern) {
                seen.insert(pattern)
                lines.append(pattern)
            }
            if lines.count > 1 {
                sections.append(lines.joined(separator: "\n"))
            }
        }
        let custom = parseCustom(customText).filter {
            $0.hasPrefix("#") || !seen.contains($0)
        }
        if !custom.isEmpty {
            sections.append((["# Custom"] + custom).joined(separator: "\n"))
        }
        guard !sections.isEmpty else { return "" }
        return sections.joined(separator: "\n\n") + "\n"
    }

    /// 已有 .gitignore 里的规则集合（注释与空行不算）。
    static func existingPatterns(in text: String) -> Set<String> {
        Set(parseCustom(text).filter { !$0.hasPrefix("#") })
    }

    /// 把生成内容合并进已有 .gitignore：只追加已有文件里没有的规则，
    /// 一条新规则都没有时原样返回已有内容（不制造无意义改动）。
    static func merged(existing: String, generated: String) -> String {
        let existingSet = existingPatterns(in: existing)
        var seen = existingSet
        var newLines: [String] = []
        for line in generated.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if seen.contains(trimmed) { continue }
            seen.insert(trimmed)
            newLines.append(trimmed)
        }
        guard !newLines.isEmpty else { return existing }
        var base = existing
        if !base.isEmpty, !base.hasSuffix("\n") { base += "\n" }
        if !base.isEmpty { base += "\n" }
        return base + "# PocketCommit\n"
            + newLines.joined(separator: "\n") + "\n"
    }

    /// 规则条数（注释与空行不算）。
    static func patternCount(in text: String) -> Int {
        existingPatterns(in: text).count
    }
}
