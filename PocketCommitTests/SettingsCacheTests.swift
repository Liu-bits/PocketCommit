import XCTest
@testable import PocketCommit

final class SettingsCacheTests: XCTestCase {

    private var fullSnapshot: SettingsSnapshot {
        SettingsSnapshot(themeMode: "dark", languageMode: "en",
                         editorFontSize: 16, showsWhitespace: true,
                         showLastCommit: true)
    }

    // MARK: 设置导出/导入

    func testSettingsRoundTrip() throws {
        let now = Date(timeIntervalSince1970: 1_798_416_000)
        let data = try XCTUnwrap(
            SettingsTransferLogic.encode(fullSnapshot, now: now))
        let bundle = try SettingsTransferLogic.decode(data)
        XCTAssertEqual(bundle.format, "pocketcommit-settings")
        XCTAssertEqual(bundle.version, 1)
        XCTAssertEqual(bundle.exportedAt, now)
        XCTAssertEqual(bundle.settings, fullSnapshot)
        XCTAssertTrue(SettingsTransferLogic.fileName(now: now)
            .hasPrefix("pocketcommit-settings-"))
        XCTAssertTrue(SettingsTransferLogic.fileName(now: now)
            .hasSuffix(".json"))
    }

    func testSettingsDecodeRejectsBadFiles() {
        // 不是 JSON / 格式名不对
        XCTAssertThrowsError(
            try SettingsTransferLogic.decode(Data("hello".utf8))) {
            XCTAssertEqual($0 as? SettingsTransferError, .notSettingsFile)
        }
        // 版本太新
        let future = """
        {"format":"pocketcommit-settings","version":99,
         "exportedAt":"2026-12-28T00:00:00Z",
         "settings":{"themeMode":"dark"}}
        """
        XCTAssertThrowsError(
            try SettingsTransferLogic.decode(Data(future.utf8))) {
            XCTAssertEqual($0 as? SettingsTransferError,
                           .unsupportedVersion(99))
        }
        // 空设置
        let empty = """
        {"format":"pocketcommit-settings","version":1,
         "exportedAt":"2026-12-28T00:00:00Z","settings":{}}
        """
        XCTAssertThrowsError(
            try SettingsTransferLogic.decode(Data(empty.utf8))) {
            XCTAssertEqual($0 as? SettingsTransferError, .empty)
        }
        // 主题值不合法整包拒绝
        let badTheme = """
        {"format":"pocketcommit-settings","version":1,
         "exportedAt":"2026-12-28T00:00:00Z",
         "settings":{"themeMode":"purple"}}
        """
        XCTAssertThrowsError(
            try SettingsTransferLogic.decode(Data(badTheme.utf8))) { error in
            guard case .invalidField = error as? SettingsTransferError
            else { return XCTFail("应报字段不合法") }
        }
        // 字号离谱拒绝，超范围但合理的值夹回范围
        let badSize = """
        {"format":"pocketcommit-settings","version":1,
         "exportedAt":"2026-12-28T00:00:00Z",
         "settings":{"editorFontSize":-3}}
        """
        XCTAssertThrowsError(
            try SettingsTransferLogic.decode(Data(badSize.utf8)))
        let bigSize = """
        {"format":"pocketcommit-settings","version":1,
         "exportedAt":"2026-12-28T00:00:00Z",
         "settings":{"editorFontSize":30}}
        """
        XCTAssertEqual(
            try? SettingsTransferLogic.decode(Data(bigSize.utf8))
                .settings.editorFontSize,
            AppSettings.editorFontSizeRange.upperBound)
    }

    func testSettingsPartialAndChangedFields() throws {
        // 老包只有主题：其余字段缺失保持本机现值
        let partial = """
        {"format":"pocketcommit-settings","version":1,
         "exportedAt":"2026-12-28T00:00:00Z",
         "settings":{"themeMode":"light"}}
        """
        let bundle = try SettingsTransferLogic.decode(Data(partial.utf8))
        XCTAssertNil(bundle.settings.languageMode)
        let changed = SettingsTransferLogic.changedFields(
            from: fullSnapshot, to: bundle.settings)
        XCTAssertEqual(changed, [.themeMode])
        // 与本机一样则无改动
        XCTAssertTrue(SettingsTransferLogic.changedFields(
            from: fullSnapshot, to: fullSnapshot).isEmpty)
    }

