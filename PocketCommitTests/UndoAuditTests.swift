import XCTest
@testable import PocketCommit

final class UndoAuditTests: XCTestCase {
    func testHintKeysFourStates() {
        func state(_ u: Bool, _ r: Bool) -> EditorUndoLogic.State {
            .init(canUndo: u, canRedo: r, undoActionName: "", redoActionName: "")
        }
        XCTAssertEqual(EditorUndoLogic.hintKey(state(true, true)), "可撤销，也可重做")
        XCTAssertEqual(EditorUndoLogic.hintKey(state(true, false)), "可撤销上一步编辑")
        XCTAssertEqual(EditorUndoLogic.hintKey(state(false, true)), "可重做已撤销的编辑")
        XCTAssertEqual(EditorUndoLogic.hintKey(state(false, false)), "暂无可撤销的编辑")
    }

    func testLabelKeysWithActionName() {
        let named = EditorUndoLogic.State(canUndo: true, canRedo: true,
                                          undoActionName: "输入", redoActionName: "删除")
        XCTAssertEqual(EditorUndoLogic.undoLabelKey(named), "撤销 %@")
        XCTAssertEqual(EditorUndoLogic.redoLabelKey(named), "重做 %@")
        let plain = EditorUndoLogic.State(canUndo: false, canRedo: false,
                                          undoActionName: "", redoActionName: "")
        XCTAssertEqual(EditorUndoLogic.undoLabelKey(plain), "撤销")
        XCTAssertEqual(EditorUndoLogic.redoLabelKey(plain), "重做")
    }

    func testBookmarkLongLineRelocates() {
        let long = String(repeating: "x", count: 200)
        let text = "第一行\n\(long)\n第三行"
        let snippet = BookmarkLogic.snippet(atLine: 2, in: text)
        XCTAssertEqual(snippet.count, BookmarkLogic.snippetLimit)
        let bookmark = EditorBookmark(id: UUID(), repoFullName: "a/b",
                                      branch: "main", path: "f.swift", line: 2,
                                      note: "", snippet: snippet, createdAt: Date())
        XCTAssertEqual(BookmarkLogic.relocatedLine(of: bookmark, in: "新行\n" + text), 3)
    }

    func testBookmarkShortLineDoesNotPrefixMatch() {
        let bookmark = EditorBookmark(id: UUID(), repoFullName: "a/b",
                                      branch: "main", path: "f.swift", line: 1,
                                      note: "", snippet: "let a", createdAt: Date())
        XCTAssertNil(BookmarkLogic.relocatedLine(of: bookmark, in: "let abc = 1"))
        XCTAssertEqual(BookmarkLogic.relocatedLine(of: bookmark, in: "x\n  let a  "), 2)
    }

    func testBookmarkLimitDropsOldestByDate() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        var list: [EditorBookmark] = (0..<BookmarkLogic.limit).map { i in
            EditorBookmark(id: UUID(), repoFullName: "a/b", branch: "main",
                           path: "f\(i).swift", line: 1, note: "", snippet: "",
                           createdAt: base.addingTimeInterval(Double(i)))
        }
        list.reverse()  // 故意乱序：最旧在前
        let result = BookmarkLogic.adding(
            repoFullName: "a/b", branch: "main", path: "new.swift", line: 1,
            note: "", snippet: "", to: list,
            now: base.addingTimeInterval(10_000))
        XCTAssertEqual(result.count, BookmarkLogic.limit)
        XCTAssertTrue(result.contains { $0.path == "new.swift" })
        XCTAssertFalse(result.contains { $0.path == "f0.swift" })
    }
}
