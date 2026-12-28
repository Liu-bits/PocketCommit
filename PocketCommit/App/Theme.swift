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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            LinearGradient(
                colors: gradientColors,
                startPoint: .topLeading, endPoint: .bottomTrailing)
            if !reduceTransparency {
                // 两团柔光给玻璃提供可折射的明暗变化；降低透明度时整层撤掉，
                // 只留实色渐变，保证文字对比度。
                // 演示图同款极光光晕：左上蓝、右上紫粉、底部青，玻璃才有折射
                Circle()
                    .fill(Color.blue.opacity(colorScheme == .dark ? 0.34 : 0.16))
                    .frame(width: 380, height: 380)
                    .blur(radius: 95)
                    .offset(x: -160, y: -300)
                Circle()
                    .fill(Color.purple.opacity(colorScheme == .dark ? 0.30 : 0.13))
                    .frame(width: 340, height: 340)
                    .blur(radius: 100)
                    .offset(x: 180, y: -180)
                Circle()
                    .fill(Color.pink.opacity(colorScheme == .dark ? 0.16 : 0.07))
                    .frame(width: 260, height: 260)
                    .blur(radius: 110)
                    .offset(x: 120, y: 60)
                Circle()
                    .fill(Color.cyan.opacity(colorScheme == .dark ? 0.20 : 0.12))
                    .frame(width: 320, height: 320)
                    .blur(radius: 105)
                    .offset(x: -140, y: 340)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var gradientColors: [Color] {
        if contrast == .increased {
            // 增强对比度：压到接近纯黑/纯白，玻璃边缘与文字都更分明
            return colorScheme == .dark
                ? [Color.black, Color(red: 0.02, green: 0.03, blue: 0.08)]
                : [Color.white, Color(red: 0.93, green: 0.95, blue: 1.0)]
        }
        // 新演示图深色：背景 #0A0A0F、卡片 #151824、主色 #0A84FF
        return colorScheme == .dark
            ? [Color(red: 0.04, green: 0.04, blue: 0.06),
               Color(red: 0.05, green: 0.07, blue: 0.13),
               Color(red: 0.04, green: 0.04, blue: 0.08)]
            : [Color(red: 0.96, green: 0.98, blue: 1.0),
               Color(red: 0.90, green: 0.93, blue: 1.0),
               Color(red: 0.94, green: 0.90, blue: 1.0)]
    }
}

extension View {
    /// 液态玻璃卡片：iOS 26 系统 glassEffect + 顶部高光描边 + 柔和投影。
    /// 描边用上亮下暗的渐变模拟玻璃边缘反光，深浅色都成立；
    /// 投影只在浅色明显，深色靠高光分层（阴影色随 colorScheme 由系统处理）。
    func cardStyle(cornerRadius: CGFloat = 20) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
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
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .glassEffect(.regular.tint(color.opacity(0.35)), in: Capsule())
            .foregroundStyle(color)
            .accessibilityElement(children: .combine)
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

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: DynamicTypeScaling.scaled(
                    base: 40, for: dynamicTypeSize, maxValue: 64), weight: .light))
                .foregroundStyle(Theme.textSecondary)
                .padding(22)
                .glassEffect(.regular, in: Circle())
                .decorativeAccessibility()
            Text(title).font(.headline).foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .headingAccessibility()
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Label(actionTitle, systemImage: actionIcon)
                }
                .buttonStyle(.glass)
                .frame(minHeight: 44)
                .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 玻璃卡片修饰器：glassEffect 之外补高光描边与投影，
/// 并在「降低透明度」开启时退回实色底 + 清晰描边，不让内容糊在背景里。
struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background {
                if reduceTransparency {
                    shape.fill(Theme.surface)
                }
            }
            .glassEffect(.regular, in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.28 : 0.65),
                            Color.white.opacity(0.05),
                            Color.black.opacity(colorScheme == .dark ? 0.18 : 0.06),
                        ],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: contrast == .increased ? 1.2 : 0.7)
            }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10),
                    radius: 16, x: 0, y: 8)
    }
}
