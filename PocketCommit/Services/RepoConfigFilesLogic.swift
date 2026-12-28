import Foundation

/// 配置文件清单纯逻辑：只看文件树路径识别常见的项目配置文件
/// （.gitignore/.editorconfig/格式化与检查/构建与容器/版本钉选等），
/// 不下载内容、不解析配置本身。
/// 口径如实：按约定文件名识别，第三方目录里的单独计数不混入；
/// .env 本体可能含密钥，只报路径并提醒不要分享，内容不在此展示。
enum RepoConfigFilesLogic {

    enum Category: String, Hashable, CaseIterable {
        case versionControl  // 版本控制
        case editor          // 编辑器
        case formatLint      // 格式化与检查
        case buildContainer  // 构建与容器
        case versionPin      // 运行时版本钉选
        case environment     // 环境变量
        case github          // GitHub 仓库配置
    }

    struct ConfigFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let category: Category
        let isRoot: Bool
        /// .env 本体（非 .example/.sample/.template），可能含密钥
        let mayContainSecrets: Bool
        /// 大小缺失为 nil，不按 0 冒充
        let bytes: Int64?
    }

    struct CategoryGroup: Identifiable, Hashable {
        var id: Category { category }
        let category: Category
        var files: [ConfigFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
    }

    struct Summary: Hashable {
        var groups: [CategoryGroup] = []
        var fileCount = 0
        var rootCount = 0
        var secretRiskCount = 0
        /// 第三方目录里被排除的配置文件数
        var vendoredExcluded = 0
    }

    /// 文件名（小写）→ 分类。工具名是专有名词，分类标题由界面本地化。
    static let catalog: [String: Category] = [
        // 版本控制
        ".gitignore": .versionControl,
        ".gitattributes": .versionControl,
        ".gitmodules": .versionControl,
        ".mailmap": .versionControl,
        ".hgignore": .versionControl,
        ".svnignore": .versionControl,
        // 编辑器
        ".editorconfig": .editor,
        ".vscodeignore": .editor,
        // 格式化与检查
        ".prettierignore": .formatLint,
        ".eslintignore": .formatLint,
        ".swiftlint.yml": .formatLint,
        ".swiftlint.yaml": .formatLint,
        ".swiftformat": .formatLint,
        ".rubocop.yml": .formatLint,
        ".rubocop.yaml": .formatLint,
        ".flake8": .formatLint,
        ".clang-format": .formatLint,
        ".clang-tidy": .formatLint,
        "rustfmt.toml": .formatLint,
        ".rustfmt.toml": .formatLint,
        ".golangci.yml": .formatLint,
        ".golangci.yaml": .formatLint,
        "biome.json": .formatLint,
        "biome.jsonc": .formatLint,
        ".oxlintrc.json": .formatLint,
        ".stylelintrc": .formatLint,
        ".markdownlint.json": .formatLint,
        ".markdownlint.yaml": .formatLint,
        ".markdownlint.yml": .formatLint,
        ".yamllint": .formatLint,
        ".yamllint.yml": .formatLint,
        ".yamllint.yaml": .formatLint,
        ".shellcheckrc": .formatLint,
        "lefthook.yml": .formatLint,
        ".pre-commit-config.yaml": .formatLint,
        // 构建与容器
        "dockerfile": .buildContainer,
        "docker-compose.yml": .buildContainer,
        "docker-compose.yaml": .buildContainer,
        "compose.yml": .buildContainer,
        "compose.yaml": .buildContainer,
        ".dockerignore": .buildContainer,
        "makefile": .buildContainer,
        "gnumakefile": .buildContainer,
        "cmakelists.txt": .buildContainer,
        "meson.build": .buildContainer,
        "procfile": .buildContainer,
        "vagrantfile": .buildContainer,
        "justfile": .buildContainer,
        ".justfile": .buildContainer,
        "taskfile.yml": .buildContainer,
        "taskfile.yaml": .buildContainer,
        "earthfile": .buildContainer,
        "workspace": .buildContainer,
        "workspace.bazel": .buildContainer,
        "module.bazel": .buildContainer,
        // 运行时版本钉选
        ".nvmrc": .versionPin,
        ".node-version": .versionPin,
        ".ruby-version": .versionPin,
        ".python-version": .versionPin,
        ".go-version": .versionPin,
        ".java-version": .versionPin,
        ".tool-versions": .versionPin,
        "mise.toml": .versionPin,
        ".mise.toml": .versionPin,
        ".sdkmanrc": .versionPin,
        ".npmrc": .versionPin,
        ".yarnrc.yml": .versionPin,
        ".yarnrc.yaml": .versionPin,
        // GitHub 仓库配置（路径型在 classify 里单独认）
        "dependabot.yml": .github,
        "dependabot.yaml": .github,
    ]

    /// 前缀型文件名：Dockerfile.dev、.prettierrc.json、.eslintrc.cjs、
    /// docker-compose.override.yml、.env.production 等。
    /// 返回 nil 表示不认（不按通用名猜）。
    static func classify(path: String) -> Category? {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        guard let name = parts.last else { return nil }
        let dirs = Array(parts.dropLast())

        // .github 直属的仓库级配置；工作流/模板不在此重复报
        if dirs == [".github"] {
            switch name {
            case "dependabot.yml", "dependabot.yaml",
                 "codeowners", "funding.yml", "funding.yaml",
                 "pull_request_template.md", "issue_template.md":
                return .github
            default:
                break  // .github 里的 .gitignore 等仍按普通配置认
            }
        }
        // 编辑器工作区配置只认约定目录，避免 settings.json 到处误认
        if dirs == [".vscode"],
           ["settings.json", "extensions.json", "launch.json",
            "tasks.json"].contains(name) {
            return .editor
        }
        // 备份/文档后缀不冒充配置：Dockerfile.bak、.prettierrc.md 不是配置
        let backupSuffixes = [".bak", ".old", ".orig", ".sample",
                              ".example", ".md", ".txt"]
        if !name.hasPrefix(".env."),
           backupSuffixes.contains(where: { name.hasSuffix($0) }) {
            return nil
        }
        if let hit = catalog[name] {
            // dependabot 只在 .github 下才算（catalog 里是为直属分支准备的，
            // 其它位置同名不认）
            if name.hasPrefix("dependabot.") { return nil }
            return hit
        }
        if name.hasPrefix("dockerfile.") { return .buildContainer }
        if name.hasPrefix("docker-compose."), isYAML(name) {
            return .buildContainer
        }
        if name.hasPrefix(".prettierrc") || name.hasPrefix("prettier.config.") {
            return .formatLint
        }
        if name.hasPrefix(".eslintrc") || name.hasPrefix("eslint.config.") {
            return .formatLint
        }
        if name.hasPrefix(".stylelintrc")
            || name.hasPrefix("stylelint.config.") {
            return .formatLint
        }
        if name == ".env" || name.hasPrefix(".env.") {
            return .environment
        }
        return nil
    }

    private static func isYAML(_ name: String) -> Bool {
        name.hasSuffix(".yml") || name.hasSuffix(".yaml")
    }

    /// .env 本体与 .env.production 等可能含密钥；
    /// .env.example/.sample/.template 是给人看的模板，不算风险。
    static func mayContainSecrets(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        guard name == ".env" || name.hasPrefix(".env.") else { return false }
        let templates: Set<String> = [".env.example", ".env.sample",
                                      ".env.template", ".env.dist"]
        return !templates.contains(name)
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        var byCategory: [Category: CategoryGroup] = [:]
        var seenPaths: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard let category = classify(path: entry.path) else { continue }
            // 同路径重复条目只算一次，防计数与列表 id 重复
            guard seenPaths.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            if dirs.contains(where: { RepoCodeScanLogic.vendoredDirs.contains($0) }) {
                summary.vendoredExcluded += 1
                continue
            }
            let file = ConfigFile(
                path: entry.path, category: category,
                isRoot: dirs.isEmpty,
                mayContainSecrets: mayContainSecrets(path: entry.path),
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byCategory[category]
                ?? CategoryGroup(category: category)
            group.files.append(file)
            byCategory[category] = group
            summary.fileCount += 1
            if file.isRoot { summary.rootCount += 1 }
            if file.mayContainSecrets { summary.secretRiskCount += 1 }
        }
        summary.groups = Category.allCases.compactMap { category in
            guard var group = byCategory[category] else { return nil }
            group.files.sort {
                $0.isRoot != $1.isRoot ? $0.isRoot : $0.path < $1.path
            }
            return group
        }
        return summary
    }
}
