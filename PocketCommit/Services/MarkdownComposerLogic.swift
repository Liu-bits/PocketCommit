import Foundation

// MARK: - 引用自动补全（#编号 / @用户）
//
// SwiftUI TextEditor/TextField 拿不到光标位置，补全按「文末正在输入的词」
// 判定：用户绝大多数时间在文末打字，触发词在文末才弹候选；把光标移回
// 中间改旧引用不会弹（界面已说明）。纯逻辑可单测，不编造候选。

enum MentionTriggerKind: Equatable {
    case issue   // #123
    case user    // @login
}

struct MentionTrigger: Equatable {
    let kind: MentionTriggerKind
    /// 触发符之后的已输入部分（不含 # / @）。
    let query: String
    /// 触发词在原文中的起始偏移（字符数），替换时从这里截断。
    let startOffset: Int
}

enum MentionLogic {
    /// 检测文末触发词。规则：
    /// - # 后只能跟数字（可为空，刚打 # 也弹最近 Issue/PR）；
    /// - @ 后只能跟字母/数字/连字符（GitHub 用户名规则，可为空）；
    /// - 触发符前必须是文首或空白/标点，邮箱 a@b、标题 ## 、颜色 #fff
    ///   这类不触发（# 后跟字母直接不认，天然排除颜色与标题）。
    static func detectTrigger(in text: String) -> MentionTrigger? {
        guard let last = text.last, !last.isWhitespace else { return nil }
        let chars = Array(text)
        var i = chars.count - 1
        // 从文末往回扫触发词主体
        while i >= 0, isTriggerBodyChar(chars[i]) { i -= 1 }
        guard i >= 0, chars[i] == "#" || chars[i] == "@" else { return nil }
        let kind: MentionTriggerKind = chars[i] == "#" ? .issue : .user
        let query = String(chars[(i + 1)...])
        // # 后必须是纯 ASCII 数字；@ 后是 ASCII 用户名且不能以连字符开头。
        // isNumber/isLetter 会放行中文、阿拉伯数字等，@张三、#١٢ 这类
        // 不是 GitHub 引用，不弹候选免得打扰正常打字。
        if kind == .issue,
           !query.allSatisfy({ $0.isASCII && $0.isNumber }) { return nil }
        if kind == .user {
            if query.hasPrefix("-") { return nil }
            if !query.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-")
            }) { return nil }
        }
        // 触发符前：文首，或空白/常见标点；字母数字紧贴（如邮箱、a#b）不触发
        if i > 0 {
            let before = chars[i - 1]
            let allowed: Set<Character> = [" ", "\n", "\t", "(", "（", "[", "【",
                                           "\"", "'", "“", "‘", ":", "：",
                                           ",", "，", "、", ";", "；", ">", "-"]
            guard allowed.contains(before) else { return nil }
        }
        return MentionTrigger(kind: kind, query: query, startOffset: i)
    }

    private static func isTriggerBodyChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "-"
    }

    /// 选中候选后替换文末触发词，补一个空格方便继续打字。
    static func applying(_ insertion: String, trigger: MentionTrigger,
                         to text: String) -> String {
        let chars = Array(text)
        guard trigger.startOffset <= chars.count else { return text }
        return String(chars[..<trigger.startOffset]) + insertion + " "
    }

    /// Issue/PR 候选过滤：空查询按最近更新排（调用方已排好序）取前 N；
    /// 有查询时编号前缀优先，其次标题包含。已关闭的排在打开的后面，
    /// 但不藏起来（引用已关闭 Issue 是正常需求）。
    static func filterIssues(_ issues: [Issue], query: String,
                             limit: Int = 8) -> [Issue] {
        let sorted = issues.sorted {
            if $0.isOpen != $1.isOpen { return $0.isOpen }
            return $0.updatedAt > $1.updatedAt
        }
        guard !query.isEmpty else { return Array(sorted.prefix(limit)) }
        let byNumber = sorted.filter { String($0.number).hasPrefix(query) }
        let byTitle = sorted.filter {
            !String($0.number).hasPrefix(query)
                && $0.title.localizedCaseInsensitiveContains(query)
        }
        return Array((byNumber + byTitle).prefix(limit))
    }

    /// 用户候选过滤：登录名前缀优先，其次包含；大小写不敏感，去重。
    static func filterUsers(_ logins: [String], query: String,
                            limit: Int = 8) -> [String] {
        var seen = Set<String>()
        let unique = logins.filter { seen.insert($0.lowercased()).inserted }
        guard !query.isEmpty else { return Array(unique.prefix(limit)) }
        let q = query.lowercased()
        let prefix = unique.filter { $0.lowercased().hasPrefix(q) }
        let contains = unique.filter {
            !$0.lowercased().hasPrefix(q) && $0.lowercased().contains(q)
        }
        return Array((prefix + contains).prefix(limit))
    }
}

