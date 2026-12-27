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

final class GistSettingsTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try d.decode(type, from: Data(json.utf8))
    }

    func testGistDecoding() throws {
        let gist = try decode(Gist.self, """
        {"id":"abc123","description":"demo","public":false,
         "files":{"a.swift":{"filename":"a.swift","language":"Swift","size":10,"content":"let x=1","truncated":false}},
         "owner":null,"html_url":"https://gist.github.com/abc123",
         "created_at":"2026-12-28T00:00:00Z","updated_at":"2026-12-28T01:00:00Z","comments":2}
        """)
        XCTAssertFalse(gist.isPublic)
        XCTAssertEqual(gist.sortedFiles.first?.content, "let x=1")
        XCTAssertEqual(gist.title, "demo")
    }

    func testMilestoneDecodingAndProgress() throws {
        let m = try decode(Milestone.self, """
        {"id":1,"number":3,"title":"v1.0","description":null,"state":"open",
         "open_issues":1,"closed_issues":3,"due_on":null,"html_url":null}
        """)
        XCTAssertTrue(m.isOpen)
        XCTAssertEqual(m.progress, 0.75, accuracy: 0.001)
    }

    func testLabelDecoding() throws {
        let label = try decode(IssueLabel.self, """
        {"id":9,"name":"bug","color":"d73a4a","description":"broken","default":true}
        """)
        XCTAssertEqual(label.isDefault, true)
        XCTAssertEqual(label.description, "broken")
    }

    func testTopicValidation() {
        XCTAssertTrue(InputValidation.isValidTopic("swift"))
        XCTAssertTrue(InputValidation.isValidTopic("ios-26"))
        XCTAssertFalse(InputValidation.isValidTopic("Swift"))
        XCTAssertFalse(InputValidation.isValidTopic("-swift"))
        XCTAssertFalse(InputValidation.isValidTopic("has space"))
        XCTAssertFalse(InputValidation.isValidTopic(""))
    }

    func testHexColorNormalization() {
        XCTAssertEqual(InputValidation.normalizedHexColor("#0E8A16"), "0e8a16")
        XCTAssertEqual(InputValidation.normalizedHexColor("d73a4a"), "d73a4a")
        XCTAssertNil(InputValidation.normalizedHexColor("red"))
        XCTAssertNil(InputValidation.normalizedHexColor("#12345"))
    }

    func testGistFilenameValidation() {
        XCTAssertTrue(InputValidation.isValidGistFilename("notes.md"))
        XCTAssertFalse(InputValidation.isValidGistFilename(""))
        XCTAssertFalse(InputValidation.isValidGistFilename("a/b.swift"))
    }
}
