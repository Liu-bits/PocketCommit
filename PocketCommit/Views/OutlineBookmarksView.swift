import SwiftUI

/// 符号大纲（增强）：搜索、多词匹配、类型筛选 chips、层级缩进、
/// 父级与声明行副标题；每行可直接加/去书签，点行跳转。
struct OutlineSheetView: View {
    let symbols: [SymbolItem]
    let repoFullName: String
    let branch: String
    let path: String
    let onJump: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @State private var query = ""
    @State private var kindFilter: SymbolItem.Kind?

    private var visible: [SymbolItem] {
        OutlineLogic.filtered(symbols, query: query, kind: kindFilter)
    }

    var body: some View {
        NavigationStack {
            Group {
                if symbols.isEmpty {
                    EmptyStateView(
                        icon: "list.bullet.indent",
                        title: "没有识别到符号",
                        message: "这个文件里没有识别到类、函数等声明，或者这种语言暂不支持大纲。")
                } else {
                    VStack(spacing: 0) {
                        kindChips
                        if visible.isEmpty {
                            EmptyStateView(
                                icon: "magnifyingglass",
                                title: "没有匹配的符号",
                                message: "换个关键词，或清掉类型筛选再看。")
                        } else {
                            List(visible) { symbol in
                                row(symbol)
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                        }
                    }
                }
            }
            .appBackground()
            .navigationTitle("符号大纲")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索符号")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Text(String(format: NSLocalizedString(
                        "%lld 个符号", comment: ""), symbols.count))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private var kindChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(label: Text("全部"),
                     count: symbols.count, selected: kindFilter == nil) {
                    kindFilter = nil
                }
                ForEach(OutlineLogic.kindCounts(symbols)) { entry in
                    chip(label: Text(entry.kind.label),
                         count: entry.count,
                         selected: kindFilter == entry.kind) {
                        kindFilter = kindFilter == entry.kind ? nil : entry.kind
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func chip(label: Text, count: Int, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            (label + Text(verbatim: " \(count)"))
                .font(.caption.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(selected ? Theme.accent.opacity(0.18) : Theme.surface,
                            in: Capsule())
                .foregroundStyle(selected ? Theme.accent : Theme.textPrimary)
        }
        .buttonStyle(.plain)
    }

    private func row(_ symbol: SymbolItem) -> some View {
        let bookmarked = BookmarkLogic.containsSpot(
            repoFullName: repoFullName, branch: branch, path: path,
            line: symbol.line, in: bookmarks.items)
        return HStack(spacing: 10) {
            Button {
                onJump(symbol.line)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: symbol.kind.systemImage)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: symbol.name)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if !symbol.detail.isEmpty, symbol.detail != symbol.name {
                            Text(verbatim: symbol.detail)
                                .font(.caption2.monospaced())
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        if let parentName = symbol.parentName {
                            Text(verbatim: parentName)
                                .font(.caption2.monospaced())
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                        Text(String(format: NSLocalizedString(
                            "第 %lld 行", comment: ""), symbol.line))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                bookmarks.toggleSpot(
                    repoFullName: repoFullName, branch: branch, path: path,
                    line: symbol.line, snippet: symbol.detail)
            } label: {
                Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                    .foregroundStyle(bookmarked ? Theme.orange : Theme.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(bookmarked ? "删除书签" : "添加书签")
        }
        .padding(.leading, CGFloat(symbol.depth) * 16)
    }
}

/// 编辑器书签：本文件/全部两段，新增（行号+备注）、删除、清空；
/// 本文件点选靠片段重定位后跳转，其它文件走深链接打开。
struct BookmarksSheetView: View {
    let repoFullName: String
    let branch: String
    let path: String
    let source: String
    let onJump: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @State private var scope: Scope = .thisFile
    @State private var showAdd = false
    @State private var newLine = ""
    @State private var newNote = ""
    @State private var confirmClear = false

    enum Scope: CaseIterable {
        case thisFile, all
        var label: LocalizedStringKey {
            switch self {
            case .thisFile: return "本文件"
            case .all: return "全部书签"
            }
        }
    }

    private var totalLines: Int {
        max(1, source.components(separatedBy: "\n").count)
    }

    private var visible: [EditorBookmark] {
        switch scope {
        case .thisFile:
            return BookmarkLogic.forFile(repoFullName: repoFullName,
                                         branch: branch, path: path,
                                         in: bookmarks.items)
        case .all:
            return bookmarks.items
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("范围", selection: $scope) {
                    ForEach(Scope.allCases, id: \.self) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if visible.isEmpty {
                    EmptyStateView(
                        icon: "bookmark",
                        title: "还没有书签",
                        message: "在大纲里点书签图标，或用右上角加号按行号添加，之后一键跳回。")
                } else {
                    List {
                        ForEach(visible) { bookmark in
                            row(bookmark)
                        }
                        .onDelete { offsets in
                            for index in offsets { bookmarks.remove(visible[index]) }
                        }
                        Section {
                            Text("书签只存在这台设备上。文件改动后会按保存的代码行内容重新定位，找不到时跳回原行号。")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .appBackground()
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !bookmarks.items.isEmpty {
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("清空全部书签")
                    }
                    Button {
                        newLine = ""
                        newNote = ""
                        showAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加书签")
                }
            }
            .sheet(isPresented: $showAdd) { addSheet }
            .confirmationDialog("清空全部书签？", isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("清空", role: .destructive) { bookmarks.clear() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本机保存的全部书签都会删掉，不能恢复。")
            }
        }
    }

    private func row(_ bookmark: EditorBookmark) -> some View {
        let isThisFile = bookmark.repoFullName == repoFullName
            && bookmark.branch == branch && bookmark.path == path
        let relocated = isThisFile
            ? BookmarkLogic.relocatedLine(of: bookmark, in: source) : nil
        return Button {
            if isThisFile {
                onJump(relocated ?? min(bookmark.line, totalLines))
            } else if let url = DeepLinkParser.url(for: .file(
                fullName: bookmark.repoFullName, branch: bookmark.branch,
                branchPathSegments: bookmark.path.split(separator: "/").map(String.init),
                line: bookmark.line)) {
                dismiss()
                openURL(url)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(Theme.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: bookmark.note.isEmpty
                         ? bookmark.fileName : bookmark.note)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if !bookmark.snippet.isEmpty {
                        Text(verbatim: bookmark.snippet)
                            .font(.caption2.monospaced())
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    if scope == .all {
                        Text(verbatim: "\(bookmark.repoFullName) · \(bookmark.path)")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: NSLocalizedString(
                        "第 %lld 行", comment: ""), relocated ?? bookmark.line))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                    if let relocated, relocated != bookmark.line {
                        Text("已重新定位")
                            .font(.caption2)
                            .foregroundStyle(Theme.green)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var addSheet: some View {
        let line = Int(newLine.trimmingCharacters(in: .whitespaces))
        let valid = line.map { $0 >= 1 && $0 <= totalLines } ?? false
        return NavigationStack {
            Form {
                Section("位置") {
                    TextField("行号", text: $newLine)
                        .keyboardType(.numberPad)
                    if let line, valid {
                        Text(verbatim: BookmarkLogic.snippet(atLine: line, in: source))
                            .font(.caption.monospaced())
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    } else if !newLine.isEmpty {
                        Text(String(format: NSLocalizedString(
                            "请输入 1 到 %lld 之间的行号", comment: ""), totalLines))
                            .font(.caption)
                            .foregroundStyle(Theme.red)
                    }
                }
                Section("备注（可选）") {
                    TextField("备注", text: $newNote)
                }
            }
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("添加书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAdd = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        guard let line, valid else { return }
                        bookmarks.add(
                            repoFullName: repoFullName, branch: branch, path: path,
                            line: line, note: newNote,
                            snippet: BookmarkLogic.snippet(atLine: line, in: source))
                        showAdd = false
                    }
                    .disabled(!valid)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
