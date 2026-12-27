import XCTest
@testable import PocketCommit

final class SyntaxHighlighterTests: XCTestCase {

    func testCommonLanguages() {
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "App/ContentView.swift"), "swift")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "main.py"), "python")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "index.tsx"), "typescript")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "build.yml"), "yaml")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "README.md"), "markdown")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "Main.kt"), "kotlin")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "main.rs"), "rust")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "main.go"), "go")
    }

    func testSpecialFilenames() {
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "Dockerfile"), "dockerfile")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "path/to/Makefile"), "makefile")
    }

    func testUnknownFallsBackToText() {
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "data.xyz123"), "text")
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "LICENSE"), "text")
    }

    func testExtensionIsCaseInsensitive() {
        XCTAssertEqual(SyntaxHighlighter.language(forPath: "Photo.SWIFT"), "swift")
    }

    func testImageDetection() {
        XCTAssertTrue(SyntaxHighlighter.isImage(path: "icon.png"))
        XCTAssertTrue(SyntaxHighlighter.isImage(path: "photo.HEIC"))
        XCTAssertFalse(SyntaxHighlighter.isImage(path: "main.swift"))
    }

    func testHighlightPreservesText() {
        let code = "let x = 42 // answer"
        let highlighted = SyntaxHighlighter.highlight(code, language: "swift")
        XCTAssertEqual(highlighted.string, code)
        let plain = SyntaxHighlighter.highlight(code, language: "text")
        XCTAssertEqual(plain.string, code)
    }
}
