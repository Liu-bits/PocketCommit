import XCTest
@testable import PocketCommit

final class SearchExportAuditTests: XCTestCase {

    // MARK: 十二次审计回归（切片48-49）

    private func user(_ id: Int, _ login: String) -> GitHubUser {
        GitHubUser(id: id, login: login, name: nil, avatarUrl: nil,
                   htmlUrl: nil, bio: nil, company: nil, location: nil,
                   blog: nil, followers: nil, following: nil,
                   publicRepos: nil, createdAt: nil)
    }

    func testAdminFilterUnknownListDoesNotMislabelMembers() {
        let users = [user(1, "alice"), user(2, "bob")]
        // 管理员名单没拉到：普通成员筛选不能把所有人当普通成员
        let unknown = OrgMemberLogic.filtered(
            users, filter: .members, adminLogins: [], query: "",
            adminListKnown: false)
        XCTAssertEqual(unknown.count, 2)
        let unknownAdmins = OrgMemberLogic.filtered(
            users, filter: .admins, adminLogins: [], query: "ali",
            adminListKnown: false)
        XCTAssertEqual(unknownAdmins.map(\.login), ["alice"])
        // 名单已知时照常筛选
        let known = OrgMemberLogic.filtered(
            users, filter: .members, adminLogins: ["alice"], query: "")
        XCTAssertEqual(known.map(\.login), ["bob"])
    }

