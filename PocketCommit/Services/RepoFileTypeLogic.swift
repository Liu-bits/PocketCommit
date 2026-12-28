import Foundation

/// 仓库文件类型分布纯逻辑：只看文件树路径与大小，把每个文件归入一类，
/// 回答「这个仓库主要由什么构成」。与各专项清单（图片/媒体/字体等）
/// 口径一致：图片、媒体、字体直接复用那几份分类表，不另立一套。
/// 口径如实：按扩展名（少数按约定文件名）归类，改了扩展名的文件会
/// 误认/漏认；.json/.yaml 这类既可能是数据也可能是配置，统一算数据；
/// 无扩展名文件单独成类不猜；第三方目录里的单独计数不混入；
/// 大小缺失不按 0 冒充；LFS 指针只算指针本身的大小。
enum RepoFileTypeLogic {

    enum Category: String, Hashable, CaseIterable {
        case source   // 源码（Swift/Python/Go/JS…，含 shell 脚本与 SQL）
        case markup   // 标记与样式（HTML/CSS/SCSS…）
        case data     // 数据（JSON/YAML/XML/CSV…，配置类数据也算这里）
        case docs     // 文档（Markdown/纯文本…）
        case image    // 图片（复用图片清单分类）
        case media    // 媒体与二进制文档（复用媒体清单分类）
        case archive  // 压缩包（媒体清单里的压缩包单列）
        case binary   // 可执行文件与库、安装包与镜像、数据库等
        case font     // 字体（复用字体清单分类）
        case other    // 其它（认不出的扩展名）
        case noExtension // 无扩展名（不猜是脚本还是二进制）
    }

    struct ExtensionTotal: Identifiable, Hashable {
        var id: String { ext }
        /// 扩展名小写；空串表示无扩展名
        let ext: String
        var files = 0
        var bytes: Int64 = 0
        var unknownSizeCount = 0
    }

    struct CategoryTotal: Identifiable, Hashable {
        var id: String { category.rawValue }
        let category: Category
        var files = 0
        var bytes: Int64 = 0
        var unknownSizeCount = 0
        /// 类内按体积降序的扩展名构成（同体积按扩展名稳定排序）
        var extensions: [ExtensionTotal] = []
        /// 类内最大的文件（大小未知不参与），点开看用
        var largestPath: String?
        var largestBytes: Int64 = 0
    }

    struct Summary: Hashable {
        /// 只含非空类别，按体积降序（同体积按文件数、再按类别固定序）
        var categories: [CategoryTotal] = []
        var fileCount = 0
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        /// 非第三方目录全部已知大小文件合计，与 totalBytes 同口径，
        /// 保留字段供界面算占比时与专项清单对齐
        var projectBytes: Int64 { totalBytes }
        var vendoredExcluded = 0
        var vendoredBytes: Int64 = 0
        /// 文件数最多的类别（并列取体积大者），空仓库为 nil
        var dominantByFiles: Category?
        /// 体积最大的类别，全部大小未知/为 0 时为 nil 不编造
        var dominantByBytes: Category?
        /// 源码+标记与样式占全部文件的比例 0...1，无文件为 0
        var codeFileShare: Double {
            guard fileCount > 0 else { return 0 }
            let code = categories
                .filter { $0.category == .source || $0.category == .markup }
                .reduce(0) { $0 + $1.files }
            return Double(code) / Double(fileCount)
        }

        func percent(of category: CategoryTotal) -> Int? {
            guard totalBytes > 0 else { return nil }
            return Int(category.bytes * 100 / totalBytes)
        }
    }

