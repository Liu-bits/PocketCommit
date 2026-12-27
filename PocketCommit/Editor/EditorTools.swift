import Foundation

// MARK: - 查找替换

/// 查找选项：正则 / 区分大小写 / 全词匹配，可任意组合。
struct FindOptions: Equatable {
    var useRegex = false
    var caseSensitive = false
    var wholeWord = false

    /// 给编辑器判断「高亮要不要重刷」的组合键
    var cacheKey: String {
        "\(useRegex ? 1 : 0)\(caseSensitive ? 1 : 0)\(wholeWord ? 1 : 0)"
    }
}

enum FindReplaceError: Error, Equatable {
    case emptyPattern
    case invalidRegex(String)
}

/// 查找替换纯逻辑：普通模式按字面量（替换串里的 $ 不特殊），
/// 正则模式替换串支持 $1 捕获组引用；全词用 \b 包裹。
enum FindReplaceEngine {

    static func regex(pattern: String, options: FindOptions) throws -> NSRegularExpression {
        guard !pattern.isEmpty else { throw FindReplaceError.emptyPattern }
        var body = options.useRegex ? pattern : NSRegularExpression.escapedPattern(for: pattern)
        if options.wholeWord {
            body = "\\b(?:\(body))\\b"
        }
        var flags: NSRegularExpression.Options = []
        if !options.caseSensitive { flags.insert(.caseInsensitive) }
        do {
            return try NSRegularExpression(pattern: body, options: flags)
        } catch {
            throw FindReplaceError.invalidRegex(error.localizedDescription)
        }
    }

    /// 全部匹配范围（UTF-16 偏移，和 UITextView 的 selectedRange 一致）。
    /// 空查找词返回空数组不抛错；正则写错抛 invalidRegex。
    static func matches(in text: String, pattern: String,
                        options: FindOptions) throws -> [NSRange] {
        guard !pattern.isEmpty else { return [] }
        let regex = try regex(pattern: pattern, options: options)
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map(\.range)
    }

    static func matchCount(in text: String, pattern: String,
                           options: FindOptions) throws -> Int {
        try matches(in: text, pattern: pattern, options: options).count
    }

    /// 全部替换，返回新文本和实际替换处数（0 表示没匹配，原样返回）。
    static func replaceAll(in text: String, pattern: String, replacement: String,
                           options: FindOptions) throws -> (text: String, count: Int) {
        guard !pattern.isEmpty else { return (text, 0) }
        let regex = try regex(pattern: pattern, options: options)
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        let count = regex.numberOfMatches(in: text, range: full)
        guard count > 0 else { return (text, 0) }
        // 普通模式替换串按字面量，$ 不能被当成捕获组引用吃掉
        let template = options.useRegex
            ? replacement
            : NSRegularExpression.escapedTemplate(for: replacement)
        let result = regex.stringByReplacingMatches(
            in: text, range: full, withTemplate: template)
        return (result, count)
    }

    /// 只替换指定的一处匹配（当前处），正则模式同样展开 $1。
    /// range 必须来自同一文本的 matches 结果；越界时原样返回。
    static func replaceOne(in text: String, range: NSRange, pattern: String,
                           replacement: String,
                           options: FindOptions) throws -> String {
        let ns = text as NSString
        guard range.location >= 0, NSMaxRange(range) <= ns.length else { return text }
        let regex = try regex(pattern: pattern, options: options)
        let template = options.useRegex
            ? replacement
            : NSRegularExpression.escapedTemplate(for: replacement)
        // 在该范围内重新匹配拿到捕获组，$1 才能正确展开；
        // 对不上（文本已变）就按字面量替换，不猜
        let expanded: String
        if let match = regex.firstMatch(in: text, range: range), match.range == range {
            expanded = regex.replacementString(
                for: match, in: text, offset: 0, template: template)
        } else {
            expanded = replacement
        }
        return ns.replacingCharacters(in: range, with: expanded)
    }

