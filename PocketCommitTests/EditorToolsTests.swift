import XCTest
@testable import PocketCommit

final class EditorToolsTests: XCTestCase {

    // MARK: 查找

    func testLiteralFindCaseInsensitiveByDefault() throws {
        let matches = try FindReplaceEngine.matches(
            in: "Foo foo FOO bar", pattern: "foo", options: FindOptions())
        XCTAssertEqual(matches.count, 3)
    }

    func testCaseSensitiveFind() throws {
        var options = FindOptions()
        options.caseSensitive = true
        let matches = try FindReplaceEngine.matches(
            in: "Foo foo FOO", pattern: "foo", options: options)
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.location, 4)
    }

    func testWholeWordFind() throws {
        var options = FindOptions()
        options.wholeWord = true
        let matches = try FindReplaceEngine.matches(
            in: "cat category cat, scatter cat", pattern: "cat", options: options)
        XCTAssertEqual(matches.count, 3)
    }

    func testRegexFind() throws {
        var options = FindOptions()
        options.useRegex = true
        let matches = try FindReplaceEngine.matches(
            in: "a1 b22 c333", pattern: "\\d+", options: options)
        XCTAssertEqual(matches.map(\.length), [1, 2, 3])
    }

    func testRegexWholeWordCombined() throws {
        var options = FindOptions()
        options.useRegex = true
        options.wholeWord = true
        let matches = try FindReplaceEngine.matches(
            in: "id123 xid123 id9", pattern: "id\\d+", options: options)
        XCTAssertEqual(matches.count, 2)
    }

    func testInvalidRegexThrows() {
        var options = FindOptions()
        options.useRegex = true
        XCTAssertThrowsError(try FindReplaceEngine.matches(
            in: "abc", pattern: "([", options: options)) { error in
            guard case FindReplaceError.invalidRegex = error else {
                return XCTFail("应抛 invalidRegex，实际 \(error)")
            }
        }
    }

    func testEmptyPatternNoMatches() throws {
        XCTAssertEqual(try FindReplaceEngine.matches(
            in: "abc", pattern: "", options: FindOptions()).count, 0)
    }

    func testLiteralPatternEscapesRegexChars() throws {
        let matches = try FindReplaceEngine.matches(
            in: "a.b axb a.b", pattern: "a.b", options: FindOptions())
        XCTAssertEqual(matches.count, 2)
    }

    // MARK: 替换

    func testReplaceAllCounts() throws {
        let outcome = try FindReplaceEngine.replaceAll(
            in: "one two one", pattern: "one", replacement: "1",
            options: FindOptions())
        XCTAssertEqual(outcome.text, "1 two 1")
        XCTAssertEqual(outcome.count, 2)
    }

    func testReplaceAllNoMatchKeepsText() throws {
        let outcome = try FindReplaceEngine.replaceAll(
            in: "abc", pattern: "xyz", replacement: "q", options: FindOptions())
        XCTAssertEqual(outcome.text, "abc")
        XCTAssertEqual(outcome.count, 0)
    }

    func testLiteralReplacementDollarNotSpecial() throws {
        let outcome = try FindReplaceEngine.replaceAll(
            in: "price", pattern: "price", replacement: "$5",
            options: FindOptions())
        XCTAssertEqual(outcome.text, "$5")
    }

    func testRegexReplacementCaptureGroup() throws {
        var options = FindOptions()
        options.useRegex = true
        let outcome = try FindReplaceEngine.replaceAll(
            in: "2026-12-28", pattern: "(\\d+)-(\\d+)-(\\d+)",
            replacement: "$3/$2/$1", options: options)
        XCTAssertEqual(outcome.text, "28/12/2026")
        XCTAssertEqual(outcome.count, 1)
    }

    func testReplaceOneOnlyCurrent() throws {
        let text = "a a a"
        let matches = try FindReplaceEngine.matches(
            in: text, pattern: "a", options: FindOptions())
        let result = try FindReplaceEngine.replaceOne(
            in: text, range: matches[1], pattern: "a", replacement: "b",
            options: FindOptions())
        XCTAssertEqual(result, "a b a")
    }

    func testReplaceOneRegexCapture() throws {
        var options = FindOptions()
        options.useRegex = true
        let text = "v1 v2"
        let matches = try FindReplaceEngine.matches(
            in: text, pattern: "v(\\d)", options: options)
        let result = try FindReplaceEngine.replaceOne(
            in: text, range: matches[1], pattern: "v(\\d)",
            replacement: "version $1", options: options)
        XCTAssertEqual(result, "v1 version 2")
    }

    func testNextPreviousMatchWrap() {
        let matches = [NSRange(location: 0, length: 1),
                       NSRange(location: 5, length: 1),
                       NSRange(location: 9, length: 1)]
        XCTAssertEqual(FindReplaceEngine.nextMatchIndex(in: matches, after: 0), 1)
        XCTAssertEqual(FindReplaceEngine.nextMatchIndex(in: matches, after: 9), 0)
        XCTAssertEqual(FindReplaceEngine.previousMatchIndex(in: matches, before: 9), 1)
        XCTAssertEqual(FindReplaceEngine.previousMatchIndex(in: matches, before: 0), 2)
        XCTAssertNil(FindReplaceEngine.nextMatchIndex(in: [], after: 0))
    }

    // MARK: 折叠

    func testBraceRegionsNested() {
        let code = """
        func a() {
            if x {
                print(1)
                print(2)
            }
            print(3)
        }
        """
        let regions = CodeFolding.regions(in: code)
        let starts = regions.map(\.startLine)
        XCTAssertTrue(starts.contains(1))
        XCTAssertTrue(starts.contains(2))
        let outer = regions.first { $0.startLine == 1 }
        XCTAssertEqual(outer?.endLine, 7)
        XCTAssertEqual(outer?.hiddenLines, 2...6)
    }

    func testBraceInStringAndCommentIgnored() {
        let code = """
        let s = "{"
        // }
        func a() {
            print(s)
            print(2)
        }
        """
        let regions = CodeFolding.braceRegions(
            lines: code.components(separatedBy: "\n"))
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions.first?.startLine, 3)
        XCTAssertEqual(regions.first?.endLine, 6)
    }

    func testIndentRegionsPython() {
        let code = """
        def f():
            x = 1
            y = 2
            return x
        print(f())
        """
        let regions = CodeFolding.regions(in: code)
        let region = regions.first { $0.startLine == 1 }
        XCTAssertEqual(region?.kind, .indent)
        XCTAssertEqual(region?.endLine, 4)
        XCTAssertEqual(region?.hiddenLines, 2...4)
    }

    func testSingleLineBlockNotFoldable() {
        let regions = CodeFolding.regions(in: "func a() {\n}\n")
        XCTAssertTrue(regions.isEmpty)
    }

    func testCollapsedTextAndLineMap() {
        let code = "a {\n1\n2\n}\nb"
        let regions = CodeFolding.regions(in: code)
        let collapsed = CodeFolding.collapsedText(
            code, regions: regions, foldedStarts: [1]) { "⋯ \($0) 行" }
        XCTAssertEqual(collapsed.lineMap, [1, 4, 5])
        XCTAssertTrue(collapsed.text.contains("a {  ⋯ 2 行"))
        XCTAssertTrue(collapsed.text.contains("}\nb"))
    }

    func testUnfoldingHiddenLine() {
        let code = "a {\n1\n2\n}\nb"
        let regions = CodeFolding.regions(in: code)
        XCTAssertTrue(CodeFolding.isLineHidden(2, regions: regions, foldedStarts: [1]))
        XCTAssertFalse(CodeFolding.isLineHidden(4, regions: regions, foldedStarts: [1]))
        XCTAssertEqual(CodeFolding.unfolding(line: 3, regions: regions,
                                             foldedStarts: [1]), [])
        XCTAssertEqual(CodeFolding.unfolding(line: 5, regions: regions,
                                             foldedStarts: [1]), [1])
    }

    // MARK: 符号栏

    func testSymbolPairInsertCursorMiddle() {
        let item = SymbolBar.items.first { $0.symbol == "{" }!
        let result = SymbolBar.insert(item, into: "ab", selection: NSRange(location: 1, length: 0))
        XCTAssertEqual(result.text, "a{}b")
        XCTAssertEqual(result.cursor, 2)
    }

    func testSymbolPairWrapsSelection() {
        let item = SymbolBar.items.first { $0.symbol == "(" }!
        let result = SymbolBar.insert(item, into: "call x", selection: NSRange(location: 5, length: 1))
        XCTAssertEqual(result.text, "call (x)")
        XCTAssertEqual(result.cursor, 8)
    }

    func testSymbolSingleAndTab() {
        let semicolon = SymbolBar.items.first { $0.symbol == ";" }!
        let r1 = SymbolBar.insert(semicolon, into: "a", selection: NSRange(location: 1, length: 0))
        XCTAssertEqual(r1.text, "a;")
        XCTAssertEqual(r1.cursor, 2)

        let tab = SymbolBar.items[0]
        XCTAssertEqual(SymbolBar.displayText(for: tab), "⇥")
        let r2 = SymbolBar.insert(tab, into: "a", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(r2.text, "    a")
        XCTAssertEqual(r2.cursor, 4)
    }

    func testSymbolInsertClampsSelection() {
        let item = SymbolBar.items.first { $0.symbol == "=" }!
        let result = SymbolBar.insert(item, into: "ab", selection: NSRange(location: 99, length: 50))
        XCTAssertEqual(result.text, "ab=")
        XCTAssertEqual(result.cursor, 3)
    }
}
