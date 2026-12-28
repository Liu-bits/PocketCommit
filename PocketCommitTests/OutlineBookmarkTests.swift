import XCTest
@testable import PocketCommit

final class OutlineBookmarkTests: XCTestCase {

    func testOutlineDepthAndParent() {
        let source = """
        struct Outer {
            struct Inner {
                func deep() {}
            }
            func shallow() {}
        }
        func top() {}
        extension Outer {
            func extra() {}
        }
        """
        let symbols = SymbolOutline.parse(source: source, language: "swift")
        XCTAssertEqual(symbols.map(\.name),
                       ["Outer", "Inner", "deep", "shallow", "top", "Outer", "extra"])
        XCTAssertEqual(symbols.map(\.depth), [0, 1, 2, 1, 0, 0, 1])
        XCTAssertEqual(symbols[2].parentName, "Inner")
        XCTAssertEqual(symbols[3].parentName, "Outer")
        XCTAssertNil(symbols[4].parentName)
        XCTAssertEqual(symbols[6].parentName, "Outer")
        XCTAssertTrue(symbols[0].detail.contains("struct Outer"))
    }

    func testOutlinePythonNestingAndTabIndent() {
        let source = "class Greeter:\n\tdef greet(self):\n\t\tpass\ndef main():\n    pass\n"
        let symbols = SymbolOutline.parse(source: source, language: "python")
        XCTAssertEqual(symbols.map(\.name), ["Greeter", "greet", "main"])
        XCTAssertEqual(symbols.map(\.depth), [0, 1, 0])
        XCTAssertEqual(symbols[1].parentName, "Greeter")
    }

    func testOutlineFilterAndCounts() {
        let symbols = SymbolOutline.parse(source: """
        struct Store {
            func load() {}
            func save() {}
        }
        enum Mode { case a }
        """, language: "swift")
        let counts = OutlineLogic.kindCounts(symbols)
        XCTAssertEqual(counts.map(\.kind), [.struct, .function, .enum])
        XCTAssertEqual(counts.map(\.count), [1, 2, 1])

        XCTAssertEqual(OutlineLogic.filtered(symbols, query: "load", kind: nil)
            .map(\.name), ["load"])
        // 多词 AND：父级名 + 函数名
        XCTAssertEqual(OutlineLogic.filtered(symbols, query: "store save", kind: nil)
            .map(\.name), ["save"])
        XCTAssertEqual(OutlineLogic.filtered(symbols, query: "", kind: .function)
            .map(\.name), ["load", "save"])
        XCTAssertTrue(OutlineLogic.filtered(symbols, query: "不存在", kind: nil).isEmpty)
        XCTAssertEqual(OutlineLogic.symbol(atLine: 3, in: symbols)?.name, "save")
        XCTAssertNil(OutlineLogic.symbol(atLine: 0, in: symbols))
    }

    func testBookmarkAddUpdateAndRemove() {
        var list = BookmarkLogic.adding(
            repoFullName: "a/b", branch: "main", path: "src/A.swift",
            line: 10, note: "  入口  ", snippet: "  func main() {}  ", to: [])
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].note, "入口")
        XCTAssertEqual(list[0].snippet, "func main() {}")
        XCTAssertEqual(list[0].fileName, "A.swift")

        // 同位置再加只更新不重复
        list = BookmarkLogic.adding(
            repoFullName: "a/b", branch: "main", path: "src/A.swift",
            line: 10, note: "新备注", snippet: "", to: list)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].note, "新备注")
        XCTAssertEqual(list[0].snippet, "func main() {}")

        // 非法行号不加
        XCTAssertEqual(BookmarkLogic.adding(
            repoFullName: "a/b", branch: "main", path: "src/A.swift",
            line: 0, note: "", snippet: "", to: list).count, 1)

        XCTAssertTrue(BookmarkLogic.containsSpot(
            repoFullName: "a/b", branch: "main", path: "src/A.swift",
            line: 10, in: list))
        list = BookmarkLogic.removingSpot(
            repoFullName: "a/b", branch: "main", path: "src/A.swift",
            line: 10, from: list)
        XCTAssertTrue(list.isEmpty)
    }

    func testBookmarkForFileSortingAndSnippet() {
        var list: [EditorBookmark] = []
        for line in [30, 5, 12] {
            list = BookmarkLogic.adding(
                repoFullName: "a/b", branch: "main", path: "A.swift",
                line: line, note: "", snippet: "", to: list)
        }
        list = BookmarkLogic.adding(
            repoFullName: "a/b", branch: "dev", path: "A.swift",
            line: 1, note: "", snippet: "", to: list)
        XCTAssertEqual(BookmarkLogic.forFile(
            repoFullName: "a/b", branch: "main", path: "A.swift", in: list)
            .map(\.line), [5, 12, 30])

        XCTAssertEqual(BookmarkLogic.snippet(atLine: 2, in: "one\n  two  \nthree"),
                       "two")
        XCTAssertEqual(BookmarkLogic.snippet(atLine: 9, in: "one"), "")
        XCTAssertEqual(BookmarkLogic.snippet(atLine: 0, in: "one"), "")
    }

    func testBookmarkRelocation() {
        let bookmark = EditorBookmark(
            id: UUID(), repoFullName: "a/b", branch: "main", path: "A.swift",
            line: 2, note: "", snippet: "func target() {}", createdAt: Date())
        // 上面插了两行，片段移到第 4 行
        let moved = "// a\n// b\nstruct S {\n    func target() {}\n}\n"
        XCTAssertEqual(BookmarkLogic.relocatedLine(of: bookmark, in: moved), 4)
        // 多处命中取离原行号最近的
        let duplicated = "func target() {}\n\n\n\nfunc target() {}\n"
        XCTAssertEqual(BookmarkLogic.relocatedLine(of: bookmark, in: duplicated), 1)
        // 找不到 / 片段为空不编造
        XCTAssertNil(BookmarkLogic.relocatedLine(of: bookmark, in: "struct S {}\n"))
        let empty = EditorBookmark(
            id: UUID(), repoFullName: "a/b", branch: "main", path: "A.swift",
            line: 2, note: "", snippet: "", createdAt: Date())
        XCTAssertNil(BookmarkLogic.relocatedLine(of: empty, in: moved))
    }

    @MainActor
    func testBookmarkStoreToggleAndPersistence() {
        let suite = "outline-bookmark-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = BookmarkStore(defaults: defaults)
        XCTAssertTrue(store.toggleSpot(
            repoFullName: "a/b", branch: "main", path: "A.swift",
            line: 3, snippet: "func a() {}"))
        XCTAssertEqual(store.items.count, 1)

        // 新实例从同一 defaults 读回
        let reloaded = BookmarkStore(defaults: defaults)
        XCTAssertEqual(reloaded.items.map(\.line), [3])
        XCTAssertEqual(reloaded.items.first?.snippet, "func a() {}")

        XCTAssertFalse(store.toggleSpot(
            repoFullName: "a/b", branch: "main", path: "A.swift",
            line: 3, snippet: "func a() {}"))
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(BookmarkStore(defaults: defaults).items.isEmpty)
    }
}
