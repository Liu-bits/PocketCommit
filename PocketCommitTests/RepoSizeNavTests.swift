import XCTest
@testable import PocketCommit

final class RepoSizeNavTests: XCTestCase {
    func testCatalogOrderAndUniqueIDs() {
        let items = RepoSizeNavLogic.items
        XCTAssertEqual(items.count, 29)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        XCTAssertEqual(items.first?.id, "repo-size-summary")
        XCTAssertEqual(items.last?.id, "repo-size-submodule")
        // 瘦身建议在概览组、排在导出之后，与页面顺序一致
        XCTAssertEqual(items[3].titleKey, "瘦身建议")
        XCTAssertFalse(items.contains { $0.id == RepoSizeNavLogic.topID })
    }

    func testGroupsKeepFirstAppearanceOrder() {
        XCTAssertEqual(RepoSizeNavLogic.groups,
                       ["概览", "文件", "文件清单", "分布与体检"])
        XCTAssertEqual(RepoSizeNavLogic.items(inGroup: "概览").count, 4)
        XCTAssertEqual(RepoSizeNavLogic.items(inGroup: "不存在"), [])
        XCTAssertEqual(RepoSizeNavLogic.item(id: "repo-size-slimming")?
            .titleKey, "瘦身建议")
        XCTAssertNil(RepoSizeNavLogic.item(id: "nope"))
    }

    func testFilterByLocalizedTitle() {
        let titles = ["repo-size-slimming": "Slimming suggestions",
                      "repo-size-large": "Large files"]
        func title(_ item: RepoSizeNavLogic.Item) -> String {
            titles[item.id] ?? item.titleKey
        }
        XCTAssertEqual(RepoSizeNavLogic.filtered(
            query: "  ", localizedTitle: title).count, 29)
        XCTAssertEqual(RepoSizeNavLogic.filtered(
            query: "slimming", localizedTitle: title).map(\.id),
            ["repo-size-slimming"])
        XCTAssertEqual(RepoSizeNavLogic.filtered(
            query: "LARGE", localizedTitle: title).map(\.id),
            ["repo-size-large"])
        XCTAssertTrue(RepoSizeNavLogic.filtered(
            query: "不存在的段", localizedTitle: title).isEmpty)
    }

    func testEveryTitleKeyIsDistinctSection() {
        // 标题与段落 header 同名，目录里不该有两段同名
        let keys = RepoSizeNavLogic.items.map(\.titleKey)
        XCTAssertEqual(Set(keys).count, keys.count)
    }
}
