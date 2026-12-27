import XCTest
@testable import PocketCommit

final class InputValidationTests: XCTestCase {

    func testRepositoryNames() {
        XCTAssertTrue(InputValidation.isValidRepositoryName("PocketCommit"))
        XCTAssertTrue(InputValidation.isValidRepositoryName("my-repo_2.0"))
        XCTAssertFalse(InputValidation.isValidRepositoryName(""))
        XCTAssertFalse(InputValidation.isValidRepositoryName("has space"))
        XCTAssertFalse(InputValidation.isValidRepositoryName(".hidden"))
        XCTAssertFalse(InputValidation.isValidRepositoryName("repo.git"))
        XCTAssertFalse(InputValidation.isValidRepositoryName("中文名"))
    }

    func testBranchNames() {
        XCTAssertTrue(InputValidation.isValidBranchName("main"))
        XCTAssertTrue(InputValidation.isValidBranchName("feature/login-fix"))
        XCTAssertTrue(InputValidation.isValidBranchName("release-1.0"))
        XCTAssertFalse(InputValidation.isValidBranchName(""))
        XCTAssertFalse(InputValidation.isValidBranchName("has space"))
        XCTAssertFalse(InputValidation.isValidBranchName("/leading"))
        XCTAssertFalse(InputValidation.isValidBranchName("trailing/"))
        XCTAssertFalse(InputValidation.isValidBranchName("a..b"))
        XCTAssertFalse(InputValidation.isValidBranchName("a~b"))
        XCTAssertFalse(InputValidation.isValidBranchName("a.lock"))
    }

    func testVariableNames() {
        XCTAssertTrue(InputValidation.isValidVariableName("API_URL"))
        XCTAssertTrue(InputValidation.isValidVariableName("_PRIVATE"))
        XCTAssertTrue(InputValidation.isValidVariableName("Var1"))
        XCTAssertFalse(InputValidation.isValidVariableName(""))
        XCTAssertFalse(InputValidation.isValidVariableName("1ABC"))
        XCTAssertFalse(InputValidation.isValidVariableName("GITHUB_TOKEN"))
        XCTAssertFalse(InputValidation.isValidVariableName("github_x"))
        XCTAssertFalse(InputValidation.isValidVariableName("has-dash"))
    }

    func testTagNames() {
        XCTAssertTrue(InputValidation.isValidTagName("v1.0.0"))
        XCTAssertTrue(InputValidation.isValidTagName("v0.0.1-beta"))
        XCTAssertFalse(InputValidation.isValidTagName("v 1"))
        XCTAssertFalse(InputValidation.isValidTagName(""))
    }
}

final class FeatureModelDecodingTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(json.utf8))
    }

    func testUserProfileDecoding() throws {
        let user = try decode(GitHubUser.self, """
        {"id": 1, "login": "octocat", "name": "The Octocat",
         "avatar_url": "https://github.com/images/error/octocat_happy.gif",
         "html_url": "https://github.com/octocat",
         "bio": "hi", "followers": 10, "following": 5,
         "public_repos": 8, "created_at": "2011-01-25T18:44:36Z"}
        """)
        XCTAssertEqual(user.login, "octocat")
        XCTAssertNotNil(user.avatarUrl)
        XCTAssertEqual(user.followers, 10)
        XCTAssertEqual(user.publicRepos, 8)
        XCTAssertNotNil(user.createdAt)
    }

    func testNotificationDecoding() throws {
        let items = try decode([GitHubNotification].self, """
        [{"id": "123", "unread": true, "reason": "subscribed",
          "updated_at": "2026-12-27T10:00:00Z",
          "subject": {"title": "Fix login", "type": "PullRequest",
                      "url": "https://api.github.com/repos/a/b/pulls/1"},
          "repository": {"id": 9, "name": "b", "full_name": "a/b",
                         "owner": {"login": "a", "avatar_url": null},
                         "private": false, "description": null, "language": "Swift",
                         "stargazers_count": 3, "forks_count": 1,
                         "default_branch": "main",
                         "updated_at": "2026-12-27T09:00:00Z",
                         "html_url": "https://github.com/a/b"}}]
        """)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].unread)
        XCTAssertEqual(items[0].subject.title, "Fix login")
        XCTAssertEqual(items[0].repository.fullName, "a/b")
        XCTAssertEqual(items[0].repository.forksCount, 1)
    }

    func testVariablesDecoding() throws {
        let resp = try decode(ActionsVariablesResponse.self, """
        {"total_count": 1, "variables": [
          {"name": "API_URL", "value": "https://example.com",
           "created_at": "2026-12-01T00:00:00Z",
           "updated_at": "2026-12-02T00:00:00Z"}]}
        """)
        XCTAssertEqual(resp.variables.first?.name, "API_URL")
        XCTAssertEqual(resp.variables.first?.value, "https://example.com")
    }

    func testCodeSearchDecoding() throws {
        let resp = try decode(CodeSearchResponse.self, """
        {"total_count": 1, "items": [
          {"name": "Auth.swift", "path": "Sources/Auth.swift", "sha": "abc",
           "html_url": "https://github.com/a/b/blob/main/Sources/Auth.swift",
           "repository": {"id": 9, "name": "b", "full_name": "a/b",
                          "owner": {"login": "a", "avatar_url": null},
                          "private": false, "description": null, "language": null,
                          "stargazers_count": 0, "default_branch": "main",
                          "updated_at": "2026-12-27T09:00:00Z", "html_url": null},
           "text_matches": [{"fragment": "func login() {}"}]}]}
        """)
        XCTAssertEqual(resp.items.first?.path, "Sources/Auth.swift")
        XCTAssertEqual(resp.items.first?.fragment, "func login() {}")
    }

    func testMergeResultDecoding() throws {
        let result = try decode(MergeResult.self, """
        {"sha": "deadbeef", "merged": true,
         "message": "Pull Request successfully merged"}
        """)
        XCTAssertTrue(result.merged)
        XCTAssertEqual(result.sha, "deadbeef")
    }

    func testReleaseDecodingWithBody() throws {
        let release = try decode(Release.self, """
        {"id": 5, "tag_name": "v1.0.0", "name": "1.0", "draft": false,
         "prerelease": true, "published_at": "2026-12-27T10:00:00Z",
         "body": "notes", "target_commitish": "main", "assets": []}
        """)
        XCTAssertEqual(release.body, "notes")
        XCTAssertEqual(release.targetCommitish, "main")
    }
}
