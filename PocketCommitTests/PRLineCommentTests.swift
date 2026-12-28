import XCTest
@testable import PocketCommit

final class PRLineCommentTests: XCTestCase {

    func testParseAssignsNewAndOldLineNumbers() {
        let patch = """
        @@ -10,3 +12,4 @@ func f()
         let a = 1
        -let b = 2
        +let b = 3
        +let c = 4
         let d = 5
        """
        let lines = PatchLineParser.parse(patch)
        XCTAssertEqual(lines.count, 6)
        XCTAssertEqual(lines[0].kind, .hunkHeader)
        XCTAssertFalse(lines[0].isCommentable)
        XCTAssertEqual(lines[1].commentTarget?.side, "RIGHT")
        XCTAssertEqual(lines[1].commentTarget?.line, 12)
        XCTAssertEqual(lines[2].commentTarget?.side, "LEFT")
        XCTAssertEqual(lines[2].commentTarget?.line, 11)
        XCTAssertEqual(lines[3].commentTarget?.line, 13)
        XCTAssertEqual(lines[4].commentTarget?.line, 14)
        XCTAssertEqual(lines[5].commentTarget?.line, 15)
    }

    func testSecondHunkResetsCounters() {
        let patch = "@@ -1 +1 @@\n-old\n+new\n@@ -100,2 +200,2 @@\n ctx\n+add"
        let lines = PatchLineParser.parse(patch)
        XCTAssertEqual(lines[1].commentTarget?.line, 1)
        XCTAssertEqual(lines[2].commentTarget?.line, 1)
        XCTAssertEqual(lines[4].commentTarget?.line, 200)
        XCTAssertEqual(lines[5].commentTarget?.line, 201)
    }

    func testNoNewlineMarkerNotCommentableAndDoesNotAdvance() {
        let patch = "@@ -1,2 +1,2 @@\n-old\n\\ No newline at end of file\n+new"
        let lines = PatchLineParser.parse(patch)
        XCTAssertEqual(lines[2].kind, .other)
        XCTAssertFalse(lines[2].isCommentable)
        XCTAssertEqual(lines[3].commentTarget?.line, 1)
    }

    func testPatchWithoutHunkHeaderHasNoCommentableLines() {
        let lines = PatchLineParser.parse("+added\n-removed\n context")
        XCTAssertTrue(lines.allSatisfy { !$0.isCommentable })
    }

    func testHunkStartsParsing() {
        XCTAssertEqual(PatchLineParser.hunkStarts("@@ -10,3 +12,4 @@ x")?.old, 10)
        XCTAssertEqual(PatchLineParser.hunkStarts("@@ -10,3 +12,4 @@ x")?.new, 12)
        XCTAssertEqual(PatchLineParser.hunkStarts("@@ -1 +1 @@")?.new, 1)
        XCTAssertNil(PatchLineParser.hunkStarts("@@ nonsense @@"))
    }

    func testCanSubmitValidation() {
        let line = PatchLineParser.parse("@@ -1 +1 @@\n+new")[1]
        XCTAssertTrue(PRLineCommentLogic.canSubmit(
            path: "a.swift", headSHA: "abc", line: line, body: " 好 "))
        XCTAssertFalse(PRLineCommentLogic.canSubmit(
            path: "", headSHA: "abc", line: line, body: "x"))
        XCTAssertFalse(PRLineCommentLogic.canSubmit(
            path: "a.swift", headSHA: "", line: line, body: "x"))
        XCTAssertFalse(PRLineCommentLogic.canSubmit(
            path: "a.swift", headSHA: "abc", line: line, body: "  \n "))
        let header = PatchLineParser.parse("@@ -1 +1 @@\n+new")[0]
        XCTAssertFalse(PRLineCommentLogic.canSubmit(
            path: "a.swift", headSHA: "abc", line: header, body: "x"))
    }
}
