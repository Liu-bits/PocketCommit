import Foundation
import SwiftUI

/// 编辑器符号大纲的一项：类/结构体/函数等声明，line 为 1 起的行号。
struct SymbolItem: Identifiable, Equatable {
    enum Kind: String, Equatable {
        case `class`
        case `struct`
        case `enum`
        case `protocol`
        case interface
        case function
        case `extension`
        case module
        case type
        case trait
        case object
        case actor
    }

    let name: String
    let kind: Kind
    let line: Int
    /// 嵌套层级（0 为顶层），按缩进与外层容器估算，界面据此缩进
    var depth: Int = 0
    /// 直接外层容器名（如方法所在的类），顶层为 nil
    var parentName: String? = nil
    /// 声明行原文（修剪后截断），大纲里作副标题、搜索可匹配
    var detail: String = ""

    var id: String { "\(line)-\(kind.rawValue)-\(name)" }
}

/// 纯逻辑符号解析器：按语言用正则逐行认常见声明，尽力而为。
/// 跳过注释行与 /* */ 块注释内部；未知语言返回空数组。
/// 不是完整语法分析：字符串里长得像声明的文本、宏生成的声明可能误报/漏报。
enum SymbolOutline {
    /// 超大文件只解析前这么多行，避免点开大纲卡住
    static let maxLines = 20_000

    private struct Pattern {
        let regex: NSRegularExpression
        /// 固定 kind；为 nil 时从 kindGroup 捕获的关键字映射
        let fixedKind: SymbolItem.Kind?
        let kindGroup: Int
        let nameGroup: Int

        init(_ pattern: String, kind: SymbolItem.Kind? = nil,
             kindGroup: Int = 0, nameGroup: Int) {
            // 模式都是下面写死的常量，编译失败只可能是写错了模式；
            // 用永不匹配的正则兜底而不是崩溃
            regex = (try? NSRegularExpression(pattern: pattern))
                ?? (try! NSRegularExpression(pattern: "[^\\s\\S]"))
            fixedKind = kind
            self.kindGroup = kindGroup
            self.nameGroup = nameGroup
        }
    }

    private static let ident = "[A-Za-z_$][A-Za-z0-9_$]*"
    /// 常见访问/修饰关键字（可重复出现，也可没有）
    private static let mods = "(?:(?:public|private|protected|internal|fileprivate|open|final|static|abstract|sealed|data|value|inline|override|virtual|async|suspend|lateinit|weak|unowned|lazy|mutating|nonmutating|convenience|required|indirect|partial|unsafe|extern|export|default|declare|readonly|get|set|class|companion|const|pub(?:\\([^)]*\\))?)\\s+)*"
    /// 方法模式里要排除的控制流关键字（长得像方法调用）
    private static let controlWords: Set<String> = [
        "if", "for", "while", "switch", "catch", "return", "sizeof",
        "else", "do", "delete", "throw", "case", "when", "match",
        "func", "var", "let", "function", "def", "fn", "fun"
    ]

