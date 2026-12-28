import XCTest
@testable import PocketCommit

final class LanguageLicenseTests: XCTestCase {

    private func repo(id: Int, language: String?, stars: Int,
                      forks: Int = 0) -> Repository {
        Repository(id: id, name: "r\(id)", fullName: "octocat/r\(id)",
                   owner: Repository.Owner(login: "octocat", avatarUrl: nil),
                   isPrivate: false, description: nil,
                   language: language, stargazersCount: stars,
                   forksCount: forks,
                   defaultBranch: "main",
                   updatedAt: Date(timeIntervalSince1970: 0),
                   htmlUrl: nil, homepage: nil, topics: nil,
                   archived: false, isFork: false, isTemplate: false)
    }

    func testNormalizeLanguage() {
        XCTAssertEqual(LanguagesLogic.normalize(" swift "), "Swift")
        XCTAssertEqual(LanguagesLogic.normalize("cpp"), "C++")
        XCTAssertEqual(LanguagesLogic.normalize("OBJC"), "Objective-C")
        XCTAssertEqual(LanguagesLogic.normalize("golang"), "Go")
        XCTAssertEqual(LanguagesLogic.normalize("jupyter   notebook"),
                       "Jupyter Notebook")
        // 不认识的保留原写法
        XCTAssertEqual(LanguagesLogic.normalize("Zig"), "Zig")
        XCTAssertEqual(LanguagesLogic.normalize(""), "")
    }

    func testValidLanguage() {
        XCTAssertTrue(LanguagesLogic.isValid("Swift"))
        XCTAssertTrue(LanguagesLogic.isValid("C++"))
        XCTAssertTrue(LanguagesLogic.isValid("Objective-C"))
        XCTAssertTrue(LanguagesLogic.isValid("F#"))
        XCTAssertFalse(LanguagesLogic.isValid(""))
        XCTAssertFalse(LanguagesLogic.isValid("   "))
        XCTAssertFalse(LanguagesLogic.isValid("123"))
        XCTAssertFalse(LanguagesLogic.isValid("a/b"))
        XCTAssertFalse(LanguagesLogic.isValid(
            String(repeating: "a", count: 31)))
        for name in LanguagesLogic.popular {
            XCTAssertTrue(LanguagesLogic.isValid(name), name)
        }
        XCTAssertEqual(Set(LanguagesLogic.popular).count,
                       LanguagesLogic.popular.count)
    }

    func testLanguageQuery() {
        XCTAssertEqual(LanguagesLogic.query(language: "swift"),
                       "language:Swift")
        // 含符号/空格的语言名加引号
        XCTAssertEqual(LanguagesLogic.query(language: "C++"),
                       "language:\"C++\"")
        XCTAssertEqual(LanguagesLogic.query(language: "Objective-C"),
                       "language:\"Objective-C\"")
        XCTAssertEqual(LanguagesLogic.query(language: "Go", minStars: 1000),
                       "language:Go stars:>=1000")
        XCTAssertEqual(LanguagesLogic.query(language: "Go", minStars: 0),
                       "language:Go")
    }

    func testStatsSummarize() {
        let repos = [
            repo(id: 1, language: "Swift", stars: 100, forks: 10),
            repo(id: 2, language: "Swift", stars: 300, forks: 30),
            repo(id: 3, language: "Kotlin", stars: 200, forks: 20),
            repo(id: 4, language: nil, stars: 400, forks: 40)
        ]
        let stats = LanguageRepoStats.summarize(repos)
        XCTAssertEqual(stats.count, 4)
        XCTAssertEqual(stats.totalStars, 1000)
        XCTAssertEqual(stats.totalForks, 100)
        XCTAssertEqual(stats.averageStars, 250, accuracy: 0.001)
        // 偶数个取中间两数平均 (200+300)/2
        XCTAssertEqual(stats.medianStars, 250, accuracy: 0.001)
        XCTAssertEqual(stats.primaryLanguages.map(\.name),
                       ["Swift", "Kotlin"])
        XCTAssertEqual(stats.primaryLanguages.first?.count, 2)

        let odd = LanguageRepoStats.summarize([
            repo(id: 1, language: "Go", stars: 5),
            repo(id: 2, language: "Go", stars: 15),
            repo(id: 3, language: "Go", stars: 10)
        ])
        XCTAssertEqual(odd.medianStars, 10, accuracy: 0.001)

        let empty = LanguageRepoStats.summarize([])
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(empty.averageStars, 0, accuracy: 0.001)
        XCTAssertTrue(empty.primaryLanguages.isEmpty)
    }

