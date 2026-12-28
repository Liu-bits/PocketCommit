import XCTest
@testable import PocketCommit

final class EditorDisplayTests: XCTestCase {

    // MARK: 行号跳转解析

    func testLineJumpPlainAndPrefixed() {
        XCTAssertEqual(LineJumpLogic.parse("42", totalLines: 100),
                       .init(line: 42, column: nil))
        XCTAssertEqual(LineJumpLogic.parse(" 42 ", totalLines: 100)?.line, 42)
        XCTAssertEqual(LineJumpLogic.parse("L42", totalLines: 100)?.line, 42)
        XCTAssertEqual(LineJumpLogic.parse(":42", totalLines: 100)?.line, 42)
        XCTAssertEqual(LineJumpLogic.parse("1", totalLines: 100)?.line, 1)
        XCTAssertEqual(LineJumpLogic.parse("100", totalLines: 100)?.line, 100)
    }

    func testLineJumpLineColumn() {
        XCTAssertEqual(LineJumpLogic.parse("42:5", totalLines: 100),
                       .init(line: 42, column: 5))
        XCTAssertEqual(LineJumpLogic.parse("L42:1", totalLines: 100)?.column, 1)
    }

    func testLineJumpPercent() {
        XCTAssertEqual(LineJumpLogic.parse("50%", totalLines: 100)?.line, 50)
        XCTAssertEqual(LineJumpLogic.parse("0%", totalLines: 100)?.line, 1)
        XCTAssertEqual(LineJumpLogic.parse("100%", totalLines: 100)?.line, 100)
        XCTAssertEqual(LineJumpLogic.parse("33%", totalLines: 10)?.line, 3)
    }

    func testLineJumpInvalid() {
        for input in ["", " ", "0", "101", "-1", "abc", "4.2", "42:", ":",
                      "42:0", "42:x", "1:2:3", "150%", "-5%", "%", "L"] {
            XCTAssertNil(LineJumpLogic.parse(input, totalLines: 100),
                         "应不合法: \(input)")
        }
        XCTAssertNil(LineJumpLogic.parse("1", totalLines: 0))
    }

    func testLineJumpOffset() {
        let text = "abc\nde\nfghi"
        XCTAssertEqual(LineJumpLogic.utf16Offset(line: 1, column: nil, in: text), 0)
        XCTAssertEqual(LineJumpLogic.utf16Offset(line: 2, column: nil, in: text), 4)
        XCTAssertEqual(LineJumpLogic.utf16Offset(line: 2, column: 2, in: text), 5)
        // 列超出该行长度夹到行尾（不含换行）
        XCTAssertEqual(LineJumpLogic.utf16Offset(line: 2, column: 99, in: text), 6)
        XCTAssertNil(LineJumpLogic.utf16Offset(line: 4, column: nil, in: text))
        XCTAssertNil(LineJumpLogic.utf16Offset(line: 0, column: nil, in: text))
    }

    func testLineJumpOffsetCRLFAndEmoji() {
        let text = "ab\r\ncd"
        XCTAssertEqual(LineJumpLogic.utf16Offset(line: 2, column: 2, in: text), 5)
        // 列按字符数：emoji 占 1 列、2 个 UTF-16 单元
        let emoji = "😀x\ny"
        XCTAssertEqual(LineJumpLogic.utf16Offset(line: 1, column: 2, in: emoji), 2)
        XCTAssertEqual(LineJumpLogic.utf16Offset(line: 2, column: 1, in: emoji), 4)
    }

    // MARK: 空白字符标记

    func testWhitespaceMarks() {
        XCTAssertEqual(WhitespaceDisplayLogic.mark(for: 0x20), .space)
        XCTAssertEqual(WhitespaceDisplayLogic.mark(for: 0x09), .tab)
        XCTAssertEqual(WhitespaceDisplayLogic.mark(for: 0xA0), .nonBreakingSpace)
        XCTAssertNil(WhitespaceDisplayLogic.mark(for: 0x61))   // a
        XCTAssertNil(WhitespaceDisplayLogic.mark(for: 0x0A))   // 换行不画
        XCTAssertEqual(WhitespaceDisplayLogic.symbol(for: .space), "·")
        XCTAssertEqual(WhitespaceDisplayLogic.symbol(for: .tab), "→")
    }

    func testTrailingWhitespace() {
        let text = "ab  \ncd e\nf\t" as NSString
        XCTAssertTrue(WhitespaceDisplayLogic.isTrailingWhitespace(at: 2, in: text))
        XCTAssertTrue(WhitespaceDisplayLogic.isTrailingWhitespace(at: 3, in: text))
        XCTAssertFalse(WhitespaceDisplayLogic.isTrailingWhitespace(at: 7, in: text))
        XCTAssertTrue(WhitespaceDisplayLogic.isTrailingWhitespace(
            at: text.length - 1, in: text))   // 文件末尾 Tab
        XCTAssertFalse(WhitespaceDisplayLogic.isTrailingWhitespace(at: 0, in: text))
        XCTAssertFalse(WhitespaceDisplayLogic.isTrailingWhitespace(at: 99, in: text))
    }