    func testHistoryAppendingSortsAndCapsTotal() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        func entry(_ repo: String, _ offset: TimeInterval) -> RepoStateHistoryEntry {
            RepoStateHistoryEntry(id: UUID(), repoFullName: repo,
                                  kind: .archived,
                                  date: base.addingTimeInterval(offset))
        }
        // 传入乱序也按日期最新在前
        let sorted = RepoStateHistoryLogic.appending(
            entry("a/b", 10), to: [entry("a/b", 0), entry("a/b", 20)])
        XCTAssertEqual(sorted.map(\.date),
                       [base.addingTimeInterval(20),
                        base.addingTimeInterval(10), base])
        // 合计上限
        var many: [RepoStateHistoryEntry] = []
        for index in 0..<450 {
            many.append(entry("o/r\(index)", TimeInterval(index)))
        }
        let capped = RepoStateHistoryLogic.appending(entry("o/new", 999), to: many)
        XCTAssertEqual(capped.count, RepoStateHistoryLogic.maxTotalEntries)
        XCTAssertEqual(capped.first?.repoFullName, "o/new")
    }

    func testObservedUsesLatestByDateNotArrayOrder() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        // 数组里旧的 madePrivate 在前、新的 madePublic 在后，
        // 当前公开应与最新记录一致，不生成发现型记录
        let entries = [
            RepoStateHistoryEntry(id: UUID(), repoFullName: "a/b",
                                  kind: .madePrivate, date: base),
            RepoStateHistoryEntry(id: UUID(), repoFullName: "a/b",
                                  kind: .madePublic,
                                  date: base.addingTimeInterval(100)),
        ]
        let observed = RepoStateHistoryLogic.observedEntries(
            repoFullName: "a/b", isPrivate: false, archived: false,
            entries: entries, now: base.addingTimeInterval(200))
        XCTAssertTrue(observed.isEmpty)
    }

    // MARK: 收藏搜索

    func testSavedSearchDedupScopeAndLimit() {
        var list = SavedSearchLogic.adding(scope: .repositories,
                                           query: " Swift ", to: [])
        XCTAssertEqual(list.first?.query, "Swift")
        list = SavedSearchLogic.adding(scope: .repositories,
                                       query: "swift", to: list)
        XCTAssertEqual(list.count, 1)
        // 同关键词不同范围是两条
        list = SavedSearchLogic.adding(scope: .code, query: "swift", to: list)
        XCTAssertEqual(list.count, 2)
        XCTAssertTrue(SavedSearchLogic.contains(
            scope: .code, query: " SWIFT ", in: list))
        list = SavedSearchLogic.removing(scope: .code, query: "swift", from: list)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(SavedSearchLogic.adding(scope: .users, query: "  ",
                                               to: list).count, 1)
        var many: [SavedSearch] = []
        for index in 0..<60 {
            many = SavedSearchLogic.adding(scope: .users,
                                           query: "u\(index)", to: many)
        }
        XCTAssertEqual(many.count, SavedSearchLogic.limit)
        XCTAssertEqual(many.first?.query, "u59")
    }

    @MainActor
    func testSavedSearchStoreRoundTrip() {
        let suite = "SearchExportAuditTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SavedSearchStore(defaults: defaults)
        store.toggle(scope: .issues, query: "is:open bug")
        XCTAssertEqual(store.items.count, 1)
        let reloaded = SavedSearchStore(defaults: defaults)
        XCTAssertEqual(reloaded.items.first?.query, "is:open bug")
        XCTAssertEqual(reloaded.items.first?.scope, .issues)
        store.toggle(scope: .issues, query: "is:open bug")
        XCTAssertTrue(store.items.isEmpty)
    }

    // MARK: 结果导出

    func testMarkdownExportEscapesAndFlattens() {
        let items = [
            SearchExportItem(title: "[WIP] fix\nthing", subtitle: "a/b #1",
                             url: "https://github.com/a/b/issues/1"),
            SearchExportItem(title: "no link", subtitle: nil, url: nil),
        ]
        let md = SearchExportLogic.markdown(
            scopeTitle: "Issue/PR", query: "is:open", items: items,
            date: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(md.contains("- [\\[WIP\\] fix thing]"
                                  + "(https://github.com/a/b/issues/1) — a/b #1"))
        XCTAssertTrue(md.contains("- no link"))
        XCTAssertTrue(md.hasPrefix("# Issue/PR: is:open"))
    }

    func testJSONExportAndFileName() throws {
        let items = [SearchExportItem(title: "a/b", subtitle: "Swift",
                                      url: "https://github.com/a/b")]
        let data = try XCTUnwrap(SearchExportLogic.json(
            scope: .repositories, query: "swift ui", items: items))
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["format"] as? String,
                       "pocketcommit-search-results")
        XCTAssertEqual(object["scope"] as? String, "repositories")
        XCTAssertEqual((object["items"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(SearchExportLogic.fileName(
            scope: .code, query: "language:swift 液态玻璃!", fileExtension: "md"),
            "pocketcommit-code-language-swift-液态玻璃.md")
        XCTAssertEqual(SearchExportLogic.fileName(
            scope: .users, query: "!!!", fileExtension: "json"),
            "pocketcommit-users-search.json")
    }

    func testExportItemsFromModels() throws {
        let repoJSON = """
        {"id":1,"name":"r","full_name":"octocat/r",
         "owner":{"login":"octocat","avatar_url":null},"private":false,
         "description":"demo","language":"Swift","stargazers_count":42,
         "forks_count":3,"default_branch":"main",
         "updated_at":"2026-12-28T00:00:00Z","html_url":null,
         "homepage":null,"topics":null,"archived":false}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let repo = try decoder.decode(Repository.self,
                                      from: Data(repoJSON.utf8))
        let repoItems = SearchExportLogic.items(repos: [repo])
        XCTAssertEqual(repoItems.first?.title, "octocat/r")
        XCTAssertEqual(repoItems.first?.url, "https://github.com/octocat/r")
        XCTAssertTrue(repoItems.first?.subtitle?.contains("★ 42") ?? false)

        let userItems = SearchExportLogic.items(users: [user(2, "hubot")])
        XCTAssertEqual(userItems.first?.url, "https://github.com/hubot")
        XCTAssertEqual(userItems.first?.subtitle, "@hubot")
    }
}
