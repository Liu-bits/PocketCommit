import Foundation

/// 仓库体积分析页段落导航目录：段落顺序必须与 RepoSizeView 的 List
/// 顺序一致，id 是滚动锚点。标题复用各段已有的本地化 key，
/// 导航条和段落标题永远同名，不另立一套叫法。
enum RepoSizeNavLogic {
    struct Item: Equatable, Identifiable {
        /// 滚动锚点 id，全页唯一
        let id: String
        /// 段落标题的本地化 key（与段落 header 同一个）
        let titleKey: String
        /// 所属分组的本地化 key，导航条上分组展示
        let groupKey: String
    }

    static let topID = "repo-size-top"

    /// 与 RepoSizeView body 里段落的出现顺序一一对应。
    static let items: [Item] = [
        Item(id: "repo-size-summary", titleKey: "汇总", groupKey: "概览"),
        Item(id: "repo-size-history", titleKey: "大小历史快照", groupKey: "概览"),
        Item(id: "repo-size-export", titleKey: "导出体检报告", groupKey: "概览"),
        Item(id: "repo-size-slimming", titleKey: "瘦身建议", groupKey: "概览"),
        Item(id: "repo-size-largest", titleKey: "最大的文件", groupKey: "文件"),
        Item(id: "repo-size-large", titleKey: "大文件清单", groupKey: "文件"),
        Item(id: "repo-size-duplicates", titleKey: "重复文件", groupKey: "文件"),
        Item(id: "repo-size-dependency", titleKey: "依赖文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-ci", titleKey: "CI 配置文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-license", titleKey: "许可证文件", groupKey: "文件清单"),
        Item(id: "repo-size-config", titleKey: "配置文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-doc", titleKey: "文档文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-test", titleKey: "测试文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-image", titleKey: "图片资源清单", groupKey: "文件清单"),
        Item(id: "repo-size-media", titleKey: "二进制/媒体文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-font", titleKey: "字体文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-data", titleKey: "数据文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-locale", titleKey: "本地化文件清单", groupKey: "文件清单"),
        Item(id: "repo-size-path", titleKey: "路径与命名体检", groupKey: "分布与体检"),
        Item(id: "repo-size-file-type", titleKey: "文件类型分布", groupKey: "分布与体检"),
        Item(id: "repo-size-directory", titleKey: "目录体积分布", groupKey: "分布与体检"),
        Item(id: "repo-size-top-directory", titleKey: "按顶层目录", groupKey: "分布与体检"),
        Item(id: "repo-size-extension", titleKey: "扩展名体积分布", groupKey: "分布与体检"),
        Item(id: "repo-size-generated", titleKey: "生成文件与系统垃圾", groupKey: "分布与体检"),
        Item(id: "repo-size-histogram", titleKey: "文件大小分布", groupKey: "分布与体检"),
        Item(id: "repo-size-tiny", titleKey: "空文件与极小文件", groupKey: "分布与体检"),
        Item(id: "repo-size-mode", titleKey: "可执行文件与符号链接", groupKey: "分布与体检"),
        Item(id: "repo-size-same-name", titleKey: "同名文件分布", groupKey: "分布与体检"),
        Item(id: "repo-size-submodule", titleKey: "子模块清单", groupKey: "分布与体检"),
    ]

    /// 分组按首次出现顺序去重，导航条分组展示用。
    static var groups: [String] {
        var seen: [String] = []
        for item in items where !seen.contains(item.groupKey) {
            seen.append(item.groupKey)
        }
        return seen
    }

    static func items(inGroup groupKey: String) -> [Item] {
        items.filter { $0.groupKey == groupKey }
    }

    static func item(id: String) -> Item? {
        items.first { $0.id == id }
    }

    /// 按已本地化的标题过滤（调用方传入当前语言标题）：
    /// 空查询返回全部；大小写不敏感子串匹配，顺序不变。
    static func filtered(query: String,
                         localizedTitle: (Item) -> String) -> [Item] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            localizedTitle($0).localizedCaseInsensitiveContains(trimmed)
        }
    }
}
