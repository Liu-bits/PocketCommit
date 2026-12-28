import Foundation

/// 仓库瘦身建议汇总纯逻辑：把体积页各专项清单（生成文件、
/// 重复副本、超大文件、图片/字体、压缩包与安装包、空文件）
/// 汇总成一张按可省体积排序的行动清单，只用文件树不下载。
/// 口径如实：
/// - 同一文件被多条建议命中只算一次（按优先级认领），
///   总可省体积不重复计；
/// - 「可直接删」是删掉即省的体积（生成物、重复副本）；
///   「需处理」是移 LFS/Release、压缩、子集化后可能省的
///   上限估计，图片/字体只算超过 1 MB 的部分，不是保证值；
/// - 空文件噪音不占体积，单独报个数不混进体积；
/// - 第三方目录里的生成物也计入（删之前先确认是不是
///   故意提交的），其余专项口径与各清单一致；
/// - 大小未知不计入，文件树截断时只覆盖返回部分。
enum RepoSlimmingLogic {

    enum ActionCode: String, CaseIterable, Hashable {
        /// 删除生成文件/系统垃圾
        case deleteGenerated
        /// 删除重复文件多余副本（每组留一份）
        case removeDuplicateCopies
        /// 超过 GitHub 50 MB 警告线的文件移 LFS 或 Release
        case moveOversizeToLFS
        /// 压缩包/安装包/可执行文件移 Release 或 LFS
        case moveArchivesPackages
        /// 压缩超过 1 MB 的图片
        case compressImages
        /// 子集化/转 woff2 超过 1 MB 的字体
        case subsetFonts
        /// 清理空文件噪音（不占体积）
        case cleanEmptyNoise
    }

    enum Effort: String, Hashable {
        case easy
        case medium
        case hard
    }

    struct Action: Identifiable, Hashable {
        let code: ActionCode
        var id: ActionCode { code }
        /// 涉及文件数（重复副本只数多余副本，空文件数噪音个数）
        var files = 0
        /// 涉及文件已知体积合计
        var bytes: Int64 = 0
        /// 去重认领后这条建议实际能省的体积（估计上限）
        var reclaimableBytes: Int64 = 0
        /// true=删掉即省；false=移出/压缩后可能省
        var directDelete = false
        var effort: Effort = .easy
        /// 代表路径，按体积降序，上限 5
        var samplePaths: [String] = []
    }

    struct Summary: Hashable {
        /// 有命中的建议，按可省体积降序（同体积按难度再按代码定序），
        /// 空文件噪音恒排最后（不占体积）
        var actions: [Action] = []
        var fileCount = 0
        /// 全部已知大小文件合计
        var totalBytes: Int64 = 0
        var unknownSizeCount = 0
        var submoduleCount = 0
        /// 删掉即省的体积（生成物+重复副本，去重后）
        var directBytes: Int64 = 0
        /// 移出/压缩后可能再省的体积（去重后估计上限）
        var processBytes: Int64 = 0
        /// 超过 GitHub 100 MB 上限的文件数（不处理推不上去）
        var overLimitCount = 0
        /// 空文件噪音个数（多余占位+空重要文档）
        var emptyNoiseCount = 0

        var potentialBytes: Int64 { directBytes + processBytes }

        /// 潜在可省占已知体积比例；总量为 0 时 nil 不编造
        var potentialShare: Double? {
            guard totalBytes > 0 else { return nil }
            return min(1, Double(potentialBytes) / Double(totalBytes))
        }

        /// 全部建议做完后的预计体积（下限 0）
        var projectedBytes: Int64 {
            max(0, totalBytes - potentialBytes)
        }

        /// 瘦身空间分级稳定代码，界面负责翻译
        var gradeCode: String {
            if overLimitCount > 0 { return "blocked" }
            // 全是空文件时总量为 0、占比算不出，但分级是
            // 已知的：只有空文件噪音算轻微，什么都没有算精简，
            // 不能报「无法判断」
            if totalBytes == 0 {
                return emptyNoiseCount > 0 ? "light" : "lean"
            }
            guard let share = potentialShare else { return "unknown" }
            if potentialBytes == 0 && emptyNoiseCount == 0 {
                return "lean"
            }
            if share < 0.01 { return "light" }
            if share < 0.10 { return "moderate" }
            if share < 0.30 { return "heavy" }
            return "veryHeavy"
        }

        var clean: Bool { actions.isEmpty }
    }

    static let imageCompressThreshold: Int64 = 1_024 * 1_024
    static let fontSubsetThreshold: Int64 = 1_024 * 1_024

    private struct Candidate {
        let path: String
        let bytes: Int64
        /// 这条建议对该文件能省的体积（≤ bytes）
        let reclaim: Int64
    }