// MARK: - Markdown 工具栏

enum MarkdownAction: String, CaseIterable, Identifiable {
    case bold, italic, strikethrough, inlineCode, link, image
    case heading, quote, bulletList, numberedList, taskList
    case codeBlock, table, details, horizontalRule

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .bold: return "加粗"
        case .italic: return "斜体"
        case .strikethrough: return "删除线"
        case .inlineCode: return "行内代码"
        case .link: return "链接"
        case .image: return "图片"
        case .heading: return "标题"
        case .quote: return "引用"
        case .bulletList: return "无序列表"
        case .numberedList: return "有序列表"
        case .taskList: return "任务列表"
        case .codeBlock: return "代码块"
        case .table: return "表格"
        case .details: return "折叠详情"
        case .horizontalRule: return "分隔线"
        }
    }

    var systemImage: String {
        switch self {
        case .bold: return "bold"
        case .italic: return "italic"
        case .strikethrough: return "strikethrough"
        case .inlineCode: return "chevron.left.forwardslash.chevron.right"
        case .link: return "link"
        case .image: return "photo"
        case .heading: return "textformat.size"
        case .quote: return "text.quote"
        case .bulletList: return "list.bullet"
        case .numberedList: return "list.number"
        case .taskList: return "checklist"
        case .codeBlock: return "curlybraces"
        case .table: return "tablecells"
        case .details: return "chevron.down.square"
        case .horizontalRule: return "minus"
        }
    }
}

enum MarkdownToolbarLogic {
    /// 把动作作用到全文。拿不到选区，所以：
    /// - 行内格式（加粗等）：包住文末最后一个词；文末是空白/为空时插入
    ///   带占位词的模板，用户改占位词即可；
    /// - 行首格式（标题/引用/列表）：切换最后一行的前缀，再点一次取消；
    /// - 块格式（代码块/表格等）：在文末新起一段插入模板。
    /// placeholder 是本地化占位词，由调用方传入，逻辑本身不写死语言。
    static func apply(_ action: MarkdownAction, to text: String,
                      placeholder: String) -> String {
        switch action {
        case .bold: return wrapLastWord(text, with: "**", placeholder: placeholder)
        case .italic: return wrapLastWord(text, with: "*", placeholder: placeholder)
        case .strikethrough: return wrapLastWord(text, with: "~~", placeholder: placeholder)
        case .inlineCode: return wrapLastWord(text, with: "`", placeholder: placeholder)
        case .link:
            return appendInline(text, "[\(placeholder)](https://)")
        case .image:
            return appendInline(text, "![\(placeholder)](https://)")
        case .heading: return toggleLinePrefix(text, prefix: "## ")
        case .quote: return toggleLinePrefix(text, prefix: "> ")
        case .bulletList: return toggleLinePrefix(text, prefix: "- ")
        case .numberedList: return toggleLinePrefix(text, prefix: "1. ")
        case .taskList: return toggleLinePrefix(text, prefix: "- [ ] ")
        case .codeBlock:
            return appendBlock(text, "```\n\(placeholder)\n```")
        case .table:
            return appendBlock(text, "| \(placeholder) | \(placeholder) |\n| --- | --- |\n|  |  |")
        case .details:
            return appendBlock(text, "<details>\n<summary>\(placeholder)</summary>\n\n\(placeholder)\n</details>")
        case .horizontalRule:
            return appendBlock(text, "---")
        }
    }

