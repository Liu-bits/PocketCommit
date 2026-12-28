import Foundation

// MARK: - 行号跳转（纯逻辑，可测）

/// 行号跳转输入解析：认 "42"、"L42"、":42"、"42:5"（行:列）、"50%"（全文百分比）。
/// 解析不合法或越界返回 nil，界面如实提示，不偷偷夹到最近一行装作跳对了。
enum LineJumpLogic {
    struct Target: Equatable {
        let line: Int        // 1 起
        let column: Int?     // 1 起；nil 表示只跳行
    }

    static func parse(_ input: String, totalLines: Int) -> Target? {
        guard totalLines >= 1 else { return nil }
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // GitHub 链接式 L42 / l42
        if text.hasPrefix("L") || text.hasPrefix("l") {
            text = String(text.dropFirst())
                .trimmingCharacters(in: .whitespaces)
        }
        if text.hasPrefix(":") {
            text = String(text.dropFirst())
                .trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty else { return nil }

        // 百分比：0% 跳首行、100% 跳末行，中间按比例四舍五入
        if text.hasSuffix("%") {
            let numberPart = String(text.dropLast())
                .trimmingCharacters(in: .whitespaces)
            guard let percent = Double(numberPart),
                  percent.isFinite, percent >= 0, percent <= 100 else { return nil }
            let line = Int((percent / 100 * Double(totalLines)).rounded())
            return Target(line: min(max(line, 1), totalLines), column: nil)
        }

        // 行:列（列可省略冒号后为空则不合法，避免 "42:" 这种半截输入误跳）
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        guard let line = positiveInt(String(parts[0])),
              line >= 1, line <= totalLines else { return nil }
        var column: Int?
        if parts.count == 2 {
            guard let value = positiveInt(String(parts[1])), value >= 1 else {
                return nil
            }
            column = value
        }
        return Target(line: line, column: column)
    }

    /// 只认纯十进制正整数（不认 +42 / 4.2 / 42行），免得解析口径含糊
    private static func positiveInt(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isNumber && $0.isASCII }) else { return nil }
        return Int(trimmed)
    }

    /// 目标行列在原文中的 UTF-16 偏移（给 focusRange 选中定位用）。
    /// 列按字符数数（第 1 列=行首），超出该行长度夹到行尾（不含换行符）；
    /// 行不存在返回 nil。CRLF/CR 换行都认。
    static func utf16Offset(line: Int, column: Int?, in text: String) -> Int? {
        guard line >= 1 else { return nil }
        let ns = text as NSString
        var currentLine = 1
        var index = 0
        while true {
            let lineRange = ns.lineRange(for: NSRange(location: index, length: 0))
            if currentLine == line {
                // 行内容不含行尾换行符（\n、\r\n、\r）
                var contentLength = lineRange.length
                let lineText = ns.substring(with: lineRange)
                if lineText.hasSuffix("\r\n") {
                    contentLength -= 2
                } else if lineText.hasSuffix("\n") || lineText.hasSuffix("\r") {
                    contentLength -= 1
                }
                guard let column else { return lineRange.location }
                // 列按字符（grapheme）推进，返回 UTF-16 偏移
                var lineContent = lineText
                if lineContent.hasSuffix("\r\n") {
                    lineContent = String(lineContent.dropLast(2))
                } else if lineContent.hasSuffix("\n") || lineContent.hasSuffix("\r") {
                    lineContent = String(lineContent.dropLast())
                }
                var offset = lineRange.location
                var remaining = column - 1
                for character in lineContent {
                    if remaining == 0 { break }
                    offset += String(character).utf16.count
                    remaining -= 1
                }
                return min(offset, lineRange.location + max(0, contentLength))
            }
            let next = lineRange.location + lineRange.length
            if next >= ns.length || lineRange.length == 0 { return nil }
            index = next
            currentLine += 1
        }
    }
}

// MARK: - 空白字符显示（纯逻辑，可测）