    static func summarize(entries: [TreeEntry]) -> Summary {
        var summary = Summary()
        var seen: Set<String> = []
        var blobs: [(path: String, bytes: Int64?, sha: String)] = []
        for entry in entries {
            if entry.isDirectory { continue }
            guard entry.type == "blob" else {
                if seen.insert("sub:" + entry.path).inserted {
                    summary.submoduleCount += 1
                }
                continue
            }
            guard seen.insert(entry.path).inserted else { continue }
            summary.fileCount += 1
            let bytes = entry.size.map { Int64(max($0, 0)) }
            if let bytes {
                summary.totalBytes += bytes
                if bytes > RepoLargeDuplicateLogic.gitHubLimitBytes {
                    summary.overLimitCount += 1
                }
            } else {
                summary.unknownSizeCount += 1
            }
            blobs.append((entry.path, bytes, entry.sha))
        }
        let known = blobs.compactMap { blob in
            blob.bytes.map { (path: blob.path, bytes: $0, sha: blob.sha) }
        }

        // 按优先级认领：先删的先算，后面的建议对已认领文件
        // 不再重复计可省体积（文件数与涉及体积仍如实报）。
        var claimed: Set<String> = []
        var actions: [Action] = []

        func addAction(code: ActionCode, directDelete: Bool,
                       effort: Effort, candidates: [Candidate],
                       countOverride: Int? = nil) {
            guard !candidates.isEmpty || (countOverride ?? 0) > 0
            else { return }
            var action = Action(code: code)
            action.directDelete = directDelete
            action.effort = effort
            action.files = countOverride ?? candidates.count
            action.bytes = candidates.reduce(Int64(0)) { $0 + $1.bytes }
            for candidate in candidates
            where !claimed.contains(candidate.path) {
                claimed.insert(candidate.path)
                action.reclaimableBytes += candidate.reclaim
            }
            action.samplePaths = candidates
                .sorted {
                    $0.bytes != $1.bytes
                        ? $0.bytes > $1.bytes : $0.path < $1.path
                }
                .prefix(5).map(\.path)
            actions.append(action)
        }

        // 1. 生成文件/系统垃圾：删掉即省
        addAction(
            code: .deleteGenerated, directDelete: true, effort: .easy,
            candidates: known
                .filter { RepoGeneratedFilesLogic.category(path: $0.path) != nil }
                .map { Candidate(path: $0.path, bytes: $0.bytes,
                                 reclaim: $0.bytes) })

        // 2. 重复副本：每组留一份，优先留未被认领的，
        //    其余副本删掉即省（已被生成物认领的不重复计）
        var duplicateCandidates: [Candidate] = []
        for group in RepoLargeDuplicateLogic.duplicates(entries: entries).groups {
            let keeper = group.paths.first { !claimed.contains($0) }
                ?? group.paths.first
            for path in group.paths where path != keeper {
                duplicateCandidates.append(Candidate(
                    path: path, bytes: group.bytesEach,
                    reclaim: group.bytesEach))
            }
        }
        addAction(code: .removeDuplicateCopies, directDelete: true,
                  effort: .easy, candidates: duplicateCandidates)

        // 3. 超过 50 MB 警告线：移 LFS/Release，整份移出
        addAction(
            code: .moveOversizeToLFS, directDelete: false,
            effort: .medium,
            candidates: known
                .filter {
                    $0.bytes > RepoLargeDuplicateLogic.gitHubWarningBytes
                }
                .map { Candidate(path: $0.path, bytes: $0.bytes,
                                 reclaim: $0.bytes) })

        // 4. 压缩包/安装包/可执行文件：移 Release/LFS
        addAction(
            code: .moveArchivesPackages, directDelete: false,
            effort: .medium,
            candidates: known.compactMap { blob in
                guard let (category, _) =
                    RepoMediaFilesLogic.classify(path: blob.path),
                      category == .archive || category == .package
                        || category == .executable,
                      // 已被生成物删除建议认领的（如 .pyc）
                      // 不再重复出现在移出建议里
                      RepoGeneratedFilesLogic.category(
                          path: blob.path) == nil
                else { return nil }
                return Candidate(path: blob.path, bytes: blob.bytes,
                                 reclaim: blob.bytes)
            })

        // 5. 超过 1 MB 的图片：压缩后估计省超过 1 MB 的部分
        addAction(
            code: .compressImages, directDelete: false, effort: .medium,
            candidates: known.compactMap { blob in
                guard RepoImageFilesLogic.classify(path: blob.path) != nil,
                      blob.bytes > imageCompressThreshold
                else { return nil }
                return Candidate(
                    path: blob.path, bytes: blob.bytes,
                    reclaim: blob.bytes - imageCompressThreshold)
            })

        // 6. 超过 1 MB 的字体：子集化/转 woff2，估计口径同图片
        addAction(
            code: .subsetFonts, directDelete: false, effort: .hard,
            candidates: known.compactMap { blob in
                guard RepoFontFilesLogic.classify(path: blob.path) != nil,
                      blob.bytes > fontSubsetThreshold
                else { return nil }
                return Candidate(
                    path: blob.path, bytes: blob.bytes,
                    reclaim: blob.bytes - fontSubsetThreshold)
            })

        // 7. 空文件噪音：不占体积，只报个数
        let tiny = RepoTinyFilesLogic.analyze(entries: entries)
        summary.emptyNoiseCount =
            tiny.redundantPlaceholders + tiny.emptyImportantDocs
        if summary.emptyNoiseCount > 0 {
            var action = Action(code: .cleanEmptyNoise)
            action.files = summary.emptyNoiseCount
            action.effort = .easy
            action.samplePaths = tiny.groups
                .filter {
                    $0.kind == .redundantPlaceholder
                        || $0.kind == .emptyImportantDoc
                }
                .flatMap(\.paths).prefix(5).map { $0 }
            actions.append(action)
        }

        summary.directBytes = actions
            .filter(\.directDelete)
            .reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        summary.processBytes = actions
            .filter { !$0.directDelete }
            .reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let effortRank: [Effort: Int] = [.easy: 0, .medium: 1, .hard: 2]
        summary.actions = actions.sorted {
            let aNoise = $0.code == .cleanEmptyNoise
            let bNoise = $1.code == .cleanEmptyNoise
            if aNoise != bNoise { return bNoise }
            if $0.reclaimableBytes != $1.reclaimableBytes {
                return $0.reclaimableBytes > $1.reclaimableBytes
            }
            let aEffort = effortRank[$0.effort] ?? 0
            let bEffort = effortRank[$1.effort] ?? 0
            if aEffort != bEffort { return aEffort < bEffort }
            return $0.code.rawValue < $1.code.rawValue
        }
        return summary
    }
}
