import SwiftUI
import UniformTypeIdentifiers

/// 设置导出/导入：把主题/语言/字号等偏好存成 JSON 文件，
/// 换手机或重装后导入恢复。文件不含账号与令牌，
/// 导入前先预览会改哪几项，确认后立即生效。
struct SettingsTransferView: View {
    @EnvironmentObject var settings: AppSettings

    @State private var showExporter = false
    @State private var exportData: Data?
    @State private var exportFilename = "pocketcommit-settings.json"
    @State private var showImporter = false
    @State private var pendingBundle: SettingsBundle?
    @State private var showImportPreview = false
    @State private var shareItem: ShareURLItem?
    @State private var message: String?

    struct ShareURLItem: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    private var current: SettingsSnapshot {
        SettingsTransferLogic.snapshot(from: settings)
    }

    var body: some View {
        List {
            Section {
                valueRow("主题", themeText(current.themeMode))
                valueRow("语言", languageText(current.languageMode))
                valueRow("编辑器字号",
                         "\(Int(current.editorFontSize ?? AppSettings.defaultEditorFontSize)) pt")
                valueRow("显示空白字符", onOff(current.showsWhitespace))
                valueRow("显示最后提交", onOff(current.showLastCommit))
            } header: {
                Text("当前设置")
            } footer: {
                Text("导出文件只含上面这些偏好，不含账号、令牌、草稿和下载记录。换手机或重装后导入，登录仍要自己重新授权。")
            }

            Section {
                Button {
                    startExport()
                } label: {
                    Label("导出设置文件", systemImage: "square.and.arrow.up")
                }
                Button {
                    startShare()
                } label: {
                    Label("分享设置文件",
                          systemImage: "square.and.arrow.up.on.square")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("导入设置文件", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("导入前会先预览文件里的设置和将改动的项，确认后立即生效，不用重启。文件里没有的项保持本机现值。")
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("设置导出/导入")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $showExporter,
                      document: RawFileDocument(data: exportData ?? Data()),
                      contentType: .json,
                      defaultFilename: exportFilename) { result in
            if case .failure(let error) = result {
                message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showImportPreview) {
            if let pendingBundle {
                SettingsImportPreviewView(bundle: pendingBundle,
                                          current: current) {
                    applyImport(pendingBundle)
                }
            }
        }
        .sheet(item: $shareItem) { item in
            DraftShareSheet(url: item.url)
        }
        .alert("设置导出/导入", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func valueRow(_ title: LocalizedStringKey,
                          _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(verbatim: value).foregroundStyle(Theme.textSecondary)
        }
    }

    private func themeText(_ raw: String?) -> String {
        switch ThemeMode(rawValue: raw ?? "") {
        case .light: return NSLocalizedString("浅色", comment: "")
        case .dark: return NSLocalizedString("深色", comment: "")
        default: return NSLocalizedString("跟随系统", comment: "")
        }
    }

    private func languageText(_ raw: String?) -> String {
        switch LanguageMode(rawValue: raw ?? "") {
        case .zhHans: return "中文"
        case .english: return "English"
        default: return NSLocalizedString("跟随系统", comment: "")
        }
    }

    private func onOff(_ value: Bool?) -> String {
        value == true
            ? NSLocalizedString("开", comment: "")
            : NSLocalizedString("关", comment: "")
    }

    private func startExport() {
        guard let data = SettingsTransferLogic.encode(current) else {
            message = NSLocalizedString("设置导出失败，再试一次。", comment: "")
            return
        }
        exportData = data
        exportFilename = SettingsTransferLogic.fileName()
        showExporter = true
    }

    private func startShare() {
        guard let data = SettingsTransferLogic.encode(current) else {
            message = NSLocalizedString("设置导出失败，再试一次。", comment: "")
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(SettingsTransferLogic.fileName())
        do {
            try data.write(to: url, options: .atomic)
            shareItem = ShareURLItem(url: url)
        } catch {
            message = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                message = NSLocalizedString(
                    "读不到这个文件，换个位置再试。", comment: "")
                return
            }
            do {
                pendingBundle = try SettingsTransferLogic.decode(data)
                showImportPreview = true
            } catch {
                message = (error as? SettingsTransferError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func applyImport(_ bundle: SettingsBundle) {
        let changed = SettingsTransferLogic.apply(bundle.settings, to: settings)
        if changed.isEmpty {
            message = NSLocalizedString(
                "文件里的设置和本机一样，没有需要改动的。", comment: "")
        } else {
            let names = changed.map {
                NSLocalizedString($0.titleKey, comment: "")
            }.joined(separator: NSLocalizedString("、", comment: ""))
            message = String(format: NSLocalizedString(
                "已导入并生效：%@。", comment: ""), names)
        }
    }
}

/// 导入预览：文件里的值与本机现值对照，标出将改动的项。
struct SettingsImportPreviewView: View {
    let bundle: SettingsBundle
    let current: SettingsSnapshot
    let onApply: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var changed: [SettingsField] {
        SettingsTransferLogic.changedFields(from: current,
                                            to: bundle.settings)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("导出时间")
                        Spacer()
                        Text(bundle.exportedAt.formatted(
                            date: .abbreviated, time: .shortened))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    HStack {
                        Text("将改动")
                        Spacer()
                        Text(changed.isEmpty
                             ? NSLocalizedString("无（与本机一样）", comment: "")
                             : changed.map {
                                 NSLocalizedString($0.titleKey, comment: "")
                             }.joined(separator:
                                 NSLocalizedString("、", comment: "")))
                            .foregroundStyle(changed.isEmpty
                                             ? Theme.textSecondary
                                             : Theme.accent)
                            .multilineTextAlignment(.trailing)
                    }
                }
                Section("文件里的设置") {
                    ForEach(SettingsField.allCases) { field in
                        HStack {
                            Text(LocalizedStringKey(field.titleKey))
                            if changed.contains(field) {
                                Image(systemName: "arrow.right.circle.fill")
                                    .foregroundStyle(Theme.accent)
                                    .decorativeAccessibility()
                            }
                            Spacer()
                            Text(verbatim: valueText(field,
                                                     in: bundle.settings))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("导入设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入并生效") {
                        onApply()
                        dismiss()
                    }
                    .disabled(changed.isEmpty)
                }
            }
        }
    }

    private func valueText(_ field: SettingsField,
                           in snapshot: SettingsSnapshot) -> String {
        switch field {
        case .themeMode:
            guard let raw = snapshot.themeMode else { return keepText }
            switch ThemeMode(rawValue: raw) {
            case .light: return NSLocalizedString("浅色", comment: "")
            case .dark: return NSLocalizedString("深色", comment: "")
            default: return NSLocalizedString("跟随系统", comment: "")
            }
        case .languageMode:
            guard let raw = snapshot.languageMode else { return keepText }
            switch LanguageMode(rawValue: raw) {
            case .zhHans: return "中文"
            case .english: return "English"
            default: return NSLocalizedString("跟随系统", comment: "")
            }
        case .editorFontSize:
            guard let size = snapshot.editorFontSize else { return keepText }
            return "\(Int(size)) pt"
        case .showsWhitespace:
            guard let value = snapshot.showsWhitespace else { return keepText }
            return onOff(value)
        case .showLastCommit:
            guard let value = snapshot.showLastCommit else { return keepText }
            return onOff(value)
        }
    }

    private var keepText: String {
        NSLocalizedString("保持本机现值", comment: "")
    }

    private func onOff(_ value: Bool) -> String {
        value ? NSLocalizedString("开", comment: "")
              : NSLocalizedString("关", comment: "")
    }
}
