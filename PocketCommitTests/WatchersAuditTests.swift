import XCTest
@testable import PocketCommit

final class WatchersAuditTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    // MARK: - 订阅者

    func testSubscribersDecodeAndMergeDedupes() throws {
        let page1 = try decoder().decode(
            [GitHubUser].self,
            from: Data(#"[{"id":1,"login":"alice","name":"Alice A"},{"id":2,"login":"bob"}]"#.utf8))
        let page2 = try decoder().decode(
            [GitHubUser].self,
            from: Data(#"[{"id":2,"login":"bob"},{"id":3,"login":"carol"}]"#.utf8))
        XCTAssertEqual(
            AudienceLogic.mergedUsers(page1, page2).map(\.login),
            ["alice", "bob", "carol"])
    }

    func testFilteredUsersByLoginAndName() throws {
        let users = try decoder().decode(
            [GitHubUser].self,
            from: Data(#"[{"id":1,"login":"alice","name":"Alice A"},{"id":2,"login":"bob","name":"张三"}]"#.utf8))
        XCTAssertEqual(AudienceLogic.filteredUsers(users, query: "").count, 2)
        XCTAssertEqual(
            AudienceLogic.filteredUsers(users, query: "ALI").map(\.login),
            ["alice"])
        XCTAssertEqual(
            AudienceLogic.filteredUsers(users, query: "张").map(\.login),
            ["bob"])
        XCTAssertTrue(
            AudienceLogic.filteredUsers(users, query: "nobody").isEmpty)
    }

    func testRepositoryDecodesSubscribersCount() throws {
        let json = """
        {"id":9,"name":"PocketCommit","full_name":"Liu-bits/PocketCommit",
         "owner":{"login":"Liu-bits"},"private":false,"stargazers_count":3,
         "watchers_count":3,"subscribers_count":1,
         "default_branch":"main","updated_at":"2026-12-27T08:00:00Z"}
        """
        let repo = try decoder().decode(
            Repository.self, from: Data(json.utf8))
        // subscribers_count 才是 Watch 人数，watchers_count 是星标别名
        XCTAssertEqual(repo.subscribersCount, 1)
        XCTAssertEqual(repo.stargazersCount, 3)
    }

    func testRepositoryWithoutSubscribersCountIsNil() throws {
        let json = """
        {"id":9,"name":"r","full_name":"a/r","owner":{"login":"a"},
         "private":false,"stargazers_count":0,"default_branch":"main",
         "updated_at":"2026-12-27T08:00:00Z"}
        """
        let repo = try decoder().decode(
            Repository.self, from: Data(json.utf8))
        XCTAssertNil(repo.subscribersCount)
    }

    // MARK: - 十一次审计回归：草稿导入校验与 App 内口径一致

    private func change(repo: String = "Liu-bits/PocketCommit",
                        branch: String = "main") -> DraftChange {
        DraftChange(repoFullName: repo, branch: branch,
                    baseHeadSHA: "abc123", kind: .modify, path: "a.txt",
                    content: "新内容", originalContent: "旧内容",
                    updatedAt: Date(timeIntervalSince1970: 1798416000))
    }

    func testDraftImportRejectsBadBranchNames() {
        // git 不认的分支名不能靠导入混进来，提交时才爆
        for bad in ["a b", "a~b", "a^b", "a:b", "a?b", "a*b", "a[b",
                    "feature.lock", "HEAD", "@", "a//b", "a@{b}",
                    ".hidden", "trailing.", " main", "main "] {
            XCTAssertFalse(
                DraftTransferLogic.isValid(change(branch: bad)),
                "分支 \(bad) 应被拒绝")
        }
        XCTAssertTrue(DraftTransferLogic.isValid(
            change(branch: "feature/login-fix")))
        XCTAssertTrue(DraftTransferLogic.isValid(change(branch: "main")))
    }

    func testDraftImportRejectsBadRepoNames() {
        for bad in ["../PocketCommit", "./PocketCommit", "-bad/repo",
                    "bad-/repo", "a--b/repo", "owner/.hidden",
                    "owner/repo.git", " owner/repo", "owner/repo "] {
            XCTAssertFalse(
                DraftTransferLogic.isValid(change(repo: bad)),
                "仓库 \(bad) 应被拒绝")
        }
        XCTAssertTrue(DraftTransferLogic.isValid(
            change(repo: "Liu-bits/PocketCommit")))
    }
}
