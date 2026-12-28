import XCTest
@testable import PocketCommit

final class TrendingTests: XCTestCase {
    private var now: Date {
        ISO8601DateFormatter().date(from: "2026-12-28T12:00:00Z")!
    }

    func testQueryPeriodsAndThresholds() {
        XCTAssertEqual(
            TrendingLogic.query(period: .day, language: nil, now: now),
            "created:>=2026-12-27 stars:>5")
        XCTAssertEqual(
            TrendingLogic.query(period: .week, language: nil, now: now),
            "created:>=2026-12-21 stars:>20")
        XCTAssertEqual(
            TrendingLogic.query(period: .month, language: nil, now: now),
            "created:>=2026-11-28 stars:>50")
    }

    func testQueryLanguageQuoting() {
        XCTAssertTrue(TrendingLogic.query(period: .week, language: "Swift",
                                          now: now)
            .hasSuffix("language:Swift"))
        XCTAssertTrue(TrendingLogic.query(period: .week, language: "C++",
                                          now: now)
            .hasSuffix("language:\"C++\""))
        XCTAssertTrue(TrendingLogic.query(period: .week, language: "C#",
                                          now: now)
            .hasSuffix("language:\"C#\""))
        // 空语言不加筛选
        XCTAssertFalse(TrendingLogic.query(period: .week, language: "",
                                           now: now).contains("language:"))
    }

    func testPeriodMetadata() {
        XCTAssertEqual(TrendingPeriod.allCases.map(\.days), [1, 7, 30])
        XCTAssertEqual(TrendingLogic.languages.count,
                       Set(TrendingLogic.languages).count)
        XCTAssertTrue(TrendingLogic.languages.contains("Swift"))
    }

    func testStarsPerDay() {
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        XCTAssertEqual(
            TrendingLogic.starsPerDay(stars: 70, createdAt: weekAgo, now: now),
            10)
        // 刚建不到一天按一天算，不除出天文数字
        XCTAssertEqual(
            TrendingLogic.starsPerDay(stars: 30, createdAt: now, now: now),
            30)
        // 没创建时间不编造
        XCTAssertNil(TrendingLogic.starsPerDay(stars: 30, createdAt: nil,
                                               now: now))
    }

    func testStarsPerDayTextHasNumber() {
        // 文案随语言变化，只断言数字在里面
        XCTAssertTrue(TrendingLogic.starsPerDayText(123.4).contains("123"))
        XCTAssertTrue(TrendingLogic.starsPerDayText(9.96).contains("10.0"))
    }
}
