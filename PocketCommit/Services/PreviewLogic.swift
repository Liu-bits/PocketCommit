import Foundation

// MARK: - Markdown 文档解析（纯逻辑，可单测）
//
// 轻量块级解析：标题/段落/引用/分隔线/无序·有序·任务列表/围栏代码块/
// 表格/独立图片行。行内格式（粗斜体、链接、行内代码）交给视图层
// AttributedString(markdown:) 处理，这里只切块。
// 已知取舍：不支持 Setext 标题、嵌套列表只按缩进层级展示、
// 表格单元格内的竖线需写成 \|（与 GitHub 一致）。

enum MarkdownTableAlignment: Equatable {
    case leading, center, trailing
}

enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case quote(String)
    case rule
    /// indent = 缩进层级（每 2 空格一级，上限 4）
    case listItem(text: String, indent: Int)
    case orderedItem(number: Int, text: String, indent: Int)
    case taskItem(done: Bool, text: String, indent: Int)
    case code(language: String, code: String)
    case table(header: [String], alignments: [MarkdownTableAlignment], rows: [[String]])
    /// 独立成行的图片（含链接包裹的徽章、HTML img 标签）
    case image(alt: String, source: String)
}

enum MarkdownDocument {
    static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 围栏代码块 ```lang / ~~~lang
            if let fence = fenceMarker(trimmed) {
                var buffer: [String] = []
                index += 1
                while index < lines.count {
                    let inner = lines[index].trimmingCharacters(in: .whitespaces)
                    if inner.hasPrefix(fence.marker) { break }
                    buffer.append(lines[index])
                    index += 1
                }
                blocks.append(.code(language: fence.language,
                                    code: buffer.joined(separator: "\n")))
                index += 1 // 跳过收尾围栏（文件在围栏内结束时越界也安全）
                continue
            }

            if trimmed.isEmpty { index += 1; continue }
            if isRule(trimmed) { blocks.append(.rule); index += 1; continue }

            // 表格：当前行含竖线且下一行是分隔行（|---|:--:|---:|）
            if trimmed.contains("|"), index + 1 < lines.count,
               let alignments = tableAlignments(lines[index + 1]) {
                let header = splitTableRow(trimmed)
                if header.count == alignments.count {
                    var rows: [[String]] = []
                    index += 2
                    while index < lines.count {
                        let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
                        guard rowLine.contains("|"), !rowLine.isEmpty else { break }
                        var cells = splitTableRow(rowLine)
                        // 列数对不齐时补空/截断，与 GitHub 渲染一致
                        if cells.count < header.count {
                            cells += Array(repeating: "", count: header.count - cells.count)
                        } else if cells.count > header.count {
                            cells = Array(cells.prefix(header.count))
                        }
                        rows.append(cells)
                        index += 1
                    }
                    blocks.append(.table(header: header, alignments: alignments, rows: rows))
                    continue
                }
            }

            if let heading = parseHeading(trimmed) {
                blocks.append(heading); index += 1; continue
            }
            if let image = parseStandaloneImage(trimmed) {
                blocks.append(image); index += 1; continue
            }
            if let task = parseTaskItem(line) {
                blocks.append(task); index += 1; continue
            }
            if let ordered = parseOrderedItem(line) {
                blocks.append(ordered); index += 1; continue
            }
            if let item = parseListItem(line) {
                blocks.append(item); index += 1; continue
            }
            if trimmed.hasPrefix(">") {
                let quote = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                blocks.append(.quote(quote)); index += 1; continue
            }
            blocks.append(.paragraph(trimmed))
            index += 1
        }
        return blocks
    }

    // MARK: 各块解析

    private static func fenceMarker(_ trimmed: String) -> (marker: String, language: String)? {
        for marker in ["```", "~~~"] where trimmed.hasPrefix(marker) {
            let rest = trimmed.dropFirst(marker.count)
                .trimmingCharacters(in: .whitespaces)
            // 语言名只取第一个词，去掉 {..} 之类附加标记
            let language = rest.split(separator: " ").first.map(String.init) ?? ""
            return (marker, language)
        }
        return nil
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let first = compact.first,
              ["-", "*", "_"].contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ trimmed: String) -> MarkdownBlock? {
        var level = 0
        for char in trimmed {
            if char == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.hasPrefix(" ") || rest.hasPrefix("\t") else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // 去掉 ATX 收尾的 ### ：整段尾随井号一起剥（逐个剥时
        // "标题 ##" 剥掉一个后前一字符仍是 #，会误判停下）。
        // 井号段前面须有空格或整段就是井号，避免误伤 C# 之类。
        var stripped = text
        while stripped.hasSuffix("#") { stripped = String(stripped.dropLast()) }
        if stripped.isEmpty || stripped.hasSuffix(" ") || stripped.hasSuffix("\t") {
            text = stripped.trimmingCharacters(in: .whitespaces)
        }
        return .heading(level: level, text: text)
    }

    private static func indentLevel(of line: String) -> Int {
        var spaces = 0
        for char in line {
            if char == " " { spaces += 1 }
            else if char == "\t" { spaces += 2 }
            else { break }
        }
        return min(spaces / 2, 4)
    }

    private static func parseTaskItem(_ line: String) -> MarkdownBlock? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for marker in ["- [ ] ", "* [ ] ", "+ [ ] "] where trimmed.hasPrefix(marker) {
            return .taskItem(done: false,
                             text: String(trimmed.dropFirst(marker.count)),
                             indent: indentLevel(of: line))
        }
        for marker in ["- [x] ", "- [X] ", "* [x] ", "* [X] ", "+ [x] ", "+ [X] "]
        where trimmed.hasPrefix(marker) {
            return .taskItem(done: true,
                             text: String(trimmed.dropFirst(marker.count)),
                             indent: indentLevel(of: line))
        }
        return nil
    }

    private static func parseOrderedItem(_ line: String) -> MarkdownBlock? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var digits = ""
        for char in trimmed {
            if char.isNumber { digits.append(char) } else { break }
        }
        guard !digits.isEmpty, digits.count <= 9, let number = Int(digits) else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return .orderedItem(number: number,
                            text: String(rest.dropFirst(2)),
                            indent: indentLevel(of: line))
    }

    private static func parseListItem(_ line: String) -> MarkdownBlock? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for marker in ["- ", "* ", "+ "] where trimmed.hasPrefix(marker) {
            return .listItem(text: String(trimmed.dropFirst(marker.count)),
                             indent: indentLevel(of: line))
        }
        return nil
    }

    /// 独立图片行：![alt](src)、[![alt](src)](href)、<img src=".." alt="..">
    static func parseStandaloneImage(_ trimmed: String) -> MarkdownBlock? {
        var candidate = trimmed
        // 链接包裹的徽章：[![alt](img)](link) → 取内层图片
        if candidate.hasPrefix("[!["), candidate.hasSuffix(")"),
           let close = candidate.range(of: ")](") {
            candidate = String(candidate[candidate.index(after: candidate.startIndex)..<close.lowerBound]) + ")"
        }
        if candidate.hasPrefix("!["), candidate.hasSuffix(")"),
           let altEnd = candidate.range(of: "](") {
            let alt = String(candidate[candidate.index(candidate.startIndex, offsetBy: 2)..<altEnd.lowerBound])
            var source = String(candidate[altEnd.upperBound..<candidate.index(before: candidate.endIndex)])
                .trimmingCharacters(in: .whitespaces)
            // ![alt](src "title") 去掉标题部分；<src> 形式去掉尖括号
            if source.hasPrefix("<"), let gt = source.firstIndex(of: ">") {
                source = String(source[source.index(after: source.startIndex)..<gt])
            } else if let space = source.firstIndex(of: " ") {
                source = String(source[..<space])
            }
            guard !source.isEmpty else { return nil }
            return .image(alt: alt, source: source)
        }
        if candidate.lowercased().hasPrefix("<img"),
           let source = htmlAttribute("src", in: candidate), !source.isEmpty {
            return .image(alt: htmlAttribute("alt", in: candidate) ?? "", source: source)
        }
        return nil
    }

    private static func htmlAttribute(_ name: String, in tag: String) -> String? {
        for quote in ["\"", "'"] {
            let pattern = "\(name)=\(quote)"
            if let range = tag.range(of: pattern, options: .caseInsensitive) {
                let rest = tag[range.upperBound...]
                if let end = rest.firstIndex(of: Character(quote)) {
                    return String(rest[..<end])
                }
            }
        }
        return nil
    }

    // MARK: 表格

    /// 分隔行 → 各列对齐；不是分隔行返回 nil
    static func tableAlignments(_ line: String) -> [MarkdownTableAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") else { return nil }
        let cells = splitTableRow(trimmed)
        guard !cells.isEmpty else { return nil }
        var alignments: [MarkdownTableAlignment] = []
        for cell in cells {
            let compact = cell.replacingOccurrences(of: " ", with: "")
            guard compact.count >= 1,
                  compact.allSatisfy({ $0 == "-" || $0 == ":" }),
                  compact.contains("-") else { return nil }
            let left = compact.hasPrefix(":")
            let right = compact.hasSuffix(":")
            alignments.append(left && right ? .center : (right ? .trailing : .leading))
        }
        return alignments
    }

    /// 按未转义的竖线切行，去掉首尾空段，\| 还原为 |
    static func splitTableRow(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var previous: Character?
        for char in line {
            if char == "|" && previous != "\\" {
                cells.append(current)
                current = ""
            } else {
                if char == "|" && previous == "\\" {
                    current.removeLast() // 去掉转义反斜杠
                }
                current.append(char)
            }
            previous = char
        }
        cells.append(current)
        var result = cells.map { $0.trimmingCharacters(in: .whitespaces) }
        if result.first == "" { result.removeFirst() }
        if result.last == "" { result.removeLast() }
        return result
    }
}

