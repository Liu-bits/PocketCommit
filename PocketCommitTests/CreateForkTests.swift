import XCTest
@testable import PocketCommit

final class LanguageStatsTests: XCTestCase {

    func testSlicesSortedByBytesDescending() {
        let slices = LanguageStats.slices(from: ["Swift": 300, "HTML": 100, "CSS": 200])
        XCTAssertEqual(slices.map(\.name), ["Swift", "CSS", "HTML"])
        XCTAssertEqual(slices[0].fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(slices[0].percentText, "50.0%")
        XCTAssertEqual(slices.reduce(0) { $0 + $1.fraction }, 1.0, accuracy: 0.0001)
    }

    func testEmptyAndZeroBytes() {
        XCTAssertTrue(LanguageStats.slices(from: [:]).isEmpty)
        XCTAssertTrue(LanguageStats.slices(from: ["Swift": 0]).isEmpty)
    }

    func testTinyFractionPercentText() {
        let slices = LanguageStats.slices(from: ["Swift": 100_000, "Shell": 10])
        XCTAssertEqual(slices.last?.percentText, "<0.1%")
    }

    func testKnownLanguageColor() {
        let slice = LanguageSlice(name: "Swift", bytes: 1, fraction: 1)
        XCTAssertEqual(slice.colorHex, "F05138")
        let unknown = LanguageSlice(name: "Brainfuck", bytes: 1, fraction: 1)
        XCTAssertEqual(unknown.colorHex, "8B949E")
    }
}

final class CreateValidationTests: XCTestCase {

    func testTitles() {
        XCTAssertTrue(InputValidation.isValidTitle("修复登录"))
        XCTAssertTrue(InputValidation.isValidTitle("  fix login  "))
        XCTAssertFalse(InputValidation.isValidTitle(""))
        XCTAssertFalse(InputValidation.isValidTitle("   \n "))
        XCTAssertFalse(InputValidation.isValidTitle(String(repeating: "a", count: 257)))
    }

    func testPullRequestBranches() {
        XCTAssertTrue(InputValidation.isValidPullRequestBranches(
            head: "feature/x", base: "main"))
        XCTAssertFalse(InputValidation.isValidPullRequestBranches(
            head: "main", base: "main"))
        XCTAssertFalse(InputValidation.isValidPullRequestBranches(head: "", base: "main"))
        XCTAssertFalse(InputValidation.isValidPullRequestBranches(head: "dev", base: ""))
    }
}

final class CreateForkDecodingTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    func testRepositoryForkAndTemplateFlags() throws {
        let json = """
        {"id":1,"name":"demo","full_name":"me/demo","owner":{"login":"me"},
         "private":false,"description":null,"language":"Swift",
         "stargazers_count":3,"forks_count":1,"default_branch":"main",
         "updated_at":"2026-12-28T00:00:00Z","fork":true,"is_template":true}
        """
        let repo = try decoder().decode(Repository.self, from: Data(json.utf8))
        XCTAssertEqual(repo.isFork, true)
        XCTAssertEqual(repo.isTemplate, true)
    }

    func testRepositoryWithoutForkFlags() throws {
        let json = """
        {"id":1,"name":"demo","full_name":"me/demo","owner":{"login":"me"},
         "private":true,"description":"d","language":null,
         "stargazers_count":0,"default_branch":"main",
         "updated_at":"2026-12-28T00:00:00Z"}
        """
        let repo = try decoder().decode(Repository.self, from: Data(json.utf8))
        XCTAssertNil(repo.isFork)
        XCTAssertNil(repo.isTemplate)
    }

    func testIssueAssigneesDecoding() throws {
        let json = """
        {"id":9,"number":2,"title":"bug","body":"x","state":"open","labels":[],
         "user":{"id":1,"login":"me"},"comments":0,
         "created_at":"2026-12-28T00:00:00Z","updated_at":"2026-12-28T00:00:00Z",
         "assignees":[{"id":2,"login":"alice"},{"id":3,"login":"bob"}]}
        """
        let issue = try decoder().decode(Issue.self, from: Data(json.utf8))
        XCTAssertEqual(issue.assignees?.map(\.login), ["alice", "bob"])
    }

    func testLanguagesDictionaryDecoding() throws {
        let json = #"{"Swift": 12345, "HTML": 678}"#
        let dict = try decoder().decode([String: Int].self, from: Data(json.utf8))
        XCTAssertEqual(dict["Swift"], 12345)
        XCTAssertEqual(LanguageStats.slices(from: dict).first?.name, "Swift")
    }
}
