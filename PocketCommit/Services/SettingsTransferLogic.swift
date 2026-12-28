import Foundation

/// 设置导出/导入纯逻辑。
///
/// 设置包只含偏好（主题/语言/编辑器字号/显示空白字符/文件列表
/// 显示最后提交），不含账号、令牌、草稿、下载记录——换手机或
/// 重装后导入即可恢复手感，登录仍要自己重新授权。
/// 导入校验从严：格式名/版本不对、字段值不合法整包拒绝；
/// 缺失的字段保持本机现值（老版本导出的包也能导）。

struct SettingsSnapshot: Codable, Equatable {
    var themeMode: String?
    var languageMode: String?
    var editorFontSize: Double?
    var showsWhitespace: Bool?
    var showLastCommit: Bool?

    var isEmpty: Bool {
        themeMode == nil && languageMode == nil && editorFontSize == nil
            && showsWhitespace == nil && showLastCommit == nil
    }
}

struct SettingsBundle: Codable, Equatable {
    var format: String
    var version: Int
    var exportedAt: Date
    var settings: SettingsSnapshot
}

enum SettingsField: String, CaseIterable, Identifiable {
    case themeMode
    case languageMode
    case editorFontSize
    case showsWhitespace
    case showLastCommit

    var id: String { rawValue }

    /// 字段名文案 key（中英都在文案库里）。
    var titleKey: String {
        switch self {
        case .themeMode: return "主题"
        case .languageMode: return "语言"
        case .editorFontSize: return "编辑器字号"
        case .showsWhitespace: return "显示空白字符"
        case .showLastCommit: return "显示最后提交"
        }
    }
}

enum SettingsTransferError: Error, Equatable, LocalizedError {
    case tooLarge
    case notSettingsFile
    case unsupportedVersion(Int)
    case empty
    case invalidField(String)

    var errorDescription: String? {
        switch self {
        case .tooLarge:
            return NSLocalizedString(
                "设置文件太大了（超过 1 MB），不像是 PocketCommit 导出的设置。",
                comment: "")
        case .notSettingsFile:
            return NSLocalizedString("这不是 PocketCommit 设置文件，读不出来。",
                                     comment: "")
        case .unsupportedVersion(let version):
            return String(format: NSLocalizedString(
                "设置文件版本 %lld 太新，这个版本的 PocketCommit 读不了，先更新 App。",
                comment: ""), version)
        case .empty:
            return NSLocalizedString("设置文件里没有可导入的设置。", comment: "")
        case .invalidField(let field):
            return String(format: NSLocalizedString(
                "设置文件里的「%@」不合法，整份未导入。", comment: ""), field)
        }
    }
}

enum SettingsTransferLogic {
    static let formatName = "pocketcommit-settings"
    static let currentVersion = 1
    static let maxBundleBytes = 1024 * 1024
    /// 文件列表「显示最后提交」开关的 UserDefaults key，
    /// FileBrowserView 的 @AppStorage 与导入导出共用这一份。
    static let showLastCommitKey = "fileBrowser.showLastCommit"

    // MARK: 快照与应用

    @MainActor
    static func snapshot(from settings: AppSettings,
                         defaults: UserDefaults = .standard) -> SettingsSnapshot {
        SettingsSnapshot(
            themeMode: settings.themeMode.rawValue,
            languageMode: settings.languageMode.rawValue,
            editorFontSize: settings.editorFontSize,
            showsWhitespace: settings.showsWhitespace,
            showLastCommit: defaults.bool(forKey: showLastCommitKey))
    }

    /// 只应用包里有的字段，缺失的保持本机现值；返回实际改动的字段。
    @MainActor
    @discardableResult
    static func apply(_ snapshot: SettingsSnapshot, to settings: AppSettings,
                      defaults: UserDefaults = .standard) -> [SettingsField] {
        let before = self.snapshot(from: settings, defaults: defaults)
        if let raw = snapshot.themeMode, let mode = ThemeMode(rawValue: raw) {
            settings.themeMode = mode
        }
        if let raw = snapshot.languageMode,
           let mode = LanguageMode(rawValue: raw) {
            settings.languageMode = mode
        }
        if let size = snapshot.editorFontSize {
            settings.editorFontSize = AppSettings.clampedFontSize(size)
        }
        if let shows = snapshot.showsWhitespace {
            settings.showsWhitespace = shows
        }
        if let show = snapshot.showLastCommit {
            defaults.set(show, forKey: showLastCommitKey)
        }
        return changedFields(from: before, to: snapshot)
    }

    /// 导入后会变掉的字段（包里有、且与本机现值不同）。
    static func changedFields(from current: SettingsSnapshot,
                              to incoming: SettingsSnapshot) -> [SettingsField] {
        var fields: [SettingsField] = []
        if let value = incoming.themeMode, value != current.themeMode {
            fields.append(.themeMode)
        }
        if let value = incoming.languageMode, value != current.languageMode {
            fields.append(.languageMode)
        }
        if let value = incoming.editorFontSize,
           AppSettings.clampedFontSize(value) != current.editorFontSize {
            fields.append(.editorFontSize)
        }
        if let value = incoming.showsWhitespace,
           value != current.showsWhitespace {
            fields.append(.showsWhitespace)
        }
        if let value = incoming.showLastCommit,
           value != current.showLastCommit {
            fields.append(.showLastCommit)
        }
        return fields
    }

    // MARK: 导出

    static func encode(_ snapshot: SettingsSnapshot,
                       now: Date = Date()) -> Data? {
        let bundle = SettingsBundle(format: formatName,
                                    version: currentVersion,
                                    exportedAt: now, settings: snapshot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(bundle)
    }

    static func fileName(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "pocketcommit-settings-\(formatter.string(from: now)).json"
    }

    // MARK: 导入校验

    static func decode(_ data: Data) throws -> SettingsBundle {
        guard data.count <= maxBundleBytes else {
            throw SettingsTransferError.tooLarge
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let bundle = try? decoder.decode(SettingsBundle.self, from: data),
              bundle.format == formatName else {
            throw SettingsTransferError.notSettingsFile
        }
        guard bundle.version <= currentVersion else {
            throw SettingsTransferError.unsupportedVersion(bundle.version)
        }
        guard bundle.version >= 1 else {
            throw SettingsTransferError.notSettingsFile
        }
        var settings = bundle.settings
        guard !settings.isEmpty else { throw SettingsTransferError.empty }
        if let raw = settings.themeMode, ThemeMode(rawValue: raw) == nil {
            throw SettingsTransferError.invalidField(
                NSLocalizedString("主题", comment: ""))
        }
        if let raw = settings.languageMode, LanguageMode(rawValue: raw) == nil {
            throw SettingsTransferError.invalidField(
                NSLocalizedString("语言", comment: ""))
        }
        if let size = settings.editorFontSize {
            // JSON 里写不出 NaN，但负数/离谱大值说明文件被改坏了
            guard size.isFinite, size > 0, size <= 200 else {
                throw SettingsTransferError.invalidField(
                    NSLocalizedString("编辑器字号", comment: ""))
            }
            settings.editorFontSize = AppSettings.clampedFontSize(size)
        }
        return SettingsBundle(format: bundle.format, version: bundle.version,
                              exportedAt: bundle.exportedAt, settings: settings)
    }
}
