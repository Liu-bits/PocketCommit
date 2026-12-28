import Foundation

/// 依赖文件清单纯逻辑：只看文件树路径识别各生态的清单/锁文件，不下载内容、
/// 不解析依赖本身（解析依赖走安全页的依赖图，那需要仓库开启依赖图）。
/// 口径如实：按文件名识别，第三方目录（node_modules/Pods 等）里的清单
/// 不是本项目自己的，单独计数不混入；同名普通文件可能误认，界面明说。
enum RepoDependencyFilesLogic {

    enum Kind: String, Hashable {
        case manifest   // 声明依赖的清单
        case lock       // 锁定版本的锁文件
        case config     // 相关配置（如 .gitmodules）
    }

    struct DependencyFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let ecosystem: String
        let kind: Kind
        /// 大小缺失为 nil，不按 0 冒充
        let bytes: Int64?
    }

    struct EcosystemGroup: Identifiable, Hashable {
        var id: String { ecosystem }
        let ecosystem: String
        var files: [DependencyFile] = []
        var manifestCount: Int { files.filter { $0.kind == .manifest }.count }
        var lockCount: Int { files.filter { $0.kind == .lock }.count }
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
        /// 有清单却没发现锁文件（只陈述事实：有些生态锁文件本就可选）。
        /// 同族生态的锁文件也算数（如 package.json 配 yarn.lock），
        /// 由 summarize 在汇总后统一修正，见 lockFamilies。
        var manifestWithoutLock: Bool {
            get { manifestWithoutLockOverride ?? (manifestCount > 0 && lockCount == 0) }
            set { manifestWithoutLockOverride = newValue }
        }
        var manifestWithoutLockOverride: Bool?
    }

    struct Summary: Hashable {
        var groups: [EcosystemGroup] = []
        var fileCount = 0
        var manifestCount = 0
        var lockCount = 0
        /// 第三方目录里被排除的依赖文件数
        var vendoredExcluded = 0
        var ecosystemsWithoutLock: [String] {
            groups.filter(\.manifestWithoutLock).map(\.ecosystem)
        }
    }

    /// 文件名（小写）→ (生态, 类型)。生态名是专有名词，不本地化。
    static let catalog: [String: (ecosystem: String, kind: Kind)] = [
        "package.json": ("npm", .manifest),
        "package-lock.json": ("npm", .lock),
        "yarn.lock": ("Yarn", .lock),
        "pnpm-lock.yaml": ("pnpm", .lock),
        "pnpm-workspace.yaml": ("pnpm", .config),
        "bun.lockb": ("Bun", .lock),
        "bun.lock": ("Bun", .lock),
        "podfile": ("CocoaPods", .manifest),
        "podfile.lock": ("CocoaPods", .lock),
        "package.swift": ("SwiftPM", .manifest),
        "package.resolved": ("SwiftPM", .lock),
        "cartfile": ("Carthage", .manifest),
        "cartfile.resolved": ("Carthage", .lock),
        "gemfile": ("RubyGems", .manifest),
        "gemfile.lock": ("RubyGems", .lock),
        "pipfile": ("Pipenv", .manifest),
        "pipfile.lock": ("Pipenv", .lock),
        "pyproject.toml": ("Python", .manifest),
        "setup.py": ("Python", .manifest),
        "poetry.lock": ("Poetry", .lock),
        "uv.lock": ("uv", .lock),
        "go.mod": ("Go Modules", .manifest),
        "go.sum": ("Go Modules", .lock),
        "cargo.toml": ("Cargo", .manifest),
        "cargo.lock": ("Cargo", .lock),
        "pom.xml": ("Maven", .manifest),
        "build.gradle": ("Gradle", .manifest),
        "build.gradle.kts": ("Gradle", .manifest),
        "settings.gradle": ("Gradle", .config),
        "settings.gradle.kts": ("Gradle", .config),
        "gradle.lockfile": ("Gradle", .lock),
        "composer.json": ("Composer", .manifest),
        "composer.lock": ("Composer", .lock),
        "packages.lock.json": (".NET", .lock),
        "directory.packages.props": (".NET", .config),
        "nuget.config": (".NET", .config),
        "pubspec.yaml": ("Pub", .manifest),
        "pubspec.lock": ("Pub", .lock),
        "mix.exs": ("Hex", .manifest),
        "mix.lock": ("Hex", .lock),
        "rebar.config": ("rebar3", .manifest),
        "rebar.lock": ("rebar3", .lock),
        "stack.yaml": ("Stack", .manifest),
        "stack.yaml.lock": ("Stack", .lock),
        "cabal.project": ("Cabal", .manifest),
        "project.toml": ("Julia", .manifest),
        "manifest.toml": ("Julia", .lock),
        "renv.lock": ("renv", .lock),
        ".gitmodules": ("Git", .config),
    ]

    /// 后缀识别：项目文件类清单，文件名各不相同。
    static let suffixCatalog: [(suffix: String, ecosystem: String)] = [
        (".gemspec", "RubyGems"),
        (".csproj", ".NET"),
        (".fsproj", ".NET"),
        (".vbproj", ".NET"),
        (".cabal", "Cabal"),
    ]

    static func classify(path: String) -> (ecosystem: String, kind: Kind)? {
        let name = (path as NSString).lastPathComponent.lowercased()
        if let hit = catalog[name] { return hit }
        // requirements.txt / requirements-dev.txt 等；后缀只认常见环境名，
        // requirements-notes.txt 这类普通文档不误认
        if name == "requirements.txt" { return ("pip", .manifest) }
        if name.hasPrefix("requirements-") || name.hasPrefix("requirements_"),
           name.hasSuffix(".txt") {
            let env = String(name.dropFirst("requirements-".count).dropLast(4))
            let known: Set<String> = ["dev", "development", "test", "testing",
                "prod", "production", "base", "common", "docs", "doc",
                "lint", "ci", "local", "staging", "all", "extras"]
            if known.contains(env) { return ("pip", .manifest) }
        }
        for entry in suffixCatalog where name.hasSuffix(entry.suffix) {
            return (entry.ecosystem, .manifest)
        }
        return nil
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        var byEcosystem: [String: EcosystemGroup] = [:]
        for entry in entries where entry.type == "blob" {
            guard let hit = classify(path: entry.path) else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            if dirs.contains(where: { RepoCodeScanLogic.vendoredDirs.contains($0) }) {
                summary.vendoredExcluded += 1
                continue
            }
            let file = DependencyFile(
                path: entry.path, ecosystem: hit.ecosystem, kind: hit.kind,
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byEcosystem[hit.ecosystem]
                ?? EcosystemGroup(ecosystem: hit.ecosystem)
            group.files.append(file)
            byEcosystem[hit.ecosystem] = group
            summary.fileCount += 1
            switch hit.kind {
            case .manifest: summary.manifestCount += 1
            case .lock: summary.lockCount += 1
            case .config: break
            }
        }
        // 同族锁文件互认：JS 的清单在 npm、锁可能在 Yarn/pnpm/Bun；
        // Python 的清单在 Python、锁可能在 Poetry/uv/Pipenv。
        // 族里任一生态有锁文件，族内清单就不再报「未发现锁文件」。
        let lockFamilies: [Set<String>] = [
            ["npm", "Yarn", "pnpm", "Bun"],
            ["Python", "Poetry", "uv", "Pipenv", "pip"],
        ]
        for family in lockFamilies
        where family.contains(where: { (byEcosystem[$0]?.lockCount ?? 0) > 0 }) {
            for eco in family where byEcosystem[eco] != nil {
                byEcosystem[eco]?.manifestWithoutLock = false
            }
        }
        summary.groups = byEcosystem.values.map { group in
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
                : $0.ecosystem < $1.ecosystem
        }
        return summary
    }

    private static func kindOrder(_ kind: Kind) -> Int {
        switch kind {
        case .manifest: return 0
        case .lock: return 1
        case .config: return 2
        }
    }
}
