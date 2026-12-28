import SwiftUI

/// 无障碍与动态字体的纯逻辑层（切片18）。
/// 解决的问题：固定尺寸图标/徽章在最大动态字体下不放大、VoiceOver 把装饰图标
/// 和状态点逐个念出来、进度只靠颜色传达。这里把可测的换算与文案拼装抽出来，
/// 视图层只负责接线，逻辑有单测兜底。
enum DynamicTypeScaling {
    /// 每个动态字体档位相对 .large（默认档）的缩放系数。
    /// 取值贴近系统字号比例，但封顶避免图标撑爆工具栏。
    static func scale(for size: DynamicTypeSize) -> Double {
        switch size {
        case .xSmall: return 0.82
        case .small: return 0.88
        case .medium: return 0.94
        case .large: return 1.0
        case .xLarge: return 1.12
        case .xxLarge: return 1.24
        case .xxxLarge: return 1.36
        case .accessibility1: return 1.52
        case .accessibility2: return 1.68
        case .accessibility3: return 1.84
        case .accessibility4: return 2.0
        case .accessibility5: return 2.16
        @unknown default: return 1.0
        }
    }

    /// 把基准尺寸按动态字体缩放，并夹在 [base*0.8, maxValue] 内。
    /// maxValue 为 nil 时不设上限（大图标/空状态图用）。
    static func scaled(base: Double, for size: DynamicTypeSize,
                       maxValue: Double? = nil) -> Double {
        let raw = base * scale(for: size)
        let floored = max(raw, base * 0.8)
        guard let maxValue else { return floored }
        return min(floored, maxValue)
    }

    /// 是否处于无障碍大字号档（此时横向排布应让位给纵向/换行）。
    static func isAccessibilitySize(_ size: DynamicTypeSize) -> Bool {
        size >= .accessibility1
    }
}

/// VoiceOver 文案拼装：状态不能只靠颜色/图标，必须能念出来。
enum AccessibilityText {
    /// 把非空片段用中文逗号连成一句，空片段与纯空白丢弃，重复片段只念一次。
    static func joined(_ parts: [String?]) -> String {
        var seen = Set<String>()
        var kept: [String] = []
        for part in parts {
            guard let part else { continue }
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            kept.append(trimmed)
        }
        return kept.joined(separator: "，")
    }

    /// 进度百分比文案：夹到 0...100 并四舍五入，NaN/无穷按 0 处理，
    /// 避免 VoiceOver 念出「nan%」。
    static func percent(_ fraction: Double) -> String {
        guard fraction.isFinite else { return "0%" }
        let clamped = min(max(fraction, 0), 1)
        return "\(Int((clamped * 100).rounded()))%"
    }

    /// 开关类控件的状态值（已选/未选、已开启/已关闭由调用方传本地化文案）。
    static func toggleValue(isOn: Bool, on: String, off: String) -> String {
        isOn ? on : off
    }
}

/// 动画统一入口：尊重「减弱动态效果」——开了就返回 nil（无动画直达终态），
/// 没开才给弹簧/缓动。视图层不要再裸写 withAnimation(.spring...)。
enum ThemeMotion {
    static func animation(reduceMotion: Bool, duration: Double = 0.32) -> Animation? {
        reduceMotion ? nil : .spring(response: duration, dampingFraction: 0.86)
    }

    static func fade(reduceMotion: Bool, duration: Double = 0.22) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: duration)
    }
}

extension View {
    /// 纯图标按钮的无障碍接线：补标签 + 保证至少 44pt 点按区（HIG 最小值），
    /// 图标本身不再被 VoiceOver 单独念一遍。
    func iconButtonAccessibility(_ label: LocalizedStringKey) -> some View {
        self
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(label)
    }

    /// 装饰性图标/状态点：对 VoiceOver 隐藏，信息由相邻文字传达。
    func decorativeAccessibility() -> some View {
        accessibilityHidden(true)
    }

    /// 标题语义：让 VoiceOver 的标题转子能跳到这一段。
    func headingAccessibility() -> some View {
        accessibilityAddTraits(.isHeader)
    }
}
