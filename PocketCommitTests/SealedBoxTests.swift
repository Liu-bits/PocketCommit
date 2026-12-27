import XCTest
@testable import PocketCommit

final class SealedBoxTests: XCTestCase {
    private func hex(_ string: String) -> [UInt8] {
        var bytes: [UInt8] = []
        var index = string.startIndex
        while index < string.endIndex {
            let next = string.index(index, offsetBy: 2)
            bytes.append(UInt8(string[index..<next], radix: 16) ?? 0)
            index = next
        }
        return bytes
    }

    private func hexString(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// eSTREAM Salsa20/20 测试向量：key=0x80 后跟 31 个零，nonce 全零
    func testSalsa20KeystreamVector() {
        let key: [UInt8] = [0x80] + [UInt8](repeating: 0, count: 31)
        let stream = SealedBox.salsa20Stream(
            key: key, nonce: [UInt8](repeating: 0, count: 8), length: 64)
        XCTAssertEqual(
            hexString(stream),
            "e3be8fdd8beca2e3ea8ef9475b29a6e7003951e1097a5c38d23b7a5fad9f6844"
            + "b22c97559e2723c7cbbd3fe4fc8d9a0744652a83e72a9c461876af4d7ef1a117")
    }

    func testHSalsa20ZeroVector() {
        let out = SealedBox.hsalsa20(key: [UInt8](repeating: 0, count: 32),
                                     nonce: [UInt8](repeating: 0, count: 16))
        XCTAssertEqual(hexString(out),
                       "d0a615993555681358589fa842f6e962ce9c4826806aeee63de9c0da2bd7f91e")
    }

    func testXSalsa20ZeroVector() {
        let stream = SealedBox.xsalsa20Stream(
            key: [UInt8](repeating: 0, count: 32),
            nonce: [UInt8](repeating: 0, count: 24), length: 64)
        XCTAssertEqual(
            hexString(stream),
            "e60b64ea6d3789b50f5b98edd71f0fcb484a99ff625142f40160afeed307e7bd"
            + "31e22927df429858d4b689067d95a6f293161f1178904439cfdced593fb5e042")
    }

    /// RFC 8439 Poly1305 向量
    func testPoly1305Vector() {
        let tag = SealedBox.poly1305(
            message: [UInt8]("Cryptographic Forum Research Group".utf8),
            key: hex("85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b"))
        XCTAssertEqual(hexString(tag), "a8061dc1305136c6c22b8baf0c0127a9")
    }

    func testPoly1305EmptyMessage() {
        // 空消息 tag = s 本身（acc=0）
        let key = hex("00000000000000000000000000000000"
                      + "0102030405060708090a0b0c0d0e0f10")
        XCTAssertEqual(hexString(SealedBox.poly1305(message: [], key: key)),
                       "0102030405060708090a0b0c0d0e0f10")
    }

    func testBlake2bVectors() {
        XCTAssertEqual(
            hexString([UInt8](SealedBox.blake2b(Data("abc".utf8), digestLength: 64))),
            "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d"
            + "17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923")
        XCTAssertEqual(
            hexString([UInt8](SealedBox.blake2b(Data("abc".utf8), digestLength: 24))),
            "56a17e38cc371a46b12c32f18e0c61de2a84e9c2555b114e")
        XCTAssertEqual(
            hexString([UInt8](SealedBox.blake2b(Data(), digestLength: 64))),
            "786a02f742015903c6c6fd852552d272912f4740e15847618a86e217f71f5419"
            + "d25e1031afee585313896444934eb04b903a685b1448b755d56f701afe9be2ce")
    }

    /// 整盒向量：接收方私钥 1...32，临时私钥 101...132，
    /// 期望值由独立 Python 参考实现（原语均过已知向量）生成。
    func testSealedBoxVector() throws {
        let recipientPublicKey = Data(hex(
            "07a37cbc142093c8b755dc1b10e86cb426374ad16aa853ed0bdfc0b2b86d1c7c"))
        let ephemeralPrivateKey = Data((101...132).map { UInt8($0) })
        let sealed = try SealedBox.seal(
            message: Data("hello pocketcommit".utf8),
            recipientPublicKey: recipientPublicKey,
            ephemeralPrivateKey: ephemeralPrivateKey)
        XCTAssertEqual(
            hexString([UInt8](sealed)),
            "5714769d116bf76436ae74bc793d2c30ad1903c59ac5273805c7e2698b410c36"
            + "ab72c51ea5ec5703528f37cc3a363139f97758045a3803a57cdf9703d600921b377e")
        // 结构：32 字节临时公钥 + 16 字节 tag + 密文
        XCTAssertEqual(sealed.count, 32 + 16 + "hello pocketcommit".count)
    }

    func testSealedBoxRandomEphemeralLengthAndUniqueness() throws {
        let recipientPublicKey = Data(hex(
            "07a37cbc142093c8b755dc1b10e86cb426374ad16aa853ed0bdfc0b2b86d1c7c"))
        let first = try SealedBox.seal(message: Data("token-value".utf8),
                                       recipientPublicKey: recipientPublicKey)
        let second = try SealedBox.seal(message: Data("token-value".utf8),
                                        recipientPublicKey: recipientPublicKey)
        XCTAssertEqual(first.count, 32 + 16 + "token-value".count)
        XCTAssertNotEqual(first, second)   // 临时密钥随机，每次密文不同
    }

    func testSealedBoxRejectsBadPublicKey() {
        XCTAssertThrowsError(try SealedBox.seal(
            message: Data("x".utf8), recipientPublicKey: Data([1, 2, 3])))
        // 全零公钥是小阶点，共享密钥全零必须拒绝
        XCTAssertThrowsError(try SealedBox.seal(
            message: Data("x".utf8),
            recipientPublicKey: Data(repeating: 0, count: 32)))
    }

    func testSecretPublicKeyDecoding() throws {
        let json = #"{"key_id":"0123456789","key":"aGVsbG8="}"#
        let decoded = try JSONDecoder().decode(SecretPublicKey.self,
                                               from: Data(json.utf8))
        XCTAssertEqual(decoded.keyId, "0123456789")
        XCTAssertEqual(decoded.keyData, Data("hello".utf8))
    }

    func testSecretNameValidation() {
        XCTAssertTrue(InputValidation.isValidSecretName("MY_TOKEN"))
        XCTAssertTrue(InputValidation.isValidSecretName("_PRIVATE"))
        XCTAssertFalse(InputValidation.isValidSecretName("1TOKEN"))
        XCTAssertFalse(InputValidation.isValidSecretName("GITHUB_TOKEN"))
        XCTAssertFalse(InputValidation.isValidSecretName("MY-TOKEN"))
        XCTAssertFalse(InputValidation.isValidSecretName(""))
    }
}

final class NotificationRecentStatsTests: XCTestCase {
    private func notification(reason: String) -> GitHubNotification {
        let json = """
        {"id":"\(reason)-\(UUID().uuidString)","unread":true,"reason":"\(reason)",
         "updated_at":"2026-12-28T00:00:00Z",
         "subject":{"title":"t","type":"Issue","url":null},
         "repository":{"id":1,"name":"r","full_name":"o/r",
           "owner":{"login":"o","avatar_url":null},"private":false,
           "description":null,"language":null,"stargazers_count":0,
           "forks_count":0,"default_branch":"main",
           "updated_at":"2026-12-28T00:00:00Z","html_url":null}}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // 测试数据固定合法，解码失败就让测试崩掉暴露问题
        return try! decoder.decode(GitHubNotification.self, from: Data(json.utf8))
    }

    func testNotificationFilterGrouping() {
        let all = ["mention", "team_mention", "assign", "review_requested",
                   "approval_requested", "subscribed", "ci_activity"]
            .map { notification(reason: $0) }
        XCTAssertEqual(NotificationFilter.all.count(in: all), 7)
        XCTAssertEqual(NotificationFilter.mention.count(in: all), 2)
        XCTAssertEqual(NotificationFilter.assign.count(in: all), 1)
        XCTAssertEqual(NotificationFilter.reviewRequested.count(in: all), 2)
        XCTAssertEqual(NotificationFilter.mention.apply(to: all).map(\.reason),
                       ["mention", "team_mention"])
        // 未知/其他原因不丢：只在全部里
        XCTAssertFalse(NotificationFilter.assign.matches(reason: "subscribed"))
    }

    func testNotificationReasonText() {
        XCTAssertFalse(notification(reason: "mention").reasonText.isEmpty)
        XCTAssertEqual(notification(reason: "some_future_reason").reasonText,
                       "some_future_reason")
    }

    func testRecentReposRecordingDedupAndLimit() {
        var list: [RecentRepo] = []
        list = RecentReposLogic.recording("o/a", into: list)
        list = RecentReposLogic.recording("o/b", into: list)
        list = RecentReposLogic.recording("o/a", into: list)
        XCTAssertEqual(list.map(\.fullName), ["o/a", "o/b"])
        for i in 0..<30 {
            list = RecentReposLogic.recording("o/r\(i)", into: list)
        }
        XCTAssertEqual(list.count, RecentReposLogic.limit)
        XCTAssertEqual(list.first?.fullName, "o/r29")
        list = RecentReposLogic.removing(fullName: "o/r29", from: list)
        XCTAssertEqual(list.first?.fullName, "o/r28")
    }

    func testRecentReposPartitionSkipsMissing() throws {
        func repo(_ fullName: String, id: Int) -> Repository {
            let parts = fullName.split(separator: "/")
            let json = """
            {"id":\(id),"name":"\(parts[1])","full_name":"\(fullName)",
             "owner":{"login":"\(parts[0])","avatar_url":null},"private":false,
             "description":null,"language":null,"stargazers_count":0,
             "forks_count":0,"default_branch":"main",
             "updated_at":"2026-12-28T00:00:00Z","html_url":null}
            """
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try! decoder.decode(Repository.self, from: Data(json.utf8))
        }
        let repos = [repo("o/a", id: 1), repo("o/b", id: 2), repo("o/c", id: 3)]
        let recents = [RecentRepo(fullName: "o/gone"),
                       RecentRepo(fullName: "o/c"),
                       RecentRepo(fullName: "o/a")]
        let (recent, rest) = RecentReposLogic.partition(repos: repos,
                                                        recents: recents)
        XCTAssertEqual(recent.map(\.fullName), ["o/c", "o/a"])
        XCTAssertEqual(rest.map(\.fullName), ["o/b"])
        let limited = RecentReposLogic.partition(repos: repos, recents: recents,
                                                 displayLimit: 1)
        XCTAssertEqual(limited.recent.map(\.fullName), ["o/c"])
        XCTAssertEqual(limited.rest.count, 2)
    }

    func testEditorStats() {
        XCTAssertEqual(EditorStats.lineCount(of: ""), 0)
        XCTAssertEqual(EditorStats.lineCount(of: "a"), 1)
        XCTAssertEqual(EditorStats.lineCount(of: "a\n"), 1)
        XCTAssertEqual(EditorStats.lineCount(of: "a\nb"), 2)
        XCTAssertEqual(EditorStats.lineCount(of: "a\n\n"), 2)
        XCTAssertEqual(EditorStats.lineCount(of: "\n"), 1)
        XCTAssertEqual(EditorStats.characterCount(of: "中文ab"), 4)
        XCTAssertEqual(EditorStats.byteCount(of: "中文ab"), 8)
    }
}
