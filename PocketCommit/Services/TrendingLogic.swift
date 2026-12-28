import Foundation
import SwiftUI

/// 趋势仓库：GitHub 没有公开的 Trending 接口，这里用搜索接口近似——
/// 近 N 天新建、按总星标排序。界面如实说明口径，不冒充官方榜单。
enum TrendingPeriod: String, CaseIterable, Identifiable {
    case day
    case week
    case month

    var id: String { rawValue }
    var days: Int {
        switch self {
        case .day: return 1
        case .week: return 7
        case .month: return 30
        }
    }
    /// 星标下限，滤掉刚建的空仓库噪声。
    var minStars: Int {
        switch self {
        case .day: return 5
        case .week: return 20
        case .month: return 50
        }
    }
    var titleKey: LocalizedStringKey {
        switch self {
        case .day: return "今日"
        case .week: return "本周"
        case .month: return "本月"
        }
    }
}

enum TrendingLogic {
    /// 语言筛选选项（nil = 全部语言）。
    static let languages: [String] = [
        "Swift", "Kotlin", "TypeScript", "JavaScript", "Python",
        "Go", "Rust", "Java", "C++", "C#"
    ]

    /// 拼 GitHub 搜索语法：created:>=日期 stars:>下限 [language:X]。
    /// now/calendar 可注入方便单测；日期按 UTC 输出与 GitHub 口径一致。
    static func query(period: TrendingPeriod, language: String?,
                      now: Date = Date()) -> String {
        let since = now.addingTimeInterval(-Double(period.days) * 86_400)
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        var parts = ["created:>=\(formatter.string(from: since))",
                     "stars:>\(period.minStars)"]
        if let language, !language.isEmpty {
            // C++/C# 等含特殊字符的语言名要加引号，GitHub 才认
            let needsQuote = language.contains { !$0.isLetter && !$0.isNumber }
            parts.append(needsQuote ? "language:\"\(language)\""
                                    : "language:\(language)")
        }
        return parts.joined(separator: " ")
    }

    /// 平均每天星标（粗略热度），创建时间缺失返回 nil 不编造。
    static func starsPerDay(stars: Int, createdAt: Date?,
                            now: Date = Date()) -> Double? {
        guard let createdAt else { return nil }
        let ageDays = max(1.0, now.timeIntervalSince(createdAt) / 86_400)
        return Double(stars) / ageDays
    }

    /// 热度文案：>=100 取整、>=10 一位小数、否则一位小数。
    static func starsPerDayText(_ value: Double) -> String {
        if value >= 100 {
            return String(format: NSLocalizedString("约 %lld 星/天", comment: ""),
                          Int(value.rounded()))
        }
        return String(format: NSLocalizedString("约 %@ 星/天", comment: ""),
                      String(format: "%.1f", value))
    }
}
