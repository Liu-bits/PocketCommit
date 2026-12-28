import Foundation

/// 可执行文件与符号链接清单纯逻辑：只看文件树的 mode 字段，
/// 不下载内容。mode 是 Git 记录的真实属性（100755 可执行、
/// 120000 符号链接、100644 普通），不是按扩展名猜的；
/// 但可执行文件是脚本还是二进制只能按文件名粗分，界面明说。
/// mode 缺失（如本地拼的条目）或出现不认识的值时如实报数，
/// 不猜它是哪类。符号链接的 size 是目标路径文本的长度，
/// 不是目标文件的大小，合计口径与普通文件不同，界面明说。
enum RepoModeFilesLogic {

    /// 可执行文件的粗分：只按文件名猜，不读内容、不看 shebang
    enum ExecGuess: String, Hashable {
        /// 常见脚本扩展名（.sh/.py/.rb 等）
        case script
        /// 无扩展名或常见二进制扩展名（.exe/.bin 等）
        case binary
        /// 有扩展名但两边都不像，不硬分
        case other
    }

    struct FileItem: Identifiable, Hashable {
        let path: String
        /// 大小未知为 nil，不计入合计；负数已钳到 0
        let bytes: Int64?
        let vendored: Bool
        /// 仅可执行文件有粗分，符号链接为 nil
        let guess: ExecGuess?
        var id: String { path }
    }

    struct Summary: Hashable {
        var totalFiles = 0
        var executables: [FileItem] = []
        var symlinks: [FileItem] = []
        var regularCount = 0
        /// mode 缺失的文件数：分不出类，不猜
        var missingModeCount = 0
        /// mode 有值但不认识的文件数
        var unknownModeCount = 0
        /// 不认识的 mode 原值（去重排序，界面可原样报）
        var unknownModes: [String] = []
        var submoduleCount = 0
        var directoryCount = 0
        /// 已知大小的可执行文件合计；大小未知的另报数
        var executableBytes: Int64 = 0
        var executableUnknownSize = 0
        /// 符号链接合计 = 目标路径文本长度之和，不是目标体积
        var symlinkBytes: Int64 = 0
        var symlinkUnknownSize = 0
        var scriptCount = 0
        var binaryCount = 0
        var otherExecCount = 0
        var vendoredExecutables = 0
        var vendoredSymlinks = 0
    }

    static let scriptExtensions: Set<String> = [
        "sh", "bash", "zsh", "fish", "py", "rb", "pl", "pm",
        "js", "mjs", "cjs", "ts", "php", "lua", "r", "jl",
        "ps1", "bat", "cmd", "awk", "sed", "tcl", "groovy",
    ]

    static let binaryExtensions: Set<String> = [
        "exe", "bin", "dll", "so", "dylib", "o", "a", "class",
        "jar", "wasm", "com", "msi", "dmg", "deb", "rpm", "elf",
        "ko", "sys", "ocx", "cpl", "scr",
    ]

    /// 无扩展名但本身就是脚本的约定文件名
    static let scriptNames: Set<String> = [
        "makefile", "justfile", "rakefile", "gemfile",
        "brewfile", "vagrantfile", "podfile", "fastfile",
    ]

    static func guess(path: String) -> ExecGuess {
        let name = (path as NSString).lastPathComponent.lowercased()
        if scriptNames.contains(name) { return .script }
        let ext = (path as NSString).pathExtension.lowercased()
        if scriptExtensions.contains(ext) { return .script }
        if ext.isEmpty || binaryExtensions.contains(ext) {
            return .binary
        }
        return .other
    }

    static func isVendored(_ path: String) -> Bool {
        path.split(separator: "/").dropLast()
            .contains {
                RepoCodeScanLogic.vendoredDirs
                    .contains($0.lowercased())
            }
    }

    static func analyze(entries: [TreeEntry]) -> Summary {
        var result = Summary()
        var seenPaths: Set<String> = []
        var unknownModes: Set<String> = []

        for entry in entries {
            guard seenPaths.insert(entry.path).inserted else {
                continue
            }
            let mode = entry.mode?
                .trimmingCharacters(in: .whitespaces)
            // 目录与子模块不算文件：type 与 mode 任一认出即算
            if entry.isDirectory || mode == "040000" {
                result.directoryCount += 1
                continue
            }
            if entry.type == "commit" || mode == "160000" {
                result.submoduleCount += 1
                continue
            }
            result.totalFiles += 1
            let bytes = entry.size.map { Int64(max($0, 0)) }
            let vendored = isVendored(entry.path)
            switch mode {
            case "100755":
                let guess = guess(path: entry.path)
                switch guess {
                case .script: result.scriptCount += 1
                case .binary: result.binaryCount += 1
                case .other: result.otherExecCount += 1
                }
                if let bytes {
                    result.executableBytes += bytes
                } else {
                    result.executableUnknownSize += 1
                }
                if vendored { result.vendoredExecutables += 1 }
                result.executables.append(FileItem(
                    path: entry.path, bytes: bytes,
                    vendored: vendored, guess: guess))
            case "120000":
                if let bytes {
                    result.symlinkBytes += bytes
                } else {
                    result.symlinkUnknownSize += 1
                }
                if vendored { result.vendoredSymlinks += 1 }
                result.symlinks.append(FileItem(
                    path: entry.path, bytes: bytes,
                    vendored: vendored, guess: nil))
            case "100644", "100664":
                // 100664 是老仓库的组可写普通文件，仍是普通文件
                result.regularCount += 1
            case nil, "":
                result.missingModeCount += 1
            case let other?:
                result.unknownModeCount += 1
                unknownModes.insert(other)
            }
        }

        // 大的在前（大小未知排最后），同大小按路径定序
        let order: (FileItem, FileItem) -> Bool = { a, b in
            switch (a.bytes, b.bytes) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.path < b.path
            }
        }
        result.executables.sort(by: order)
        result.symlinks.sort(by: order)
        result.unknownModes = unknownModes.sorted()
        return result
    }
}