// MARK: - Markdown 图片相对路径解析（纯逻辑）
//
// README 里 ![截图](docs/shot.png) 这类相对路径要按文件所在目录解析成
// 仓库内路径；视图层优先用带登录态的 contents 接口拉取（私有仓库也能看），
// 拉不到再退回 raw.githubusercontent.com 直链（仅公开仓库）。

struct MarkdownImageResolver {
    let repoFullName: String
    let branch: String
    /// 含图片的 Markdown 文件在仓库内的路径，如 docs/README.md
    let filePath: String

    /// 相对路径 → 仓库内路径；绝对 URL / data: / 锚点返回 nil
    func repoPath(forSource source: String) -> String? {
        let src = source.trimmingCharacters(in: .whitespaces)
        guard !src.isEmpty, !isAbsolute(src) else { return nil }
        // 去掉 query/fragment 再解析路径部分
        var pathPart = src
        for separator in ["?", "#"] {
            if let cut = pathPart.firstIndex(of: Character(separator)) {
                pathPart = String(pathPart[..<cut])
            }
        }
        guard !pathPart.isEmpty else { return nil }
        let decoded = pathPart.removingPercentEncoding ?? pathPart

        var components: [String]
        if decoded.hasPrefix("/") {
            // 站内根相对 /owner/repo/blob/branch/path 或 /path：尽量剥掉仓库前缀
            var rest = String(decoded.dropFirst())
            for prefix in ["\(repoFullName)/blob/\(branch)/",
                           "\(repoFullName)/raw/\(branch)/",
                           "\(repoFullName)/"] where rest.hasPrefix(prefix) {
                rest = String(rest.dropFirst(prefix.count))
                break
            }
            return normalize(rest.split(separator: "/").map(String.init),
                             startingFrom: [])
        }
        let directory = (filePath as NSString).deletingLastPathComponent
        components = directory.isEmpty ? [] : directory.split(separator: "/").map(String.init)
        return normalize(decoded.split(separator: "/").map(String.init),
                         startingFrom: components)
    }

