import XCTest
@testable import PocketCommit

final class DiffEngineTests: XCTestCase {

    func testIdenticalTextProducesNoDiff() {
        let lines = DiffEngine.diff(original: "a\nb\nc", new: "a\nb\nc")
        XCTAssertTrue(lines.isEmpty)
        let stats = DiffEngine.stats(original: "a\nb", new: "a\nb")
        XCTAssertEqual(stats.added, 0)
        XCTAssertEqual(stats.removed, 0)
    }

    func testNewFileIsAllAdded() {
        let lines = DiffEngine.diff(original: nil, new: "one\ntwo")
        XCTAssertEqual(lines.map(\.kind), [.added, .added])
        XCTAssertEqual(lines.map(\.text), ["one", "two"])
    }

    func testDeletedFileIsAllRemoved() {
        let lines = DiffEngine.diff(original: "one\ntwo", new: nil)
        XCTAssertEqual(lines.map(\.kind), [.removed, .removed])
    }

    func testModifiedLineShowsRemovedAndAdded() {
        let lines = DiffEngine.diff(original: "a\nold\nc", new: "a\nnew\nc")
        XCTAssertTrue(lines.contains { $0.kind == .removed && $0.text == "old" })
        XCTAssertTrue(lines.contains { $0.kind == .added && $0.text == "new" })
        XCTAssertTrue(lines.contains { $0.kind == .context && $0.text == "a" })
        let stats = DiffEngine.stats(original: "a\nold\nc", new: "a\nnew\nc")
        XCTAssertEqual(stats.added, 1)
        XCTAssertEqual(stats.removed, 1)
    }

    func testFarContextIsCollapsed() {
        let old = (1...30).map { "line\($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "line15", with: "changed15")
        let lines = DiffEngine.diff(original: old, new: new)
        // 变更附近只留 3 行上下文，远处折叠成省略行
        XCTAssertLessThan(lines.count, 15)
        XCTAssertTrue(lines.contains { $0.text.contains("⋯") })
        XCTAssertTrue(lines.contains { $0.kind == .added && $0.text == "changed15" })
    }

    func testLargeFileFallsBackWithoutHanging() {
        let old = (1...1000).map { "a\($0)" }.joined(separator: "\n")
        let new = (1...1000).map { "b\($0)" }.joined(separator: "\n")
        let lines = DiffEngine.diff(original: old, new: new)
        XCTAssertEqual(lines.filter { $0.kind == .removed }.count, 1000)
        XCTAssertEqual(lines.filter { $0.kind == .added }.count, 1000)
    }
}