    func testLicenseSummaryDecoding() throws {
        let json = """
        {"id":1,"name":"r","full_name":"octocat/r",
         "owner":{"login":"octocat","avatar_url":null},
         "private":false,"description":null,"language":"Swift",
         "stargazers_count":1,"forks_count":0,"default_branch":"main",
         "updated_at":"2026-12-28T00:00:00Z","html_url":null,
         "homepage":null,"topics":[],"archived":false,"fork":false,
         "is_template":false,
         "license":{"key":"mit","name":"MIT License","spdx_id":"MIT",
                    "url":"https://api.github.com/licenses/mit",
                    "node_id":"MDc6TGljZW5zZW1pdA=="}}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Repository.self,
                                         from: Data(json.utf8))
        XCTAssertEqual(decoded.license?.spdxId, "MIT")
        XCTAssertTrue(decoded.license?.isRecognized == true)

        let unrecognized = RepoLicenseSummary(
            key: "other", name: "Other", spdxId: "NOASSERTION",
            url: nil, nodeId: nil)
        XCTAssertFalse(unrecognized.isRecognized)
        let missing = RepoLicenseSummary(key: nil, name: nil, spdxId: nil,
                                         url: nil, nodeId: nil)
        XCTAssertFalse(missing.isRecognized)
    }

    func testLicenseFileAndCatalogDecoding() throws {
        let body = Data("MIT License\n".utf8).base64EncodedString()
        let fileJSON = """
        {"name":"LICENSE","path":"LICENSE","sha":"abc",
         "html_url":"https://github.com/octocat/r/blob/main/LICENSE",
         "download_url":"https://raw.githubusercontent.com/octocat/r/main/LICENSE",
         "content":"\(body)","encoding":"base64",
         "license":{"key":"mit","name":"MIT License","spdx_id":"MIT",
                    "url":null,"node_id":null}}
        """
        let file = try JSONDecoder().decode(RepoLicenseFile.self,
                                            from: Data(fileJSON.utf8))
        XCTAssertEqual(file.decodedText, "MIT License\n")
        XCTAssertEqual(file.path, "LICENSE")

        let catalogJSON = """
        {"key":"agpl-3.0","name":"GNU Affero General Public License v3.0",
         "spdx_id":"AGPL-3.0","description":"desc","implementation":"impl",
         "permissions":["commercial-use","modifications"],
         "conditions":["disclose-source","network-use-disclose"],
         "limitations":["liability","warranty"],
         "body":"full text","html_url":"https://choosealicense.com/licenses/agpl-3.0/",
         "featured":true}
        """
        let catalog = try JSONDecoder().decode(
            LicenseCatalogEntry.self, from: Data(catalogJSON.utf8))
        XCTAssertEqual(catalog.spdxId, "AGPL-3.0")
        XCTAssertEqual(catalog.permissions?.count, 2)
        XCTAssertEqual(catalog.featured, true)
    }

    func testLicenseLogic() {
        // base64 带换行也能解
        let encoded = Data("hello license".utf8).base64EncodedString()
        let wrapped = String(encoded.prefix(4)) + "\n"
            + String(encoded.dropFirst(4))
        XCTAssertEqual(LicenseLogic.decodeContent(wrapped,
                                                  encoding: "base64"),
                       "hello license")
        XCTAssertNil(LicenseLogic.decodeContent(nil, encoding: "base64"))
        XCTAssertNil(LicenseLogic.decodeContent("", encoding: "base64"))
        XCTAssertNil(LicenseLogic.decodeContent(encoded, encoding: "none"))
        XCTAssertNil(LicenseLogic.decodeContent("!!!not-base64!!!",
                                                encoding: "base64"))

        // 词条人话 key：认得出给 key，认不出 nil（界面原样显示）
        XCTAssertNotNil(LicenseLogic.termKey(for: "commercial-use"))
        XCTAssertNotNil(LicenseLogic.termKey(for: "network-use-disclose"))
        XCTAssertNotNil(LicenseLogic.termKey(for: "same-license--file"))
        XCTAssertNil(LicenseLogic.termKey(for: "unknown-term"))
        XCTAssertNil(LicenseLogic.termKey(for: ""))
    }
}