/// 空白字符标记判定：空格画圆点、Tab 画箭头、不换行空格画特殊标记；
/// 行尾空白（后面只剩空白直到行尾）单独标色，方便发现尾随空格。
/// 实际绘制在 CodeEditorView 的 WhitespaceLayoutManager，只画不改原文，
/// 编辑模式也不会把标记符号写进草稿。
enum WhitespaceDisplayLogic {
    enum Mark: Equatable {
        case space
        case tab
        case nonBreakingSpace
    }

    static func mark(for character: unichar) -> Mark? {
        switch character {
        case 0x20: return .space            // 普通空格
        case 0x09: return .tab              // Tab
        case 0xA0: return .nonBreakingSpace // 不换行空格
        default: return nil
        }
    }

    static func symbol(for mark: Mark) -> String {
        switch mark {
        case .space: return "·"
        case .tab: return "→"
        case .nonBreakingSpace: return "⍽"
        }
    }

    /// 该空白是不是行尾空白：从它往后到行尾（不含换行）全是空格/Tab。
    static func isTrailingWhitespace(at index: Int, in text: NSString) -> Bool {
        guard index >= 0, index < text.length,
              mark(for: text.character(at: index)) != nil else { return false }
        var cursor = index
        while cursor < text.length {
            let character = text.character(at: cursor)
            if character == 0x0A || character == 0x0D { return true }
            if mark(for: character) == nil { return false }
            cursor += 1
        }
        return true   // 文件末尾的空白也算行尾
    }
}

// MARK: - 文件编码 / 换行符（纯逻辑，可测）

/// 文件文本格式：编码（从原始字节检测）+ 换行符统计（从解码后文本数）。
/// 编码检测顺序：BOM → 纯 ASCII → 合法 UTF-8 → GB18030 → Shift-JIS →
/// Windows-1252 兜底；二进制（大量 NUL 等控制字符）返回 nil 不硬解。
struct FileTextFormat: Equatable {
    enum EncodingKind: String, Equatable {
        case utf8 = "UTF-8"
        case utf8BOM = "UTF-8 (BOM)"
        case utf16LE = "UTF-16 LE"
        case utf16BE = "UTF-16 BE"
        case utf32LE = "UTF-32 LE"
        case utf32BE = "UTF-32 BE"
        case ascii = "ASCII"
        case gb18030 = "GB18030"
        case shiftJIS = "Shift-JIS"
        case windows1252 = "Windows-1252"

        /// 提交草稿时内容按 UTF-8 写回；只有 UTF-8/ASCII 不会变编码
        var convertsToUTF8OnSave: Bool {
            switch self {
            case .utf8, .ascii: return false
            default: return true
            }
        }
    }

    let encoding: EncodingKind
    let lfCount: Int      // 单独 LF（Unix）
    let crlfCount: Int    // CRLF（Windows）
    let crCount: Int      // 单独 CR（旧 Mac）
    let hasFinalNewline: Bool

    enum LineEndingKind: Equatable {
        case none           // 没有换行（单行/空文件）
        case lf
        case crlf
        case cr
        case mixed
    }

    var lineEndingKind: LineEndingKind {
        let kinds = [lfCount > 0, crlfCount > 0, crCount > 0]
            .filter { $0 }.count
        if kinds == 0 { return .none }
        if kinds > 1 { return .mixed }
        if crlfCount > 0 { return .crlf }
        if crCount > 0 { return .cr }
        return .lf
    }

    /// 状态条短标签：如 "UTF-8 · LF"、"GB18030 · CRLF"、"UTF-8 · 混合换行"
    /// （混合/无换行走本地化，纯 LF/CRLF/CR 是通用写法不翻译）
    var shortLabel: String {
        let ending: String
        switch lineEndingKind {
        case .none: ending = NSLocalizedString("无换行", comment: "")
        case .lf: ending = "LF"
        case .crlf: ending = "CRLF"
        case .cr: ending = "CR"
        case .mixed: ending = NSLocalizedString("混合换行", comment: "")
        }
        return "\(encoding.rawValue) · \(ending)"
    }

