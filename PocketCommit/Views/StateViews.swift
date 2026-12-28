import SwiftUI

/// 列表加载骨架：灰色占位行 + 呼吸式 shimmer，
/// 代替各列表页散装的 ProgressView。尊重「减弱动态效果」，
/// 开了就不动画、只静态占位。
struct SkeletonListView: View {
    var rows: Int = 6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmer = false

    /// 每行标题条宽度错开一点，看起来像真实列表而不是整齐方块
    private static let titleFractions: [CGFloat] = [0.72, 0.55, 0.64, 0.48, 0.68, 0.58]
    private static let subtitleFractions: [CGFloat] = [0.42, 0.36, 0.50, 0.32, 0.44, 0.38]

    var body: some View {
        VStack(spacing: 18) {
            ForEach(0..<max(rows, 1), id: \.self) { index in
                HStack(spacing: 12) {
                    Circle()
                        .fill(Theme.surfaceElevated)
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 8) {
                        bar(fraction: Self.titleFractions[index % Self.titleFractions.count],
                            height: 14)
                        bar(fraction: Self.subtitleFractions[index % Self.subtitleFractions.count],
                            height: 11)
                    }
                    Spacer(minLength: 0)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(shimmer ? 0.45 : 0.9)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                shimmer = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载…")
    }

    private func bar(fraction: CGFloat, height: CGFloat) -> some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                .fill(Theme.surfaceElevated)
                .frame(width: proxy.size.width * fraction, height: height)
        }
        .frame(height: height)
    }
}

/// 加载失败统一状态：图标 + 错误信息 + 重试按钮。
/// message 是已经本地化好的错误字符串，按原文显示（不当本地化 key 查）。
struct ErrorRetryView: View {
    let message: String
    var title: LocalizedStringKey = "加载失败"
    var icon: String = "wifi.exclamationmark"
    var retryTitle: LocalizedStringKey = "重试"
    let onRetry: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: DynamicTypeScaling.scaled(
                    base: 40, for: dynamicTypeSize, maxValue: 64), weight: .light))
                .foregroundStyle(Theme.red)
                .padding(22)
                .glassEffect(.regular, in: Circle())
                .decorativeAccessibility()
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .headingAccessibility()
            Text(verbatim: message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button(action: onRetry) {
                Label(retryTitle, systemImage: "arrow.clockwise")
            }
            .buttonStyle(.glass)
            .frame(minHeight: 44)
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
