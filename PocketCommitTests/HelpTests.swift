import XCTest
@testable import PocketCommit

final class HelpTests: XCTestCase {
    private let identity: (String) -> String = { $0 }

    func testCatalogWellFormed() {
        let topics = HelpCatalog.topics
        XCTAssertGreaterThanOrEqual(topics.count, 12)
        XCTAssertEqual(Set(topics.map(\.id)).count, topics.count, "主题 id 不能重复")
        for topic in topics {
            XCTAssertFalse(topic.titleKey.isEmpty)
            XCTAssertFalse(topic.summaryKey.isEmpty)
            XCTAssertFalse(topic.bodyKey.isEmpty)
            XCTAssertFalse(topic.icon.isEmpty)
            XCTAssertFalse(topic.keywords.isEmpty)
        }
        for category in HelpCategory.allCases {
            XCTAssertFalse(HelpCatalog.topics(in: category).isEmpty,
                           "每个分类都要有主题：\(category.rawValue)")
        }
    }

    func testTopicLookup() {
        XCTAssertEqual(HelpCatalog.topic(id: "login")?.category, .gettingStarted)
        XCTAssertNil(HelpCatalog.topic(id: "不存在的主题"))
    }

    func testEmptyQueryReturnsAll() {
        XCTAssertEqual(
            HelpSearch.filter(HelpCatalog.topics, query: "  ", resolve: identity).count,
            HelpCatalog.topics.count)
    }

    func testSearchChineseKeyword() {
        let hits = HelpSearch.filter(HelpCatalog.topics, query: "登录", resolve: identity)
        XCTAssertTrue(hits.contains { $0.id == "login" })
    }

    func testSearchEnglishKeyword() {
        let hits = HelpSearch.filter(HelpCatalog.topics, query: "MERGE", resolve: identity)
        XCTAssertTrue(hits.contains { $0.id == "pulls" })
    }

    func testSearchMultipleTermsAreAnd() {
        let hits = HelpSearch.filter(HelpCatalog.topics, query: "下载 ipa", resolve: identity)
        XCTAssertTrue(hits.contains { $0.id == "actions" })
        XCTAssertFalse(hits.contains { $0.id == "login" })
    }

    func testSearchNoMatch() {
        XCTAssertTrue(
            HelpSearch.filter(HelpCatalog.topics, query: "不存在的词xyz", resolve: identity).isEmpty)
    }

    func testSearchUsesResolvedText() {
        // 模拟英文环境：resolve 把 key 换成英文，正文里的英文词也要能搜到
        let english: [String: String] = [
            HelpCatalog.topic(id: "login")!.bodyKey: "Sign in with the official page",
        ]
        let hits = HelpSearch.filter(HelpCatalog.topics, query: "official") {
            english[$0] ?? $0
        }
        XCTAssertTrue(hits.contains { $0.id == "login" })
    }

    func testGroupedKeepsCategoryOrderAndDropsEmpty() {
        let groups = HelpSearch.grouped(HelpCatalog.topics, query: "", resolve: identity)
        XCTAssertEqual(groups.map(\.category), HelpCategory.allCases)
        let only = HelpSearch.grouped(HelpCatalog.topics, query: "gist", resolve: identity)
        XCTAssertEqual(only.map(\.category), [.collaboration])
        XCTAssertTrue(only.first?.topics.contains { $0.id == "gist" } ?? false)
    }
}