    /// 用当前编辑文本重算换行统计（编码沿用打开时的检测结果）：
    /// 用户编辑引入另一种换行时状态条立刻变混合，不拿旧数糊弄。
    func updatingLineEndings(from text: String) -> FileTextFormat {
        let stats = Self.lineEndingStats(of: text)
        return FileTextFormat(encoding: encoding, lfCount: stats.lf,
                              crlfCount: stats.crlf, crCount: stats.cr,
                              hasFinalNewline: stats.finalNewline)
    }

    static func lineEndingStats(of text: String)
        -> (lf: Int, crlf: Int, cr: Int, finalNewline: Bool) {
        var lf = 0, crlf = 0, cr = 0
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            if scalars[index] == "\r" {
                if index + 1 < scalars.count, scalars[index + 1] == "\n" {
                    crlf += 1
                    index += 2
                    continue
                }
                cr += 1
            } else if scalars[index] == "\n" {
                lf += 1
            }
            index += 1
        }
        let finalNewline = text.hasSuffix("\n") || text.hasSuffix("\r")
        return (lf, crlf, cr, finalNewline)
    }

    /// 从原始字节检测编码并解码；解不出（二进制）返回 nil。
    /// 返回文本已去掉 BOM（编辑器里不显示 BOM 字符）。
    static func decode(_ data: Data) -> (text: String, format: FileTextFormat)? {
        guard let (text, kind) = decodeText(data) else { return nil }
        let stats = lineEndingStats(of: text)
        return (text, FileTextFormat(encoding: kind, lfCount: stats.lf,
                                     crlfCount: stats.crlf, crCount: stats.cr,
                                     hasFinalNewline: stats.finalNewline))
    }

    private static func decodeText(_ data: Data) -> (String, EncodingKind)? {
        let bytes = [UInt8](data)
        if bytes.isEmpty { return ("", .utf8) }

        // BOM 优先（UTF-32 的 BOM 前缀包含 UTF-16 的，必须先判 32）
        if bytes.starts(with: [0xFF, 0xFE, 0x00, 0x00]) {
            return decode(data, .utf32LittleEndian, .utf32LE)
        }
        if bytes.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            return decode(data, .utf32BigEndian, .utf32BE)
        }
        if bytes.starts(with: [0xFF, 0xFE]) {
            return decode(data, .utf16LittleEndian, .utf16LE)
        }
        if bytes.starts(with: [0xFE, 0xFF]) {
            return decode(data, .utf16BigEndian, .utf16BE)
        }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            return (stripBOM(text), .utf8BOM)
        }

        // 二进制粗判：NUL 或大量控制字符（Tab/换行/回车/换页除外）不硬解
        let sample = bytes.prefix(8192)
        var controlCount = 0
        for byte in sample {
            if byte == 0 { return nil }
            if byte < 0x20, ![0x09, 0x0A, 0x0C, 0x0D].contains(byte) {
                controlCount += 1
            }
        }
        if controlCount * 10 > sample.count { return nil }

        if bytes.allSatisfy({ $0 < 0x80 }) {
            return (String(decoding: bytes, as: UTF8.self), .ascii)
        }
        if let text = String(data: data, encoding: .utf8) {
            return (text, .utf8)
        }
        // 中文 Windows 常见 GBK/GB18030，其次日文 Shift-JIS，
        // 最后 Windows-1252 兜底（单字节永不失败，所以必须放最后）
        let gb18030 = String.Encoding(rawValue:
            CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let text = String(data: data, encoding: gb18030) {
            return (text, .gb18030)
        }
        if let text = String(data: data, encoding: .shiftJIS) {
            return (text, .shiftJIS)
        }
        if let text = String(data: data, encoding: .windowsCP1252) {
            return (text, .windows1252)
        }
        return nil
    }

    private static func decode(_ data: Data, _ encoding: String.Encoding,
                               _ kind: EncodingKind) -> (String, EncodingKind)? {
        guard let text = String(data: data, encoding: encoding) else { return nil }
        return (stripBOM(text), kind)
    }

    private static func stripBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}
