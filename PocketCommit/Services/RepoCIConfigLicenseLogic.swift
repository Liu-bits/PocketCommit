import Foundation

/// CI 配置文件清单纯逻辑：只看文件树路径识别各家 CI 的约定位置，
/// 不下载内容、不解析 YAML（工作流触发/运行走 Actions 页真接口）。
/// 口径如实：按约定路径识别，通用名（如 pipeline.yml）不猜；
/// 第三方目录里的配置不是本项目自己的，单独计数不混入。
enum RepoCIConfigLogic {

    enum Kind: String, Hashable {
        case workflow   // GitHub Actions 工作流
        case pipeline   // 流水线定义
        case config     // CI 相关配置（如复合 Action、包含文件）
        case script     // CI 脚本（如 Xcode Cloud ci_scripts）
    }

    struct CIFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let provider: String
        let kind: Kind
        /// 大小缺失为 nil，不按 0 冒充
        let bytes: Int64?
    }

    struct ProviderGroup: Identifiable, Hashable {
        var id: String { provider }
        let provider: String
        var files: [CIFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
    }

    struct Summary: Hashable {
        var groups: [ProviderGroup] = []
        var fileCount = 0
        var workflowCount = 0
        /// 第三方目录里被排除的 CI 文件数
        var vendoredExcluded = 0
    }

    private static func isYAML(_ name: String) -> Bool {
        name.hasSuffix(".yml") || name.hasSuffix(".yaml")
    }

    /// 按路径识别；认不出返回 nil，不按通用文件名猜。
    static func classify(path: String) -> (provider: String, kind: Kind)? {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        guard let name = parts.last else { return nil }
        let dirs = Array(parts.dropLast())

        // GitHub Actions：工作流只认 .github/workflows/ 直属文件
        // （嵌套子目录 GitHub 不会运行，不冒充工作流）
        if dirs == [".github", "workflows"], isYAML(name) {
            return ("GitHub Actions", .workflow)
        }
        // 复合 Action 定义：.github/actions/<名字>/action.yml
        if dirs.count == 3, dirs[0] == ".github", dirs[1] == "actions",
           name == "action.yml" || name == "action.yaml" {
            return ("GitHub Actions", .config)
        }
        if name == ".gitlab-ci.yml" || name == ".gitlab-ci.yaml" {
            return ("GitLab CI", .pipeline)
        }
        if dirs == [".gitlab", "ci"], isYAML(name) {
            return ("GitLab CI", .config)
        }
        if dirs == [".circleci"], name == "config.yml" || name == "config.yaml" {
            return ("CircleCI", .config)
        }
        if name == ".travis.yml" || name == ".travis.yaml" {
            return ("Travis CI", .config)
        }
        if name == "azure-pipelines.yml" || name == "azure-pipelines.yaml" {
            return ("Azure Pipelines", .pipeline)
        }
        if dirs == [".azure-pipelines"], isYAML(name) {
            return ("Azure Pipelines", .config)
        }
        if name == "jenkinsfile" {
            return ("Jenkins", .pipeline)
        }
        // Jenkinsfile.<环境> 认；备份/文档后缀不冒充流水线
        if name.hasPrefix("jenkinsfile.") {
            let suffix = String(name.dropFirst("jenkinsfile.".count))
            let notPipeline: Set<String> = ["bak", "old", "txt", "md",
                "sample", "example", "orig", "tmp"]
            if !suffix.isEmpty, !notPipeline.contains(suffix) {
                return ("Jenkins", .pipeline)
            }
            return nil
        }
        if name == "bitbucket-pipelines.yml" || name == "bitbucket-pipelines.yaml" {
            return ("Bitbucket Pipelines", .pipeline)
        }
        if ["appveyor.yml", "appveyor.yaml", ".appveyor.yml", ".appveyor.yaml"].contains(name) {
            return ("AppVeyor", .config)
        }
        if dirs == [".buildkite"], isYAML(name) {
            return ("Buildkite", .pipeline)
        }
        if name == "buildkite.yml" || name == "buildkite.yaml" {
            return ("Buildkite", .pipeline)
        }
        if name == ".drone.yml" || name == ".drone.yaml" {
            return ("Drone", .pipeline)
        }
        if name == ".woodpecker.yml" || name == ".woodpecker.yaml" {
            return ("Woodpecker CI", .pipeline)
        }
        if dirs == [".woodpecker"], isYAML(name) {
            return ("Woodpecker CI", .pipeline)
        }
        if name == ".cirrus.yml" || name == ".cirrus.yaml" {
            return ("Cirrus CI", .config)
        }
        if name == "codefresh.yml" || name == "codefresh.yaml" {
            return ("Codefresh", .pipeline)
        }
        if dirs == [".semaphore"], isYAML(name) {
            return ("Semaphore", .pipeline)
        }
        if dirs == [".teamcity"], name.hasSuffix(".kts") {
            return ("TeamCity", .config)
        }
        if name == "bitrise.yml" || name == "bitrise.yaml" {
            return ("Bitrise", .config)
        }
        if name == "codemagic.yml" || name == "codemagic.yaml" {
            return ("Codemagic", .config)
        }
        // Xcode Cloud 自定义脚本：ci_scripts/ci_*.sh
        if dirs == ["ci_scripts"], name.hasPrefix("ci_"), name.hasSuffix(".sh") {
            return ("Xcode Cloud", .script)
        }
        return nil
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        var byProvider: [String: ProviderGroup] = [:]
        for entry in entries where entry.type == "blob" {
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            if dirs.contains(where: { RepoCodeScanLogic.vendoredDirs.contains($0) }) {
                // 第三方包里的 CI 配置按包内相对路径识别
                // （node_modules/foo/.github/workflows/x.yml），
                // 只计数不混入本项目清单
                let parts = entry.path.split(separator: "/").map(String.init)
                let isCI = (0..<parts.count).contains {
                    classify(path: parts[$0...].joined(separator: "/")) != nil
                }
                if isCI { summary.vendoredExcluded += 1 }
                continue
            }
            guard let hit = classify(path: entry.path) else { continue }
            let file = CIFile(
                path: entry.path, provider: hit.provider, kind: hit.kind,
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byProvider[hit.provider]
                ?? ProviderGroup(provider: hit.provider)
            group.files.append(file)
            byProvider[hit.provider] = group
            summary.fileCount += 1
            if hit.kind == .workflow { summary.workflowCount += 1 }
        }
        summary.groups = byProvider.values.map { group in
            var group = group
            group.files.sort {
                $0.kind != $1.kind
                    ? kindOrder($0.kind) < kindOrder($1.kind)
                    : $0.path < $1.path
            }
            return group
        }.sorted {
            $0.files.count != $1.files.count
                ? $0.files.count > $1.files.count
                : $0.provider < $1.provider
        }
        return summary
    }

    private static func kindOrder(_ kind: Kind) -> Int {
        switch kind {
        case .workflow: return 0
        case .pipeline: return 1
        case .config: return 2
        case .script: return 3
        }
    }
}

/// 许可证文件检测增强纯逻辑：只看文件树路径，找全仓库的
/// LICENSE/COPYING/NOTICE 等文件（根目录与子目录分开报），
/// 与仓库概览的许可证详情（GitHub 识别的那一份）互补。
/// 口径如实：文件名后缀只能算「提示」（如 LICENSE-MIT），
/// 真正条款以文件内容为准；NOTICE/COPYRIGHT 不等于许可证本身；
/// 第三方目录里的单独计数，不冒充本项目许可证。
enum RepoLicenseFilesLogic {

    enum Kind: String, Hashable {
        case license    // LICENSE / COPYING / UNLICENSE 等
        case notice     // NOTICE（Apache 等要求的声明文件）
        case copyright  // COPYRIGHT
    }

    enum Scope: String, Hashable {
        case root          // 仓库根目录
        case subdirectory  // 子目录（多半是子项目/内嵌组件）
    }

    struct LicenseFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let kind: Kind
        let scope: Scope
        /// 文件名暗示的许可证（如 LICENSE-MIT → MIT），只是提示
        let hint: String?
        let bytes: Int64?
    }

    struct Summary: Hashable {
        var files: [LicenseFile] = []
        var rootLicenseCount = 0
        var subdirectoryCount = 0
        var noticeCount = 0
        /// 第三方目录里被排除的许可证类文件数
        var vendoredExcluded = 0
        /// 根目录一份许可证文件都没有（NOTICE 不算）
        var missingRootLicense: Bool { rootLicenseCount == 0 }
        /// 根目录多份许可证文件（双重许可或需要人工确认）
        var multipleRootLicenses: Bool { rootLicenseCount > 1 }
        /// 文件名提示去重排序
        var hints: [String] {
            Array(Set(files.compactMap(\.hint))).sorted()
        }
    }

    /// 文件名后缀提示 → 规范写法。只认这些已知词，
    /// license-checker 之类普通文件不会被误认。
    static let hintCatalog: [String: String] = [
        "mit": "MIT",
        "apache-2.0": "Apache-2.0",
        "apache2": "Apache-2.0",
        "apache": "Apache-2.0",
        "gpl-3.0": "GPL-3.0",
        "gpl3": "GPL-3.0",
        "gpl-2.0": "GPL-2.0",
        "gpl2": "GPL-2.0",
        "gpl": "GPL",
        "lgpl-3.0": "LGPL-3.0",
        "lgpl-2.1": "LGPL-2.1",
        "lgpl": "LGPL",
        "agpl-3.0": "AGPL-3.0",
        "agpl": "AGPL",
        "mpl-2.0": "MPL-2.0",
        "mpl": "MPL",
        "bsd-3-clause": "BSD-3-Clause",
        "bsd-2-clause": "BSD-2-Clause",
        "bsd": "BSD",
        "cc0-1.0": "CC0-1.0",
        "cc0": "CC0",
        "unlicense": "Unlicense",
        "isc": "ISC",
        "zlib": "Zlib",
        "epl-2.0": "EPL-2.0",
        "epl-1.0": "EPL-1.0",
        "eupl-1.2": "EUPL-1.2",
        "bsl-1.0": "BSL-1.0",
        "boost": "BSL-1.0",
        "artistic-2.0": "Artistic-2.0",
    ]

    private static let strippableExtensions = [".txt", ".md", ".markdown", ".rst"]

    /// 去掉可剥的文本扩展名后判定；源码文件（license.py 等）不算。
    static func classify(path: String) -> (kind: Kind, hint: String?)? {
        let parts = path.split(separator: "/").map(String.init)
        guard let rawName = parts.last else { return nil }
        var name = rawName.lowercased()
        for ext in strippableExtensions where name.hasSuffix(ext) {
            name = String(name.dropLast(ext.count))
            break
        }
        // REUSE 风格 LICENSES/<SPDX>.txt：直属父目录是 LICENSES 且
        // 是文本文件才算（LICENSES/bar.py 之类源码不冒充许可证）
        if parts.dropLast().last?.lowercased() == "licenses" {
            if name == "readme" { return nil }
            let hasTextExtension = strippableExtensions.contains {
                rawName.lowercased().hasSuffix($0)
            }
            let hasNoExtension = !rawName.contains(".")
            guard hasTextExtension || hasNoExtension else { return nil }
            if name == "license" || name == "licence" || name == "copying" {
                return (.license, nil)
            }
            return (.license, hintCatalog[name] ?? rawNameHint(rawName))
        }
        switch name {
        case "license", "licence", "copying", "unlicense":
            return (.license, name == "unlicense" ? "Unlicense" : nil)
        case "notice":
            return (.notice, nil)
        case "copyright":
            return (.copyright, nil)
        default:
            break
        }
        // LICENSE-MIT / LICENSE.Apache-2.0 / COPYING.GPL-3.0
        for prefix in ["license-", "licence-", "license.", "licence.",
                       "copying-", "copying."] where name.hasPrefix(prefix) {
            let rest = String(name.dropFirst(prefix.count))
            guard let hint = hintCatalog[rest] else { return nil }
            return (.license, hint)
        }
        // MIT-LICENSE
        for suffix in ["-license", "-licence"] where name.hasSuffix(suffix) {
            let rest = String(name.dropLast(suffix.count))
            guard let hint = hintCatalog[rest] else { return nil }
            return (.license, hint)
        }
        return nil
    }

    /// LICENSES 目录里未知文件名：只保留形似 SPDX 标识的原名作提示，
    /// 其余不编造（返回 nil，文件本身仍算许可证文件）。
    private static func rawNameHint(_ rawName: String) -> String? {
        var name = rawName
        for ext in strippableExtensions
        where name.lowercased().hasSuffix(ext) {
            name = String(name.dropLast(ext.count))
            break
        }
        let allowed = CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "-."))
        guard !name.isEmpty, name.count <= 40,
              name.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              name.contains(where: { $0.isLetter }) else { return nil }
        return name
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        for entry in entries where entry.type == "blob" {
            guard let hit = classify(path: entry.path) else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            if dirs.contains(where: { RepoCodeScanLogic.vendoredDirs.contains($0) }) {
                summary.vendoredExcluded += 1
                continue
            }
            // 根目录 LICENSES/（REUSE 风格）按根目录算，不误报缺许可证
            let scope: Scope = (dirs.isEmpty || dirs == ["licenses"])
                ? .root : .subdirectory
            summary.files.append(LicenseFile(
                path: entry.path, kind: hit.kind, scope: scope,
                hint: hit.hint,
                bytes: entry.size.map { Int64(max($0, 0)) }))
            if scope == .root, hit.kind == .license {
                summary.rootLicenseCount += 1
            }
            if scope == .subdirectory { summary.subdirectoryCount += 1 }
            if hit.kind == .notice { summary.noticeCount += 1 }
        }
        summary.files.sort {
            $0.scope != $1.scope
                ? ($0.scope == .root)
                : ($0.kind != $1.kind
                    ? kindOrder($0.kind) < kindOrder($1.kind)
                    : $0.path < $1.path)
        }
        return summary
    }

    private static func kindOrder(_ kind: Kind) -> Int {
        switch kind {
        case .license: return 0
        case .notice: return 1
        case .copyright: return 2
        }
    }
}