    static func parse(source: String, language: String) -> [SymbolItem] {
        guard let patterns = patterns(for: language.lowercased()) else { return [] }
        guard !source.isEmpty else { return [] }

        var symbols: [SymbolItem] = []
        var seen = Set<String>()
        var inBlockComment = false
        // 外层容器栈（名字+缩进宽度）：非函数声明入栈，
        // 同级或更外层的声明出现时先弹掉已结束的容器
        var containers: [(name: String, indent: Int)] = []

        let lines = source.components(separatedBy: "\n")
        for (index, rawLine) in lines.prefix(maxLines).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            // 块注释内部整行跳过；同行开闭的 /* ... */ 声明不认（尽力而为）
            if inBlockComment {
                if line.contains("*/") { inBlockComment = false }
                continue
            }
            if line.hasPrefix("/*") {
                if !line.contains("*/") { inBlockComment = true }
                continue
            }
            // 行注释：//（C 系）、#（Python/Ruby/PHP/预处理）、--、*
            if line.hasPrefix("//") || line.hasPrefix("#")
                || line.hasPrefix("--") || line.hasPrefix("*") {
                continue
            }

            let nsLine = line as NSString
            let full = NSRange(location: 0, length: nsLine.length)
            for pattern in patterns {
                guard let match = pattern.regex.firstMatch(in: line, range: full),
                      match.range(at: pattern.nameGroup).location != NSNotFound
                else { continue }
                let name = nsLine.substring(with: match.range(at: pattern.nameGroup))
                guard !controlWords.contains(name) else { continue }

                let resolvedKind: SymbolItem.Kind?
                if let fixed = pattern.fixedKind {
                    resolvedKind = fixed
                } else if pattern.kindGroup > 0,
                          match.range(at: pattern.kindGroup).location != NSNotFound {
                    resolvedKind = kind(forKeyword: nsLine.substring(
                        with: match.range(at: pattern.kindGroup)))
                } else {
                    resolvedKind = nil
                }
                guard let kind = resolvedKind else { continue }

                let indent = indentWidth(of: rawLine)
                while let top = containers.last, top.indent >= indent {
                    containers.removeLast()
                }
                let symbol = SymbolItem(
                    name: name, kind: kind, line: index + 1,
                    depth: min(containers.count, 6),
                    parentName: containers.last?.name,
                    detail: String(line.prefix(120)))
                if seen.insert(symbol.id).inserted {
                    symbols.append(symbol)
                    // 函数不作容器（嵌套函数仍挂在外层类下）；
                    // 类型别名也不含成员，同样不入栈
                    if kind != .function, kind != .type {
                        containers.append((name: name, indent: indent))
                    }
                }
                break  // 一行只认第一个命中的声明，避免重复
            }
        }
        return symbols
    }

    /// 行首缩进宽度：空格按 1、制表符按 4，只为比较层级不求精确列宽
    private static func indentWidth(of rawLine: String) -> Int {
        var width = 0
        for character in rawLine {
            if character == " " { width += 1 }
            else if character == "\t" { width += 4 }
            else { break }
        }
        return width
    }

    private static func kind(forKeyword keyword: String) -> SymbolItem.Kind? {
        switch keyword {
        case "class": return .class
        case "struct": return .struct
        case "enum": return .enum
        case "protocol": return .protocol
        case "interface": return .interface
        case "extension", "impl": return .extension
        case "namespace", "module", "mod", "package": return .module
        case "trait": return .trait
        case "object": return .object
        case "actor": return .actor
        case "record": return .struct
        case "union", "typealias", "type", "mixin": return .type
        default: return nil
        }
    }

    // MARK: - 各语言模式

    private static func patterns(for language: String) -> [Pattern]? {
        switch language {
        case "swift":
            return [
                Pattern("^\(mods)(class|struct|enum|protocol|actor|extension)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^\(mods)typealias\\s+(\(ident))", kind: .type, nameGroup: 1),
                Pattern("^\(mods)func\\s+(\(ident))", kind: .function, nameGroup: 1),
                Pattern("^\(mods)(init)\\s*[\\(<]", kind: .function, nameGroup: 1),
            ]
        case "kotlin", "kt", "kts":
            return [
                Pattern("^\(mods)(?:enum\\s+)?(class|interface|object)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^\(mods)typealias\\s+(\(ident))", kind: .type, nameGroup: 1),
                // fun name(...) / fun Receiver.name(...)
                Pattern("^\(mods)fun\\s+(?:<[^>]+>\\s*)?(?:\(ident)\\.)?(\(ident))\\s*\\(",
                        kind: .function, nameGroup: 1),
            ]
        case "java":
            return [
                Pattern("^\(mods)(class|interface|enum|record)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                // 方法：修饰符 返回类型 名字(...)
                Pattern("^\(mods)[\\w<>\\[\\],.?]+\\s+(\(ident))\\s*\\([^;]*\\)\\s*(?:throws[^{;]*)?(?:\\{.*)?$",
                        kind: .function, nameGroup: 1),
            ]
        case "c", "h":
            return [
                Pattern("^typedef\\s+(struct|enum|union)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^(struct|enum|union)\\s+(\(ident))\\s*\\{?",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^\(mods)[\\w]+\\s+\\*?(\(ident))\\s*\\([^;]*\\)\\s*(?:\\{.*)?$",
                        kind: .function, nameGroup: 1),
            ]
        case "cpp", "c++", "cc", "cxx", "hpp", "objc", "objective-c":
            return [
                Pattern("^\(mods)(class|struct|namespace)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^enum\\s+(?:class\\s+|struct\\s+)?(\(ident))",
                        kind: .enum, nameGroup: 1),
                // 函数/方法：返回类型 (类名::)?名字(...)，允许 ~析构
                Pattern("^\(mods)[\\w:<>,*&]+\\s+(?:\(ident)::)?~?(\(ident))\\s*\\([^;]*\\)\\s*(?:const\\s*)?(?:override\\s*)?(?:final\\s*)?(?:\\{.*)?$",
                        kind: .function, nameGroup: 1),
                // 构造/析构函数：没有返回类型，名字后直接括号 + {
                Pattern("^\(mods)~?(\(ident))\\s*\\([^;]*\\)\\s*(?::[^{;]*)?\\{",
                        kind: .function, nameGroup: 1),
            ]
        case "csharp", "cs", "c#":
            return [
                Pattern("^\(mods)(class|struct|interface|enum|record|namespace)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^\(mods)[\\w<>\\[\\],.?]+\\s+(\(ident))\\s*\\([^;]*\\)\\s*(?:\\{.*)?$",
                        kind: .function, nameGroup: 1),
            ]
        case "python", "py":
            return [
                Pattern("^class\\s+(\(ident))", kind: .class, nameGroup: 1),
                Pattern("^(?:async\\s+)?def\\s+(\(ident))", kind: .function, nameGroup: 1),
            ]
        case "javascript", "js", "typescript", "ts", "tsx", "jsx":
            return [
                Pattern("^\(mods)(class|interface|enum|namespace)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^(?:export\\s+)?type\\s+(\(ident))\\s*[=<]", kind: .type, nameGroup: 1),
                Pattern("^\(mods)function\\s*\\*?\\s*(\(ident))", kind: .function, nameGroup: 1),
                // const name = (...) => / const name = function
                Pattern("^(?:export\\s+)?(?:const|let|var)\\s+(\(ident))\\s*=\\s*(?:async\\s*)?(?:\\([^)]*\\)|\(ident))\\s*=>",
                        kind: .function, nameGroup: 1),
                Pattern("^(?:export\\s+)?(?:const|let|var)\\s+(\(ident))\\s*=\\s*(?:async\\s+)?function\\b",
                        kind: .function, nameGroup: 1),
                // 类/对象里的方法：name(...) {
                Pattern("^\(mods)(\(ident))\\s*\\([^)]*\\)\\s*(?::\\s*[^{]+)?\\{.*$",
                        kind: .function, nameGroup: 1),
            ]
        case "go":
            return [
                Pattern("^type\\s+(\(ident))\\s+struct\\b", kind: .struct, nameGroup: 1),
                Pattern("^type\\s+(\(ident))\\s+interface\\b", kind: .interface, nameGroup: 1),
                Pattern("^type\\s+(\(ident))\\b", kind: .type, nameGroup: 1),
                // func name(...) / func (r Recv) name(...)
                Pattern("^func\\s+(?:\\([^)]*\\)\\s*)?(\(ident))\\s*\\(",
                        kind: .function, nameGroup: 1),
            ]
        case "rust", "rs":
            return [
                Pattern("^\(mods)(struct|enum|trait|mod)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^\(mods)type\\s+(\(ident))", kind: .type, nameGroup: 1),
                // impl Foo / impl Trait for Foo —— 记在 Foo 名下
                Pattern("^impl(?:<[^>]+>)?\\s+(?:\(ident)(?:<[^>]+>)?\\s+for\\s+)?(\(ident))",
                        kind: .extension, nameGroup: 1),
                Pattern("^\(mods)fn\\s+(\(ident))", kind: .function, nameGroup: 1),
            ]
        case "php":
            return [
                Pattern("^\(mods)(class|interface|trait|enum|namespace)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^\(mods)function\\s+&?(\(ident))", kind: .function, nameGroup: 1),
            ]
        case "ruby", "rb":
            return [
                Pattern("^(class|module)\\s+(?:\(ident)::)*(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                Pattern("^def\\s+(?:self\\.)?(\(ident)[?!=]?)",
                        kind: .function, nameGroup: 1),
            ]
        case "dart":
            return [
                Pattern("^\(mods)(class|enum|mixin|extension)\\s+(\(ident))",
                        kindGroup: 1, nameGroup: 2),
                // 函数/方法：返回类型 名字(...) { 或 =>
                Pattern("^\(mods)[\\w<>\\[\\],.?]+\\s+(\(ident))\\s*\\([^;]*\\)\\s*(?:async\\s*)?(?:\\{|=>)",
                        kind: .function, nameGroup: 1),
            ]
        default:
            return nil
        }
    }
}

extension SymbolItem.Kind {
    var label: LocalizedStringKey {
        switch self {
        case .class: return "类"
        case .struct: return "结构体"
        case .enum: return "枚举"
        case .protocol: return "协议"
        case .interface: return "接口"
        case .function: return "函数"
        case .extension: return "扩展"
        case .module: return "模块"
        case .type: return "类型"
        case .trait: return "特征"
        case .object: return "对象"
        case .actor: return "Actor"
        }
    }

    var systemImage: String {
        switch self {
        case .class: return "cube"
        case .struct: return "square.grid.2x2"
        case .enum: return "list.bullet.rectangle"
        case .protocol: return "doc.text"
        case .interface: return "puzzlepiece"
        case .function: return "function"
        case .extension: return "plus.square.on.square"
        case .module: return "shippingbox"
        case .type: return "tag"
        case .trait: return "puzzlepiece"
        case .object: return "circle"
        case .actor: return "person.crop.circle"
        }
    }
}