    private func normalize(_ parts: [String], startingFrom base: [String]) -> String? {
        var stack = base
        for part in parts {
            switch part {
            case "", ".":
                continue
            case "..":
                if !stack.isEmpty { stack.removeLast() } // 越过仓库根就钳在根
            default:
                stack.append(part)
            }
        }
        return stack.isEmpty ? nil : stack.joined(separator: "/")
    }

    func isAbsolute(_ source: String) -> Bool {
        let lower = source.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("data:") || source.hasPrefix("#")
    }

    /// 可直接加载的 URL：绝对地址原样（协议相对补 https），
    /// 相对路径拼 raw 直链；解析不出返回 nil
    func resolvedURL(forSource source: String) -> URL? {
        let src = source.trimmingCharacters(in: .whitespaces)
        if src.hasPrefix("//") { return URL(string: "https:" + src) }
        if isAbsolute(src) {
            return src.hasPrefix("#") ? nil : URL(string: src)
        }
        guard let path = repoPath(forSource: src) else { return nil }
        let encodedPath = path.split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        let encodedBranch = branch.split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "https://raw.githubusercontent.com/\(repoFullName)/\(encodedBranch)/\(encodedPath)")
    }
}

// MARK: - 图片缩放数学（纯逻辑）

enum ZoomMath {
    static let minScale: CGFloat = 1
    static let maxScale: CGFloat = 6
    static let doubleTapScale: CGFloat = 2.5

