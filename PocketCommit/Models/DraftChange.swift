import Foundation

/// 一条本地草稿改动。离线可改，持久化到 App 沙盒，重启不丢。
struct DraftChange: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case create, modify, delete, rename, copy
        var label: String {
            switch self {
            case .create: return NSLocalizedString("新建", comment: "")
            case .modify: return NSLocalizedString("修改", comment: "")
            case .delete: return NSLocalizedString("删除", comment: "")
            case .rename: return NSLocalizedString("改名", comment: "")
            case .copy: return NSLocalizedString("复制", comment: "")
            }
        }
    }

    var id: UUID = UUID()
    var repoFullName: String
    var branch: String
    /// 改动开始时远程分支头 commit，用于冲突检测
    var baseHeadSHA: String
    var kind: Kind
    /// 目标路径（delete 时为被删路径；rename 时为新路径）
    var path: String
    /// rename/copy 的源路径
    var originalPath: String?
    /// 新内容（delete 时为 nil）
    var content: String?
    /// 原始内容（diff 对比用，create 时为 nil）
    var originalContent: String?
    var updatedAt: Date = Date()

    var isDestructive: Bool { kind == .delete || kind == .rename }
}

@MainActor
final class DraftStore: ObservableObject {
    @Published private(set) var changes: [DraftChange] = []

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("drafts.json")
    }

    init() { load() }

    func changes(repo: String, branch: String) -> [DraftChange] {
        changes.filter { $0.repoFullName == repo && $0.branch == branch }
            .sorted { $0.path < $1.path }
    }

    func count(repo: String, branch: String) -> Int {
        changes(repo: repo, branch: branch).count
    }

    /// 同一路径两条草稿合并成一条（纯逻辑，可测）。返回 nil 表示互相抵消。
    /// 关键是别丢源路径：改名后又编辑仍是改名、改名后删新路径等于删源文件，
    /// 否则提交时旧文件会留在仓库里。
    nonisolated static func merged(existing: DraftChange, incoming: DraftChange) -> DraftChange? {
        if existing.kind == .create && incoming.kind == .delete { return nil }
        var merged = incoming
        merged.id = existing.id
        if merged.originalContent == nil {
            merged.originalContent = existing.originalContent
        }
        if merged.baseHeadSHA.isEmpty { merged.baseHeadSHA = existing.baseHeadSHA }
        switch (existing.kind, incoming.kind) {
        case (.create, .modify), (.create, .copy):
            merged.kind = .create
            merged.originalPath = nil
            merged.originalContent = nil
        case (.rename, .modify), (.rename, .copy):
            merged.kind = .rename
            merged.originalPath = existing.originalPath
        case (.copy, .modify):
            merged.kind = .copy
            merged.originalPath = existing.originalPath
        case (.rename, .delete):
            // 删掉改名后的新路径 = 源文件最终不存在
            merged.kind = .delete
            merged.path = existing.originalPath ?? existing.path
            merged.originalPath = nil
            merged.content = nil
        case (.delete, .create), (.delete, .modify), (.delete, .copy):
            // 删了又在同路径写回内容 = 修改原文件
            merged.kind = .modify
            merged.originalPath = nil
        default:
            break
        }
        return merged
    }

    /// 同一文件重复编辑只保留最新一条；新建后又删除直接抵消。
    func upsert(_ change: DraftChange) {
        if let idx = changes.firstIndex(where: {
            $0.repoFullName == change.repoFullName && $0.branch == change.branch && $0.path == change.path
        }) {
            if let merged = Self.merged(existing: changes[idx], incoming: change) {
                changes[idx] = merged
            } else {
                changes.remove(at: idx)
            }
        } else {
            changes.append(change)
        }
        save()
    }

    func remove(_ change: DraftChange) {
        changes.removeAll { $0.id == change.id }
        save()
    }

    func clear(repo: String, branch: String) {
        changes.removeAll { $0.repoFullName == repo && $0.branch == branch }
        save()
    }

    /// 导入草稿包后整体替换（合并/跳过/替换策略算好的结果一次落盘）。
    func replaceAll(_ newChanges: [DraftChange]) {
        changes = newChanges
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([DraftChange].self, from: data) else { return }
        changes = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(changes) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
