import UIKit

/// 原生语法高亮：按语言族用正则上色，覆盖常见语言；
/// 未知语言退回纯文本（仍可编辑）。不套网页、不依赖第三方库。
enum SyntaxHighlighter {
    /// 编辑器基础字体，字号来自设置（AppSettings.editorFontSize，默认 13）
    static func baseFont(ofSize size: CGFloat = CGFloat(AppSettings.defaultEditorFontSize)) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    // 黑白双主题：每种颜色都给深色/浅色两套，跟随系统自动切换
    private static func dyn(dark: (CGFloat, CGFloat, CGFloat),
                            light: (CGFloat, CGFloat, CGFloat)) -> UIColor {
        UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
    private static let keywordColor = dyn(dark: (1.0, 0.48, 0.58), light: (0.73, 0.10, 0.35))
    private static let stringColor = dyn(dark: (0.65, 0.85, 1.0), light: (0.05, 0.35, 0.75))
    private static let commentColor = dyn(dark: (0.44, 0.50, 0.57), light: (0.45, 0.48, 0.52))
    private static let numberColor = dyn(dark: (0.47, 0.75, 1.0), light: (0.10, 0.35, 0.85))
    private static let typeColor = dyn(dark: (0.50, 0.89, 0.79), light: (0.0, 0.50, 0.42))
    private static let plainColor = UIColor.label
    private static let keyColor = dyn(dark: (0.49, 0.78, 1.0), light: (0.0, 0.40, 0.80))

    static func language(forPath path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        let name = (path as NSString).lastPathComponent.lowercased()
        if name == "dockerfile" || name.hasPrefix("dockerfile.") { return "dockerfile" }
        if name == "makefile" || name == "gnumakefile" { return "makefile" }
        if ["gemfile", "podfile", "rakefile", "brewfile"].contains(name) { return "ruby" }
        if name == ".gitignore" || name == ".dockerignore" { return "shell" }
        switch ext {
        case "swift": return "swift"
        case "kt", "kts": return "kotlin"
        case "java": return "java"
        case "c", "h": return "c"
        case "cpp", "cc", "cxx", "hpp", "hh", "m", "mm": return "cpp"
        case "cs": return "csharp"
        case "py", "pyw": return "python"
        case "js", "mjs", "cjs", "jsx": return "javascript"
        case "ts", "tsx", "mts": return "typescript"
        case "go": return "go"
        case "rs": return "rust"
        case "php": return "php"
        case "rb": return "ruby"
        case "html", "htm", "xml", "svg": return "html"
        case "css", "scss", "less": return "css"
        case "vue": return "vue"
        case "dart": return "dart"
        case "sh", "bash", "zsh": return "shell"
        case "yml", "yaml": return "yaml"
        case "json", "jsonc": return "json"
        case "md", "markdown": return "markdown"
        case "sql": return "sql"
        case "toml", "ini", "cfg", "conf": return "toml"
        case "gradle": return "groovy"
        case "lua": return "lua"
        case "pl", "pm": return "perl"
        case "r": return "r"
        case "scala": return "scala"
        case "hs": return "haskell"
        case "ex", "exs": return "elixir"
        case "erl": return "erlang"
        case "clj": return "clojure"
        case "tf": return "terraform"
        case "proto": return "proto"
        case "plist": return "html"
        default: return "text"
        }
    }

    static func isImage(path: String) -> Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "ico"]
            .contains((path as NSString).pathExtension.lowercased())
    }

    static func highlight(_ text: String, language: String,
                          fontSize: CGFloat = CGFloat(AppSettings.defaultEditorFontSize))
        -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: baseFont(ofSize: fontSize), .foregroundColor: plainColor
        ])
        // 超大文件跳过正则高亮（纯文本仍可编辑），避免每敲一字全量扫描卡死
        guard language != "text", !text.isEmpty, text.count <= 300_000 else {
            return result
        }
        let full = NSRange(location: 0, length: (text as NSString).length)

        func apply(_ pattern: String, _ color: UIColor,
                   options: NSRegularExpression.Options = []) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            regex.enumerateMatches(in: text, range: full) { match, _, _ in
                guard let match else { return }
                let range = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound
                    ? match.range(at: 1) : match.range
                result.addAttribute(.foregroundColor, value: color, range: range)
            }
        }

        // 数字
        apply(#"\b\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#, numberColor)
        apply(#"\b0[xX][0-9a-fA-F_]+\b"#, numberColor)

        // 类型名（大写开头）
        if ["swift", "kotlin", "java", "csharp", "go", "rust", "dart", "scala", "typescript"].contains(language) {
            apply(#"\b[A-Z][A-Za-z0-9_]*\b"#, typeColor)
        }

        // 关键字
        if let keywords = keywordSets[language] {
            apply("\\b(\(keywords.joined(separator: "|")))\\b", keywordColor)
        }

        switch language {
        case "html", "vue":
            apply(#"</?[A-Za-z][^>\s]*"#, keywordColor)
            apply(#"[\w-]+(?=\s*=)"#, keyColor)
            apply(#"<!--[\s\S]*?-->"#, commentColor)
        case "css":
            apply(#"[.#][\w-]+"#, typeColor)
            apply(#"[\w-]+(?=\s*:)"#, keyColor)
            apply(#"/\*[\s\S]*?\*/"#, commentColor)
        case "json":
            apply(#""(?:\\.|[^"\\])*"(?=\s*:)"#, keyColor)
        case "yaml", "toml":
            apply(#"^\s*[\w.-]+(?=\s*[:=])"#, keyColor, options: [.anchorsMatchLines])
            apply(#"#.*$"#, commentColor, options: [.anchorsMatchLines])
        case "markdown":
            apply(#"^#{1,6}\s.*$"#, keywordColor, options: [.anchorsMatchLines])
            apply(#"\*\*[^*]+\*\*"#, typeColor)
            apply(#"`[^`]+`"#, stringColor)
            apply(#"^\s*[-*+]\s"#, keywordColor, options: [.anchorsMatchLines])
        case "sql":
            apply(#"--.*$"#, commentColor, options: [.anchorsMatchLines])
        case "shell", "dockerfile", "makefile", "python", "ruby", "perl", "r", "terraform", "php":
            apply(#"#.*$"#, commentColor, options: [.anchorsMatchLines])
        case "lua", "haskell", "sql":
            apply(#"--.*$"#, commentColor, options: [.anchorsMatchLines])
        default:
            break
        }

        // 字符串（覆盖关键字/数字误染）
        apply(#""(?:\\.|[^"\\\n])*""#, stringColor)
        apply(#"'(?:\\.|[^'\\\n])*'"#, stringColor)
        if ["javascript", "typescript", "go", "vue"].contains(language) {
            apply(#"`(?:\\.|[^`\\])*`"#, stringColor)
        }
        if language == "python" {
            apply(#"\"\"\"[\s\S]*?\"\"\""#, stringColor)
            apply(#"'''[\s\S]*?'''"#, stringColor)
        }

        // 注释最后上色，覆盖注释内部一切
        switch language {
        case "swift", "kotlin", "java", "c", "cpp", "csharp", "javascript", "typescript",
             "go", "rust", "php", "dart", "css", "vue", "scala", "groovy", "proto", "terraform":
            apply(#"//.*$"#, commentColor, options: [.anchorsMatchLines])
            apply(#"/\*[\s\S]*?\*/"#, commentColor)
        default:
            break
        }
        return result
    }

    private static let keywordSets: [String: [String]] = [
        "swift": ["import","let","var","func","class","struct","enum","protocol","extension","return","if","else","guard","switch","case","default","for","while","do","break","continue","in","where","throws","throw","try","catch","async","await","actor","public","private","internal","fileprivate","open","static","final","override","mutating","nonmutating","weak","unowned","lazy","some","any","self","Self","super","init","deinit","subscript","typealias","associatedtype","indirect","convenience","required","optional","@MainActor","@Published","@State","@Binding","@ObservedObject","@StateObject","@EnvironmentObject","@Environment","nil","true","false"],
        "kotlin": ["package","import","fun","val","var","class","object","interface","return","if","else","when","for","while","do","break","continue","in","is","as","try","catch","finally","throw","suspend","private","public","protected","internal","open","final","abstract","override","data","sealed","companion","init","constructor","by","lazy","lateinit","null","true","false","this","super"],
        "java": ["package","import","public","private","protected","class","interface","enum","extends","implements","return","if","else","switch","case","default","for","while","do","break","continue","new","this","super","static","final","abstract","void","int","long","double","float","boolean","char","byte","short","try","catch","finally","throw","throws","synchronized","volatile","transient","instanceof","null","true","false","var","record","sealed","permits"],
        "c": ["include","define","int","char","void","float","double","long","short","unsigned","signed","struct","union","enum","typedef","return","if","else","switch","case","default","for","while","do","break","continue","static","const","volatile","extern","sizeof","NULL"],
        "cpp": ["include","define","namespace","using","class","struct","template","typename","public","private","protected","virtual","override","final","return","if","else","switch","case","default","for","while","do","break","continue","new","delete","this","static","const","constexpr","auto","void","int","long","double","float","bool","char","nullptr","true","false","try","catch","throw","friend","inline","explicit","mutable","noexcept"],
        "csharp": ["using","namespace","class","struct","interface","enum","public","private","protected","internal","static","void","int","long","double","float","bool","string","var","return","if","else","switch","case","default","for","foreach","while","do","break","continue","new","this","base","override","virtual","abstract","sealed","async","await","try","catch","finally","throw","in","out","ref","null","true","false","record","init","get","set"],
        "python": ["import","from","def","class","return","if","elif","else","for","while","break","continue","pass","try","except","finally","raise","with","as","lambda","yield","global","nonlocal","assert","del","in","is","not","and","or","async","await","None","True","False","self"],
        "javascript": ["import","export","from","const","let","var","function","return","if","else","switch","case","default","for","while","do","break","continue","new","class","extends","this","super","try","catch","finally","throw","async","await","typeof","instanceof","in","of","delete","void","yield","static","get","set","null","undefined","true","false"],
        "typescript": ["import","export","from","const","let","var","function","return","if","else","switch","case","default","for","while","do","break","continue","new","class","extends","implements","interface","type","enum","namespace","public","private","protected","readonly","abstract","this","super","try","catch","finally","throw","async","await","typeof","instanceof","in","of","as","keyof","infer","string","number","boolean","any","unknown","never","null","undefined","true","false"],
        "go": ["package","import","func","var","const","type","struct","interface","map","chan","go","defer","return","if","else","switch","case","default","for","range","break","continue","select","fallthrough","goto","nil","true","false","iota"],
        "rust": ["fn","let","mut","const","static","struct","enum","trait","impl","for","in","return","if","else","match","loop","while","break","continue","pub","mod","use","crate","self","Self","super","where","async","await","move","ref","dyn","type","unsafe","extern","true","false"],
        "php": ["function","return","if","else","elseif","switch","case","default","for","foreach","while","do","break","continue","class","interface","trait","extends","implements","public","private","protected","static","const","new","echo","try","catch","finally","throw","namespace","use","as","global","null","true","false"],
        "ruby": ["def","end","class","module","return","if","elsif","else","unless","case","when","for","while","until","break","next","redo","retry","begin","rescue","ensure","raise","yield","self","nil","true","false","require","include","attr_accessor","attr_reader","attr_writer","lambda","proc"],
        "dart": ["import","class","extends","implements","mixin","enum","return","if","else","switch","case","default","for","while","do","break","continue","new","this","super","static","final","const","var","void","int","double","bool","String","async","await","yield","try","catch","finally","throw","in","is","as","null","true","false","late","required","abstract","override"],
        "shell": ["if","then","else","elif","fi","for","while","do","done","case","esac","function","return","exit","echo","export","local","readonly","source","set","unset","shift","trap"],
        "sql": ["SELECT","FROM","WHERE","INSERT","INTO","VALUES","UPDATE","SET","DELETE","CREATE","TABLE","DROP","ALTER","INDEX","JOIN","LEFT","RIGHT","INNER","OUTER","ON","GROUP","BY","ORDER","HAVING","LIMIT","OFFSET","AS","AND","OR","NOT","NULL","PRIMARY","KEY","UNIQUE","DISTINCT","UNION","ALL","CASE","WHEN","THEN","ELSE","END"],
        "lua": ["local","function","end","return","if","then","else","elseif","for","while","do","repeat","until","break","in","and","or","not","nil","true","false"],
        "scala": ["package","import","class","object","trait","def","val","var","return","if","else","match","case","for","while","private","protected","override","extends","with","new","this","super","null","true","false","sealed","abstract","final","implicit","lazy"],
        "groovy": ["def","class","interface","return","if","else","switch","case","default","for","while","new","import","package","public","private","static","final","void","in","null","true","false"],
        "haskell": ["module","import","where","let","in","if","then","else","case","of","data","type","newtype","class","instance","deriving","do","return"],
        "elixir": ["defmodule","def","defp","end","do","if","else","case","cond","when","import","alias","require","use","nil","true","false"],
        "erlang": ["module","export","import","case","of","if","receive","after","fun","end","begin","try","catch","when","and","or","not"],
        "clojure": ["defn","def","let","if","when","cond","case","loop","recur","fn","ns","require","import","nil","true","false"],
        "proto": ["syntax","package","import","message","enum","service","rpc","returns","repeated","optional","required","reserved","oneof","map","string","int32","int64","bool","bytes","double","float"],
        "terraform": ["resource","data","variable","output","module","provider","terraform","locals","for_each","count","depends_on"],
        "dockerfile": ["FROM","RUN","CMD","COPY","ADD","WORKDIR","ENV","ARG","EXPOSE","ENTRYPOINT","VOLUME","USER","LABEL","HEALTHCHECK","SHELL"],
        "makefile": ["ifeq","ifneq","ifdef","ifndef","else","endif","include","export","define","endef"]
    ]
}
