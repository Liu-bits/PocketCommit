import Foundation

/// 文档与测试文件清单纯逻辑：只看文件树路径识别，
/// 不下载内容、不判断文档写得好不好、测试跑不跑得过。
/// 口径如实：按约定文件名/目录/后缀识别，同名普通文件可能误认；
/// 第三方目录里的单独计数不混入；大小缺失不按 0 冒充。
enum RepoDocTestFilesLogic {

    // MARK: - 文档

    enum DocCategory: String, Hashable, CaseIterable {
        case readme     // README
        case guide      // 贡献/行为准则/安全等社区文件
        case changelog  // 更新日志
        case docsDir    // docs 目录里的文档
        case site       // 文档站点配置
        case other      // 其它文档文件
    }

    struct DocFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let category: DocCategory
        let isRoot: Bool
        /// README.zh-CN.md 之类的语言变体提示，没有为 nil
        let localeHint: String?
        let bytes: Int64?
    }

    struct DocGroup: Identifiable, Hashable {
        var id: DocCategory { category }
        let category: DocCategory
        var files: [DocFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
    }

    struct DocSummary: Hashable {
        var groups: [DocGroup] = []
        var fileCount = 0
        var rootReadmeCount = 0
        var vendoredExcluded = 0
        var hasRootReadme: Bool { rootReadmeCount > 0 }
    }

    /// 文档扩展名（小写，不带点）。txt 不算：requirements.txt 等不是文档，
    /// 只在 docs 目录里或已知文件名时才认。
    static let docExtensions: Set<String> = [
        "md", "markdown", "mdx", "rst", "adoc", "asciidoc",
        "org", "tex", "wiki", "textile",
    ]

    /// 社区/指南文件名（去扩展名、小写）
    static let guideNames: Set<String> = [
        "contributing", "code_of_conduct", "code-of-conduct",
        "security", "support", "governance", "authors", "contributors",
        "maintainers", "codeowners", "funding", "sponsors",
        "pull_request_template", "issue_template",
    ]

    static let changelogNames: Set<String> = [
        "changelog", "history", "news", "releases", "release_notes",
        "release-notes", "changes",
    ]

    static let docsDirs: Set<String> = [
        "docs", "doc", "documentation", "wiki", "manual", "handbook",
    ]

    /// 文档站点配置（文件名小写）
    static let siteConfigNames: Set<String> = [
        "mkdocs.yml", "mkdocs.yaml", ".readthedocs.yml",
        ".readthedocs.yaml", "readthedocs.yml", "readthedocs.yaml",
        "book.toml", "_config.yml", "_config.yaml",
    ]

    /// README.zh-CN.md / README_CN.md / README.en.md 的语言提示。
    /// 只认形如 zh、zh-cn、en、ja 的短后缀，不把 README.backup 当语言。
    static func readmeLocaleHint(name: String) -> String? {
        // name 已小写，如 readme.zh-cn.md / readme_cn.md / readme.md
        var stem = name
        for ext in [".md", ".markdown", ".mdx", ".rst", ".txt", ".adoc"] {
            if stem.hasSuffix(ext) { stem = String(stem.dropLast(ext.count)) }
        }
        guard stem.hasPrefix("readme") else { return nil }
        let rest = String(stem.dropFirst("readme".count))
        guard rest.hasPrefix(".") || rest.hasPrefix("_") || rest.hasPrefix("-")
        else { return nil }
        let hint = String(rest.dropFirst())
        // 语言码：2-3 字母，可带 -地区（zh-cn / pt-br）
        let parts = hint.split(separator: "-")
        // 语言 2-3 字母；地区可为 Hans/Hant（4 字母）或 419（3 数字）
        guard (1...2).contains(parts.count),
              (2...3).contains(parts[0].count),
              parts[0].allSatisfy({ $0.isASCII && $0.isLetter }),
              parts.count == 1 || ((2...4).contains(parts[1].count)
                  && parts[1].allSatisfy { $0.isASCII && $0.isLetter })
                  || (parts[1].count == 3
                      && parts[1].allSatisfy { $0.isASCII && $0.isNumber })
        else { return nil }
        return hint
    }

    static func classifyDoc(path: String) -> DocCategory? {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        guard let name = parts.last else { return nil }
        let dirs = Array(parts.dropLast())
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension

        if siteConfigNames.contains(name)
            || name.hasPrefix("docusaurus.config.") {
            return .site
        }
        // OpenAPI/Swagger 规格也是文档，但只认约定名不猜任意 yaml
        if ["openapi.yml", "openapi.yaml", "openapi.json",
            "swagger.yml", "swagger.yaml", "swagger.json"].contains(name) {
            return .other
        }
        if stem == "readme" || stem.hasPrefix("readme.")
            || stem.hasPrefix("readme_") || stem.hasPrefix("readme-") {
            // README 源码文件（如 readme.py）不算文档
            if ext.isEmpty || docExtensions.contains(ext) || ext == "txt" {
                return .readme
            }
            return nil
        }
        if changelogNames.contains(stem),
           ext.isEmpty || docExtensions.contains(ext) || ext == "txt" {
            return .changelog
        }
        if guideNames.contains(stem),
           ext.isEmpty || docExtensions.contains(ext) || ext == "txt" {
            return .guide
        }
        let inDocsDir = dirs.contains { docsDirs.contains($0) }
        if inDocsDir, docExtensions.contains(ext) || ext == "txt" {
            return .docsDir
        }
        if docExtensions.contains(ext) {
            return .other
        }
        return nil
    }

    static func summarizeDocs(entries: [TreeEntry]) -> DocSummary {
        var summary = DocSummary()
        var byCategory: [DocCategory: DocGroup] = [:]
        var seen: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard let category = classifyDoc(path: entry.path) else { continue }
            guard seen.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            if dirs.contains(where: { RepoCodeScanLogic.vendoredDirs.contains($0) }) {
                summary.vendoredExcluded += 1
                continue
            }
            let name = (entry.path as NSString).lastPathComponent.lowercased()
            let file = DocFile(
                path: entry.path, category: category,
                isRoot: dirs.isEmpty || dirs == [".github"],
                localeHint: category == .readme
                    ? readmeLocaleHint(name: name) : nil,
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byCategory[category] ?? DocGroup(category: category)
            group.files.append(file)
            byCategory[category] = group
            summary.fileCount += 1
            if category == .readme, dirs.isEmpty {
                summary.rootReadmeCount += 1
            }
        }
        summary.groups = DocCategory.allCases.compactMap { category in
            guard var group = byCategory[category] else { return nil }
            group.files.sort {
                if $0.isRoot != $1.isRoot { return $0.isRoot }
                // 无语言后缀的 README 排在语言变体前
                if ($0.localeHint == nil) != ($1.localeHint == nil) {
                    return $0.localeHint == nil
                }
                return $0.path < $1.path
            }
            return group
        }
        return summary
    }

    // MARK: - 测试

    enum TestKind: String, Hashable, CaseIterable {
        case e2e        // 端到端
        case snapshot   // 快照
        case fixture    // 测试数据
        case helper     // 测试辅助
        case unit       // 单元/集成（分不清不硬分）
    }

    struct TestFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let kind: TestKind
        /// 框架痕迹提示（XCTest/pytest/Jest…），认不出为 nil 不编造
        let frameworkHint: String?
        let bytes: Int64?
    }

    struct TestGroup: Identifiable, Hashable {
        var id: TestKind { kind }
        let kind: TestKind
        var files: [TestFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
    }

    struct TestSummary: Hashable {
        var groups: [TestGroup] = []
        var fileCount = 0
        /// 非第三方目录的全部文件数，算测试占比用
        var projectFileCount = 0
        var vendoredExcluded = 0
        var hasTests: Bool { fileCount > 0 }
        /// 测试文件占比（百分比整数），没有文件返回 nil
        var percent: Int? {
            guard projectFileCount > 0 else { return nil }
            return fileCount * 100 / projectFileCount
        }
    }

    static let testDirs: Set<String> = [
        "tests", "test", "__tests__", "spec", "specs", "testing",
        "testdata", "fixtures", "__fixtures__", "__snapshots__",
        "e2e", "cypress", "playwright",
    ]

    /// 返回 (种类, 框架提示)，不是测试文件返回 nil。
    /// 判定从严：latest.swift / contest.py / protest.go 不算。
    static func classifyTest(path: String) -> (TestKind, String?)? {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        guard let name = parts.last else { return nil }
        let dirs = Array(parts.dropLast())
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        // 原始大小写：latest.swift 不是测试，FooTests.swift 才是
        let rawName = (path as NSString).lastPathComponent
        let rawStem = (rawName as NSString).deletingPathExtension

        // 快照与测试数据优先，避免被当普通测试
        if dirs.contains("__snapshots__") || ext == "snap" {
            return (.snapshot, nil)
        }
        if dirs.contains("testdata") || dirs.contains("fixtures")
            || dirs.contains("__fixtures__") {
            return (.fixture, nil)
        }
        if dirs.contains("e2e") || dirs.contains("cypress")
            || dirs.contains("playwright") {
            // 目录里的 README/截图不是端到端测试，只认源码文件
            let e2eExts: Set<String> = ["js", "jsx", "ts", "tsx", "mjs",
                "cjs", "py", "rb", "java", "kt", "cs", "go", "feature"]
            guard e2eExts.contains(ext) else { return nil }
            return (.e2e, dirs.contains("cypress") ? "Cypress"
                : dirs.contains("playwright") ? "Playwright" : nil)
        }
        if name == "conftest.py" { return (.helper, "pytest") }
        // 精确名/分隔符后缀，latesthelper 之类含 test 字样的不误认
        if ["testhelper", "testhelpers", "test_helper", "test_helpers",
            "spec_helper", "spec_helpers"].contains(stem)
            || stem.hasSuffix("_test_helper") || stem.hasSuffix("-test-helper")
            || stem.hasSuffix(".test-helper") {
            return (.helper, nil)
        }

        // PocketCommitTests 这类驼峰目录按原始大小写认，
        // contests/protests 这种普通词目录不误认
        let rawDirs = path.split(separator: "/").dropLast().map(String.init)
        let inTestDir = dirs.contains { testDirs.contains($0) }
            || rawDirs.contains { $0.hasSuffix("Tests") && $0.count > 5 }

        // 按语言/框架的约定命名
        switch ext {
        case "swift":
            if rawStem.hasSuffix("Tests") || rawStem.hasSuffix("Test") {
                return (.unit, "XCTest")
            }
        case "py":
            if stem.hasPrefix("test_") || stem.hasSuffix("_test") {
                return (.unit, "pytest")
            }
        case "go":
            if stem.hasSuffix("_test") { return (.unit, "Go test") }
        case "js", "jsx", "ts", "tsx", "mjs", "cjs":
            if name.contains(".test.") { return (.unit, "Jest/Vitest") }
            if name.contains(".spec.") { return (.e2e, "Playwright/Cypress") }
            if dirs.contains("__tests__") { return (.unit, "Jest/Vitest") }
        case "rb":
            if stem.hasSuffix("_spec") { return (.unit, "RSpec") }
            if stem.hasPrefix("test_") { return (.unit, "Minitest") }
        case "java", "kt", "kts", "scala":
            if rawStem.hasSuffix("Test") || rawStem.hasSuffix("Tests")
                || rawStem.hasSuffix("IT") && inTestDir {
                return (.unit, "JUnit")
            }
        case "php":
            if rawStem.hasSuffix("Test") { return (.unit, "PHPUnit") }
        case "cs", "fs":
            if rawStem.hasSuffix("Tests") || rawStem.hasSuffix("Test") {
                return (.unit, ".NET test")
            }
        case "rs":
            if dirs.contains("tests") { return (.unit, "Cargo test") }
        case "dart":
            if stem.hasSuffix("_test") { return (.unit, "Flutter test") }
        case "ex", "exs":
            if stem.hasSuffix("_test") { return (.unit, "ExUnit") }
        default:
            break
        }
        // 在测试目录里的源码文件算测试，但文档/配置不算
        let sourceExts: Set<String> = [
            "swift", "py", "go", "js", "ts", "jsx", "tsx", "rb", "java",
            "kt", "php", "cs", "rs", "dart", "c", "cpp", "cc", "h", "m",
            "mm", "sh",
        ]
        if inTestDir, sourceExts.contains(ext) {
            return (.unit, nil)
        }
        return nil
    }

    static func summarizeTests(entries: [TreeEntry]) -> TestSummary {
        var summary = TestSummary()
        var byKind: [TestKind: TestGroup] = [:]
        var seen: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard seen.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            let vendored = dirs.contains {
                RepoCodeScanLogic.vendoredDirs.contains($0)
            }
            if vendored {
                if classifyTest(path: entry.path) != nil {
                    summary.vendoredExcluded += 1
                }
                continue
            }
            summary.projectFileCount += 1
            guard let (kind, hint) = classifyTest(path: entry.path)
            else { continue }
            let file = TestFile(
                path: entry.path, kind: kind, frameworkHint: hint,
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byKind[kind] ?? TestGroup(kind: kind)
            group.files.append(file)
            byKind[kind] = group
            summary.fileCount += 1
        }
        summary.groups = TestKind.allCases.compactMap { kind in
            guard var group = byKind[kind] else { return nil }
            group.files.sort { $0.path < $1.path }
            return group
        }
        return summary
    }
}
