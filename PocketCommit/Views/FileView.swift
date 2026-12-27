import SwiftUI
import WebKit

struct FileView: View {
    let repo: Repository
    let branch: String
    let path: String
    let headSHA: String

    @EnvironmentObject var drafts: DraftStore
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
                    EmptyStateView(icon: "exclamationmark.triangle",
                                   title: "打不开", message: LocalizedStringKey(errorMessage))
                } else if isImage {
                    imagePreview
                } else {
                    switch mode {
                    case .preview:
                        previewView
                    case .code:
                        CodeEditorView(text: .constant(editedText), language: language,
                                       isEditable: false, searchTerm: findText)
                    case .edit:
                        CodeEditorView(text: $editedText, language: language,
                                       isEditable: true, searchTerm: findText)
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
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                if !isImage {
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
        .task {
            RecentFilesStore.shared.record(repoFullName: repo.fullName,
                                           branch: branch, path: path)
            await load()
        }
        .onDisappear {
            // 离开编辑页自动存草稿，防丢
            if mode == .edit && isDirty { saveDraft() }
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
            CodeEditorView(text: .constant(editedText), language: language, isEditable: false)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        // 新建草稿文件：远程还不存在
        if let draft = existingDraft, draft.kind == .create {
            originalText = nil
            editedText = draft.content ?? ""
            mode = .edit
            return
        }
        do {
            let file = try await GitHubAPI.shared.fileContent(repo: repo, path: path, branch: branch)
            if isImage {
                imageData = file.decodedData
                return
            }
            guard let text = file.decodedText else {
                errorMessage = NSLocalizedString("这是二进制文件，暂不支持在手机上查看和编辑", comment: "")
                return
            }
            originalText = text
            editedText = existingDraft?.content ?? text
            mode = hasPreview ? .preview : .code
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func saveDraft() {
        let kind: DraftChange.Kind = (existingDraft?.kind == .create) ? .create : .modify
        drafts.upsert(DraftChange(repoFullName: repo.fullName, branch: branch,
                                  baseHeadSHA: headSHA, kind: kind, path: path,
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
    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.isOpaque = false
        webView.backgroundColor = .white
        return webView
    }
    func updateUIView(_ webView: WKWebView, context: Context) {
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

    private static func convert(_ value: Any) -> JSONNode {
        switch value {
        case let dict as [String: Any]:
            return .object(dict.keys.sorted().map { ($0, convert(dict[$0]!)) })
        case let array as [Any]:
            return .array(array.map(convert))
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
