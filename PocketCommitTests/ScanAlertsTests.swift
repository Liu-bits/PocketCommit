import XCTest
@testable import PocketCommit

final class ScanAlertsTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type,
                                      _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    // MARK: - 代码扫描

    func testCodeScanningDecodeAndSeverity() throws {
        let json = """
        [{"number":3,"state":"open",
          "created_at":"2026-12-01T10:00:00Z",
          "html_url":"https://github.com/a/b/security/code-scanning/3",
          "rule":{"id":"js/sql-injection","name":"js/sql-injection",
                  "severity":"error","security_severity_level":"critical",
                  "description":"SQL 注入","tags":["security"],
                  "help":"用参数化查询","help_uri":"https://example.com/rule"},
          "tool":{"name":"CodeQL","version":"2.0"},
          "most_recent_instance":{"ref":"refs/heads/main","state":"open",
            "commit_sha":"abcdef1234567",
            "message":{"text":"用户输入直接拼进 SQL"},
            "location":{"path":"src/db.js","start_line":42,"end_line":45,
                        "start_column":3,"end_column":9}}},
         {"number":2,"state":"dismissed",
          "dismissed_reason":"false positive","dismissed_comment":"已转义",
          "rule":{"id":"py/x","severity":"warning"},
          "tool":{"name":"CodeQL"},
          "most_recent_instance":{"location":{"path":"a.py",
                                              "start_line":7}}}]
        """
        let alerts = try decode([CodeScanningAlert].self, json)
        XCTAssertEqual(alerts.count, 2)
        XCTAssertTrue(alerts[0].isOpen)
        XCTAssertEqual(alerts[0].displaySeverity, "critical")
        XCTAssertEqual(alerts[0].mostRecentInstance?.location?.displayText,
                       "src/db.js:42-45")
        // 没有 security_severity_level 时退回 rule.severity 映射
        XCTAssertEqual(alerts[1].displaySeverity, "medium")
        XCTAssertEqual(alerts[1].mostRecentInstance?.location?.displayText,
                       "a.py:7")
        XCTAssertEqual(ScanAlertLogic.dismissedReasonKey("false positive"),
                       "误报")
        XCTAssertNil(ScanAlertLogic.dismissedReasonKey("something new"))
    }

    func testCodeScanningSortingAndCounts() throws {
        let json = """
        [{"number":1,"state":"fixed",
          "rule":{"severity":"error","security_severity_level":"critical"}},
         {"number":2,"state":"open",
          "created_at":"2026-12-01T10:00:00Z",
          "rule":{"severity":"note"}},
         {"number":3,"state":"open",
          "created_at":"2026-12-02T10:00:00Z",
          "rule":{"severity":"error","security_severity_level":"high"}}]
        """
        let alerts = try decode([CodeScanningAlert].self, json)
        let sorted = ScanAlertLogic.sortedCodeAlerts(alerts)
        // 未关闭在前（高危在低危前），已修复垫底
        XCTAssertEqual(sorted.map(\.number), [3, 2, 1])
        XCTAssertEqual(ScanAlertLogic.openCodeCount(alerts), 2)
        XCTAssertEqual(ScanAlertLogic.urgentCodeCount(alerts), 1)
    }

    // MARK: - 秘密扫描

    func testSecretScanningDecodeIgnoresSecretValue() throws {
        let json = """
        [{"number":5,"state":"open",
          "created_at":"2026-12-01T10:00:00Z",
          "secret_type":"github_personal_access_token",
          "secret_type_display_name":"GitHub Personal Access Token",
          "secret":"ghp_should_never_be_decoded",
          "validity":"active","publicly_leaked":true,"multi_repo":false,
          "push_protection_bypassed":true,
          "push_protection_bypassed_at":"2026-12-01T09:00:00Z",
          "html_url":"https://github.com/a/b/security/secret-scanning/5"},
         {"number":4,"state":"resolved","resolution":"revoked",
          "secret_type":"aws_access_key_id","validity":"inactive"}]
        """
        let alerts = try decode([SecretScanningAlert].self, json)
        XCTAssertEqual(alerts[0].displayType,
                       "GitHub Personal Access Token")
        XCTAssertTrue(alerts[0].isOpen)
        XCTAssertEqual(alerts[0].publiclyLeaked, true)
        // 没有 display name 时退回原始类型名
        XCTAssertEqual(alerts[1].displayType, "aws_access_key_id")
        XCTAssertEqual(ScanAlertLogic.resolutionKey("revoked"), "已吊销")
        XCTAssertEqual(ScanAlertLogic.validityKey("active"), "仍有效")
        XCTAssertNil(ScanAlertLogic.validityKey(nil))
    }

    func testSecretScanningSortingAndCounts() throws {
        let json = """
        [{"number":1,"state":"resolved","validity":"active"},
         {"number":2,"state":"open","validity":"unknown",
          "created_at":"2026-12-03T10:00:00Z"},
         {"number":3,"state":"open","validity":"active",
          "created_at":"2026-12-01T10:00:00Z"},
         {"number":4,"state":"open","validity":"inactive",
          "publicly_leaked":true,
          "created_at":"2026-12-02T10:00:00Z"}]
        """
        let alerts = try decode([SecretScanningAlert].self, json)
        let sorted = ScanAlertLogic.sortedSecretAlerts(alerts)
        // 未关闭在前：仍有效最前，其次已公开泄露，已处置垫底
        XCTAssertEqual(sorted.map(\.number), [3, 4, 2, 1])
        XCTAssertEqual(ScanAlertLogic.openSecretCount(alerts), 3)
        XCTAssertEqual(ScanAlertLogic.activeSecretCount(alerts), 1)
    }

    func testSecretScanningLocationsDecode() throws {
        let json = """
        [{"type":"commit",
          "details":{"path":"config.py","start_line":10,"end_line":10,
                     "commit_sha":"abcdef1234567"}},
         {"type":"issue_comment",
          "details":{"issue_comment_url":"https://github.com/a/b/issues/1#c1"}},
         {"type":"some_future_type","details":{}}]
        """
        let locations = try decode([SecretScanningLocation].self, json)
        XCTAssertEqual(locations[0].details?.displayText, "config.py:10")
        XCTAssertNil(locations[0].details?.webURL)
        XCTAssertEqual(locations[1].details?.webURL?.absoluteString,
                       "https://github.com/a/b/issues/1#c1")
        XCTAssertEqual(ScanAlertLogic.locationTypeKey("commit"), "提交")
        XCTAssertEqual(ScanAlertLogic.locationTypeKey("issue_comment"),
                       "Issue 评论")
        // 未知类型不猜，界面原样显示
        XCTAssertNil(ScanAlertLogic.locationTypeKey("some_future_type"))
        XCTAssertNil(locations[2].details?.displayText)
    }
}