    static let sourceExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cc", "cpp", "cxx", "hpp", "hh",
        "cs", "fs", "vb", "java", "kt", "kts", "scala", "groovy", "gradle",
        "py", "pyi", "rb", "php", "pl", "pm", "lua", "r", "jl", "ex",
        "exs", "erl", "hrl", "hs", "lhs", "ml", "mli", "clj", "cljs",
        "go", "rs", "zig", "nim", "cr", "d", "pas", "f90", "f95", "for",
        "js", "mjs", "cjs", "jsx", "ts", "mts", "cts", "tsx", "vue",
        "svelte", "astro", "dart", "sol", "move", "cairo", "sh", "bash",
        "zsh", "fish", "ps1", "psm1", "bat", "cmd", "sql", "graphql",
        "gql", "proto", "thrift", "asm", "s", "cu", "metal", "glsl",
        "hlsl", "wgsl", "vim", "el", "lisp", "scm", "rkt", "coffee",
        "elm", "purs", "res", "re", "v", "sv", "vhd", "vhdl",
    ]

    static let markupExtensions: Set<String> = [
        "html", "htm", "xhtml", "css", "scss", "sass", "less", "styl",
        "storyboard", "xib", "xml", "svg", "xsl", "xslt", "jsp", "asp",
        "aspx", "erb", "ejs", "hbs", "mustache", "twig", "liquid",
        "jinja", "jinja2", "njk", "razor", "cshtml",
    ]

    static let dataExtensions: Set<String> = [
        "json", "json5", "jsonc", "yaml", "yml", "toml", "ini", "cfg",
        "conf", "properties", "env", "csv", "tsv", "plist", "lock",
        "ndjson", "parquet", "avro", "pb", "msgpack", "bson", "geojson",
        "ipynb",
    ]

    static let docsExtensions: Set<String> = [
        "md", "markdown", "mdx", "rst", "adoc", "asciidoc", "txt",
        "text", "org", "wiki", "tex", "bib",
    ]

    /// 无扩展名但约定俗成是文本/源码的文件名（小写全名匹配）；
    /// 其余无扩展名不猜，归 noExtension。
    static let knownNoExtensionSource: Set<String> = [
        "makefile", "dockerfile", "jenkinsfile", "rakefile", "gemfile",
        "podfile", "brewfile", "vagrantfile", "justfile", "procfile",
        "caddyfile",
    ]
    static let knownNoExtensionDocs: Set<String> = [
        "license", "licence", "copying", "notice", "authors",
        "contributors", "changelog", "readme", "install", "news",
        "todo", "history",
    ]

    /// 单个路径归类；返回类别与扩展名（无扩展名为空串）。
    /// svg 在图片清单里算矢量图，这里同样算图片不算标记，保持口径一致；
    /// xml 算标记（storyboard/布局类），数据类 XML 会被算进标记，已在页脚明说。
    static func classify(path: String) -> (Category, String) {
        let name = (path as NSString).lastPathComponent.lowercased()
        // 约定文件名优先于扩展名：CMakeLists.txt 不是普通文本，
        // Dockerfile.dev/Jenkinsfile.prod/Makefile.am 也是构建源码，
        // LICENSE-MIT 这类无扩展名许可证是文档不是「无扩展名」。
        if name == "cmakelists.txt" { return (.source, "txt") }
        if name.hasPrefix("dockerfile.") || name.hasPrefix("jenkinsfile.")
            || name.hasPrefix("makefile.") || name == "gnumakefile" {
            return (.source, (name as NSString).pathExtension)
        }
        if ["license-", "licence-", "license.", "licence.",
            "copying-", "copying."].contains(where: name.hasPrefix) {
            return (.docs, (name as NSString).pathExtension)
        }
        if RepoImageFilesLogic.classify(path: path) != nil {
            return (.image, (name as NSString).pathExtension)
        }
        if RepoFontFilesLogic.classify(path: path) != nil {
            return (.font, (name as NSString).pathExtension)
        }
        if let (mediaCategory, format) =
            RepoMediaFilesLogic.classify(path: path) {
            switch mediaCategory {
            case .archive: return (.archive, format)
            case .executable, .package, .database, .model3d:
                return (.binary, format)
            case .video, .audio, .document:
                return (.media, format)
            }
        }
        let ext = (name as NSString).pathExtension
        if ext.isEmpty {
            if knownNoExtensionSource.contains(name) {
                return (.source, "")
            }
            if knownNoExtensionDocs.contains(name) {
                return (.docs, "")
            }
            return (.noExtension, "")
        }
        if sourceExtensions.contains(ext) { return (.source, ext) }
        if markupExtensions.contains(ext) { return (.markup, ext) }
        if dataExtensions.contains(ext) { return (.data, ext) }
        if docsExtensions.contains(ext) { return (.docs, ext) }
        return (.other, ext)
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        var byCategory: [Category: CategoryTotal] = [:]
        var byExtension: [Category: [String: ExtensionTotal]] = [:]
        var seen: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard seen.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            let vendored = dirs.contains {
                RepoCodeScanLogic.vendoredDirs.contains($0)
            }
            if vendored {
                summary.vendoredExcluded += 1
                if let size = entry.size {
                    summary.vendoredBytes += Int64(max(size, 0))
                }
                continue
            }
            let (category, ext) = classify(path: entry.path)
            var total = byCategory[category]
                ?? CategoryTotal(category: category)
            var extTotal = byExtension[category]?[ext]
                ?? ExtensionTotal(ext: ext)
            total.files += 1
            extTotal.files += 1
            summary.fileCount += 1
            if let size = entry.size {
                let bytes = Int64(max(size, 0))
                total.bytes += bytes
                extTotal.bytes += bytes
                summary.totalBytes += bytes
                if total.largestPath == nil || bytes > total.largestBytes {
                    total.largestPath = entry.path
                    total.largestBytes = bytes
                }
            } else {
                total.unknownSizeCount += 1
                extTotal.unknownSizeCount += 1
                summary.unknownSizeCount += 1
            }
            byCategory[category] = total
            var exts = byExtension[category] ?? [:]
            exts[ext] = extTotal
            byExtension[category] = exts
        }
        let order = Category.allCases
        summary.categories = byCategory.values.map { total in
            var total = total
            total.extensions = (byExtension[total.category] ?? [:]).values
                .sorted {
                    $0.bytes != $1.bytes
                        ? $0.bytes > $1.bytes
                        : ($0.files != $1.files
                            ? $0.files > $1.files : $0.ext < $1.ext)
                }
            return total
        }.sorted {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            if $0.files != $1.files { return $0.files > $1.files }
            return (order.firstIndex(of: $0.category) ?? 0)
                < (order.firstIndex(of: $1.category) ?? 0)
        }
        summary.dominantByFiles = summary.categories.max {
            $0.files != $1.files
                ? $0.files < $1.files : $0.bytes < $1.bytes
        }?.category
        if summary.totalBytes > 0 {
            summary.dominantByBytes = summary.categories.first?.category
        }
        return summary
    }
}
