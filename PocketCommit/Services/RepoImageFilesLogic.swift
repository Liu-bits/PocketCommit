import Foundation

/// 图片资源清单纯逻辑：只看文件树路径与大小，不下载图片、
/// 不判断图片内容与实际像素尺寸。
/// 口径如实：按扩展名识别，改了扩展名的文件会误认/漏认；
/// 第三方目录里的单独计数不混入；大小缺失不按 0 冒充；
/// LFS 指针文件在文件树里只是小文本，真实图片体积看不到。
enum RepoImageFilesLogic {

    enum Category: String, Hashable, CaseIterable {
        case raster   // 位图（png/jpg/webp…）
        case vector   // 矢量（svg）
        case icon     // 图标（ico/icns/cur）
        case design   // 设计源文件（psd/sketch/fig…）
    }

    struct ImageFile: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let category: Category
        /// 扩展名小写，如 png / svg
        let format: String
        /// @2x/@3x/@4x 高清变体倍数，普通图为 nil
        let scale: Int?
        let isScreenshot: Bool
        let inAssetCatalog: Bool
        let bytes: Int64?
    }

    struct FormatGroup: Identifiable, Hashable {
        var id: String { format }
        let format: String
        let category: Category
        var files: [ImageFile] = []
        var totalBytes: Int64 { files.compactMap(\.bytes).reduce(0, +) }
        var unknownSizeCount: Int { files.filter { $0.bytes == nil }.count }
    }

    struct Summary: Hashable {
        var groups: [FormatGroup] = []
        var fileCount = 0
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        /// 非第三方目录全部已知大小文件合计，算图片占比用
        var projectBytes: Int64 = 0
        var vendoredExcluded = 0
        var retinaVariantCount = 0
        var screenshotCount = 0
        var assetCatalogCount = 0
        /// 超过 1 MB / 5 MB 的图片数（移动端仓库里值得压缩的信号，只是提醒）
        var over1MBCount = 0
        var over5MBCount = 0
        var largest: [ImageFile] = []

        /// 图片占仓库已知体积百分比（整数），没有已知体积返回 nil
        var percentOfProject: Int? {
            guard projectBytes > 0 else { return nil }
            return Int(totalBytes * 100 / projectBytes)
        }
    }

    static let formatCategory: [String: Category] = [
        "png": .raster, "jpg": .raster, "jpeg": .raster, "gif": .raster,
        "webp": .raster, "bmp": .raster, "tiff": .raster, "tif": .raster,
        "heic": .raster, "heif": .raster, "avif": .raster, "jxl": .raster,
        "apng": .raster, "tga": .raster, "ppm": .raster, "pgm": .raster,
        "svg": .vector, "svgz": .vector, "eps": .vector,
        "ico": .icon, "icns": .icon, "cur": .icon,
        "psd": .design, "ai": .design, "sketch": .design, "fig": .design,
        "xd": .design, "afdesign": .design, "afphoto": .design,
    ]

    /// icon@2x.png / icon@3x.png 的倍数；只认 @2x/@3x/@4x 结尾，
    /// 邮箱式命名 user@2x.png 也会命中，这是文件名口径的已知取舍。
    static func scaleHint(path: String) -> Int? {
        let stem = ((path as NSString).lastPathComponent as NSString)
            .deletingPathExtension.lowercased()
        for scale in [2, 3, 4] where stem.hasSuffix("@\(scale)x") {
            return scale
        }
        return nil
    }

    /// 截图只认独立词段：screenshot/screenshots/screen-shot，
    /// screenshotter 这类含字样的普通命名不算。
    static func isScreenshotPath(_ lowerPath: String) -> Bool {
        let tokens = lowerPath.split {
            !$0.isLetter && !$0.isNumber
        }.map(String.init)
        if tokens.contains("screenshot") || tokens.contains("screenshots") {
            return true
        }
        return zip(tokens, tokens.dropFirst()).contains {
            $0 == "screen" && ($1 == "shot" || $1 == "shots")
        }
    }

    static func classify(path: String) -> (Category, String)? {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        guard let category = formatCategory[ext] else { return nil }
        return (category, ext)
    }

    static func summarize(entries: [TreeEntry],
                          largestLimit: Int = 10) -> Summary {
        var summary = Summary()
        var byFormat: [String: FormatGroup] = [:]
        var all: [ImageFile] = []
        var seen: Set<String> = []
        for entry in entries where entry.type == "blob" {
            guard seen.insert(entry.path).inserted else { continue }
            let dirs = entry.path.split(separator: "/").dropLast()
                .map { $0.lowercased() }
            let vendored = dirs.contains {
                RepoCodeScanLogic.vendoredDirs.contains($0)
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
            let lower = entry.path.lowercased()
            let file = ImageFile(
                path: entry.path, category: category, format: format,
                scale: scaleHint(path: entry.path),
                isScreenshot: isScreenshotPath(lower),
                inAssetCatalog: dirs.contains { $0.hasSuffix(".xcassets") },
                bytes: entry.size.map { Int64(max($0, 0)) })
            var group = byFormat[format]
                ?? FormatGroup(format: format, category: category)
            group.files.append(file)
            byFormat[format] = group
            all.append(file)
            summary.fileCount += 1
            if let bytes = file.bytes {
                summary.totalBytes += bytes
                if bytes > 1_024 * 1_024 { summary.over1MBCount += 1 }
                if bytes > 5 * 1_024 * 1_024 { summary.over5MBCount += 1 }
            } else {
                summary.unknownSizeCount += 1
            }
            if file.scale != nil { summary.retinaVariantCount += 1 }
            if file.isScreenshot { summary.screenshotCount += 1 }
            if file.inAssetCatalog { summary.assetCatalogCount += 1 }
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