    @MainActor
    func testSettingsApplyOnlyPresentFields() throws {
        let suite = "SettingsCacheTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, appliesLanguage: false)
        settings.themeMode = .light
        settings.editorFontSize = 14

        let incoming = SettingsSnapshot(themeMode: "dark",
                                        showsWhitespace: true,
                                        showLastCommit: true)
        let changed = SettingsTransferLogic.apply(
            incoming, to: settings, defaults: defaults)
        XCTAssertEqual(changed, [.themeMode, .showsWhitespace,
                                 .showLastCommit])
        XCTAssertEqual(settings.themeMode, .dark)
        XCTAssertTrue(settings.showsWhitespace)
        // 没带的字段保持原值
        XCTAssertEqual(settings.editorFontSize, 14)
        XCTAssertTrue(defaults.bool(
            forKey: SettingsTransferLogic.showLastCommitKey))
        // 快照能读回刚应用的值
        let snapshot = SettingsTransferLogic.snapshot(
            from: settings, defaults: defaults)
        XCTAssertEqual(snapshot.themeMode, "dark")
        XCTAssertEqual(snapshot.showLastCommit, true)
    }

    // MARK: 缓存清理

    private func tempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pc-cache-test-\(UUID().uuidString)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testDirectoryUsageAndClearSkipsSubdirectories() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(repeating: 1, count: 100).write(
            to: dir.appendingPathComponent("a.json"))
        try Data(repeating: 2, count: 50).write(
            to: dir.appendingPathComponent("b"))
        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(
            at: sub, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 999).write(
            to: sub.appendingPathComponent("keep"))

        let usage = DirectoryCacheLogic.usage(of: dir)
        XCTAssertEqual(usage.count, 2)
        XCTAssertEqual(usage.bytes, 150)

        let removed = DirectoryCacheLogic.clear(dir)
        XCTAssertEqual(removed, usage)
        XCTAssertEqual(DirectoryCacheLogic.usage(of: dir), .empty)
        // 子目录里的文件不动
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: sub.appendingPathComponent("keep").path))
        // 不存在的目录按空算、不崩
        XCTAssertEqual(
            DirectoryCacheLogic.usage(
                of: dir.appendingPathComponent("不存在")), .empty)
    }

    func testOfflineAndImageCacheUsageClear() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = OfflineCacheStore(directory: dir)
        store.save(["a", "b"], forKey: "repos/list")
        store.save("hello", forKey: "file/x")
        XCTAssertEqual(store.usage().count, 2)
        XCTAssertGreaterThan(store.usage().bytes, 0)
        XCTAssertEqual(store.clearAll().count, 2)
        XCTAssertEqual(store.usage(), .empty)
        XCTAssertNil(store.load([String].self, forKey: "repos/list"))

        let imageDir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: imageDir) }
        try Data(repeating: 7, count: 64).write(
            to: imageDir.appendingPathComponent("img1"))
        let images = ImageCacheStore(directory: imageDir)
        XCTAssertEqual(images.diskUsage(), CacheUsage(count: 1, bytes: 64))
        XCTAssertEqual(images.clearAll().count, 1)
        XCTAssertEqual(images.diskUsage(), .empty)
    }

    func testWorkflowFavoritesUsageAndClear() throws {
        let suite = "SettingsCacheTests.fav.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([1, 2, 3], forKey: "workflow-favorites-a/b")
        defaults.set([4], forKey: "workflow-favorites-c/d")
        defaults.set("别动", forKey: "settings.themeMode")

        XCTAssertEqual(WorkflowFavoritesCacheLogic.keys(in: defaults).count, 2)
        XCTAssertEqual(WorkflowFavoritesCacheLogic.usage(in: defaults).count, 4)
        XCTAssertEqual(WorkflowFavoritesCacheLogic.clear(in: defaults), 2)
        XCTAssertEqual(WorkflowFavoritesCacheLogic.usage(in: defaults).count, 0)
        // 无关的设置 key 不受影响
        XCTAssertEqual(defaults.string(forKey: "settings.themeMode"), "别动")
    }

    func testCacheUsageAddition() {
        let total = CacheUsage(count: 2, bytes: 100)
            + CacheUsage(count: 3, bytes: 50)
        XCTAssertEqual(total, CacheUsage(count: 5, bytes: 150))
    }
}