    /// 从当前光标位置找下一个匹配下标（环绕）；没有匹配返回 nil。
    /// after 为 UTF-16 偏移：找第一个起始位置 > after 的，找不到绕回第一个。
    static func nextMatchIndex(in matches: [NSRange], after offset: Int) -> Int? {
        guard !matches.isEmpty else { return nil }
        if let index = matches.firstIndex(where: { $0.location > offset }) {
            return index
        }
        return 0
    }

    /// 上一个匹配下标（环绕）：找最后一个起始位置 < before 的，找不到绕到末尾。
    static func previousMatchIndex(in matches: [NSRange], before offset: Int) -> Int? {
        guard !matches.isEmpty else { return nil }
        if let index = matches.lastIndex(where: { $0.location < offset }) {
            return index
        }
        return matches.count - 1
    }
}

// MARK: - 代码折叠

/// 一个可折叠区域。行号 1 起。
/// - brace：startLine 是开括号行，endLine 是闭括号行，隐藏中间行（闭括号行保留可见）
/// - indent：startLine 是父行（如 `def f():`），endLine 是最后一个子行，隐藏 startLine 之后到 endLine 的全部行
struct FoldRegion: Equatable, Hashable {
    enum Kind: Equatable, Hashable { case brace, indent }
    let startLine: Int
    let endLine: Int
    let kind: Kind

    /// 折叠后被隐藏的行范围（可能为空表示不值得折）
    var hiddenLines: ClosedRange<Int>? {
        switch kind {
        case .brace:
            guard endLine - startLine >= 2 else { return nil }
            return (startLine + 1)...(endLine - 1)
        case .indent:
            guard endLine > startLine else { return nil }
            return (startLine + 1)...endLine
        }
    }

    var hiddenCount: Int { hiddenLines?.count ?? 0 }
}

/// 折叠区域计算：大括号配对（跳过字符串/行注释里的大括号）+
/// 缩进块（Python/YAML 等无大括号语言）。纯逻辑，可单测。
enum CodeFolding {

    static func regions(in text: String) -> [FoldRegion] {
        let lines = text.components(separatedBy: "\n")
        var result: [FoldRegion] = []
        result.append(contentsOf: braceRegions(lines: lines))
        result.append(contentsOf: indentRegions(lines: lines))
        // 同一起始行两种区域都命中时保留隐藏更多的；其余按起始行排序去重
        var byStart: [Int: FoldRegion] = [:]
        for region in result where region.hiddenLines != nil {
            if let existing = byStart[region.startLine] {
                if region.hiddenCount > existing.hiddenCount {
                    byStart[region.startLine] = region
                }
            } else {
                byStart[region.startLine] = region
            }
        }
        return byStart.values.sorted { $0.startLine < $1.startLine }
    }

    /// 大括号配对：一行内多个 { 只记最外层起始（同行开闭不算区域）。
    static func braceRegions(lines: [String]) -> [FoldRegion] {
        var stack: [Int] = []          // 未闭合 { 的行号
        var regions: [FoldRegion] = []
        for (index, rawLine) in lines.enumerated() {
            let line = stripStringsAndComments(rawLine)
            for char in line {
                if char == "{" {
                    stack.append(index + 1)
                } else if char == "}" {
                    if let start = stack.popLast(), start != index + 1 {
                        regions.append(FoldRegion(startLine: start,
                                                  endLine: index + 1, kind: .brace))
                    }
                }
            }
        }
        return regions
    }

