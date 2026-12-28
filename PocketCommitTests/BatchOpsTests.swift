import XCTest
@testable import PocketCommit

final class BatchOpsTests: XCTestCase {

    private let targets = [
        BatchTarget(number: 3, isOpen: true, labelNames: ["bug", "UI"]),
        BatchTarget(number: 1, isOpen: false, labelNames: ["Bug"]),
        BatchTarget(number: 2, isOpen: true, labelNames: []),
        BatchTarget(number: 4, isOpen: false, labelNames: ["docs"]),
    ]

    func testToggleAndSelectAll() {
        XCTAssertEqual(BatchIssueLogic.toggled([1], number: 2), [1, 2])
        XCTAssertEqual(BatchIssueLogic.toggled([1, 2], number: 1), [2])
        XCTAssertEqual(BatchIssueLogic.selectAllLoaded([3, 1, 3]), [1, 3])
    }

    func testStatePlanSkipsAlreadyInState() {
        // 关闭只调打开的（2、3），升序；已关闭的 1 跳过
        XCTAssertEqual(
            BatchIssueLogic.statePlan(targets: targets, selected: [1, 2, 3],
                                      action: .close), [2, 3])
        XCTAssertEqual(
            BatchIssueLogic.stateSkippedCount(
                targets: targets, selected: [1, 2, 3], action: .close), 1)
        // 重开只调已关闭的
        XCTAssertEqual(
            BatchIssueLogic.statePlan(targets: targets, selected: [1, 2, 4],
                                      action: .reopen), [1, 4])
        // 没选中的不进计划
        XCTAssertEqual(
            BatchIssueLogic.statePlan(targets: targets, selected: [],
                                      action: .close), [])
    }

    func testLabelPlansCaseInsensitive() {
        // 加 bug：3 已有、1 已有 Bug（大小写不敏感）跳过，只加 2
        XCTAssertEqual(
            BatchIssueLogic.addLabelPlan(targets: targets, selected: [1, 2, 3],
                                         label: "bug"), [2])
        // 移 bug：只有 1、3 真有
        XCTAssertEqual(
            BatchIssueLogic.removeLabelPlan(
                targets: targets, selected: [1, 2, 3], label: "BUG"), [1, 3])
        XCTAssertEqual(
            BatchIssueLogic.removeLabelPlan(
                targets: targets, selected: [2], label: "bug"), [])
    }

    func testLabelsPresentDedup() {
        XCTAssertEqual(
            BatchIssueLogic.labelsPresent(targets: targets,
                                          selected: [1, 3, 4]),
            ["bug", "docs", "UI"])
        XCTAssertEqual(
            BatchIssueLogic.labelsPresent(targets: targets, selected: [2]), [])
    }

    func testBatchOutcomeRemainingSelection() {
        var outcome = BatchOutcome(skipped: 1)
        outcome.succeeded = [2]
        outcome.failures = [(number: 3, message: "没权限")]
        XCTAssertFalse(outcome.allSucceeded)
        XCTAssertEqual(outcome.remainingSelection, [3])
        XCTAssertTrue(BatchOutcome().allSucceeded)
    }

    // MARK: - 通知批量

    private func repo(_ fullName: String) -> Repository {
        Repository(id: fullName.count, name: "r", fullName: fullName,
                   owner: Repository.Owner(login: "octocat", avatarUrl: nil),
                   isPrivate: false, description: nil, language: nil,
                   stargazersCount: 0, forksCount: 0, defaultBranch: "main",
                   updatedAt: Date(timeIntervalSince1970: 0),
                   htmlUrl: nil, homepage: nil, topics: nil,
                   archived: false, isFork: false, isTemplate: false)
    }

    private func note(_ id: String, unread: Bool,
                      repo fullName: String) -> GitHubNotification {
        GitHubNotification(
            id: id, unread: unread, reason: "mention",
            updatedAt: Date(timeIntervalSince1970: 0),
            subject: .init(title: "t\(id)", type: "Issue", url: nil),
            repository: repo(fullName))
    }

    func testUnreadIDsDedupAndSelected() {
        let items = [note("1", unread: true, repo: "a/x"),
                     note("2", unread: false, repo: "a/x"),
                     note("1", unread: true, repo: "a/x"),
                     note("3", unread: true, repo: "b/y")]
        XCTAssertEqual(BatchNotificationLogic.unreadIDs(in: items), ["1", "3"])
        XCTAssertEqual(
            BatchNotificationLogic.selectedUnreadIDs(
                items: items, selected: ["2", "3"]), ["3"])
        XCTAssertEqual(
            BatchNotificationLogic.unreadIDs(items: items,
                                             repositoryFullName: "a/x"), ["1"])
    }

    func testUnreadByRepository() {
        let items = [note("1", unread: true, repo: "a/x"),
                     note("2", unread: true, repo: "b/y"),
                     note("3", unread: true, repo: "a/x"),
                     note("4", unread: false, repo: "b/y")]
        let grouped = BatchNotificationLogic.unreadByRepository(items)
        XCTAssertEqual(grouped.map(\.repository), ["a/x", "b/y"])
        XCTAssertEqual(grouped.map(\.count), [2, 1])
    }

    func testApplyingRead() {
        let items = [note("1", unread: true, repo: "a/x"),
                     note("2", unread: true, repo: "a/x")]
        // 全部范围：保留行、只改标记；失败的 2 不动
        let all = BatchNotificationLogic.applyingRead(
            items: items, readIDs: ["1"], showAll: true)
        XCTAssertEqual(all.map(\.id), ["1", "2"])
        XCTAssertEqual(all.map(\.unread), [false, true])
        // 只看未读：成功的移出
        let unreadOnly = BatchNotificationLogic.applyingRead(
            items: items, readIDs: ["1"], showAll: false)
        XCTAssertEqual(unreadOnly.map(\.id), ["2"])
    }
}
