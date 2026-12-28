import Foundation

/// 目录体积分布纯逻辑：只用文件树路径与 blob 大小，不下载内容。
/// 每个目录同时报直属文件与整个子树（含子目录），避免把父目录
/// 合计误读成它直属文件的大小。第三方目录在这里不排除——目录
/// 分布正是要看 node_modules/Pods 等占了多少——但会单独标记。
/// 口径如实：大小缺失不按 0 冒充；空目录只能靠文件树里的 tree
/// 条目发现，文件树被截断时目录数与体积只覆盖返回部分；
/// Git LFS 在树里只是指针，真实体积不在内；子模块不是文件，
/// 单独计数不混入目录文件数。
enum RepoDirectoryLogic {

    struct DirectoryTotal: Identifiable, Hashable {
        /// 目录路径；空串表示仓库根目录
        let path: String
        var id: String { path.isEmpty ? "." : path }
        /// 根目录为 0，顶层目录为 1，依次类推
        var depth: Int {
            path.isEmpty ? 0 : path.split(separator: "/").count
        }
        /// 直属文件（不含子目录里的）
        var directFiles = 0
        var directBytes: Int64 = 0
        var directUnknownSizeCount = 0
        /// 整个子树文件（含所有子目录）
        var subtreeFiles = 0
        var subtreeBytes: Int64 = 0
        var subtreeUnknownSizeCount = 0
        /// 直属子目录数（按文件树推断，含空目录条目）
        var childDirectoryCount = 0
        /// 路径任一段是第三方目录（node_modules/Pods/vendor 等）
        var isVendored = false
        /// 子树里最大的文件（大小未知不参与）
        var largestPath: String?
        var largestBytes: Int64 = 0

        var isEmpty: Bool { subtreeFiles == 0 }
    }

    struct Summary: Hashable {
        /// 全部目录（含根目录），按子树体积降序；
        /// 同体积按子树文件数、再按路径稳定排序
        var directories: [DirectoryTotal] = []
        /// 不含根目录的目录数
        var directoryCount = 0
        var fileCount = 0
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        var submoduleCount = 0
        /// 最深目录层数（根目录为 0）；只有根目录文件时为 0
        var maxDepth = 0
        /// 子树里没有文件的目录数（靠 tree 条目发现）
        var emptyDirectoryCount = 0
        /// 第三方目录里的文件数与已知体积（已含在 totalBytes 里）
        var vendoredFiles = 0
        var vendoredBytes: Int64 = 0

        var root: DirectoryTotal? {
            directories.first { $0.path.isEmpty }
        }
        /// 体积最大的非根目录；全部大小未知/为 0 时为 nil 不编造
        var largestDirectory: DirectoryTotal? {
            guard totalBytes > 0 else { return nil }
            return directories.first {
                !$0.path.isEmpty && $0.subtreeBytes > 0
            }
        }
        /// 顶层目录（depth=1），保持 directories 的体积序
        var topLevel: [DirectoryTotal] {
            directories.filter { $0.depth == 1 }
        }

        func percent(of directory: DirectoryTotal) -> Int? {
            guard totalBytes > 0 else { return nil }
            return Int(directory.subtreeBytes * 100 / totalBytes)
        }
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        var byPath: [String: DirectoryTotal] = ["": DirectoryTotal(path: "")]
        var seenFiles: Set<String> = []
        var seenTrees: Set<String> = []
        var seenSubmodules: Set<String> = []

        func ensureDirectory(_ path: String) {
            guard byPath[path] == nil else { return }
            var total = DirectoryTotal(path: path)
            total.isVendored = path.split(separator: "/")
                .contains {
                    RepoCodeScanLogic.vendoredDirs
                        .contains($0.lowercased())
                }
            byPath[path] = total
            // 祖先目录一并建出来，子目录计数最后统一算
            let parts = path.split(separator: "/").map(String.init)
            if parts.count > 1 {
                ensureDirectory(parts.dropLast().joined(separator: "/"))
            }
        }

        for entry in entries {
            if entry.isDirectory {
                guard seenTrees.insert(entry.path).inserted else {
                    continue
                }
                ensureDirectory(entry.path)
                continue
            }
            guard entry.type == "blob" else {
                // 同路径重复子模块条目只算一个，与文件去重同口径
                if seenSubmodules.insert(entry.path).inserted {
                    summary.submoduleCount += 1
                }
                continue
            }
            guard seenFiles.insert(entry.path).inserted else { continue }
            let parts = entry.path.split(separator: "/").map(String.init)
            let parent = parts.dropLast().joined(separator: "/")
            if !parent.isEmpty { ensureDirectory(parent) }
            summary.fileCount += 1
            let bytes = entry.size.map { Int64(max($0, 0)) }
            if let bytes {
                summary.totalBytes += bytes
            } else {
                summary.unknownSizeCount += 1
            }
            let vendored = parts.dropLast().contains {
                RepoCodeScanLogic.vendoredDirs.contains($0.lowercased())
            }
            if vendored {
                summary.vendoredFiles += 1
                if let bytes { summary.vendoredBytes += bytes }
            }
            // 直属只记父目录，子树记全部祖先（含根目录）
            var ancestors = [""]
            if !parent.isEmpty {
                let parentParts = parent.split(separator: "/")
                    .map(String.init)
                for count in 1...parentParts.count {
                    ancestors.append(
                        parentParts.prefix(count).joined(separator: "/"))
                }
            }
            for ancestor in ancestors {
                var total = byPath[ancestor]
                    ?? DirectoryTotal(path: ancestor)
                total.subtreeFiles += 1
                if let bytes {
                    total.subtreeBytes += bytes
                    if total.largestPath == nil
                        || bytes > total.largestBytes {
                        total.largestPath = entry.path
                        total.largestBytes = bytes
                    }
                } else {
                    total.subtreeUnknownSizeCount += 1
                }
                if ancestor == parent {
                    total.directFiles += 1
                    if let bytes {
                        total.directBytes += bytes
                    } else {
                        total.directUnknownSizeCount += 1
                    }
                }
                byPath[ancestor] = total
            }
        }

        // 直属子目录数：每个非根目录给父目录记一个
        for path in byPath.keys where !path.isEmpty {
            let parent = path.split(separator: "/").dropLast()
                .joined(separator: "/")
            byPath[parent]?.childDirectoryCount += 1
        }

        summary.directories = byPath.values.sorted {
            if $0.subtreeBytes != $1.subtreeBytes {
                return $0.subtreeBytes > $1.subtreeBytes
            }
            if $0.subtreeFiles != $1.subtreeFiles {
                return $0.subtreeFiles > $1.subtreeFiles
            }
            return $0.path < $1.path
        }
        summary.directoryCount = max(0, byPath.count - 1)
        summary.maxDepth = byPath.values.map(\.depth).max() ?? 0
        summary.emptyDirectoryCount = byPath.values.filter {
            !$0.path.isEmpty && $0.isEmpty
        }.count
        return summary
    }
}
