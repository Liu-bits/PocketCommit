import Foundation

/// 草稿导出/导入纯逻辑。
///
/// 导出文件是一个 JSON 草稿包：带格式名与版本号，换手机/重装后
/// 在草稿箱导入即可恢复未提交改动。导入不直接覆盖：先解析校验、
/// 算冲突，再由用户选合并/跳过冲突/替换全部。
/// 校验从严：路径穿越（..）、绝对路径、坏仓库名、与类型不符的
/// 内容一律拒绝整包，不把可疑草稿塞进 DraftStore 等提交时才爆。

struct DraftBundle: Codable, Equatable {
    var format: String
    var version: Int
    var exportedAt: Date
    var changes: [DraftChange]
}

enum DraftImportStrategy: String, CaseIterable, Identifiable {
    /// 冲突的按 DraftStore 合并规则折叠（导入内容为准）
    case merge
    /// 冲突的跳过，只导入本机没有的
    case skipConflicts
    /// 丢弃本机全部草稿，只留导入的
    case replaceAll
    var id: String { rawValue }
}

struct DraftImportPlan: Equatable {
    /// 导入后草稿箱的完整内容
    let result: [DraftChange]
    /// 草稿包内折叠去重后的条数
    let incomingCount: Int
    /// 与本机同仓库·分支·路径冲突的条数
    let conflictCount: Int
    /// 实际新增到本机的条数（合并策略下冲突不算新增）
    let addedCount: Int
    /// 跳过的条数（skipConflicts 策略）
    let skippedCount: Int
}

enum DraftTransferError: Error, Equatable, LocalizedError {
    case tooLarge
    case notDraftFile
    case unsupportedVersion(Int)
    case empty
    case invalidChange(Int)

    var errorDescription: String? {
        switch self {
        case .tooLarge:
            return NSLocalizedString("草稿包太大了（超过 20 MB），不像是 PocketCommit 导出的文件。", comment: "")
        case .notDraftFile:
            return NSLocalizedString("这不是 PocketCommit 草稿包，读不出来。", comment: "")
        case .unsupportedVersion(let version):
            return String(format: NSLocalizedString(
                "草稿包版本 %lld 太新，这个版本的 PocketCommit 读不了，先更新 App。", comment: ""), version)
        case .empty:
            return NSLocalizedString("草稿包里没有草稿。", comment: "")
        case .invalidChange(let index):
            return String(format: NSLocalizedString(
                "草稿包第 %lld 条不合法（仓库/分支/路径或内容对不上），整包未导入。", comment: ""), index + 1)
        }
    }
}

enum DraftTransferLogic {
    static let formatName = "pocketcommit-drafts"
    static let currentVersion = 1
    static let maxBundleBytes = 20 * 1024 * 1024
    static let maxChanges = 1000

    // MARK: 导出

