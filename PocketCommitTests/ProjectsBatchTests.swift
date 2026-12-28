import XCTest
@testable import PocketCommit

final class ProjectsBatchTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type,
                                      _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    // MARK: - 项目看板解码

    func testProjectSummaryDecode() throws {
        let json = """
        {"id":"PVT_1","number":3,"title":"路线图","shortDescription":"v1",
         "url":"https://github.com/orgs/x/projects/3","closed":false,
         "public":true,"updatedAt":"2026-12-28T00:00:00Z",
         "items":{"totalCount":12}}
        """
        let p = try decode(ProjectSummary.self, json)
        XCTAssertEqual(p.displayTitle, "路线图")
        XCTAssertFalse(p.isClosed)
        XCTAssertEqual(p.isPublic, true)
        XCTAssertEqual(p.itemCount, 12)
    }

    func testProjectSummaryMissingFields() throws {
        let p = try decode(ProjectSummary.self, #"{"id":"PVT_2","number":5}"#)
        XCTAssertTrue(p.displayTitle.contains("#5"))
        XCTAssertEqual(p.itemCount, 0)
        XCTAssertFalse(p.isClosed)
    }

    func testProjectItemStatusAndKind() throws {
        let json = """
        {"id":"i1","type":"ISSUE","isArchived":false,
         "content":{"__typename":"Issue","number":7,"title":"修登录",
                    "state":"OPEN","url":"https://github.com/a/b/issues/7"},
         "fieldValues":{"nodes":[
           {"__typename":"ProjectV2ItemFieldSingleSelectValue",
            "name":"高","field":{"name":"Priority"}},
           {"__typename":"ProjectV2ItemFieldSingleSelectValue",
            "name":"进行中","field":{"name":"Status"}}]}}
        """
        let item = try decode(ProjectItem.self, json)
        XCTAssertEqual(item.statusName, "进行中")
        XCTAssertEqual(item.kindText, "Issue")
        XCTAssertEqual(item.numberText, "#7")
        XCTAssertFalse(item.isDoneState)
    }

    func testProjectItemDraftAndMerged() throws {
        let draft = try decode(ProjectItem.self, """
        {"id":"i2","type":"DRAFT_ISSUE",
         "content":{"__typename":"DraftIssue","title":"想法"},
         "fieldValues":{"nodes":[]}}
        """)
        XCTAssertFalse(draft.kindText.isEmpty)
        XCTAssertNotEqual(draft.kindText, "Issue")
        XCTAssertNil(draft.statusName)
        XCTAssertNil(draft.numberText)

        let pr = try decode(ProjectItem.self, """
        {"id":"i3","type":"PULL_REQUEST",
         "content":{"__typename":"PullRequest","number":9,"title":"feat",
                    "state":"MERGED"}}
        """)
        XCTAssertEqual(pr.kindText, "PR")
        XCTAssertTrue(pr.isDoneState)
    }

    private func item(_ id: String, status: String?,
                      archived: Bool = false) -> ProjectItem {
        let field = status.map {
            ProjectItem.FieldValue(
                typename: "ProjectV2ItemFieldSingleSelectValue",
                name: $0,
                field: ProjectItem.FieldValue.FieldRef(name: "Status"))
        }
        return ProjectItem(
            id: id, type: "ISSUE", isArchived: archived,
            content: ProjectItem.Content(
                typename: "Issue", number: 1, title: id,
                state: "OPEN", url: nil),
            fieldValues: ProjectItem.FieldValues(
                nodes: field.map { [$0] } ?? []))
    }

    func testColumnsOrderAndNoStatusLast() {
        let columns = ProjectBoardLogic.columns(from: [
            item("a", status: "已完成"),
            item("b", status: nil),
            item("c", status: "进行中"),
            item("d", status: "待办"),
            item("e", status: "自定义列"),
            item("f", status: "待办", archived: true),
        ])
        // 无状态列名走本地化，只断言它排最后
        XCTAssertEqual(Array(columns.map(\.name).dropLast()),
                       ["待办", "进行中", "已完成", "自定义列"])
        XCTAssertEqual(columns.last?.items.map(\.id), ["b"])
        // 已归档卡片不显示
        XCTAssertEqual(columns.first?.items.map(\.id), ["d"])
    }

    func testColumnsEnglishStatusOrder() {
        let columns = ProjectBoardLogic.columns(from: [
            item("a", status: "Done"),
            item("b", status: "Todo"),
            item("c", status: "In Progress"),
        ])
        XCTAssertEqual(columns.map(\.name),
                       ["Todo", "In Progress", "Done"])
    }

    func testProjectsSortedOpenFirst() throws {
        let old = try decode(ProjectSummary.self, """
        {"id":"1","title":"旧","closed":false,
         "updatedAt":"2026-12-01T00:00:00Z"}
        """)
        let new = try decode(ProjectSummary.self, """
        {"id":"2","title":"新","closed":false,
         "updatedAt":"2026-12-27T00:00:00Z"}
        """)
        let closed = try decode(ProjectSummary.self, """
        {"id":"3","title":"关","closed":true,
         "updatedAt":"2026-12-28T00:00:00Z"}
        """)
        XCTAssertEqual(ProjectBoardLogic.sorted([old, closed, new]).map(\.id),
                       ["2", "1", "3"])
    }

    // MARK: - 批量操作

    private func milestone(_ id: Int, open: Bool) -> Milestone {
        Milestone(id: id, number: id, title: "m\(id)", description: nil,
                  state: open ? "open" : "closed",
                  openIssues: 0, closedIssues: 0,
                  dueOn: nil, htmlUrl: nil)
    }

    func testBatchMilestoneTargets() {
        let selected = [milestone(1, open: true),
                        milestone(2, open: false),
                        milestone(3, open: true)]
        XCTAssertEqual(BatchLogic.milestonesToClose(selected).map(\.id),
                       [1, 3])
        XCTAssertEqual(BatchLogic.milestonesToReopen(selected).map(\.id),
                       [2])
    }

    func testBatchResultSummary() {
        XCTAssertTrue(BatchResult(succeeded: 3).summaryText.contains("3"))
        let mixed = BatchResult(succeeded: 2, failed: 1, skipped: 1)
        XCTAssertTrue(mixed.summaryText.contains("2"))
        XCTAssertTrue(mixed.summaryText.contains("1"))
        XCTAssertEqual(mixed.summaryText.components(separatedBy: "·").count, 3)
        XCTAssertEqual(mixed.total, 4)
    }

    func testPrunedAndToggledSelection() {
        XCTAssertEqual(BatchLogic.prunedSelection([1, 2, 9],
                                                  existing: [1, 2, 3]),
                       [1, 2])
        XCTAssertEqual(BatchLogic.toggledAll([1], all: [1, 2]), [1, 2])
        XCTAssertEqual(BatchLogic.toggledAll([1, 2], all: [1, 2]), [])
        XCTAssertEqual(BatchLogic.toggledAll(Set<Int>(), all: [Int]()), Set<Int>())
    }

    // MARK: - 归档 / 可见性影响

    func testRepoChangeImpacts() {
        for kind in [RepoChangeKind.makePublic, .makePrivate,
                     .archive, .unarchive] {
            XCTAssertFalse(kind.impacts.isEmpty)
            XCTAssertTrue(kind.impacts.allSatisfy { !$0.isEmpty })
            XCTAssertFalse(kind.title.isEmpty)
            XCTAssertFalse(kind.actionTitle.isEmpty)
        }
        // 只有改公开要求手输全名
        XCTAssertTrue(RepoChangeKind.makePublic.requiresTypedConfirmation)
        XCTAssertFalse(RepoChangeKind.makePrivate.requiresTypedConfirmation)
        XCTAssertFalse(RepoChangeKind.archive.requiresTypedConfirmation)
        // 改公开/改私有/归档影响至少三条，取消归档至少两条
        XCTAssertGreaterThanOrEqual(RepoChangeKind.makePublic.impacts.count, 3)
        XCTAssertGreaterThanOrEqual(RepoChangeKind.makePrivate.impacts.count, 3)
        XCTAssertGreaterThanOrEqual(RepoChangeKind.archive.impacts.count, 3)
        XCTAssertGreaterThanOrEqual(RepoChangeKind.unarchive.impacts.count, 2)
    }
}
