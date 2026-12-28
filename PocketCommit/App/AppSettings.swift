import Foundation
import ObjectiveC
import SwiftUI

/// 主题模式：默认跟随系统，也可手动固定浅色/深色。
/// rawValue 是持久化格式，不要改（改了老用户设置会丢）。
enum ThemeMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    /// nil 表示不强制，交给系统。
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

/// 语言模式：默认跟随系统，也可手动固定中文/English。
/// rawValue 同时是 .lproj 目录名（zh-Hans / en），不要改。
enum LanguageMode: String, CaseIterable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case english = "en"

    var id: String { rawValue }

    /// 注入 SwiftUI environment 的 locale；跟随系统时用系统当前 locale。
    var locale: Locale {
        switch self {
        case .system: return .autoupdatingCurrent
        case .zhHans, .english: return Locale(identifier: rawValue)
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .system: return "跟随系统"
        // 语言名用母语写法，切换后也认得出
        case .zhHans: return "中文"
        case .english: return "English"
        }
    }
}

/// 让 Bundle.main 按所选语言取字符串的经典做法：
/// 把 Bundle.main 的类换成这个子类，localizedString 先去所选 .lproj 里查。
/// 切回跟随系统时把类换回 Bundle 本身，恢复系统行为。
private final class LanguageOverrideBundle: Bundle, @unchecked Sendable {
    static var languageCode: String?

    override func localizedString(forKey key: String, value: String?,
                                  table tableName: String?) -> String {
        if let code = Self.languageCode,
           let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

/// App 设置：编辑器字号 / 主题 / 语言，全部真生效并持久化到 UserDefaults。
/// 单例注入根视图；测试可用独立 UserDefaults suite 构造（appliesLanguage: false，
/// 避免测试把宿主 App 的 Bundle 语言也切掉）。
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let editorFontSizeKey = "settings.editorFontSize"
    static let themeModeKey = "settings.themeMode"
    static let languageModeKey = "settings.languageMode"
    static let showsWhitespaceKey = "settings.showsWhitespace"

    static let defaultEditorFontSize: Double = 13
    static let editorFontSizeRange: ClosedRange<Double> = 11...20

    /// 字号夹到合法范围；NaN/无穷（损坏的持久化值）退回默认，免得滑杆和字体崩。
    static func clampedFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultEditorFontSize }
        return min(max(value, editorFontSizeRange.lowerBound),
                   editorFontSizeRange.upperBound)
    }

    private let defaults: UserDefaults
    private let appliesLanguage: Bool

    @Published var editorFontSize: Double {
        didSet {
            let clamped = Self.clampedFontSize(editorFontSize)
            if clamped != editorFontSize {
                // didSet 里给自己赋值不会再触发 didSet，持久化要在这里补上
                editorFontSize = clamped
                defaults.set(clamped, forKey: Self.editorFontSizeKey)
                return
            }
            defaults.set(editorFontSize, forKey: Self.editorFontSizeKey)
        }
    }

    @Published var themeMode: ThemeMode {
        didSet { defaults.set(themeMode.rawValue, forKey: Self.themeModeKey) }
    }

    @Published var languageMode: LanguageMode {
        didSet {
            defaults.set(languageMode.rawValue, forKey: Self.languageModeKey)
            if appliesLanguage { Self.applyLanguage(languageMode) }
        }
    }

    /// 编辑器显示空白字符（空格圆点 / Tab 箭头 / 行尾空白标色），默认关
    @Published var showsWhitespace: Bool {
        didSet { defaults.set(showsWhitespace, forKey: Self.showsWhitespaceKey) }
    }

    var locale: Locale { languageMode.locale }

    init(defaults: UserDefaults = .standard, appliesLanguage: Bool = true) {
        self.defaults = defaults
        self.appliesLanguage = appliesLanguage

        if let stored = defaults.object(forKey: Self.editorFontSizeKey) as? Double {
            editorFontSize = Self.clampedFontSize(stored)
        } else {
            editorFontSize = Self.defaultEditorFontSize
        }
        themeMode = ThemeMode(rawValue: defaults.string(forKey: Self.themeModeKey) ?? "")
            ?? .system
        languageMode = LanguageMode(rawValue: defaults.string(forKey: Self.languageModeKey) ?? "")
            ?? .system
        showsWhitespace = defaults.bool(forKey: Self.showsWhitespaceKey)

        // 启动时就把上次选的语言装上，首屏即生效
        if appliesLanguage { Self.applyLanguage(languageMode) }
    }

    /// 把语言覆盖装到 Bundle.main 上；system 时卸载，恢复跟随系统。
    static func applyLanguage(_ mode: LanguageMode) {
        switch mode {
        case .system:
            LanguageOverrideBundle.languageCode = nil
            _ = object_setClass(Bundle.main, Bundle.self)
        case .zhHans, .english:
            LanguageOverrideBundle.languageCode = mode.rawValue
            _ = object_setClass(Bundle.main, LanguageOverrideBundle.self)
        }
    }
}
