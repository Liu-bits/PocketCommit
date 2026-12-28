import Foundation

/// 子模块清单纯逻辑：只看文件树里的 commit 条目（mode 160000），
/// 不下载 .gitmodules 内容，所以拿不到子模块的远程地址，
/// 界面明说。子模块内部文件不在本仓库文件树里，
/// 它的体积不计入仓库合计，界面明说。
enum RepoSubmoduleLogic {
    struct Item: Identifiable, Hashable {
        let path: String
        /// 钉住的提交 SHA（完整值，界面显示短版）
        let sha: String
        /// 路径层数（根目录下为 1）
        let depth: Int
        let vendored: Bool
        var id: String { path }
        var shortSHA: String { String(sha.prefix(7)) }
    }

    struct Summary: Hashable {
        var submodules: [Item] = []
        /// 根目录有 .gitmodules 文件
        var hasGitmodules = false
        /// .gitmodules 在子目录（不生效，Git 只认根目录那份）
        var strayGitmodules: [String] = []
        var vendoredCount = 0
        var maxDepth = 0
        /// 同一提交被钉在多处（sha -> 路径数，只留 >1 的）
        var duplicatePins: [String: Int] = [:]
        /// 有子模块却没有根目录 .gitmodules：克隆下来拉不到地址
        var missingGitmodules: Bool {
            !submodules.isEmpty && !hasGitmodules
        }
        /// 有根目录 .gitmodules 却没有子模块：多半是删子模块后的残留
        var staleGitmodules: Bool {
            submodules.isEmpty && hasGitmodules
        }
    }

    static func analyze(entries: [TreeEntry]) -> Summary {
        var result = Summary()
        var seenPaths: Set<String> = []
        for entry in entries {
            // 路径尾斜杠不算另一个条目（x 与 x/ 是同一处）
            var path = entry.path
            while path.count > 1, path.hasSuffix("/") {
                path.removeLast()
            }
            guard seenPaths.insert(path).inserted else { continue }
            // mode 可能带前导零（0160000），剥掉再比
            let rawMode = entry.mode?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let mode = String(rawMode.drop(while: { $0 == "0" }))
            if entry.type == "commit" || mode == "160000" {
                let depth = path
                    .split(separator: "/").count
                let vendored = RepoModeFilesLogic.isVendored(path)
                if vendored { result.vendoredCount += 1 }
                result.maxDepth = max(result.maxDepth, depth)
                result.submodules.append(Item(
                    path: path,
                    sha: entry.sha.trimmingCharacters(
                        in: .whitespaces),
                    depth: depth, vendored: vendored))
                continue
            }
            // .gitmodules 必须是普通文件：符号链接（120000）
            // Git 不认，算有会误报「能拉到地址」
            if entry.type == "blob", mode != "120000",
               (path as NSString).lastPathComponent
                   == ".gitmodules" {
                if path == ".gitmodules" {
                    result.hasGitmodules = true
                } else {
                    result.strayGitmodules.append(path)
                }
            }
        }
        result.submodules.sort { $0.path < $1.path }
        result.strayGitmodules.sort()
        var pinCounts: [String: Int] = [:]
        for item in result.submodules where !item.sha.isEmpty {
            // SHA 大小写不同是同一提交，别漏报重复钉住
            pinCounts[item.sha.lowercased(), default: 0] += 1
        }
        result.duplicatePins = pinCounts.filter { $0.value > 1 }
        return result
    }
}
