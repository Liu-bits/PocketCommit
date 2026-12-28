import Foundation

/// 二进制/媒体文件清单纯逻辑：只看文件树路径与大小，不下载内容。
/// 图片与字体各有专门清单，这里不重复计入。
/// 口径如实：按扩展名识别，改名文件会误认/漏认；无扩展名的
/// 可执行文件认不出来；第三方目录单独计数；大小缺失不按 0；
/// LFS 文件在树里只是指针，真实体积看不到。
enum RepoMediaFilesLogic {

    enum Category: String, Hashable, CaseIterable {
        case video       // 视频
        case audio       // 音频
        case archive     // 压缩包
        case executable  // 可执行文件与动态/静态库
        case package     // 安装包与磁盘镜像
        case model3d     // 3D 模型
        case database    // 数据库文件
        case document    // PDF 等二进制文档
    }

    struct MediaFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let category: Category
        let format: String
        let bytes: Int64?
    }

    struct FormatGroup: Identifiable, Hashable {
        var id: String { format }
        let format: String
        let category: Category
        var files: [MediaFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
    }

    struct Summary: Hashable {
        var groups: [FormatGroup] = []
        var fileCount = 0
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        var projectBytes: Int64 = 0
        var vendoredExcluded = 0
        var executableCount = 0
        var archiveCount = 0
        /// 超过 10 MB / 50 MB 的媒体文件数（克隆变慢的信号，只是提醒）
        var over10MBCount = 0
        var over50MBCount = 0
        var largest: [MediaFile] = []

        var percentOfProject: Int? {
            guard projectBytes > 0 else { return nil }
            return Int(totalBytes * 100 / projectBytes)
        }
    }

    static let formatCategory: [String: Category] = [
        "mp4": .video, "mov": .video, "mkv": .video, "avi": .video,
        "webm": .video, "m4v": .video, "wmv": .video, "flv": .video,
        "mpg": .video, "mpeg": .video, "3gp": .video,
        "mp3": .audio, "wav": .audio, "flac": .audio, "ogg": .audio,
        "m4a": .audio, "aac": .audio, "opus": .audio, "aiff": .audio,
        "mid": .audio, "midi": .audio, "wma": .audio,
        "zip": .archive, "tar": .archive, "gz": .archive, "bz2": .archive,
        "xz": .archive, "7z": .archive, "rar": .archive, "zst": .archive,
        "tgz": .archive, "lz4": .archive, "cab": .archive,
        "exe": .executable, "dll": .executable, "so": .executable,
        "dylib": .executable, "a": .executable, "lib": .executable,
        "class": .executable, "jar": .executable, "war": .executable,
        "ear": .executable, "wasm": .executable, "dex": .executable,
        "o": .executable, "obj": .executable, "pyc": .executable,
        "apk": .package, "ipa": .package, "deb": .package, "rpm": .package,
        "msi": .package, "dmg": .package, "pkg": .package, "iso": .package,
        "img": .package, "appimage": .package, "snap": .package,
        "flatpak": .package,
        "glb": .model3d, "gltf": .model3d, "fbx": .model3d, "stl": .model3d,
        "blend": .model3d, "dae": .model3d, "3ds": .model3d,
        "usdz": .model3d,
        "sqlite": .database, "sqlite3": .database, "db": .database,
        "realm": .database, "mdb": .database, "accdb": .database,
        "pdf": .document, "epub": .document, "mobi": .document,
        "docx": .document, "xlsx": .document, "pptx": .document,
        "doc": .document, "xls": .document, "ppt": .document,
        "odt": .document, "ods": .document, "odp": .document,
        "rtf": .document, "pages": .document, "key": .document,
        "numbers": .document,
    ]

    static func classify(path: String) -> (Category, String)? {
        let name = (path as NSString).lastPathComponent.lowercased()
        // .tar.gz 这类双扩展名按 tar.gz 报，不只报 gz
        if name.hasSuffix(".tar.gz") { return (.archive, "tar.gz") }
        if name.hasSuffix(".tar.bz2") { return (.archive, "tar.bz2") }
        if name.hasSuffix(".tar.xz") { return (.archive, "tar.xz") }
        if name.hasSuffix(".tar.zst") { return (.archive, "tar.zst") }
        let ext = (name as NSString).pathExtension
        guard let category = formatCategory[ext] else { return nil }
        return (category, ext)
    }

    static func summarize(entries: [TreeEntry],
                          largestLimit: Int = 10) -> Summary {
        var summary = Summary()
        var byFormat: [String: FormatGroup] = [:]
        var all: [MediaFile] = []
        var seen: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard seen.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            // dist/build 等是本项目构建产物，媒体/字体清单
            // 正要报它们，不按第三方排除；只排除真第三方目录
            let vendored = dirs.contains {
                ["node_modules", "pods", ".git", "vendor"].contains($0)
            }
            if vendored {
                if classify(path: entry.path) != nil {
                    summary.vendoredExcluded += 1
                }
                continue
            }
            if let size = entry.size {
                summary.projectBytes += Int64(max(size, 0))
            }
            guard let (category, format) = classify(path: entry.path)
            else { continue }
            let file = MediaFile(
                path: entry.path, category: category, format: format,
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byFormat[format]
                ?? FormatGroup(format: format, category: category)
            group.files.append(file)
            byFormat[format] = group
            all.append(file)
            summary.fileCount += 1
            if category == .executable { summary.executableCount += 1 }
            if category == .archive { summary.archiveCount += 1 }
            if let bytes = file.bytes {
                summary.totalBytes += bytes
                if bytes > 10 * 1_024 * 1_024 { summary.over10MBCount += 1 }
                if bytes > 50 * 1_024 * 1_024 { summary.over50MBCount += 1 }
            } else {
                summary.unknownSizeCount += 1
            }
        }
        summary.groups = byFormat.values.map { group in
            var group = group
            group.files.sort {
                ($0.bytes ?? -1) != ($1.bytes ?? -1)
                    ? ($0.bytes ?? -1) > ($1.bytes ?? -1)
                    : $0.path < $1.path
            }
            return group
        }.sorted {
            $0.totalBytes != $1.totalBytes
                ? $0.totalBytes > $1.totalBytes
                : $0.format < $1.format
        }
        summary.largest = Array(all.sorted {
            ($0.bytes ?? -1) != ($1.bytes ?? -1)
                ? ($0.bytes ?? -1) > ($1.bytes ?? -1)
                : $0.path < $1.path
        }.prefix(max(0, largestLimit)))
        return summary
    }
}

