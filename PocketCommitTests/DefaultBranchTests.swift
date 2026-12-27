import XCTest
@testable import PocketCommit

final class DefaultBranchTests: XCTestCase {
    func testCanSwitchToExistingDifferentBranch() {
        XCTAssertTrue(InputValidation.canSwitchDefaultBranch(
            current: "main", target: "dev", available: ["main", "dev", "feature/x"]))
    }

    func testCannotSwitchToCurrentBranch() {
        XCTAssertFalse(InputValidation.canSwitchDefaultBranch(
            current: "main", target: "main", available: ["main", "dev"]))
    }

    func testCannotSwitchToMissingBranch() {
        XCTAssertFalse(InputValidation.canSwitchDefaultBranch(
            current: "main", target: "nope", available: ["main", "dev"]))
    }

    func testCannotSwitchToEmptyOrWithEmptyList() {
        XCTAssertFalse(InputValidation.canSwitchDefaultBranch(
            current: "main", target: "", available: ["main"]))
        XCTAssertFalse(InputValidation.canSwitchDefaultBranch(
            current: "main", target: "dev", available: []))
    }

    func testRepositoryDecodesDefaultBranch() throws {
        let json = """
        {"id":1,"name":"PocketCommit","full_name":"Liu-bits/PocketCommit",
         "owner":{"id":2,"login":"Liu-bits","avatar_url":"https://example.com/a.png"},
         "private":false,"html_url":"https://github.com/Liu-bits/PocketCommit",
         "description":null,"fork":false,"default_branch":"dev",
         "stargazers_count":1,"forks_count":0,"open_issues_count":0,
         "updated_at":"2026-12-28T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let repo = try decoder.decode(Repository.self, from: Data(json.utf8))
        XCTAssertEqual(repo.defaultBranch, "dev")
    }
}