    /// 缩进块：非空行之后跟着缩进更深的非空行，且该行本身不是纯闭括号行，
    /// 则它到最后一个更深缩进行构成区域（空行不打断、并入区域）。
    static func indentRegions(lines: [String]) -> [FoldRegion] {
        func indentWidth(_ line: String) -> Int {
            var width = 0
            for char in line {
                if char == " " { width += 1 }
                else if char == "\t" { width += 4 }
                else { break }
            }
            return width
        }
        func isBlank(_ line: String) -> Bool {
            line.trimmingCharacters(in: .whitespaces).isEmpty
        }

        var regions: [FoldRegion] = []
        for index in lines.indices {
            let line = lines[index]
            guard !isBlank(line) else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // 纯闭括号/闭合行当父行没有意义
            guard !["}", ")", "]", "},", "),", "];"].contains(trimmed) else { continue }
            let base = indentWidth(line)
            var lastChild: Int?
            var cursor = index + 1
            while cursor < lines.count {
                let child = lines[cursor]
                if isBlank(child) { cursor += 1; continue }
                if indentWidth(child) > base {
                    lastChild = cursor + 1
                    cursor += 1
                } else {
                    break
                }
            }
            if let lastChild, lastChild > index + 1 {
                regions.append(FoldRegion(startLine: index + 1,
                                          endLine: lastChild, kind: .indent))
            }
        }
        return regions
    }

    /// 去掉行内字符串字面量和 // 、# 行注释，避免里面的大括号误配对。
    /// 近似处理：不跨行、不处理原始字符串/模板字符串的嵌套。
    static func stripStringsAndComments(_ line: String) -> String {
        var result = ""
        var iterator = line.makeIterator()
        var quote: Character?
        var previous: Character?
        while let char = iterator.next() {
            if let activeQuote = quote {
                if char == activeQuote, previous != "\\" {
                    quote = nil
                }
                previous = char
                continue
            }
            if char == "\"" || char == "'" || char == "`" {
                quote = char
                previous = char
                continue
            }
            if char == "/", previous == "/" {
                // // 注释：把刚加进去的第一个 / 也去掉，后面全丢
                result.removeLast()
                break
            }
            if char == "#" {
                break
            }
            result.append(char)
            previous = char
        }
        return result
    }

    /// 按折叠集合生成显示文本：被隐藏行去掉，起始行末尾加「 ⋯ N 行」提示。
    /// lineMap[显示行下标 0 起] = 原始行号（1 起），行号槽靠它画真行号。
    /// 嵌套折叠：外层已隐藏的行，内层折叠状态不影响显示。
    static func collapsedText(_ text: String, regions: [FoldRegion],
                              foldedStarts: Set<Int>,
                              hiddenHint: (Int) -> String)
        -> (text: String, lineMap: [Int]) {
        let lines = text.components(separatedBy: "\n")
        var hidden = Set<Int>()
        var hintByStart: [Int: Int] = [:]
        for region in regions where foldedStarts.contains(region.startLine) {
            guard let range = region.hiddenLines else { continue }
            // 起始行本身已被外层隐藏时不重复计
            if hidden.contains(region.startLine) { continue }
            hidden.formUnion(range)
            hintByStart[region.startLine] = range.count
        }
        var displayLines: [String] = []
        var lineMap: [Int] = []
        for (index, line) in lines.enumerated() {
            let lineNumber = index + 1
            if hidden.contains(lineNumber) { continue }
            if let count = hintByStart[lineNumber] {
                displayLines.append(line + "  " + hiddenHint(count))
            } else {
                displayLines.append(line)
            }
            lineMap.append(lineNumber)
        }
        return (displayLines.joined(separator: "\n"), lineMap)
    }

    /// 某行是否被某个已折叠区域隐藏（大纲/查找跳转前要先展开它）
    static func isLineHidden(_ line: Int, regions: [FoldRegion],
                             foldedStarts: Set<Int>) -> Bool {
        regions.contains {
            foldedStarts.contains($0.startLine)
                && ($0.hiddenLines?.contains(line) ?? false)
        }
    }

    /// 展开所有遮住目标行的折叠，返回新的折叠集合
    static func unfolding(line: Int, regions: [FoldRegion],
                          foldedStarts: Set<Int>) -> Set<Int> {
        var result = foldedStarts
        for region in regions where foldedStarts.contains(region.startLine) {
            if region.hiddenLines?.contains(line) ?? false {
                result.remove(region.startLine)
            }
        }
        return result
    }
}