    /// 包住文末最后一个词（不含尾随空白，空白保留在标记外）。
    /// 最后一个词已被同一标记包住时再点 = 取消包裹。
    static func wrapLastWord(_ text: String, with marker: String,
                             placeholder: String) -> String {
        let trailingCount = text.reversed().prefix(while: { $0.isWhitespace }).count
        let trailing = String(text.suffix(trailingCount))
        let core = String(text.dropLast(trailingCount))
        guard !core.isEmpty else {
            return text + marker + placeholder + marker
        }
        // 找最后一个词的起点（空白之后）
        var start = core.endIndex
        while start > core.startIndex {
            let prev = core.index(before: start)
            if core[prev].isWhitespace { break }
            start = prev
        }
        let word = String(core[start...])
        // 星号标记按首尾星号串判定：** 是加粗、* 是斜体、*** 两者都有。
        // 已有该层 → 去掉一层，没有 → 加上一层，不会越点标记越多，
        // 也不会把 **重点** 点斜体误当成取消斜体。
        if marker == "*" || marker == "**" {
            let lead = word.prefix(while: { $0 == "*" }).count
            let trail = word.reversed().prefix(while: { $0 == "*" }).count
            let inner = String(word.dropFirst(lead).dropLast(trail))
            if !inner.isEmpty {
                var newLead = lead, newTrail = trail
                if marker == "**" {
                    if lead >= 2 && trail >= 2 { newLead -= 2; newTrail -= 2 }
                    else { newLead += 2; newTrail += 2 }
                } else {
                    if lead % 2 == 1 && trail % 2 == 1 {
                        newLead -= 1; newTrail -= 1
                    } else { newLead += 1; newTrail += 1 }
                }
                return String(core[..<start])
                    + String(repeating: "*", count: newLead) + inner
                    + String(repeating: "*", count: newTrail) + trailing
            }
        }
        // 其它标记（~~ / `）：已被包住 → 取消一层
        if word.count > marker.count * 2,
           word.hasPrefix(marker), word.hasSuffix(marker) {
            let inner = String(word.dropFirst(marker.count)
                .dropLast(marker.count))
            return String(core[..<start]) + inner + trailing
        }
        return String(core[..<start]) + marker + word + marker + trailing
    }

    /// 切换最后一行的行首前缀；已有同前缀则去掉，换列表类型时替换旧前缀。
    static func toggleLinePrefix(_ text: String, prefix: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard var last = lines.last else { return prefix }
        let known = ["- [ ] ", "- [x] ", "#### ", "### ", "## ", "# ",
                     "> ", "- ", "1. "]
        if last.hasPrefix(prefix) {
            last = String(last.dropFirst(prefix.count))
        } else if let numbered = numberedPrefixLength(last) {
            // 已有任意序号（2. / 10. …）：再点有序列表是取消编号，
            // 点其它行首格式是换掉编号，不能叠成「1. 2. 事项」
            last = String(last.dropFirst(numbered))
            if prefix != "1. " { last = prefix + last }
        } else {
            for old in known where last.hasPrefix(old) {
                last = String(last.dropFirst(old.count))
                break
            }
            last = prefix + last
        }
        return (lines.dropLast() + [last]).joined(separator: "\n")
    }

    /// 行首「数字. 」有序列表前缀的长度，不是则 nil。
    static func numberedPrefixLength(_ line: String) -> Int? {
        var count = 0
        for c in line {
            if c.isASCII && c.isNumber { count += 1 } else { break }
        }
        guard count > 0 else { return nil }
        let rest = line.dropFirst(count)
        return rest.hasPrefix(". ") ? count + 2 : nil
    }

    private static func appendInline(_ text: String, _ snippet: String) -> String {
        if text.isEmpty || text.hasSuffix(" ") || text.hasSuffix("\n") {
            return text + snippet
        }
        return text + " " + snippet
    }

    private static func appendBlock(_ text: String, _ block: String) -> String {
        if text.isEmpty { return block + "\n" }
        if text.hasSuffix("\n\n") { return text + block + "\n" }
        if text.hasSuffix("\n") { return text + "\n" + block + "\n" }
        return text + "\n\n" + block + "\n"
    }
}