    static func clampScale(_ scale: CGFloat) -> CGFloat {
        min(max(scale, minScale), maxScale)
    }

    /// 双击切换：已放大 → 回到 1；未放大 → 2.5
    static func toggledScale(current: CGFloat) -> CGFloat {
        current > minScale + 0.01 ? minScale : doubleTapScale
    }

    /// 拖动偏移钳制：放大后图片边缘不拖出容器太多；未放大偏移归零
    static func clampOffset(_ offset: CGSize, scale: CGFloat,
                            container: CGSize, image: CGSize) -> CGSize {
        guard scale > minScale, container.width > 0, container.height > 0,
              image.width > 0, image.height > 0 else { return .zero }
        // scaledToFit 后图片在容器内的实际尺寸
        let fit = min(container.width / image.width, container.height / image.height)
        let displayed = CGSize(width: image.width * fit, height: image.height * fit)
        let maxX = max(0, (displayed.width * scale - container.width) / 2)
        let maxY = max(0, (displayed.height * scale - container.height) / 2)
        return CGSize(width: min(max(offset.width, -maxX), maxX),
                      height: min(max(offset.height, -maxY), maxY))
    }
}

// MARK: - JSON 树（纯逻辑）

indirect enum JSONNode: Equatable {
    case object([(String, JSONNode)])
    case array([JSONNode])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    // 元组数组没有自动 Equatable，手动比
    static func == (lhs: JSONNode, rhs: JSONNode) -> Bool {
        switch (lhs, rhs) {
        case (.object(let a), .object(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { pair in
                pair.0.0 == pair.1.0 && pair.0.1 == pair.1.1
            }
        case (.array(let a), .array(let b)):
            return a == b
        case (.string(let a), .string(let b)):
            return a == b
        case (.number(let a), .number(let b)):
            return a == b
        case (.bool(let a), .bool(let b)):
            return a == b
        case (.null, .null):
            return true
        default:
            return false
        }
    }

    var isContainer: Bool {
        switch self {
        case .object, .array: return true
        default: return false
        }
    }

    var childCount: Int {
        switch self {
        case .object(let pairs): return pairs.count
        case .array(let items): return items.count
        default: return 0
        }
    }

    static func parse(_ text: String) -> JSONNode? {
        // fragmentsAllowed：顶层数字/布尔/字符串/null 也是合法 JSON，
        // 不加这个选项 JSONSerialization 会直接抛错返回 nil。
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(
                with: data, options: [.fragmentsAllowed]) else { return nil }
        return convert(object)
    }

    /// 嵌套太深时截断显示，避免递归把栈撑爆（恶意/损坏的 JSON）
    private static let maxDepth = 64

    private static func convert(_ value: Any, depth: Int = 0) -> JSONNode {
        if depth > maxDepth { return .string("…") }
        switch value {
        case let dict as [String: Any]:
            return .object(dict.keys.sorted().compactMap { key in
                dict[key].map { (key, convert($0, depth: depth + 1)) }
            })
        case let array as [Any]:
            return .array(array.map { convert($0, depth: depth + 1) })
        case let string as String:
            return .string(string)
        case let number as NSNumber:
            // Bool 在 NSNumber 里用 objCType 区分
            if String(cString: number.objCType) == "c" { return .bool(number.boolValue) }
            return .number(number.stringValue)
        case is NSNull:
            return .null
        default:
            return .string("\(value)")
        }
    }

    /// 所有容器节点的路径集合（展开全部用）。根路径为 ""，
    /// 子节点以 "/" 连接键名/下标；键名含 "/" 时可能撞路径，
    /// 只影响展开状态联动，不影响数据本身。
    func containerPaths(path: String = "") -> Set<String> {
        var result: Set<String> = []
        switch self {
        case .object(let pairs):
            result.insert(path)
            for (key, child) in pairs where child.isContainer {
                result.formUnion(child.containerPaths(path: path + "/" + key))
            }
        case .array(let items):
            result.insert(path)
            for (index, child) in items.enumerated() where child.isContainer {
                result.formUnion(child.containerPaths(path: path + "/[\(index)]"))
            }
        default:
            break
        }
        return result
    }

    /// 默认展开：根 + 第一层容器，进来就能看到结构又不刷屏
    func defaultExpandedPaths() -> Set<String> {
        var result: Set<String> = isContainer ? [""] : []
        switch self {
        case .object(let pairs):
            for (key, child) in pairs where child.isContainer {
                result.insert("/" + key)
            }
        case .array(let items):
            for (index, child) in items.enumerated() where child.isContainer {
                result.insert("/[\(index)]")
            }
        default:
            break
        }
        return result
    }

    /// 折叠时的一行摘要，如 { "name": …, "id": … } / [ 3 项… ] 的原料
    var collapsedSummary: String {
        switch self {
        case .object(let pairs):
            let keys = pairs.prefix(3).map { "\"\($0.0)\"" }.joined(separator: ", ")
            return pairs.count > 3 ? "{ \(keys), … }" : "{ \(keys) }"
        case .array(let items):
            return items.isEmpty ? "[ ]" : "[ … ]"
        case .string(let value):
            return "\"\(value)\""
        case .number(let value):
            return value
        case .bool(let value):
            return value ? "true" : "false"
        case .null:
            return "null"
        }
    }

    /// 还原成 JSON 文本（长按复制子树用）
    func jsonText(indent: Int = 0) -> String {
        let pad = String(repeating: "  ", count: indent)
        let childPad = String(repeating: "  ", count: indent + 1)
        switch self {
        case .object(let pairs):
            if pairs.isEmpty { return "{}" }
            let body = pairs.map { key, child in
                "\(childPad)\(JSONNode.escaped(key)): \(child.jsonText(indent: indent + 1))"
            }.joined(separator: ",\n")
            return "{\n\(body)\n\(pad)}"
        case .array(let items):
            if items.isEmpty { return "[]" }
            let body = items.map {
                "\(childPad)\($0.jsonText(indent: indent + 1))"
            }.joined(separator: ",\n")
            return "[\n\(body)\n\(pad)]"
        case .string(let value):
            return JSONNode.escaped(value)
        case .number(let value):
            return value
        case .bool(let value):
            return value ? "true" : "false"
        case .null:
            return "null"
        }
    }

    private static func escaped(_ string: String) -> String {
        var result = "\""
        for char in string {
            switch char {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default: result.append(char)
            }
        }
        return result + "\""
    }
}
