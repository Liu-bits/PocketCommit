import XCTest
@testable import PocketCommit

final class RepoDataLocaleFilesTests: XCTestCase {

    private func entry(_ path: String, _ size: Int? = 100,
                       type: String = "blob") -> TreeEntry {
        TreeEntry(path: path, type: type, sha: "sha-\(path)", size: size)
    }

    func testDataClassify() {
        XCTAssertEqual(RepoDataFilesLogic.classify(path: "data/users.CSV")?.0,
                       .tabular)
        XCTAssertEqual(RepoDataFilesLogic.classify(path: "data/events.jsonl")?.0,
                       .structured)
        XCTAssertEqual(RepoDataFilesLogic.classify(path: "map/city.geojson")?.0,
                       .geo)
        XCTAssertEqual(RepoDataFilesLogic.classify(path: "wh/fact.parquet")?.0,
                       .columnar)
        XCTAssertEqual(RepoDataFilesLogic.classify(path: "db/dump.sql")?.0,
                       .dump)
        XCTAssertEqual(RepoDataFilesLogic.classify(path: "nb/eda.ipynb")?.0,
                       .notebook)
        // 配置/源码/备份/文档不冒充数据；本地化 json 归本地化清单
        XCTAssertNil(RepoDataFilesLogic.classify(path: "config/app.yaml"))
        XCTAssertNil(RepoDataFilesLogic.classify(path: "src/main.swift"))
        XCTAssertNil(RepoDataFilesLogic.classify(path: "data/users.csv.bak"))
        XCTAssertNil(RepoDataFilesLogic.classify(path: "data/notes.md"))
        XCTAssertNil(RepoDataFilesLogic.classify(path: "locales/en.json"))
        XCTAssertNotNil(RepoDataFilesLogic.classify(path: "data/en.json"))
    }

    func testDataSummary() {
        let summary = RepoDataFilesLogic.summarize(entries: [
            entry("data/a.csv", 2_000_000),
            entry("data/b.csv", 500),
            entry("data/c.json", nil),
            entry("data/a.csv", 2_000_000),
            entry("node_modules/pkg/big.csv", 9_000_000),
            entry("src/main.swift", 1_000),
            entry("data", nil, type: "tree"),
        ])
        XCTAssertEqual(summary.fileCount, 3)
        XCTAssertEqual(summary.tabularCount, 2)
        XCTAssertEqual(summary.totalBytes, 2_000_500)
        XCTAssertEqual(summary.unknownSizeCount, 1)
        XCTAssertEqual(summary.vendoredExcluded, 1)
        XCTAssertEqual(summary.over1MBCount, 1)
        XCTAssertEqual(summary.over10MBCount, 0)
        XCTAssertEqual(summary.groups.first?.format, "csv")
        XCTAssertEqual(summary.largest.first?.path, "data/a.csv")
        XCTAssertNotNil(summary.percentOfProject)
    }

    func testLocaleClassify() {
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(
                path: "App/zh-Hans.lproj/Localizable.strings")?.locale,
            "zh-hans")
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(
                path: "App/Base.lproj/Localizable.strings")?.locale,
            nil)
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(path: "App/Localizable.xcstrings")?.format,
            "xcstrings")
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(
                path: "res/values-zh-rCN/strings.xml")?.locale,
            "zh-cn")
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(
                path: "res/values/strings.xml")?.locale,
            nil)
        // values-night 是限定符不是语言，但仍是 Android 字符串文件
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(
                path: "res/values-night/strings.xml")?.format,
            "android-xml")
        XCTAssertNil(RepoLocaleFilesLogic.classify(
            path: "res/layout/strings.xml"))
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(path: "l10n/app_zh_CN.arb")?.locale,
            "zh-CN")
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(path: "po/ja.po")?.locale, "ja")
        // my_app.po 的 app 不是语言
        XCTAssertNil(
            RepoLocaleFilesLogic.classify(path: "po/my_app.po")?.locale)
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(
                path: "src/messages_ja.properties")?.locale, "ja")
        XCTAssertNil(RepoLocaleFilesLogic.classify(
            path: "src/application.properties"))
        XCTAssertEqual(
            RepoLocaleFilesLogic.classify(path: "locales/zh-Hans.json")?.locale,
            "zh-Hans")
        XCTAssertNil(RepoLocaleFilesLogic.classify(path: "data/en.json"))
    }

    func testLocaleCodeValidation() {
        XCTAssertTrue(RepoLocaleFilesLogic.isLocaleCode("en"))
        XCTAssertTrue(RepoLocaleFilesLogic.isLocaleCode("zh-Hans"))
        XCTAssertTrue(RepoLocaleFilesLogic.isLocaleCode("es-419"))
        XCTAssertFalse(RepoLocaleFilesLogic.isLocaleCode("e"))
        XCTAssertFalse(RepoLocaleFilesLogic.isLocaleCode("english"))
        XCTAssertFalse(RepoLocaleFilesLogic.isLocaleCode("en-us-x"))
        XCTAssertFalse(RepoLocaleFilesLogic.isLocaleCode("123"))
    }

    func testLocaleSummary() {
        let summary = RepoLocaleFilesLogic.summarize(entries: [
            entry("App/zh-Hans.lproj/Localizable.strings", 300),
            entry("App/en.lproj/Localizable.strings", 200),
            entry("App/Localizable.xcstrings", 1_000),
            entry("locales/zh-Hans.json", 100),
            entry("locales/zh-Hans.json", 100),
            entry("node_modules/pkg/locales/fr.json", 500),
            entry("src/main.swift", 1_000),
        ])
        XCTAssertEqual(summary.fileCount, 4)
        XCTAssertEqual(summary.totalBytes, 1_600)
        XCTAssertEqual(summary.locales, ["en", "zh-hans"])
        XCTAssertEqual(summary.localeCount, 2)
        XCTAssertEqual(summary.unknownLocaleCount, 1)
        XCTAssertEqual(summary.vendoredExcluded, 1)
        XCTAssertEqual(summary.groups.first?.format, "xcstrings")
        XCTAssertEqual(summary.largest.first?.path,
                       "App/Localizable.xcstrings")
    }
}
