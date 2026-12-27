import SwiftUI

/// 贡献图：GraphQL contributionsCollection，近一年格子图。
/// 嵌在个人主页里；加载失败只在这一段显示重试，不挡整个主页。
struct ContributionGraphSection: View {
    let login: String

    @State private var calendar: ContributionCalendar?
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var selectedDay: ContributionDay?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if loading && calendar == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载贡献图…")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else if let calendar {
                let stats = ContributionLogic.stats(calendar: calendar)
                Text(String(format: NSLocalizedString(
                    "过去一年共 %lld 次贡献", comment: ""), stats.total))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                ContributionGrid(calendar: calendar,
                                 selectedDay: $selectedDay)
                if let selectedDay {
                    Text(String(format: NSLocalizedString(
                        "%@：%lld 次贡献", comment: ""),
                        selectedDay.date, selectedDay.contributionCount))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Text("点一个格子看那天的贡献数。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                HStack(spacing: 12) {
                    statText(label: "活跃天数", value: stats.activeDays)
                    statText(label: "当前连续", value: stats.currentStreak)
                    statText(label: "最长连续", value: stats.longestStreak)
                    statText(label: "单日最多", value: stats.maxDayCount)
                }
                Text("私有仓库贡献是否计入，取决于该用户在 GitHub 主页的显示设置。")
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
            } else if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(Theme.orange)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("重试") {
                        Task { await load() }
                    }
                    .font(.caption)
                }
            }
        }
        .padding(.vertical, 4)
        .task(id: login) { await load() }
    }

    private func statText(label: LocalizedStringKey, value: Int) -> some View {
        VStack(spacing: 1) {
            Text("\(value)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            calendar = try await GitHubAPI.shared
                .contributionCalendar(login: login)
            errorMessage = nil
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// 格子网格：列=周，行=星期（周日在上，和 GitHub 一致），
/// 横向可滚动，默认滚到最右（最近）。
struct ContributionGrid: View {
    let calendar: ContributionCalendar
    @Binding var selectedDay: ContributionDay?

    private let cell: CGFloat = 11
    private let spacing: CGFloat = 3

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(Array(calendar.weeks.enumerated()),
                            id: \.offset) { index, week in
                        VStack(spacing: spacing) {
                            // 首尾周可能缺天，按 weekday 补空位对齐
                            ForEach(0..<7, id: \.self) { weekday in
                                if let day = week.contributionDays.first(
                                    where: { $0.weekday == weekday }) {
                                    RoundedRectangle(cornerRadius: 2.5,
                                                     style: .continuous)
                                        .fill(color(level: day.level))
                                        .frame(width: cell, height: cell)
                                        .overlay {
                                            if selectedDay?.date == day.date {
                                                RoundedRectangle(
                                                    cornerRadius: 2.5,
                                                    style: .continuous)
                                                    .stroke(Theme.textPrimary,
                                                            lineWidth: 1.2)
                                            }
                                        }
                                        .onTapGesture { selectedDay = day }
                                        .accessibilityLabel(Text(String(
                                            format: NSLocalizedString(
                                                "%@：%lld 次贡献", comment: ""),
                                            day.date, day.contributionCount)))
                                } else {
                                    Color.clear
                                        .frame(width: cell, height: cell)
                                }
                            }
                        }
                        .id(index)
                    }
                }
                .padding(.vertical, 2)
            }
            .onAppear {
                if !calendar.weeks.isEmpty {
                    proxy.scrollTo(calendar.weeks.count - 1, anchor: .trailing)
                }
            }
        }
    }

    private func color(level: Int) -> Color {
        switch level {
        case 1: return Theme.green.opacity(0.30)
        case 2: return Theme.green.opacity(0.55)
        case 3: return Theme.green.opacity(0.80)
        case 4: return Theme.green
        default: return Theme.surfaceElevated
        }
    }
}
