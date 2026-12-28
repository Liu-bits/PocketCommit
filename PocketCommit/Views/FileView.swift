import SwiftUI
import WebKit

struct FileView: View {
    let repo: Repository
    let branch: String
    let path: String
    let headSHA: String
    /// 外层（多标签页）传入的编辑器字号；不传时读设置
    var editorFontSize: CGFloat? = nil
    /// 深链接带的行号（#L10）：打开后切代码模式并滚到该行
    var initialLine: Int? = nil

    @EnvironmentObject var drafts: DraftStore
    @EnvironmentObject var settings: AppSettings
    @State private var originalText: String?
    @State private var imageData: Data?
    @State private var editedText = ""
    @State private var mode: Mode = .preview
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var showFind = false
    @State private var findText = ""
    @State private var replaceText = ""
    @State private var findOptions = FindOptions()
    @State private var currentMatchIndex: Int?
    @State private var replaceFeedback: String?
    @State private var focusRange: NSRange?
    @State private var foldedStartLines: Set<Int> = []
    @State private var savedFlash = false
    @State private var showOutline = false
    @State private var showBookmarks = false
    @State private var outlineSymbols: [SymbolItem] = []
    @State private var scrollToLine: Int?
    @State private var showSnippetShare = false
    @State private var autosaveTask: Task<Void, Never>?
    @State private var autosaveState: AutosaveState = .idle
    @State private var showCommit = false
    @State private var shareItem: ShareFileItem?
    /// 派生数据缓存：折叠区/行数字节/diff 徽章都不在 body 里现算，
    /// 否则每次渲染（打字、滚动触发重绘）都要全文件扫描，滑动发卡。
    @State private var cachedFoldRegions: [FoldRegion] = []
    @State private var cachedLineCount = 0
    @State private var cachedCharacterCount = 0
    @State private var cachedByteCount = 0
    @State private var cachedFormat: FileTextFormat?
    @State private var diffAdded = 0
    @State private var diffRemoved = 0
    @State private var derivedTask: Task<Void, Never>?

    struct ShareFileItem: Identifiable { let url: URL; var id: String { url.path } }

    enum AutosaveState: Equatable {
        case idle            // 没改过 / 已与原文一致
        case pending         // 改了，防抖等待中
        case saved(Date)     // 已自动存草稿
    }
    @State private var showFileExporter = false
    @State private var exportError: String?
    @State private var showLineJump = false
    @State private var lineJumpInput = ""
    @State private var showFormatDetail = false
    /// 打开时从原始字节检测的编码（换行统计随编辑实时重算）
    @State private var fileFormat: FileTextFormat?
    /// 当前内容来自离线缓存时的时间（断网打开看过的文件）
    @State private var cachedAt: Date?

    enum Mode: CaseIterable {
        case preview, code, edit
        var label: LocalizedStringKey {
            switch self {
            case .preview: return "预览"
            case .code: return "代码"
            case .edit: return "编辑"
            }
        }
    }

    private var language: String { SyntaxHighlighter.language(forPath: path) }
    private var isImage: Bool { SyntaxHighlighter.isImage(path: path) }
    private var hasPreview: Bool {
        isImage || ["markdown", "html", "json"].contains(language)
    }
    private var existingDraft: DraftChange? {
        drafts.changes(repo: repo.fullName, branch: branch).first { $0.path == path }
    }
    private var isDirty: Bool { editedText != (originalText ?? "") }
    private var fontSize: CGFloat {
        editorFontSize ?? CGFloat(settings.editorFontSize)
    }

    /// 当前查找的全部匹配；正则写错时 matches 为空、error 有值，界面如实提示
    private var findResult: (matches: [NSRange], error: String?) {
        guard showFind, !findText.isEmpty else { return ([], nil) }
        do {
            return (try FindReplaceEngine.matches(
                in: editedText, pattern: findText, options: findOptions), nil)
        } catch FindReplaceError.invalidRegex {
            return ([], NSLocalizedString("正则表达式无效", comment: ""))
        } catch {
            return ([], error.localizedDescription)
        }
    }

    /// 可折叠区域走缓存（refreshFoldRegions 在打开/离开编辑时算一次），
    /// body 只读缓存，不再每次渲染全文件扫描。
    private var foldRegions: [FoldRegion] { cachedFoldRegions }

