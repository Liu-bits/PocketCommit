import SwiftUI

/// 黑白双主题自动跟随系统 + 完全液态玻璃（Liquid Glass，iOS 26 系统材质）。
/// 颜色全部用系统语义色，深色/浅色自动切换，不写死某一套。
enum Theme {
    static let background = Color(.systemBackground)
    static let surface = Color(.secondarySystemBackground)
    static let surfaceElevated = Color(.tertiarySystemBackground)
    static let border = Color(.separator)
    static let accent = Color.accentColor
    static let green = Color.green
    static let red = Color.red
    static let orange = Color.orange
    static let textPrimary = Color.primary
    static let textSecondary = Color.secondary
}

/// 演示图同款渐变底：深色蓝紫、浅色白蓝，玻璃卡片浮在上面才有折射感。
struct AppBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(red: 0.03, green: 0.05, blue: 0.14),
                   Color(red: 0.10, green: 0.06, blue: 0.24),
                   Color(red: 0.04, green: 0.10, blue: 0.18)]
                : [Color(red: 0.96, green: 0.98, blue: 1.0),
                   Color(red: 0.90, green: 0.93, blue: 1.0),
                   Color(red: 0.94, green: 0.90, blue: 1.0)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

extension View {
    /// 液态玻璃卡片：iOS 26 系统 glassEffect，带高光与折射。
    func cardStyle(cornerRadius: CGFloat = 20) -> some View {
        self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius,
                                                        style: .continuous))
    }

    /// 页面底：渐变 + 内容，列表类页面把 scrollContentBackground 隐藏后用它。
    func appBackground() -> some View {
        background(AppBackground())
    }
}

struct StatusBadge: View {
    let text: LocalizedStringKey
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .glassEffect(.regular.tint(color.opacity(0.35)), in: Capsule())
            .foregroundStyle(color)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    /// 可选行动按钮（如空 Gist 列表的「新建 Gist」），不传就不显示
    var actionTitle: LocalizedStringKey? = nil
    var actionIcon: String = "plus"
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Theme.textSecondary)
                .padding(22)
                .glassEffect(.regular, in: Circle())
            Text(title).font(.headline).foregroundStyle(Theme.textPrimary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Label(actionTitle, systemImage: actionIcon)
                }
                .buttonStyle(.glass)
                .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
