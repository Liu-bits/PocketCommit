import XCTest
@testable import PocketCommit

final class TopicsTests: XCTestCase {

    private func repo(id: Int, topics: [String]?) -> Repository {
        Repository(id: id, name: "r\(id)", fullName: "octocat/r\(id)",
                   owner: Repository.Owner(login: "octocat", avatarUrl: nil),
                   isPrivate: false, description: nil,
                   language: "Swift", stargazersCount: 1, forksCount: 0,
                   defaultBranch: "main",
                   updatedAt: Date(timeIntervalSince1970: 0),
                   htmlUrl: nil, homepage: nil, topics: topics,
                   archived: false, isFork: false, isTemplate: false)
    }

    func testNormalize() {
        XCTAssertEqual(TopicsLogic.normalize(" Machine Learning "),
                       "machine-learning")
        XCTAssertEqual(TopicsLogic.normalize("swift_ui"), "swift-ui")
        XCTAssertEqual(TopicsLogic.normalize("--ios--"), "ios")
        XCTAssertEqual(TopicsLogic.normalize("a  b"), "a-b")
        XCTAssertEqual(TopicsLogic.normalize(""), "")
    }

    func testIsValid() {
        XCTAssertTrue(TopicsLogic.isValid("swiftui"))
        XCTAssertTrue(TopicsLogic.isValid("machine-learning"))
        XCTAssertTrue(TopicsLogic.isValid("Machine Learning"))
        XCTAssertFalse(TopicsLogic.isValid(""))
        XCTAssertFalse(TopicsLogic.isValid("   "))
        XCTAssertFalse(TopicsLogic.isValid("中文话题"))
        // 非 ASCII 小写/数字字符 GitHub 不认，不能放行
        XCTAssertFalse(TopicsLogic.isValid("straße"))
        XCTAssertFalse(TopicsLogic.isValid("ios一"))
        XCTAssertFalse(TopicsLogic.isValid("a/b"))
        XCTAssertFalse(TopicsLogic.isValid(String(repeating: "a", count: 51)))
        XCTAssertTrue(TopicsLogic.isValid(String(repeating: "a", count: 50)))
    }

    func testQuery() {
        XCTAssertEqual(TopicsLogic.query(topic: "SwiftUI"), "topic:swiftui")
        XCTAssertEqual(TopicsLogic.query(topic: "ios", language: "Swift"),
                       "topic:ios language:Swift")
        // 含符号的语言名加引号
        XCTAssertEqual(TopicsLogic.query(topic: "game", language: "C++"),
                       "topic:game language:\"C++\"")
        XCTAssertEqual(TopicsLogic.query(topic: "ios", minStars: 100),
                       "topic:ios stars:>=100")
        XCTAssertEqual(TopicsLogic.query(topic: "ios", language: "",
                                         minStars: 0),
                       "topic:ios")
    }

    func testRelatedTopics() {
        let repos = [
            repo(id: 1, topics: ["ios", "swift", "swiftui"]),
            repo(id: 2, topics: ["ios", "swift"]),
            repo(id: 3, topics: ["ios", "apple"]),
            repo(id: 4, topics: nil),
            repo(id: 5, topics: ["IOS", "Swift"])
        ]
        // 排除当前话题 ios；swift 出现 3 次排第一，其余按名字
        XCTAssertEqual(TopicsLogic.relatedTopics(from: repos, excluding: "ios"),
                       ["swift", "apple", "swiftui"])
        XCTAssertEqual(TopicsLogic.relatedTopics(from: repos,
                                                 excluding: "ios", limit: 1),
                       ["swift"])
        XCTAssertEqual(TopicsLogic.relatedTopics(from: [], excluding: "ios"),
                       [])
    }

    func testMergedDedup() {
        let a = [repo(id: 1, topics: nil), repo(id: 2, topics: nil)]
        let b = [repo(id: 2, topics: nil), repo(id: 3, topics: nil)]
        XCTAssertEqual(TopicsLogic.merged(a, b).map(\.id), [1, 2, 3])
        XCTAssertEqual(TopicsLogic.merged([], b).map(\.id), [2, 3])
    }

    func testPopularCatalogValid() {
        XCTAssertFalse(TopicsLogic.popular.isEmpty)
        XCTAssertEqual(Set(TopicsLogic.popular).count,
                       TopicsLogic.popular.count)
        for topic in TopicsLogic.popular {
            XCTAssertTrue(TopicsLogic.isValid(topic), topic)
            XCTAssertEqual(TopicsLogic.normalize(topic), topic)
        }
    }
}