    var body: some View {
        VStack(spacing: 0) {
            editorHeader

            if let cachedAt {
                Label(String(format: NSLocalizedString(
                    "离线缓存 · %@，联网后重新打开看最新内容", comment: ""),
                    cachedAt.formatted(date: .abbreviated, time: .shortened)),
                      systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            if let fileFormat, fileFormat.encoding.convertsToUTF8OnSave,
               !loading, errorMessage == nil {
                Label(String(format: NSLocalizedString(
                    "原文件编码为 %@，编辑后提交会转为 UTF-8", comment: ""),
                    fileFormat.encoding.rawValue),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Theme.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            if showFind && mode != .preview {
                findBar
            }

            Group {
                if loading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在打开文件…").foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ErrorRetryView(message: errorMessage, title: "打不开",
                                   icon: "exclamationmark.triangle") {
                        Task { await load() }
                    }
                } else if isImage {
                    imagePreview
                } else {
                    switch mode {
                    case .preview:
                        previewView
                    case .code:
                        CodeEditorView(text: .constant(editedText), language: language,
                                       isEditable: false, searchTerm: findText,
                                       searchOptions: findOptions,
                                       foldRegions: foldRegions,
                                       foldedStartLines: foldedStartLines,
                                       onToggleFold: toggleFold,
                                       focusRange: $focusRange,
                                       showsWhitespace: settings.showsWhitespace,
                                       fontSize: fontSize, scrollToLine: $scrollToLine)
                    case .edit:
                        CodeEditorView(text: $editedText, language: language,
                                       isEditable: true, searchTerm: findText,
                                       searchOptions: findOptions,
                                       focusRange: $focusRange,
                                       showsWhitespace: settings.showsWhitespace,
                                       fontSize: fontSize, scrollToLine: $scrollToLine)
                    }
                }
            }

            if showCommitCard {
                commitCard
            } else if !isImage && !loading && errorMessage == nil {
                editorGlassToolbar
            }
        }
        .appBackground()
        // 文件名/路径已在演示图式顶栏里，导航栏只留返回与 … 菜单，不重复占高
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { fileToolbar }
        .task {
            await load()
            refreshFoldRegions()
            refreshDerivedStats(immediate: true)
            if let initialLine, initialLine > 0, errorMessage == nil, !isImage {
                mode = .code
                scrollToLine = initialLine
            }
        }
        .sheet(isPresented: $showOutline) {
            OutlineSheetView(symbols: outlineSymbols,
                             repoFullName: repo.fullName, branch: branch,
                             path: path) { line in
                showOutline = false
                jump(to: .init(line: line, column: nil))
            }
        }
        .sheet(isPresented: $showBookmarks) {
            BookmarksSheetView(repoFullName: repo.fullName, branch: branch,
                               path: path, source: editedText) { line in
                showBookmarks = false
                jump(to: .init(line: line, column: nil))
            }
        }
        .sheet(isPresented: $showSnippetShare) {
            SnippetShareView(repo: repo, branch: branch, path: path, source: editedText)
        }
        .sheet(isPresented: $showCommit) {
            CommitReviewView(repo: repo, branch: branch)
        }
        .sheet(item: $shareItem) { item in
            DraftShareSheet(url: item.url)
        }
        .sheet(isPresented: $showLineJump) {
            lineJumpSheet
        }
        .sheet(isPresented: $showFormatDetail) {
            formatDetailSheet
        }
        .fileExporter(isPresented: $showFileExporter,
                      document: RawFileDocument(data: fileData ?? Data()),
                      contentType: .data,
                      defaultFilename: (path as NSString).lastPathComponent) { result in
            if case .failure(let error) = result {
                exportError = error.localizedDescription
            }
        }
        .alert("保存文件失败", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } })) {
            Button("好", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .onChange(of: editedText) { _, _ in
            scheduleAutosave()
            refreshDerivedStats(immediate: false)
        }
        .onChange(of: mode) { _, newMode in
            // 编辑里改过的内容离开编辑后才重算折叠区，打字过程不扫文件
            if newMode != .edit { refreshFoldRegions() }
        }
        .onChange(of: findText) { _, _ in
            currentMatchIndex = nil
            replaceFeedback = nil
        }
        .onChange(of: findOptions) { _, _ in
            currentMatchIndex = nil
            replaceFeedback = nil
        }
        .onDisappear {
            autosaveTask?.cancel()
            derivedTask?.cancel()
            // 离开页面自动存草稿防丢：切到预览/代码页再离开也一样，
            // 不能只认编辑模式（loading/加载失败时 isDirty 为 false，不会误存）
            if !loading && errorMessage == nil && isDirty { saveDraft() }
        }
    }


    // MARK: 演示图顶栏：居中文件名 + 分支·语言 / 工具行 / 底部提交卡

    private var languageDisplayName: String {
        switch language {
        case "swift": return "Swift"
        case "markdown": return "Markdown"
        case "javascript": return "JavaScript"
        case "typescript": return "TypeScript"
        case "html": return "HTML"
        case "css": return "CSS"
        case "json": return "JSON"
        case "yaml": return "YAML"
        case "sql": return "SQL"
        case "cpp": return "C++"
        case "csharp": return "C#"
        default: return language.isEmpty ? "" : language.capitalized
        }
    }

    /// 已改文件数：本文件未存草稿的改动 + 已存草稿（本文件已存时不重复算）
    private var changedFileCount: Int {
        let stored = drafts.changes(repo: repo.fullName, branch: branch).count
        return stored + (isDirty && existingDraft == nil ? 1 : 0)
    }

    private var showCommitCard: Bool {
        !isImage && !loading && errorMessage == nil && changedFileCount > 0
    }

    private var editorHeader: some View {
        VStack(spacing: 8) {
            VStack(spacing: 2) {
                Text((path as NSString).lastPathComponent)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(verbatim: languageDisplayName.isEmpty
                         ? branch : "\(branch) · \(languageDisplayName)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !isImage && !loading && errorMessage == nil {
                        Text(verbatim: "·").foregroundStyle(Theme.textSecondary)
                        savedStateLabel
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: "\(path) · \(branch)"))

            if !isImage {
                HStack(spacing: 2) {
                    modeToggle
                    Spacer(minLength: 4)
                    glassToolButton("magnifyingglass", label: "查找",
                                    active: showFind) {
                        showFind.toggle()
                        if showFind && mode == .preview { mode = .code }
                    }
                    glassToolButton("list.bullet.indent", label: "大纲") {
                        outlineSymbols = SymbolOutline.parse(
                            source: editedText, language: language)
                        showOutline = true
                    }
                    glassToolButton("bookmark", label: "书签") {
                        showBookmarks = true
                    }
                    if let format = cachedFormat {
                        glassToolButton("doc.text", label: "文件编码与换行符",
                                        tint: format.encoding.convertsToUTF8OnSave
                                            || format.lineEndingKind == .mixed
                                            ? Theme.orange : nil) {
                            showFormatDetail = true
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    /// 演示图底部提交卡：提交信息入口（点开现有提交审查页填写，不另造输入）、
    /// +N/-N 与已改文件数、蓝色大按钮走现有存草稿→提交流程。
    private var commitCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("提交信息")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Circle().fill(Color.blue).frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Spacer()
                if diffAdded > 0 || diffRemoved > 0 {
                    HStack(spacing: 5) {
                        Text("+\(diffAdded)").foregroundStyle(Theme.green)
                        Text("−\(diffRemoved)").foregroundStyle(Theme.red)
                    }
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .glassEffect(.regular, in: Capsule())
                    .accessibilityElement(children: .combine)
                }
            }
            Button {
                if isDirty { saveDraft() }
                showCommit = true
            } label: {
                HStack {
                    Text("写一句这次改了什么")
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.surface.opacity(0.55),
                            in: RoundedRectangle(cornerRadius: 12,
                                                 style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.border.opacity(0.6), lineWidth: 0.7)
                }
                .contentShape(RoundedRectangle(cornerRadius: 12,
                                               style: .continuous))
            }
            .buttonStyle(.plain)
            HStack(spacing: 6) {
                if diffAdded > 0 || diffRemoved > 0 {
                    Text("+\(diffAdded)").foregroundStyle(Theme.green)
                    Text("−\(diffRemoved)").foregroundStyle(Theme.red)
                    Text(verbatim: "·")
                }
                Text(String(format: NSLocalizedString(
                    "提交 %lld 个文件", comment: ""), changedFileCount))
            }
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(Theme.textSecondary)
            Button {
                if isDirty { saveDraft() }
                showCommit = true
            } label: {
                HStack {
                    Spacer()
                    Text("提交")
                        .font(.headline)
                    Spacer()
                    Image(systemName: "checkmark.circle")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
            }
            .buttonStyle(.glassProminent)
            .tint(.blue)
            .controlSize(.large)
            Text(String(format: NSLocalizedString(
                "提交到 %@", comment: ""), branch))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity)
        }
        .padding(14)
        .cardStyle(cornerRadius: 24)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    /// Edit / Preview 两段切换（演示图）：Preview 在有预览时是渲染预览，
    /// 无预览时是只读代码；纯代码模式仍可在 … 菜单里显式进入，不删功能。
    private var modeToggle: some View {
        HStack(spacing: 2) {
            modeSegment(title: Mode.edit.label, selected: mode == .edit) {
                mode = .edit
            }
            modeSegment(title: Mode.preview.label, selected: mode != .edit) {
                mode = hasPreview ? .preview : .code
            }
        }
        .padding(2)
        .glassEffect(.regular, in: Capsule())
    }

    private func modeSegment(title: LocalizedStringKey, selected: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .background(selected ? Color.white : Color.clear, in: Capsule())
                .foregroundStyle(selected ? Color.black : Theme.textSecondary)
                .shadow(color: Color.black.opacity(selected ? 0.14 : 0),
                        radius: 4, x: 0, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 分支行右侧的保存状态：没改动也明说「已保存」，不留空白让人猜。
    @ViewBuilder
    private var savedStateLabel: some View {
        switch autosaveState {
        case .pending:
            Label("未保存更改…", systemImage: "pencil.circle")
                .font(.caption).foregroundStyle(Theme.orange)
        case .saved(let date):
            Label(String(format: NSLocalizedString("已自动保存 %@", comment: ""),
                         date.formatted(date: .omitted, time: .standard)),
                  systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(Theme.green)
        case .idle:
            if existingDraft != nil {
                Label("有未提交草稿", systemImage: "tray.full")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            } else if !loading && errorMessage == nil {
                Label("已保存", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(Theme.green)
            }
        }
    }

    // MARK: 工具栏：顶栏只留 … 菜单，次要动作全收进去（功能不删）

    @ToolbarContentBuilder
    private var fileToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { moreMenu }
    }

    @ViewBuilder
    private var moreMenu: some View {
                Menu {
                    if !isImage {
                        Button {
                            showFind.toggle()
                            if mode == .preview { mode = .code }
                        } label: {
                            Label("查找", systemImage: "magnifyingglass")
                        }
                        Button {
                            outlineSymbols = SymbolOutline.parse(
                                source: editedText, language: language)
                            showOutline = true
                        } label: {
                            Label("大纲", systemImage: "list.bullet.indent")
                        }
                        Button {
                            showBookmarks = true
                        } label: {
                            Label("书签", systemImage: "bookmark")
                        }
                        if hasPreview && mode != .code {
                            Button { mode = .code } label: {
                                Label(Mode.code.label, systemImage: "chevron.left.forwardslash.chevron.right")
                            }
                        }
                        if mode == .code {
                            Button {
                                foldedStartLines = Set(cachedFoldRegions.map(\.startLine))
                            } label: {
                                Label("全部折叠", systemImage: "rectangle.compress.vertical")
                            }
                            .disabled(cachedFoldRegions.isEmpty)
                            Button {
                                foldedStartLines = []
                            } label: {
                                Label("全部展开", systemImage: "rectangle.expand.vertical")
                            }
                            .disabled(foldedStartLines.isEmpty)
                        }
                        if mode == .edit {
                            Button { saveDraft() } label: {
                                Label(savedFlash ? "已存草稿" : "存草稿",
                                      systemImage: savedFlash ? "checkmark" : "tray.and.arrow.down")
                            }
                            .disabled(!isDirty && existingDraft == nil)
                        }
                        Divider()
                    }
                    NavigationLink {
                        FileHistoryView(repo: repo, branch: branch, path: path)
                    } label: {
                        Label("文件历史", systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink {
                        BlameView(repo: repo, branch: branch, path: path)
                    } label: {
                        Label("Blame", systemImage: "person.text.rectangle")
                    }
                    if !isImage {
                        Button {
                            lineJumpInput = ""
                            showLineJump = true
                        } label: {
                            Label("跳转到行…", systemImage: "arrow.turn.down.right")
                        }
                        Toggle(isOn: Binding(
                            get: { settings.showsWhitespace },
                            set: { settings.showsWhitespace = $0 })) {
                            Label("显示空白字符", systemImage: "space")
                        }
                        Button {
                            showSnippetShare = true
                        } label: {
                            Label("分享代码片段", systemImage: "text.quote")
                        }
                    }
                    Button {
                        showFileExporter = true
                    } label: {
                        Label("下载此文件", systemImage: "arrow.down.doc")
                    }
                    .disabled(fileData == nil)
                    // 临时文件只在点按时写：以前菜单每次渲染都写盘，是滑动卡的来源之一
                    Button {
                        if let url = tempFileURL() { shareItem = ShareFileItem(url: url) }
                    } label: {
                        Label("分享此文件", systemImage: "square.and.arrow.up")
                    }
                    .disabled(fileData == nil)
                    if let url = ShareTools.filePermalink(
                        repoFullName: repo.fullName, branch: branch, path: path) {
                        Link(destination: url) {
                            Label("在 GitHub 网页打开", systemImage: "safari")
                        }
                    }
                    Divider()
                    RepoShareMenuItems(repo: repo)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 36, height: 36)
                        .glassEffect(.regular, in: Circle())
                        .contentShape(Circle())
                }
                .iconButtonAccessibility("更多操作")
    }

    // MARK: 查找替换栏

    private var findBar: some View {
        let result = findResult
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("查找", text: $findText)
                    .textFieldStyle(.roundedBorder)
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
                if !findText.isEmpty {
                    Text(matchCountText(matches: result.matches, error: result.error))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(result.error == nil
                                         ? Theme.textSecondary : Theme.red)
                        .fixedSize()
                }
                Button { jumpToMatch(previous: true) } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(result.matches.isEmpty)
                .accessibilityLabel("上一个匹配")
                Button { jumpToMatch(previous: false) } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(result.matches.isEmpty)
                .accessibilityLabel("下一个匹配")
                Button {
                    showFind = false
                    findText = ""
                } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityLabel("关闭查找")
            }
            if mode == .edit {
                HStack(spacing: 8) {
                    TextField("替换为", text: $replaceText)
                        .textFieldStyle(.roundedBorder)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    Button("替换") { replaceCurrentMatch() }
                        .font(.subheadline)
                        .disabled(result.matches.isEmpty)
                    Button("全部替换") { replaceAllMatches() }
                        .font(.subheadline)
                        .disabled(result.matches.isEmpty)
                }
            }
            HStack(spacing: 8) {
                findOptionChip(title: ".*", label: "正则表达式",
                               isOn: $findOptions.useRegex)
                findOptionChip(title: "Aa", label: "区分大小写",
                               isOn: $findOptions.caseSensitive)
                findOptionChip(title: "\\b", label: "全词匹配",
                               isOn: $findOptions.wholeWord)
                Spacer()
                if let replaceFeedback {
                    Text(replaceFeedback)
                        .font(.caption)
                        .foregroundStyle(Theme.green)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func findOptionChip(title: String, label: LocalizedStringKey,
                                isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(verbatim: title)
                .font(.caption.monospaced().bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isOn.wrappedValue
                            ? Theme.accent.opacity(0.25) : Theme.surface)
                .foregroundStyle(isOn.wrappedValue
                                 ? Theme.accent : Theme.textSecondary)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(
                    isOn.wrappedValue ? Theme.accent : Theme.border, lineWidth: 1))
        }
        .accessibilityLabel(label)
        .accessibilityValue(isOn.wrappedValue
                            ? NSLocalizedString("开", comment: "")
                            : NSLocalizedString("关", comment: ""))
    }

    private func matchCountText(matches: [NSRange], error: String?) -> String {
        if let error { return error }
        if matches.isEmpty {
            return NSLocalizedString("无匹配", comment: "")
        }
        if let currentMatchIndex, currentMatchIndex < matches.count {
            return String(format: NSLocalizedString("%lld/%lld 处", comment: ""),
                          currentMatchIndex + 1, matches.count)
        }
        return String(format: NSLocalizedString("%lld 处匹配", comment: ""),
                      matches.count)
    }

    /// 上一个/下一个：环绕定位并选中。折叠会让显示偏移和原文对不上，
    /// 跳转前清掉折叠，保证选中位置准确。
    private func jumpToMatch(previous: Bool) {
        let matches = findResult.matches
        guard !matches.isEmpty else { return }
        let index: Int
        if let currentMatchIndex {
            index = previous
                ? (currentMatchIndex - 1 + matches.count) % matches.count
                : (currentMatchIndex + 1) % matches.count
        } else {
            index = previous ? matches.count - 1 : 0
        }
        currentMatchIndex = index
        foldedStartLines = []
        focusRange = matches[index]
    }

    /// 替换当前处（没定位过就先定位第一处，不盲替换）
    private func replaceCurrentMatch() {
        let matches = findResult.matches
        guard !matches.isEmpty else { return }
        guard let index = currentMatchIndex, index < matches.count else {
            jumpToMatch(previous: false)
            return
        }
        do {
            editedText = try FindReplaceEngine.replaceOne(
                in: editedText, range: matches[index], pattern: findText,
                replacement: replaceText, options: findOptions)
            replaceFeedback = NSLocalizedString("已替换 1 处", comment: "")
            // 下一处会顶到同一位置；越界就钳到最后一处
            let remaining = findResult.matches.count
            currentMatchIndex = remaining == 0 ? nil : min(index, remaining - 1)
            if let currentMatchIndex {
                focusRange = findResult.matches[currentMatchIndex]
            }
        } catch {
            replaceFeedback = NSLocalizedString("正则表达式无效", comment: "")
        }
    }

    private func replaceAllMatches() {
        do {
            let outcome = try FindReplaceEngine.replaceAll(
                in: editedText, pattern: findText, replacement: replaceText,
                options: findOptions)
            editedText = outcome.text
            currentMatchIndex = nil
            replaceFeedback = String(
                format: NSLocalizedString("已替换 %lld 处", comment: ""),
                outcome.count)
        } catch {
            replaceFeedback = NSLocalizedString("正则表达式无效", comment: "")
        }
    }

    private func toggleFold(_ startLine: Int) {
        if foldedStartLines.contains(startLine) {
            foldedStartLines.remove(startLine)
        } else {
            foldedStartLines.insert(startLine)
        }
    }

    /// 底部玻璃工具栏（演示图）：常用动作一排图标 + 缓存的行数；
    /// 字符/字节/编码详情点格式图标进二级页看，不再横向滚动一长条。
    private var editorGlassToolbar: some View {
        HStack(spacing: 4) {
            glassToolButton("magnifyingglass", label: "查找",
                            active: showFind) {
                showFind.toggle()
                if showFind && mode == .preview { mode = .code }
            }
            glassToolButton("list.bullet.indent", label: "大纲") {
                outlineSymbols = SymbolOutline.parse(
                    source: editedText, language: language)
                showOutline = true
            }
            glassToolButton("bookmark", label: "书签") { showBookmarks = true }
            Button {
                lineJumpInput = ""
                showLineJump = true
            } label: {
                Text(String(format: NSLocalizedString("%lld 行", comment: ""),
                            cachedLineCount))
                    .font(.caption.weight(.medium).monospacedDigit())
                    .padding(.horizontal, 8)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.textSecondary)
            .accessibilityLabel("跳转到行")
            if let format = cachedFormat {
                glassToolButton("doc.text", label: "文件编码与换行符",
                                tint: format.encoding.convertsToUTF8OnSave
                                    || format.lineEndingKind == .mixed
                                    ? Theme.orange : nil) {
                    showFormatDetail = true
                }
            }
            glassToolButton(savedFlash ? "checkmark" : "tray.and.arrow.down",
                            label: savedFlash ? "已存草稿" : "存草稿",
                            tint: savedFlash ? Theme.green : nil) {
                saveDraft()
            }
            .disabled(!isDirty && existingDraft == nil)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    private func glassToolButton(_ icon: String, label: LocalizedStringKey,
                                 active: Bool = false, tint: Color? = nil,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body)
                .frame(width: 42, height: 40)
                .background(active ? Theme.accent.opacity(0.22) : Color.clear,
                            in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint ?? (active ? Theme.accent : Theme.textPrimary))
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// 当前格式：编码用打开时检测值，换行统计按当前文本实时重算
    private var currentFormat: FileTextFormat? {
        fileFormat?.updatingLineEndings(from: editedText)
    }

    // MARK: 行号跳转

    private var lineJumpSheet: some View {
        let totalLines = max(1, cachedLineCount)
        let target = LineJumpLogic.parse(lineJumpInput, totalLines: totalLines)
        return NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(String(format: NSLocalizedString(
                    "这个文件共 %lld 行。输入行号，或 42:5 跳到行:列，50%% 跳到全文中间。", comment: ""),
                    totalLines))
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                TextField("行号", text: $lineJumpInput)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
                    .font(.title3.monospacedDigit())
                    .onSubmit { if let target { jump(to: target) } }
                if !lineJumpInput.trimmingCharacters(in: .whitespaces).isEmpty,
                   target == nil {
                    Label(String(format: NSLocalizedString(
                        "无法跳转：请输入 1 到 %lld 之间的行号", comment: ""),
                        totalLines), systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(Theme.red)
                }
                HStack(spacing: 10) {
                    Button("首行") { jump(to: .init(line: 1, column: nil)) }
                    Button("中间") {
                        jump(to: .init(line: max(1, totalLines / 2), column: nil))
                    }
                    Button("末行") { jump(to: .init(line: totalLines, column: nil)) }
                    Spacer()
                    Button("跳转") { if let target { jump(to: target) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(target == nil)
                }
                .font(.subheadline)
                Spacer()
            }
            .padding(16)
            .appBackground()
            .navigationTitle("跳转到行")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showLineJump = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func jump(to target: LineJumpLogic.Target) {
        showLineJump = false
        // 目标行被折叠藏住时先展开遮挡；带列定位时清折叠保偏移准确
        if target.column != nil {
            foldedStartLines = []
        } else {
            foldedStartLines = CodeFolding.unfolding(
                line: target.line, regions: CodeFolding.regions(in: editedText),
                foldedStarts: foldedStartLines)
        }
        if mode == .preview { mode = .code }
        // 等 sheet 收起、编辑器挂载后再下发目标（同大纲跳转）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if let column = target.column,
               let offset = LineJumpLogic.utf16Offset(
                   line: target.line, column: column, in: editedText) {
                focusRange = NSRange(location: offset, length: 0)
            } else {
                scrollToLine = target.line
            }
        }
    }

    // MARK: 编码 / 换行详情

    private var formatDetailSheet: some View {
        NavigationStack {
            List {
                if let format = currentFormat {
                    Section("编码") {
                        LabeledContent("检测结果", value: format.encoding.rawValue)
                        if format.encoding.convertsToUTF8OnSave {
                            Label("编辑后提交草稿会把文件转为 UTF-8，原编码不会保留。",
                                  systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(Theme.orange)
                        } else {
                            Text("提交草稿时编码不变。")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Section("换行符") {
                        LabeledContent("LF（Unix）", value: "\(format.lfCount)")
                        LabeledContent("CRLF（Windows）", value: "\(format.crlfCount)")
                        LabeledContent("CR（旧 Mac）", value: "\(format.crCount)")
                        LabeledContent("末尾换行",
                                       value: format.hasFinalNewline
                                           ? NSLocalizedString("有", comment: "")
                                           : NSLocalizedString("没有", comment: ""))
                        if format.lineEndingKind == .mixed {
                            Label("这个文件混用了多种换行符，提交前建议统一。",
                                  systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(Theme.orange)
                        }
                    }
                }
                Section("统计") {
                    LabeledContent("行数", value: "\(cachedLineCount)")
                    LabeledContent("字符", value: "\(cachedCharacterCount)")
                    LabeledContent("大小", value: ByteCountFormatter.string(
                        fromByteCount: Int64(cachedByteCount),
                        countStyle: .file))
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("文件格式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showFormatDetail = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: 派生数据缓存（防滑动卡：body 不现算、打字防抖、diff 后台算）

    private func refreshFoldRegions() {
        cachedFoldRegions = isImage ? [] : CodeFolding.regions(in: editedText)
    }

    /// 行数/字符/字节/换行统计 + diff 徽章：打开时立即算一次，
    /// 编辑时防抖 350ms；diff 的 LCS 在后台任务算，不占主线程滚动/打字。
    private func refreshDerivedStats(immediate: Bool) {
        derivedTask?.cancel()
        let snapshot = editedText
        let original = originalText
        derivedTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled, editedText == snapshot else { return }
            }
            cachedLineCount = EditorStats.lineCount(of: snapshot)
            cachedCharacterCount = EditorStats.characterCount(of: snapshot)
            cachedByteCount = EditorStats.byteCount(of: snapshot)
            cachedFormat = fileFormat?.updatingLineEndings(from: snapshot)
            guard snapshot != (original ?? "") || original == nil && !snapshot.isEmpty else {
                diffAdded = 0
                diffRemoved = 0
                return
            }
            let stats = await Task.detached(priority: .utility) {
                DiffEngine.stats(original: original, new: snapshot)
            }.value
            guard !Task.isCancelled, editedText == snapshot else { return }
            diffAdded = stats.added
            diffRemoved = stats.removed
        }
    }

    /// 编辑后防抖 1.2 秒自动存草稿；改回与原文一致时撤掉 modify 草稿，
    /// 免得草稿箱里留一条其实没改动的假草稿。
    private func scheduleAutosave() {
        // 新建草稿文件 originalText 为 nil，也要自动保存
        guard !loading, errorMessage == nil, !isImage,
              originalText != nil || existingDraft?.kind == .create else {
            return
        }
        autosaveTask?.cancel()
        if !isDirty {
            if let draft = existingDraft, draft.kind == .modify {
                drafts.remove(draft)
            }
            autosaveState = .idle
            return
        }
        autosaveState = .pending
        autosaveTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, isDirty else { return }
            saveDraft()
            autosaveState = .saved(Date())
        }
    }

    @ViewBuilder
    private var imagePreview: some View {
        if let imageData, let uiImage = UIImage(data: imageData) {
            ZoomableImageView(image: uiImage)
        } else {
            EmptyStateView(icon: "photo", title: "图片加载失败",
                           message: "文件可能过大或格式不受支持")
        }
    }

    @ViewBuilder
    private var previewView: some View {
        switch language {
        case "markdown":
            MarkdownPreview(text: editedText,
                            imageContext: MarkdownImageContext(
                                repo: repo, branch: branch, filePath: path))
        case "html":
            HTMLPreview(html: editedText)
        case "json":
            JSONPreview(text: editedText)
        default:
            CodeEditorView(text: .constant(editedText), language: language,
                           isEditable: false, searchTerm: findText,
                           searchOptions: findOptions,
                           foldRegions: foldRegions,
                           foldedStartLines: foldedStartLines,
                           onToggleFold: toggleFold,
                           focusRange: $focusRange,
                           showsWhitespace: settings.showsWhitespace,
                           fontSize: fontSize,
                           scrollToLine: $scrollToLine)
        }
    }

    /// 当前文件字节（图片用原图数据，文本用编辑后内容）。
    private var fileData: Data? {
        if isImage { return imageData }
        return editedText.isEmpty && originalText == nil ? nil : Data(editedText.utf8)
    }

    /// 分享用临时文件（文件名与仓库内一致）。
    private func tempFileURL() -> URL? {
        guard let data = fileData else { return nil }
        // 按仓库+路径分子目录：不同仓库同名文件分享时不互相覆盖
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pc-share-\(abs((repo.fullName + "/" + path).hashValue))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent((path as NSString).lastPathComponent)
        do {
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            return nil
        }
    }

    private func load() async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        // 新建草稿文件：远程还不存在
        if let draft = existingDraft, draft.kind == .create {
            originalText = nil
            editedText = draft.content ?? ""
            fileFormat = FileTextFormat.decode(Data(editedText.utf8))?.format
            mode = .edit
            RecentFilesStore.shared.record(repoFullName: repo.fullName,
                                           branch: branch, path: path)
            return
        }
        do {
            let file = try await GitHubAPI.shared.fileContent(
                repo: repo, path: path, branch: branch)
            cachedAt = nil
            // 存离线缓存：断网时还能打开看过的文件（>1MB 无内容的不存）
            if file.content != nil {
                OfflineCacheStore.shared.save(
                    file, forKey: OfflineCacheStore.fileKey(
                        repoFullName: repo.fullName, branch: branch, path: path))
            }
            apply(file)
        } catch {
            if error.isCancellationError { return }
            // 断网/限流时退离线缓存，如实标注缓存时间，不冒充最新
            if let cached = OfflineCacheStore.shared.load(
                FileContentResponse.self,
                forKey: OfflineCacheStore.fileKey(
                    repoFullName: repo.fullName, branch: branch, path: path)) {
                cachedAt = cached.savedAt
                apply(cached.value)
                return
            }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func apply(_ file: FileContentResponse) {
        if isImage {
            imageData = file.decodedData
            if imageData != nil {
                RecentFilesStore.shared.record(repoFullName: repo.fullName,
                                               branch: branch, path: path)
            }
            return
        }
        // 从原始字节检测编码：UTF-8/ASCII/BOM/UTF-16/GB18030 等都能打开，
        // 状态条标明编码，非 UTF-8 编辑提交会转 UTF-8（界面有警告）
        guard let data = file.decodedData,
              let decoded = FileTextFormat.decode(data) else {
            // contents 接口对 >1MB 文件不回内容（encoding 为 none），
            // 和二进制区分开，别误导用户
            errorMessage = (file.encoding == "none" || file.size > 1_000_000)
                ? NSLocalizedString("文件太大了，GitHub 接口不返回内容，暂不支持在手机上查看和编辑", comment: "")
                : NSLocalizedString("这是二进制文件，暂不支持在手机上查看和编辑", comment: "")
            return
        }
        fileFormat = decoded.format
        originalText = decoded.text
        editedText = existingDraft?.content ?? decoded.text
        mode = hasPreview ? .preview : .code
        RecentFilesStore.shared.record(repoFullName: repo.fullName,
                                       branch: branch, path: path)
    }

    private func saveDraft() {
        let existing = existingDraft
        let kind: DraftChange.Kind = switch existing?.kind {
        case .create: .create
        case .rename: .rename
        case .copy: .copy
        default: .modify
        }
        drafts.upsert(DraftChange(repoFullName: repo.fullName, branch: branch,
                                  baseHeadSHA: headSHA, kind: kind, path: path,
                                  originalPath: existing?.originalPath,
                                  content: editedText, originalContent: originalText))
        savedFlash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { savedFlash = false }
    }
}

// MARK: - Markdown 预览（块级解析见 PreviewLogic：表格/任务列表/代码块/图片）

/// Markdown 里相对图片的解析上下文（仓库+分支+文件路径）
struct MarkdownImageContext {
    let repo: Repository
    let branch: String
    let filePath: String

    var resolver: MarkdownImageResolver {
        MarkdownImageResolver(repoFullName: repo.fullName,
                              branch: branch, filePath: filePath)
    }
}

struct MarkdownPreview: View {
    let text: String
    var imageContext: MarkdownImageContext? = nil
    /// 嵌入其他 ScrollView（如仓库概览 README 卡）时不自带滚动
    var embedded: Bool = false

    /// 解析结果缓存：以前 body 每次渲染都全量 parse 长 README，滚动必卡；
    /// 现在创建时解析一次、文本变了才重解析，块用 LazyVStack 只渲染可见的。
    @State private var blocks: [MarkdownBlock]

    init(text: String, imageContext: MarkdownImageContext? = nil,
         embedded: Bool = false) {
        self.text = text
        self.imageContext = imageContext
        self.embedded = embedded
        _blocks = State(initialValue: MarkdownDocument.parse(text))
    }

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                ScrollView { content.padding(16) }
            }
        }
        .onChange(of: text) { _, newText in
            blocks = MarkdownDocument.parse(newText)
        }
    }

    private var content: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineText(text)
                .font(level == 1 ? .title.bold() : level == 2 ? .title2.bold() : .headline)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, level <= 2 ? 10 : 4)
        case .paragraph(let text):
            inlineText(text).foregroundStyle(Theme.textPrimary)
        case .listItem(let text, let indent):
            HStack(alignment: .top, spacing: 8) {
                Text("•").foregroundStyle(Theme.accent)
                inlineText(text).foregroundStyle(Theme.textPrimary)
            }
            .padding(.leading, CGFloat(indent) * 18)
        case .orderedItem(let number, let text, let indent):
            HStack(alignment: .top, spacing: 8) {
                Text("\(number).")
                    .foregroundStyle(Theme.accent)
                    .monospacedDigit()
                inlineText(text).foregroundStyle(Theme.textPrimary)
            }
            .padding(.leading, CGFloat(indent) * 18)
        case .taskItem(let done, let text, let indent):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: done ? "checkmark.square.fill" : "square")
                    .foregroundStyle(done ? Theme.green : Theme.textSecondary)
                inlineText(text)
                    .foregroundStyle(done ? Theme.textSecondary : Theme.textPrimary)
                    .strikethrough(done)
            }
            .padding(.leading, CGFloat(indent) * 18)
        case .quote(let text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3)
                inlineText(text).foregroundStyle(Theme.textSecondary)
            }
        case .code(let language, let code):
            MarkdownCodeBlockView(language: language, code: code)
        case .table(let header, let alignments, let rows):
            MarkdownTableView(header: header, alignments: alignments, rows: rows,
                              imageContext: imageContext)
        case .image(let alt, let source):
            MarkdownImageView(alt: alt, source: source, context: imageContext)
        case .rule:
            Divider().background(Theme.border)
        }
    }

    private func inlineText(_ text: String) -> Text {
        if let attributed = try? AttributedString(markdown: text) {
            return Text(attributed)
        }
        return Text(text)
    }
}

/// 代码块：语言标签 + 复制按钮（复制后短暂变对勾）
struct MarkdownCodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty
                     ? NSLocalizedString("代码", comment: "")
                     : language)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制代码",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .foregroundStyle(copied ? Theme.green : Theme.accent)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 表格：横向滚动，表头加粗带底色，列按 :---/---:/:-: 对齐；
/// 单元格是独立图片（徽章）时渲染小图
struct MarkdownTableView: View {
    let header: [String]
    let alignments: [MarkdownTableAlignment]
    let rows: [[String]]
    var imageContext: MarkdownImageContext? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { index, cell in
                        cellView(cell, column: index, isHeader: true)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                            cellView(cell, column: index, isHeader: false)
                                .background(rowIndex % 2 == 1
                                            ? Theme.surface.opacity(0.5)
                                            : Color.clear)
                        }
                    }
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    @ViewBuilder
    private func cellView(_ cell: String, column: Int, isHeader: Bool) -> some View {
        let alignment = column < alignments.count ? alignments[column] : .leading
        Group {
            if case .some(.image(let alt, let source)) = MarkdownDocument.parseStandaloneImage(cell) {
                MarkdownImageView(alt: alt, source: source,
                                  context: imageContext, compact: true)
            } else {
                inlineText(cell)
                    .font(.subheadline.weight(isHeader ? .semibold : .regular))
                    .foregroundStyle(Theme.textPrimary)
            }
        }
        .frame(minWidth: 64, maxWidth: 260,
               alignment: alignment == .trailing ? .trailing
                   : alignment == .center ? .center : .leading)
        .multilineTextAlignment(alignment == .trailing ? .trailing
                                : alignment == .center ? .center : .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isHeader ? Theme.surface : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 0.5)
        }
    }

    private func inlineText(_ text: String) -> Text {
        if let attributed = try? AttributedString(markdown: text) {
            return Text(attributed)
        }
        return Text(text)
    }
}

/// Markdown 图片：相对路径优先用带登录态的 contents 接口拉取
/// （私有仓库也能显示，限 1MB 内），拉不到退回 raw 直链；
/// 点按全屏缩放查看。加载失败如实显示占位，不装作没有这张图。
struct MarkdownImageView: View {
    let alt: String
    let source: String
    var context: MarkdownImageContext? = nil
    /// 表格徽章等小图模式：限高、不显示说明
    var compact: Bool = false

    @State private var image: UIImage?
    @State private var failed = false
    @State private var showFullScreen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let image {
                Button {
                    showFullScreen = true
                } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: compact ? 24 : 360)
                        .clipShape(RoundedRectangle(cornerRadius: compact ? 4 : 10,
                                                    style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(alt.isEmpty
                                    ? NSLocalizedString("图片", comment: "") : alt)
            } else if failed {
                Label(alt.isEmpty
                      ? NSLocalizedString("图片加载失败", comment: "")
                      : String(format: NSLocalizedString("图片加载失败：%@", comment: ""), alt),
                      systemImage: "photo.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.vertical, 6)
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在加载图片…")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 6)
            }
            if !compact, !alt.isEmpty, image != nil {
                Text(alt)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .task(id: source) { await load() }
        .fullScreenCover(isPresented: $showFullScreen) {
            if let image {
                ZoomableImageView(image: image, showsCloseButton: true)
            }
        }
    }

    private func load() async {
        failed = false
        image = nil
        // 相对路径：先走带登录态的 contents 接口（私有仓库 raw 直链会 404）
        if let context, let repoPath = context.resolver.repoPath(forSource: source) {
            do {
                let file = try await GitHubAPI.shared.fileContent(
                    repo: context.repo, path: repoPath, branch: context.branch)
                if let data = file.decodedData, let loaded = UIImage(data: data) {
                    image = loaded
                    return
                }
            } catch {
                if error.isCancellationError { return }
                // 落到 raw 直链兜底（公开仓库 >1MB 图片 contents 接口不回内容）
            }
        }
        let url: URL?
        if let context {
            url = context.resolver.resolvedURL(forSource: source)
        } else {
            url = URL(string: source)
        }
        guard let url, url.scheme == "https" || url.scheme == "http" else {
            failed = true
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let loaded = UIImage(data: data) else {
                failed = true
                return
            }
            image = loaded
        } catch {
            if error.isCancellationError { return }
            failed = true
        }
    }
}

// MARK: - 图片缩放（捏合 / 双击 / 拖动）

struct ZoomableImageView: View {
    let image: UIImage
    var showsCloseButton: Bool = false

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if showsCloseButton {
                    Color.black.ignoresSafeArea()
                }
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(magnifyGesture(container: geo.size))
                    .simultaneousGesture(dragGesture(container: geo.size))
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(duration: 0.3)) {
                            scale = ZoomMath.toggledScale(current: scale)
                            lastScale = scale
                            if scale <= ZoomMath.minScale {
                                offset = .zero
                                lastOffset = .zero
                            }
                        }
                    }
                VStack {
                    HStack {
                        if showsCloseButton {
                            Button {
                                dismiss()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .accessibilityLabel("关闭")
                        }
                        Spacer()
                        if scale > ZoomMath.minScale + 0.01 {
                            Text("\(Int((scale * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(showsCloseButton
                                                 ? .white.opacity(0.85)
                                                 : Theme.textSecondary)
                            Button("还原") {
                                withAnimation(.spring(duration: 0.3)) {
                                    scale = 1
                                    lastScale = 1
                                    offset = .zero
                                    lastOffset = .zero
                                }
                            }
                            .font(.caption)
                        }
                    }
                    Spacer()
                    if scale <= ZoomMath.minScale + 0.01 {
                        Text("双击或捏合放大")
                            .font(.caption)
                            .foregroundStyle(showsCloseButton
                                             ? .white.opacity(0.6)
                                             : Theme.textSecondary)
                    }
                }
                .padding(16)
            }
        }
    }

    private func magnifyGesture(container: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                scale = ZoomMath.clampScale(lastScale * value)
                offset = ZoomMath.clampOffset(
                    offset, scale: scale, container: container,
                    image: image.size)
            }
            .onEnded { _ in
                lastScale = scale
                lastOffset = offset
            }
    }

    private func dragGesture(container: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > ZoomMath.minScale + 0.01 else { return }
                offset = ZoomMath.clampOffset(
                    CGSize(width: lastOffset.width + value.translation.width,
                           height: lastOffset.height + value.translation.height),
                    scale: scale, container: container, image: image.size)
            }
            .onEnded { _ in lastOffset = offset }
    }
}

// MARK: - HTML 预览（WKWebView 仅渲染用户自己的文件）

struct HTMLPreview: UIViewRepresentable {
    let html: String

    final class Coordinator { var loadedHTML: String? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.isOpaque = false
        webView.backgroundColor = .white
        return webView
    }
    func updateUIView(_ webView: WKWebView, context: Context) {
        // 父视图每次重渲染都 loadHTMLString 会闪屏并丢滚动位置，内容没变不重载
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.loadedHTML = html
        webView.loadHTMLString(html, baseURL: nil)
    }
}

// MARK: - JSON 树状预览（折叠/展开，逻辑见 PreviewLogic.JSONNode）

struct JSONPreview: View {
    let text: String
    @State private var expanded: Set<String> = []
    @State private var didInitExpansion = false

    var body: some View {
        Group {
            if let root = JSONNode.parse(text) {
                VStack(spacing: 0) {
                    HStack(spacing: 16) {
                        Button {
                            expanded = root.containerPaths()
                        } label: {
                            Label("全部展开", systemImage: "chevron.down.circle")
                        }
                        Button {
                            // 收起到只剩根节点展开，能看到顶层键
                            expanded = root.isContainer ? [""] : []
                        } label: {
                            Label("全部收起", systemImage: "chevron.right.circle")
                        }
                        Spacer()
                        Text(String(format: NSLocalizedString("%lld 个节点已展开", comment: ""),
                                    expanded.count))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .font(.caption)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    List {
                        JSONNodeView(name: NSLocalizedString("根节点", comment: ""),
                                     node: root, path: "", expanded: $expanded)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
                .onAppear {
                    // 默认展开根+第一层；只初始化一次，用户手动折叠不被覆盖
                    if !didInitExpansion {
                        expanded = root.defaultExpandedPaths()
                        didInitExpansion = true
                    }
                }
            } else {
                EmptyStateView(icon: "curlybraces", title: "JSON 解析失败",
                               message: "文件内容不是合法 JSON，切到代码页检查")
            }
        }
    }
}

struct JSONNodeView: View {
    let name: String
    let node: JSONNode
    let path: String
    @Binding var expanded: Set<String>
    @State private var copied = false

    var body: some View {
        switch node {
        case .object(let pairs):
            containerRow(summary: node.collapsedSummary,
                         type: String(format: NSLocalizedString("对象 · %lld 项", comment: ""),
                                      pairs.count))
            if expanded.contains(path) {
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                    JSONNodeView(name: pair.0, node: pair.1,
                                 path: path + "/" + pair.0, expanded: $expanded)
                        .padding(.leading, 14)
                }
            }
        case .array(let items):
            containerRow(summary: node.collapsedSummary,
                         type: String(format: NSLocalizedString("数组 · %lld 项", comment: ""),
                                      items.count))
            if expanded.contains(path) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    JSONNodeView(name: "[\(index)]", node: item,
                                 path: path + "/[\(index)]", expanded: $expanded)
                        .padding(.leading, 14)
                }
            }
        case .string(let value):
            leaf(value: "\"\(value)\"", color: Theme.accent)
        case .number(let value):
            leaf(value: value, color: Theme.orange)
        case .bool(let value):
            leaf(value: value ? "true" : "false", color: Theme.green)
        case .null:
            leaf(value: "null", color: Theme.textSecondary)
        }
    }

    private func containerRow(summary: String, type: String) -> some View {
        Button {
            if expanded.contains(path) {
                expanded.remove(path)
            } else {
                expanded.insert(path)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: expanded.contains(path)
                      ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 14)
                Text(name).font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                Text(type).font(.caption).foregroundStyle(Theme.textSecondary)
                if !expanded.contains(path) {
                    Text(summary)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer()
                if copied {
                    Image(systemName: "checkmark")
                        .font(.caption)
                        .foregroundStyle(Theme.green)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                UIPasteboard.general.string = node.jsonText()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    copied = false
                }
            } label: {
                Label("复制 JSON", systemImage: "doc.on.doc")
            }
        }
    }

    private func leaf(value: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Spacer().frame(width: 14)
            Text(name).font(.system(size: 14, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
            Text(value).font(.system(size: 14, design: .monospaced))
                .foregroundStyle(color)
                .textSelection(.enabled)
            Spacer()
            if copied {
                Image(systemName: "checkmark")
                    .font(.caption)
                    .foregroundStyle(Theme.green)
            }
        }
        .contextMenu {
            Button {
                UIPasteboard.general.string = node.jsonText()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    copied = false
                }
            } label: {
                Label("复制 JSON", systemImage: "doc.on.doc")
            }
        }
    }
}
