import XCTest
@testable import PocketCommit

final class AutoMergeCleanupTests: XCTestCase {

    // MARK: 自动合并

    func testAutoMergeRequestDecode() throws {
        let json = """
        {"enabledAt":"2026-12-28T00:00:00Z",
         "enabledBy":{"login":"octocat"},
         "mergeMethod":"SQUASH",
         "commitHeadline":"feat: x (#1)","commitBody":null}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let request = try decoder.decode(
            AutoMergeRequest.self, from: Data(json.utf8))
        XCTAssertEqual(request.enabledBy?.login, "octocat")
        XCTAssertEqual(request.mergeMethod, "SQUASH")
        XCTAssertEqual(request.commitHeadline, "feat: x (#1)")
        XCTAssertNil(request.commitBody)
        XCTAssertNotNil(request.enabledAt)
    }

    func testAutoMergeMethodLabels() {
        XCTAssertNotNil(AutoMergeLogic.methodLabel("MERGE"))
        XCTAssertNotNil(AutoMergeLogic.methodLabel("squash"))
        XCTAssertNotNil(AutoMergeLogic.methodLabel("REBASE"))
        // 未知枚举原样显示，不猜
        XCTAssertEqual(AutoMergeLogic.methodLabel("FAST_FORWARD"),
                       "FAST_FORWARD")
        XCTAssertNil(AutoMergeLogic.methodLabel(nil))
        XCTAssertNil(AutoMergeLogic.methodLabel(""))
        XCTAssertEqual(AutoMergeLogic.graphQLMethod("squash"), "SQUASH")
        XCTAssertEqual(AutoMergeLogic.graphQLMethod("rebase"), "REBASE")
        XCTAssertEqual(AutoMergeLogic.graphQLMethod("merge"), "MERGE")
        XCTAssertEqual(AutoMergeLogic.graphQLMethod("别的"), "MERGE")
    }

    func testCanEnableAutoMerge() {
        XCTAssertTrue(AutoMergeLogic.canEnable(
            isOpen: true, isDraft: false,
            repoAllowsAutoMerge: true, alreadyEnabled: false))
        // 仓库设置读不到不拦，交给 GitHub 拒绝
        XCTAssertTrue(AutoMergeLogic.canEnable(
            isOpen: true, isDraft: false,
            repoAllowsAutoMerge: nil, alreadyEnabled: false))
        XCTAssertFalse(AutoMergeLogic.canEnable(
            isOpen: true, isDraft: false,
            repoAllowsAutoMerge: false, alreadyEnabled: false))
        XCTAssertFalse(AutoMergeLogic.canEnable(
            isOpen: true, isDraft: true,
            repoAllowsAutoMerge: true, alreadyEnabled: false))
        XCTAssertFalse(AutoMergeLogic.canEnable(
            isOpen: false, isDraft: false,
            repoAllowsAutoMerge: true, alreadyEnabled: false))
        XCTAssertFalse(AutoMergeLogic.canEnable(
            isOpen: true, isDraft: false,
            repoAllowsAutoMerge: true, alreadyEnabled: true))
    }

    func testRepositoryMergeSettingsDecode() throws {
        let json = """
        {"id":1,"name":"r","full_name":"o/r",
         "owner":{"login":"o","avatar_url":null},"private":false,
         "description":null,"language":null,"stargazers_count":0,
         "forks_count":0,"default_branch":"main",
         "updated_at":"2026-12-28T00:00:00Z","html_url":null,
         "homepage":null,"topics":[],"archived":false,"fork":false,
         "is_template":false,"allow_auto_merge":true,
         "delete_branch_on_merge":false}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let repo = try decoder.decode(Repository.self, from: Data(json.utf8))
        XCTAssertEqual(repo.allowAutoMerge, true)
        XCTAssertEqual(repo.deleteBranchOnMerge, false)
    }

    func testPullRequestNodeIDDecode() throws {
        let json = """
        {"id":1,"number":2,"title":"t","body":null,"state":"open",
         "draft":false,"user":null,
         "head":{"ref":"feat","sha":"abc","label":"o:feat"},
         "base":{"ref":"main","sha":"def","label":"o:main"},
         "created_at":"2026-12-28T00:00:00Z",
         "updated_at":"2026-12-28T00:00:00Z","html_url":null,
         "labels":[],"assignees":[],"milestone":null,"locked":false,
         "active_lock_reason":null,"node_id":"PR_kwDO123"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let pr = try decoder.decode(PullRequest.self, from: Data(json.utf8))
        XCTAssertEqual(pr.nodeId, "PR_kwDO123")
    }

    // MARK: 已合并分支清理

    private func branch(_ name: String, protected: Bool = false) -> Branch {
        Branch(name: name,
               commit: Branch.CommitRef(sha: "sha-\(name)"),
               protected: protected)
    }

    func testCandidatesExcludeDefaultAndCurrent() {
        let items = BranchCleanupLogic.candidates(
            branches: [branch("main"), branch("feat"), branch("dev"),
                       branch("release", protected: true)],
            defaultBranch: "main", currentBranch: "dev")
        XCTAssertEqual(items.map(\.name), ["feat", "release"])
        XCTAssertEqual(items.last?.isProtected, true)
    }

    func testMergedStateFromAhead() {
        XCTAssertEqual(BranchCleanupLogic.state(aheadBy: 0), .merged)
        XCTAssertEqual(BranchCleanupLogic.state(aheadBy: 3),
                       .unmerged(ahead: 3))
    }

    func testDeletableAndSorting() {
        var merged = BranchCleanupItem(name: "a", sha: "1", isProtected: false)
        merged.state = .merged
        var protectedMerged = BranchCleanupItem(
            name: "b", sha: "2", isProtected: true)
        protectedMerged.state = .merged
        var unmerged = BranchCleanupItem(name: "c", sha: "3", isProtected: false)
        unmerged.state = .unmerged(ahead: 2)
        let unknown = BranchCleanupItem(name: "d", sha: "4", isProtected: false)
        XCTAssertTrue(merged.isDeletable)
        XCTAssertFalse(protectedMerged.isDeletable)
        XCTAssertFalse(unmerged.isDeletable)
        XCTAssertEqual(
            BranchCleanupLogic.sorted([unknown, unmerged, protectedMerged, merged])
                .map(\.name),
            ["a", "b", "c", "d"])
    }

    func testPrunedSelectionAndSummary() {
        var merged = BranchCleanupItem(name: "a", sha: "1", isProtected: false)
        merged.state = .merged
        var unmerged = BranchCleanupItem(name: "b", sha: "2", isProtected: false)
        unmerged.state = .unmerged(ahead: 1)
        XCTAssertEqual(
            BranchCleanupLogic.prunedSelection(["a", "b", "gone"],
                                              items: [merged, unmerged]),
            ["a"])
        XCTAssertTrue(BranchCleanupLogic.summaryText(deleted: 2, failed: 0)
            .contains("2"))
        let mixed = BranchCleanupLogic.summaryText(deleted: 1, failed: 1)
        XCTAssertTrue(mixed.contains("1"))
    }
}