    // MARK: 编码检测

    func testDecodeUTF8AndASCII() {
        let ascii = FileTextFormat.decode(Data("hello\n".utf8))
        XCTAssertEqual(ascii?.format.encoding, .ascii)
        XCTAssertEqual(ascii?.text, "hello\n")
        let utf8 = FileTextFormat.decode(Data("你好\n".utf8))
        XCTAssertEqual(utf8?.format.encoding, .utf8)
        XCTAssertEqual(utf8?.text, "你好\n")
        XCTAssertFalse(utf8?.format.encoding.convertsToUTF8OnSave ?? true)
    }

    func testDecodeBOMVariants() {
        var utf8BOM = Data([0xEF, 0xBB, 0xBF])
        utf8BOM.append(Data("hi".utf8))
        let decoded8 = FileTextFormat.decode(utf8BOM)
        XCTAssertEqual(decoded8?.format.encoding, .utf8BOM)
        XCTAssertEqual(decoded8?.text, "hi")   // BOM 不进编辑器

        let utf16 = "hi\n".data(using: .utf16LittleEndian)!
        var withBOM = Data([0xFF, 0xFE])
        withBOM.append(utf16)
        let decoded16 = FileTextFormat.decode(withBOM)
        XCTAssertEqual(decoded16?.format.encoding, .utf16LE)
        XCTAssertEqual(decoded16?.text, "hi\n")
        XCTAssertTrue(decoded16?.format.encoding.convertsToUTF8OnSave ?? false)
    }

    func testDecodeGB18030() {
        // "中文" 的 GBK 字节 D6 D0 CE C4，不是合法 UTF-8
        let data = Data([0xD6, 0xD0, 0xCE, 0xC4, 0x0A])
        let decoded = FileTextFormat.decode(data)
        XCTAssertEqual(decoded?.format.encoding, .gb18030)
        XCTAssertEqual(decoded?.text, "中文\n")
    }

    func testDecodeBinaryRejected() {
        XCTAssertNil(FileTextFormat.decode(Data([0x7F, 0x45, 0x4C, 0x46, 0x00, 0x01])))
        XCTAssertNil(FileTextFormat.decode(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])))
        // 空文件按 UTF-8 空文本，不报错
        XCTAssertEqual(FileTextFormat.decode(Data())?.text, "")
    }

    // MARK: 换行统计

    func testLineEndingStats() {
        let lf = FileTextFormat.lineEndingStats(of: "a\nb\n")
        XCTAssertEqual(lf.lf, 2)
        XCTAssertEqual(lf.crlf, 0)
        XCTAssertTrue(lf.finalNewline)

        let crlf = FileTextFormat.lineEndingStats(of: "a\r\nb\r\n")
        XCTAssertEqual(crlf.crlf, 2)
        XCTAssertEqual(crlf.lf, 0)   // CRLF 不重复计 LF

        let mixed = FileTextFormat.decode(Data("a\nb\r\nc".utf8))?.format
        XCTAssertEqual(mixed?.lineEndingKind, .mixed)
        XCTAssertEqual(mixed?.lfCount, 1)
        XCTAssertEqual(mixed?.crlfCount, 1)
        XCTAssertFalse(mixed?.hasFinalNewline ?? true)

        let single = FileTextFormat.decode(Data("abc".utf8))?.format
        XCTAssertEqual(single?.lineEndingKind,
                       FileTextFormat.LineEndingKind.none)
        let cr = FileTextFormat.lineEndingStats(of: "a\rb\r")
        XCTAssertEqual(cr.cr, 2)
    }

    func testUpdatingLineEndingsKeepsEncoding() {
        let format = FileTextFormat.decode(Data("a\nb\n".utf8))?.format
        let updated = format?.updatingLineEndings(from: "a\r\nb\n")
        XCTAssertEqual(updated?.encoding, format?.encoding)
        XCTAssertEqual(updated?.lineEndingKind, .mixed)
    }

    func testShowsWhitespaceSettingPersists() {
        let suite = "EditorDisplayTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, appliesLanguage: false)
        XCTAssertFalse(settings.showsWhitespace)   // 默认关
        settings.showsWhitespace = true
        let reloaded = AppSettings(defaults: defaults, appliesLanguage: false)
        XCTAssertTrue(reloaded.showsWhitespace)
    }
}
