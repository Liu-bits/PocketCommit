import XCTest
@testable import PocketCommit

final class DraftChangeTests: XCTestCase {

    private func sample(kind: DraftChange.Kind = .modify) -> DraftChange {
        DraftChange(repoFullName: "Liu-bits/PocketCommit",
                    branch: "main",
                    baseHeadSHA: "abc123",
                    kind: kind,
                    path: "PocketCommit/App/Theme.swift",
                    originalPath: kind == .rename ? "Old.swift" : nil,
                    content: kind == .delete ? nil : "import SwiftUI",
                    originalContent: "import Foundation",
                    updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testCodableRoundTrip() throws {
        for kind in [DraftChange.Kind.create, .modify, .delete, .rename, .copy] {
            let original = sample(kind: kind)
            let data = try JSONEncoder().encode(original)
            let decoded = try JSONDecoder().decode(DraftChange.self, from: data)
            XCTAssertEqual(decoded, original, "kind \(kind) round trip failed")
        }
    }

    func testArrayRoundTripLikeDraftStore() throws {
        let changes = [sample(kind: .create), sample(kind: .delete)]
        let data = try JSONEncoder().encode(changes)
        let decoded = try JSONDecoder().decode([DraftChange].self, from: data)
        XCTAssertEqual(decoded, changes)
    }

    func testKindRawValuesAreStable() {
        // 草稿落盘靠 rawValue，改名会让旧草稿解不出来
        XCTAssertEqual(DraftChange.Kind.create.rawValue, "create")
        XCTAssertEqual(DraftChange.Kind.modify.rawValue, "modify")
        XCTAssertEqual(DraftChange.Kind.delete.rawValue, "delete")
        XCTAssertEqual(DraftChange.Kind.rename.rawValue, "rename")
        XCTAssertEqual(DraftChange.Kind.copy.rawValue, "copy")
    }

    func testDestructiveKinds() {
        XCTAssertTrue(sample(kind: .delete).isDestructive)
        XCTAssertTrue(sample(kind: .rename).isDestructive)
        XCTAssertFalse(sample(kind: .create).isDestructive)
        XCTAssertFalse(sample(kind: .modify).isDestructive)
        XCTAssertFalse(sample(kind: .copy).isDestructive)
    }
}