// MARK: - 快捷符号栏

/// 触摸输入常用符号：配对符号插入一对并把光标放中间，
/// 有选区时用配对符号包住选区；单符号直接插入。
enum SymbolBar {

    struct Item: Equatable, Identifiable {
        let symbol: String
        /// 配对的闭合符号；nil 表示单符号
        let closing: String?
        var id: String { symbol }
    }

    static let items: [Item] = [
        Item(symbol: "\t", closing: nil),          // 显示为 ⇥，插入 4 空格
        Item(symbol: "{", closing: "}"),
        Item(symbol: "}", closing: nil),
        Item(symbol: "(", closing: ")"),
        Item(symbol: ")", closing: nil),
        Item(symbol: "[", closing: "]"),
        Item(symbol: "]", closing: nil),
        Item(symbol: "<", closing: ">"),
        Item(symbol: ">", closing: nil),
        Item(symbol: "\"", closing: "\""),
        Item(symbol: "'", closing: "'"),
        Item(symbol: "`", closing: "`"),
        Item(symbol: "=", closing: nil),
        Item(symbol: ";", closing: nil),
        Item(symbol: ":", closing: nil),
        Item(symbol: ".", closing: nil),
        Item(symbol: ",", closing: nil),
        Item(symbol: "_", closing: nil),
        Item(symbol: "-", closing: nil),
        Item(symbol: "+", closing: nil),
        Item(symbol: "*", closing: nil),
        Item(symbol: "/", closing: nil),
        Item(symbol: "\\", closing: nil),
        Item(symbol: "|", closing: nil),
        Item(symbol: "&", closing: nil),
        Item(symbol: "!", closing: nil),
        Item(symbol: "?", closing: nil),
        Item(symbol: "$", closing: nil),
        Item(symbol: "#", closing: nil),
        Item(symbol: "@", closing: nil),
        Item(symbol: "~", closing: nil),
        Item(symbol: "^", closing: nil),
        Item(symbol: "%", closing: nil)
    ]

    /// 按钮上显示的文字（Tab 显示 ⇥）
    static func displayText(for item: Item) -> String {
        item.symbol == "\t" ? "⇥" : item.symbol
    }

    /// 要插入的字符串和光标相对插入起点的偏移（UTF-16）。
    /// 编辑器符号栏用它走 insertText（保住撤销栈），insert() 用它算整文本。
    static func insertion(_ item: Item, selectedText: String)
        -> (inserted: String, cursorOffset: Int) {
        if item.symbol == "\t" {
            return ("    ", 4)
        }
        if let closing = item.closing {
            if !selectedText.isEmpty {
                let wrapped = item.symbol + selectedText + closing
                return (wrapped, wrapped.utf16.count)
            }
            return (item.symbol + closing, item.symbol.utf16.count)
        }
        return (item.symbol, item.symbol.utf16.count)
    }

    /// 把符号插入文本：返回新文本和插入后的光标位置（UTF-16 偏移）。
    /// - 配对符号 + 有选区：包住选区，光标落到闭合符号之后
    /// - 配对符号 + 无选区：插入一对，光标在中间
    /// - 单符号：替换选区插入，光标在符号之后
    /// - Tab：插入 4 空格（和编辑器 Tab 键行为一致）
    static func insert(_ item: Item, into text: String,
                       selection: NSRange) -> (text: String, cursor: Int) {
        let ns = text as NSString
        let location = min(max(selection.location, 0), ns.length)
        let length = min(max(selection.length, 0), ns.length - location)
        let range = NSRange(location: location, length: length)
        let selected = ns.substring(with: range)
        let (inserted, offset) = insertion(item, selectedText: selected)
        return (ns.replacingCharacters(in: range, with: inserted),
                location + offset)
    }
}
