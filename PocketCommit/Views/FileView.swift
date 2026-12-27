import SwiftUI
import WebKit

struct FileView: View {
    let repo: Repository
    let branch: String
    let path: String
    let headSHA: String
    /// 外层（多标签页）传入的编辑器字号；不传时读设置
    var editorFontSize: CGFloat? = nil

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
    @State private var savedFlash = false
    @State private var showOutline = false
    @State private var outlineSymbols: [SymbolItem] = []
    @State private var scrollToLine: Int?
    @State private var showSnippetShare = false
    @State private var showFileExporter = false
    @State private var exportError: String?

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

    var body: some View {
        VStack(spacing: 0) {
            if !isImage {
                Picker("模式", selection: $mode) {
                    if hasPreview { Text(Mode.preview.label).tag(Mode.preview) }
                    Text(Mode.code.label).tag(Mode.code)
                    Text(Mode.edit.label).tag(Mode.edit)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if showFind && mode != .preview {
                HStack(spacing: 8) {
                    TextField("查找", text: $findText)
                        .textFieldStyle(.roundedBorder)
                        .autocapitalization(.none)
                    if mode == .edit {
                        TextField("替换为", text: $replaceText)
                            .textFieldStyle(.roundedBorder)
                            .autocapitalization(.none)
                        Button("全部替换") {
                            guard !findText.isEmpty else { return }
                            editedText = editedText.replacingOccurrences(of: findText, with: replaceText)
                        }
                        .font(.subheadline)
                        .disabled(findText.isEmpty)
                    }
                    Button {
                        showFind = false
                        findText = ""
                    } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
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
                                       fontSize: fontSize, scrollToLine: $scrollToLine)
                    case .edit:
                        CodeEditorView(text: $editedText, language: language,
                                       isEditable: true, searchTerm: findText,
                                       fontSize: fontSize, scrollToLine: $scrollToLine)
                    }
                }
            }
        }
        .appBackground()
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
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
                    if let tempURL = tempFileURL() {
                        ShareLink(item: tempURL) {
                            Label("分享此文件", systemImage: "square.and.arrow.up")
                        }
                    }
                    if let url = ShareTools.filePermalink(
                        repoFullName: repo.fullName, branch: branch, path: path) {
                        Link(destination: url) {
                            Label("在 GitHub 网页打开", systemImage: "safari")
                        }
                    }
                    Divider()
                    RepoShareMenuItems(repo: repo)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                if !isImage {
                    Button {
                        outlineSymbols = SymbolOutline.parse(
                            source: editedText, language: language)
                        showOutline = true
                    } label: { Image(systemName: "list.bullet.indent") }
                        .accessibilityLabel("大纲")
                    Button {
                        showFind.toggle()
                    } label: { Image(systemName: "magnifyingglass") }
                }
                if mode == .edit {
                    Button {
                        saveDraft()
                    } label: {
                        Label(savedFlash ? "已存草稿" : "存草稿",
                              systemImage: savedFlash ? "checkmark" : "tray.and.arrow.down")
                    }
                    .disabled(!isDirty && existingDraft == nil)
                }
            }
        }
        .task { await load() }
        .sheet(isPresented: $showOutline) {
            outlineSheet
        }
        .sheet(isPresented: $showSnippetShare) {
            SnippetShareView(repo: repo, branch: branch, path: path, source: editedText)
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
        .onDisappear {
            // 离开页面自动存草稿防丢：切到预览/代码页再离开也一样，
            // 不能只认编辑模式（loading/加载失败时 isDirty 为 false，不会误存）
            if !loading && errorMessage == nil && isDirty { saveDraft() }
        }
    }

    /// 符号大纲：按 kind 图标列出声明，点选跳到该行
    private var outlineSheet: some View {
        NavigationStack {
            Group {
                if outlineSymbols.isEmpty {
                    EmptyStateView(
                        icon: "list.bullet.indent",
                        title: "没有识别到符号",
                        message: "这个文件里没有识别到类、函数等声明，或者这种语言暂不支持大纲。")
                } else {
                    List(outlineSymbols) { symbol in
                        Button {
                            jump(to: symbol)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: symbol.kind.systemImage)
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 24)
                                Text(verbatim: symbol.name)
                                    .font(.subheadline.monospaced())
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(symbol.kind.label)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                Text(String(format: NSLocalizedString("第 %lld 行", comment: ""),
                                            symbol.line))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .navigationTitle("符号大纲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showOutline = false }
                }
            }
        }
    }

    private func jump(to symbol: SymbolItem) {
        showOutline = false
        // 预览页没有行概念，先切到代码页再滚
        if mode == .preview { mode = .code }
        // 等 sheet 收起、编辑器挂载后再下发滚动目标
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            scrollToLine = symbol.line
        }
    }

    @ViewBuilder
    private var imagePreview: some View {
        if let imageData, let uiImage = UIImage(data: imageData) {
            ScrollView([.vertical, .horizontal]) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: UIScreen.main.bounds.width)
                    .padding()
            }
        } else {
            EmptyStateView(icon: "photo", title: "图片加载失败",
                           message: "文件可能过大或格式不受支持")
        }
    }

    @ViewBuilder
    private var previewView: some View {
        switch language {
        case "markdown":
            MarkdownPreview(text: editedText)
        case "html":
            HTMLPreview(html: editedText)
        case "json":
            JSONPreview(text: editedText)
        default:
            CodeEditorView(text: .constant(editedText), language: language,
                           isEditable: false, fontSize: fontSize,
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
            mode = .edit
            RecentFilesStore.shared.record(repoFullName: repo.fullName,
                                           branch: branch, path: path)
            return
        }
        do {
            let file = try await GitHubAPI.shared.fileContent(repo: repo, path: path, branch: branch)
            if isImage {
                imageData = file.decodedData
                if imageData != nil {
                    RecentFilesStore.shared.record(repoFullName: repo.fullName,
                                                   branch: branch, path: path)
                }
                return
            }
            guard let text = file.decodedText else {
                // contents 接口对 >1MB 文件不回内容（encoding 为 none），
                // 和二进制区分开，别误导用户
                errorMessage = (file.encoding == "none" || file.size > 1_000_000)
                    ? NSLocalizedString("文件太大了，GitHub 接口不返回内容，暂不支持在手机上查看和编辑", comment: "")
                    : NSLocalizedString("这是二进制文件，暂不支持在手机上查看和编辑", comment: "")
                return
            }
            originalText = text
            editedText = existingDraft?.content ?? text
            mode = hasPreview ? .preview : .code
            RecentFilesStore.shared.record(repoFullName: repo.fullName,
                                           branch: branch, path: path)
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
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

// MARK: - Markdown 预览（轻量渲染：标题/列表/代码块/引用/行内格式）

struct MarkdownPreview: View {
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private enum Block {
        case heading(Int, String)
        case paragraph(String)
        case code(String)
        case listItem(String)
        case quote(String)
        case rule
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var inCode = false
        var codeBuffer: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if inCode {
                    result.append(.code(codeBuffer.joined(separator: "\n")))
                    codeBuffer = []
                }
                inCode.toggle()
                continue
            }
            if inCode { codeBuffer.append(line); continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed == "---" || trimmed == "***" { result.append(.rule); continue }
            if let match = trimmed.range(of: #"^(#{1,6})\s+"#, options: .regularExpression) {
                let level = trimmed[match].filter { $0 == "#" }.count
                result.append(.heading(level, String(trimmed[match.upperBound...])))
            } else if trimmed.hasPrefix("> ") {
                result.append(.quote(String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                result.append(.listItem(String(trimmed.dropFirst(2))))
            } else {
                result.append(.paragraph(trimmed))
            }
        }
        if inCode && !codeBuffer.isEmpty {
            result.append(.code(codeBuffer.joined(separator: "\n")))
        }
        return result
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineText(text)
                .font(level == 1 ? .title.bold() : level == 2 ? .title2.bold() : .headline)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, level <= 2 ? 10 : 4)
        case .paragraph(let text):
            inlineText(text).foregroundStyle(Theme.textPrimary)
        case .listItem(let text):
            HStack(alignment: .top, spacing: 8) {
                Text("•").foregroundStyle(Theme.accent)
                inlineText(text).foregroundStyle(Theme.textPrimary)
            }
        case .quote(let text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3)
                inlineText(text).foregroundStyle(Theme.textSecondary)
            }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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

// MARK: - JSON 树状预览

struct JSONPreview: View {
    let text: String

    var body: some View {
        Group {
            if let root = JSONNode.parse(text) {
                List {
                    JSONNodeView(name: NSLocalizedString("根节点", comment: ""), node: root)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            } else {
                EmptyStateView(icon: "curlybraces", title: "JSON 解析失败",
                               message: "文件内容不是合法 JSON，切到代码页检查")
            }
        }
    }
}

indirect enum JSONNode {
    case object([(String, JSONNode)])
    case array([JSONNode])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    static func parse(_ text: String) -> JSONNode? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return convert(object)
    }

    /// 嵌套太深时截断显示，避免递归把栈撑爆（恶意/损坏的 JSON）
    private static let maxDepth = 64

    private static func convert(_ value: Any, depth: Int = 0) -> JSONNode {
        if depth > maxDepth { return .string("…") }
        switch value {
        case let dict as [String: Any]:
            return .object(dict.keys.sorted().compactMap { key in
                dict[key].map { (key, convert($0, depth: depth + 1)) }
            })
        case let array as [Any]:
            return .array(array.map { convert($0, depth: depth + 1) })
        case let string as String:
            return .string(string)
        case let number as NSNumber:
            // Bool 在 NSNumber 里用 objCType 区分
            if String(cString: number.objCType) == "c" { return .bool(number.boolValue) }
            return .number(number.stringValue)
        case is NSNull:
            return .null
        default:
            return .string("\(value)")
        }
    }
}

struct JSONNodeView: View {
    let name: String
    let node: JSONNode

    var body: some View {
        switch node {
        case .object(let pairs):
            DisclosureGroup {
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                    JSONNodeView(name: pair.0, node: pair.1)
                }
            } label: {
                label(type: String(format: NSLocalizedString("对象 · %lld 项", comment: ""), pairs.count))
            }
        case .array(let items):
            DisclosureGroup {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    JSONNodeView(name: "[\(index)]", node: item)
                }
            } label: {
                label(type: String(format: NSLocalizedString("数组 · %lld 项", comment: ""), items.count))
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

    private func label(type: String) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 14, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
            Text(type).font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    private func leaf(value: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(name).font(.system(size: 14, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
            Text(value).font(.system(size: 14, design: .monospaced))
                .foregroundStyle(color)
                .textSelection(.enabled)
        }
    }
}