/// 字体文件清单纯逻辑：按扩展名识别字体，字体族按文件名剥掉
/// 字重/斜体等后缀近似估算（界面明说），不解析字体内部元数据，
/// 也不判断授权条款——商用前要自己核对字体许可证。
enum RepoFontFilesLogic {

    struct FontFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let format: String
        /// 按文件名估算的字体族名
        let family: String
        let isVariable: Bool
        let isWebFont: Bool
        let bytes: Int64?
    }

    struct FormatGroup: Identifiable, Hashable {
        var id: String { format }
        let format: String
        var files: [FontFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
    }

    struct Summary: Hashable {
        var groups: [FormatGroup] = []
        var fileCount = 0
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        var projectBytes: Int64 = 0
        var vendoredExcluded = 0
        var familyCount = 0
        var variableCount = 0
        var webFontCount = 0
        /// 超过 1 MB 的字体数（网页/移动端值得子集化的信号，只是提醒）
        var over1MBCount = 0
        var largest: [FontFile] = []

        var percentOfProject: Int? {
            guard projectBytes > 0 else { return nil }
            return Int(totalBytes * 100 / projectBytes)
        }
    }

    static let formats: Set<String> = [
        "ttf", "otf", "woff", "woff2", "eot", "ttc", "otc", "dfont",
    ]
    static let webFormats: Set<String> = ["woff", "woff2", "eot"]

    /// 字重/样式后缀（小写），剥掉后剩下的当字体族近似
    static let styleSuffixes: [String] = [
        "thinitalic", "extralightitalic", "lightitalic", "regularitalic",
        "mediumitalic", "semibolditalic", "bolditalic", "extrabolditalic",
        "blackitalic", "thin", "extralight", "ultralight", "light",
        "regular", "normal", "book", "medium", "semibold", "demibold",
        "bold", "extrabold", "ultrabold", "black", "heavy", "italic",
        "oblique", "variable", "vf",
    ]

    static func classify(path: String) -> String? {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        return formats.contains(ext) ? ext : nil
    }

    /// Inter-Bold.ttf → Inter；NotoSansSC-Regular.otf → NotoSansSC；
    /// 只剩后缀本身（如 Bold.ttf）不剥，整名当族名。
    static func familyHint(path: String) -> String {
        var stem = ((path as NSString).lastPathComponent as NSString)
            .deletingPathExtension
        // 可变字体轴标记 Inter[wght].ttf / Inter-Italic[wght].ttf
        if let bracket = stem.firstIndex(of: "[") {
            stem = String(stem[..<bracket])
        }
        var changed = true
        while changed {
            changed = false
            let lower = stem.lowercased()
            for suffix in styleSuffixes where lower.hasSuffix(suffix) {
                let cut = stem.count - suffix.count
                guard cut > 0 else { continue }
                let head = String(stem.prefix(cut))
                // 后缀前须是分隔符或驼峰边界，防误剥族名尾巴
                // （如 Interlight 的 light 前是小写字母不剥）
                let last = head.last
                let boundary = last == "-" || last == "_" || last == " "
                    || (last?.isLowercase == true
                        && stem.dropFirst(cut).first?.isUppercase == true)
                guard boundary else { continue }
                stem = head.trimmingCharacters(
                    in: CharacterSet(charactersIn: "-_ "))
                changed = true
                break
            }
        }
        return stem.isEmpty
            ? ((path as NSString).lastPathComponent as NSString)
                .deletingPathExtension
            : stem
    }

    static func isVariableHint(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        let stem = (name as NSString).deletingPathExtension
        // 轴标记只认已知可变轴，Inter[old] 这类普通方括号不算；
        // variable 须是独立词段，VariableSans 这类族名不算。
        let axes = ["wght", "opsz", "ital", "slnt", "wdth", "grad"]
        if let open = stem.firstIndex(of: "["),
           let close = stem.firstIndex(of: "]"), open < close {
            let inside = stem[stem.index(after: open)..<close]
            if inside.contains(",")
                || axes.contains(where: { inside.contains($0) }) {
                return true
            }
        }
        // InterVariable 这类驼峰拼接也算（族名+Variable），
        // VariableSans 后缀不是 variable 不误认
        let rawStem = ((path as NSString).lastPathComponent as NSString)
            .deletingPathExtension
        if rawStem.hasSuffix("Variable"),
           rawStem.count > "Variable".count,
           rawStem.dropLast("Variable".count).last?.isLowercase == true {
            return true
        }
        return stem == "variable"
            || stem.hasSuffix("-variable") || stem.hasSuffix("_variable")
            || stem.hasSuffix(" variable")
            || stem.hasSuffix("-vf") || stem.hasSuffix("_vf")
    }

    static func summarize(entries: [TreeEntry],
                          largestLimit: Int = 10) -> Summary {
        var summary = Summary()
        var byFormat: [String: FormatGroup] = [:]
        var all: [FontFile] = []
        var families: Set<String> = []
        var seen: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard seen.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            // dist/build 等是本项目构建产物，媒体/字体清单
            // 正要报它们，不按第三方排除；只排除真第三方目录
            let vendored = dirs.contains {
                ["node_modules", "pods", ".git", "vendor"].contains($0)
            }
            if vendored {
                if classify(path: entry.path) != nil {
                    summary.vendoredExcluded += 1
                }
                continue
            }
            if let size = entry.size {
                summary.projectBytes += Int64(max(size, 0))
            }
            guard let format = classify(path: entry.path) else { continue }
            let file = FontFile(
                path: entry.path, format: format,
                family: familyHint(path: entry.path),
                isVariable: isVariableHint(path: entry.path),
                isWebFont: webFormats.contains(format),
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byFormat[format] ?? FormatGroup(format: format)
            group.files.append(file)
            byFormat[format] = group
            all.append(file)
            families.insert(file.family.lowercased())
            summary.fileCount += 1
            if file.isVariable { summary.variableCount += 1 }
            if file.isWebFont { summary.webFontCount += 1 }
            if let bytes = file.bytes {
                summary.totalBytes += bytes
                if bytes > 1_024 * 1_024 { summary.over1MBCount += 1 }
            } else {
                summary.unknownSizeCount += 1
            }
        }
        summary.familyCount = families.count
        summary.groups = byFormat.values.map { group in
            var group = group
            group.files.sort {
                ($0.bytes ?? -1) != ($1.bytes ?? -1)
                    ? ($0.bytes ?? -1) > ($1.bytes ?? -1)
                    : $0.path < $1.path
            }
            return group
        }.sorted {
            $0.totalBytes != $1.totalBytes
                ? $0.totalBytes > $1.totalBytes
                : $0.format < $1.format
        }
        summary.largest = Array(all.sorted {
            ($0.bytes ?? -1) != ($1.bytes ?? -1)
                ? ($0.bytes ?? -1) > ($1.bytes ?? -1)
                : $0.path < $1.path
        }.prefix(max(0, largestLimit)))
        return summary
    }
}