    static func encode(_ changes: [DraftChange], now: Date = Date()) -> Data? {
        let bundle = DraftBundle(format: formatName, version: currentVersion,
                                 exportedAt: now, changes: changes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(bundle)
    }

    /// 导出文件名：pocketcommit-drafts-20261228-091500.json
    /// （单组导出带仓库名，方便在文件 App 里认）
    static func fileName(repoFullName: String? = nil, now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var name = "pocketcommit-drafts"
        if let repoFullName {
            let safe = repoFullName.map { c -> Character in
                (c.isASCII && (c.isLetter || c.isNumber)) || c == "-" || c == "_"
                    || c == "." ? c : "-"
            }
            name += "-" + String(safe)
        }
        return name + "-" + formatter.string(from: now) + ".json"
    }

    // MARK: 导入解析

    static func decode(_ data: Data) -> Result<DraftBundle, DraftTransferError> {
        guard data.count <= maxBundleBytes else { return .failure(.tooLarge) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let bundle = try? decoder.decode(DraftBundle.self, from: data) {
            guard bundle.format == formatName else {
                return .failure(.notDraftFile)
            }
            guard bundle.version >= 1 else { return .failure(.notDraftFile) }
            guard bundle.version <= currentVersion else {
                return .failure(.unsupportedVersion(bundle.version))
            }
            return validated(bundle)
        }
        // 兼容直接拿 drafts.json（裸数组、默认日期编码）来导入
        let legacy = JSONDecoder()
        if let changes = try? legacy.decode([DraftChange].self, from: data) {
            return validated(DraftBundle(format: formatName,
                                         version: currentVersion,
                                         exportedAt: Date(), changes: changes))
        }
        return .failure(.notDraftFile)
    }

    private static func validated(
        _ bundle: DraftBundle) -> Result<DraftBundle, DraftTransferError> {
        guard !bundle.changes.isEmpty else { return .failure(.empty) }
        guard bundle.changes.count <= maxChanges else {
            return .failure(.tooLarge)
        }
        for (index, change) in bundle.changes.enumerated()
        where !isValid(change) {
            return .failure(.invalidChange(index))
        }
        return .success(bundle)
    }

    /// 单条草稿合法性：与 App 内产生草稿的口径一致。
    static func isValid(_ change: DraftChange) -> Bool {
        // 仓库名 owner/repo，两段都非空、无空白与控制字符
        let parts = change.repoFullName.split(separator: "/",
                                              omittingEmptySubsequences: false)
        // 与 App 内口径一致：owner 须是合法用户名、仓库名须合法，
        // 且不许靠首尾空白蒙混（" main " 这类槽位永远对不上真分支）
        guard parts.count == 2,
              InputValidation.isValidGitHubUsername(String(parts[0])),
              String(parts[0]) == parts[0].trimmingCharacters(in: .whitespaces),
              InputValidation.isValidRepositoryName(String(parts[1])),
              String(parts[1]) == parts[1].trimmingCharacters(in: .whitespaces)
        else { return false }
        guard isValidBranch(change.branch),
              isValidPath(change.path) else { return false }
        switch change.kind {
        case .delete:
            // 删除草稿不带内容；带了说明文件被改过，不认
            return change.content == nil && change.originalPath == nil
        case .create, .modify:
            return change.content != nil && change.originalPath == nil
        case .rename, .copy:
            guard let original = change.originalPath,
                  isValidPath(original), original != change.path
            else { return false }
            return change.content != nil
        }
    }

    static func isValidBranch(_ branch: String) -> Bool {
        // 直接复用 App 内分支名校验（空格 ~^:?*[、.lock、HEAD、// 等
        // git 不认的都拒），且不许首尾空白——导入的槽位必须能对上真分支
        branch == branch.trimmingCharacters(in: .whitespaces)
            && InputValidation.isValidBranchName(branch)
    }

    /// 仓库内相对路径：非空、不以 / 开头、没有 .. / . 段与空段。
    static func isValidPath(_ path: String) -> Bool {
        guard !path.isEmpty, path.count <= 1024,
              !path.hasPrefix("/"), !path.hasSuffix("/") else { return false }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        return segments.allSatisfy {
            !$0.isEmpty && $0 != ".." && $0 != "."
                && !$0.contains(where: {
                    $0.unicodeScalars.contains {
                        CharacterSet.controlCharacters.contains($0)
                    }
                })
        }
    }

    // MARK: 导入计划

    /// 包内同仓库·分支·路径的重复条目先按合并规则折叠
    /// （新建后删除互相抵消），再与本机草稿比冲突。
    static func folded(_ changes: [DraftChange]) -> [DraftChange] {
        var result: [DraftChange] = []
        for change in changes {
            if let idx = result.firstIndex(where: { sameSlot($0, change) }) {
                if let merged = DraftStore.merged(existing: result[idx],
                                                  incoming: change) {
                    result[idx] = merged
                } else {
                    result.remove(at: idx)
                }
            } else {
                result.append(change)
            }
        }
        return result
    }

    static func sameSlot(_ a: DraftChange, _ b: DraftChange) -> Bool {
        a.repoFullName == b.repoFullName && a.branch == b.branch
            && a.path == b.path
    }

    static func conflictCount(incoming: [DraftChange],
                              existing: [DraftChange]) -> Int {
        folded(incoming).filter { change in
            existing.contains { sameSlot($0, change) }
        }.count
    }

    static func plan(incoming: [DraftChange], existing: [DraftChange],
                     strategy: DraftImportStrategy) -> DraftImportPlan {
        let foldedIncoming = folded(incoming)
        let conflicts = foldedIncoming.filter { change in
            existing.contains { sameSlot($0, change) }
        }.count
        switch strategy {
        case .replaceAll:
            return DraftImportPlan(result: foldedIncoming,
                                   incomingCount: foldedIncoming.count,
                                   conflictCount: conflicts,
                                   addedCount: foldedIncoming.count,
                                   skippedCount: 0)
        case .skipConflicts:
            let fresh = foldedIncoming.filter { change in
                !existing.contains { sameSlot($0, change) }
            }
            return DraftImportPlan(result: existing + fresh,
                                   incomingCount: foldedIncoming.count,
                                   conflictCount: conflicts,
                                   addedCount: fresh.count,
                                   skippedCount: foldedIncoming.count - fresh.count)
        case .merge:
            var result = existing
            var added = 0
            for change in foldedIncoming {
                if let idx = result.firstIndex(where: { sameSlot($0, change) }) {
                    if let merged = DraftStore.merged(existing: result[idx],
                                                      incoming: change) {
                        result[idx] = merged
                    } else {
                        result.remove(at: idx)
                    }
                } else {
                    result.append(change)
                    added += 1
                }
            }
            return DraftImportPlan(result: result,
                                   incomingCount: foldedIncoming.count,
                                   conflictCount: conflicts,
                                   addedCount: added, skippedCount: 0)
        }
    }
}
