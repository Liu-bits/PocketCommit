import SwiftUI
import UIKit

/// 原生代码编辑器：UITextView + 行号槽 + 语法高亮 + 自动缩进 + 括号配对。
/// 不套网页。查找替换由外层 SwiftUI 工具栏驱动（findText / replaceText 绑定）。
struct CodeEditorView: UIViewRepresentable {
    @Binding var text: String
    let language: String
    var isEditable: Bool = true
    /// 外部触发的查找高亮词（空字符串表示不查找）
    var searchTerm: String = ""
    /// 查找选项：正则 / 区分大小写 / 全词，高亮和计数共用同一引擎
    var searchOptions: FindOptions = FindOptions()
    /// 可折叠区域（只读代码模式生效，编辑模式始终全展开防改错行）
    var foldRegions: [FoldRegion] = []
    /// 已折叠的起始行集合（原始行号）
    var foldedStartLines: Set<Int> = []
    /// 点行号槽折叠箭头时回调原始行号
    var onToggleFold: ((Int) -> Void)? = nil
    /// 外部要求定位到的字符范围（查找上一个/下一个）；定位后自动清回 nil
    var focusRange: Binding<NSRange?> = .constant(nil)
    /// 显示空白字符标记（空格圆点/Tab 箭头/行尾空白标色），只画不改原文
    var showsWhitespace: Bool = false

    /// 实际显示的文本：只读且有折叠时是折叠后的文本，编辑时永远是原文
    private var displayedText: String {
        guard !isEditable, !foldedStartLines.isEmpty else { return text }
        return CodeFolding.collapsedText(
            text, regions: foldRegions, foldedStarts: foldedStartLines) { count in
            String(format: NSLocalizedString("⋯ %lld 行", comment: ""), count)
        }.text
    }

    /// 显示行 → 原始行号映射；无折叠时为 nil（行号即显示行）
    private var lineMap: [Int]? {
        guard !isEditable, !foldedStartLines.isEmpty else { return nil }
        return CodeFolding.collapsedText(
            text, regions: foldRegions, foldedStarts: foldedStartLines) { _ in "" }.lineMap
    }
    /// 编辑器字号，来自设置；变化时重设字体并重新高亮
    var fontSize: CGFloat = CGFloat(AppSettings.defaultEditorFontSize)
    /// 外部要求滚动到的行（1 起，大纲点选时设置）；滚动后自动清回 nil，
    /// 这样再点同一行还能再跳一次
    var scrollToLine: Binding<Int?> = .constant(nil)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> EditorContainerView {
        let container = EditorContainerView()
        container.textView.delegate = context.coordinator
        container.textView.isEditable = isEditable
        container.textView.font = SyntaxHighlighter.baseFont(ofSize: fontSize)
        container.gutter.fontSize = fontSize
        container.textView.attributedText = SyntaxHighlighter.highlight(
            displayedText, language: language, fontSize: fontSize)
        context.coordinator.appliedFontSize = fontSize
        container.whitespaceLayoutManager?.showsWhitespace = showsWhitespace
        container.onScroll = { [weak container] in container?.gutter.setNeedsDisplay() }
        container.gutter.onTapLine = { [weak coordinator = context.coordinator] originalLine in
            coordinator?.parent.onToggleFold?(originalLine)
        }
        if isEditable {
            // 快捷符号栏挂键盘上方：触摸输入 {} () [] 等不用切键盘页
            container.textView.inputAccessoryView =
                context.coordinator.makeSymbolBar(for: container.textView)
        }
        applyFoldState(to: container)
        // 刚挂载时就带着跳转目标（大纲在预览页点选后切过来）：等布局完再滚
        if let line = scrollToLine.wrappedValue {
            let coordinator = context.coordinator
            DispatchQueue.main.async { [weak container] in
                guard let container else { return }
                coordinator.scroll(toLine: line, in: container)
            }
        }
        return container
    }

    func updateUIView(_ container: EditorContainerView, context: Context) {
        context.coordinator.parent = self
        let tv = container.textView
        tv.isEditable = isEditable
        if container.whitespaceLayoutManager?.showsWhitespace != showsWhitespace {
            container.whitespaceLayoutManager?.showsWhitespace = showsWhitespace
        }
        if isEditable, tv.inputAccessoryView == nil {
            tv.inputAccessoryView = context.coordinator.makeSymbolBar(for: tv)
        } else if !isEditable, tv.inputAccessoryView != nil {
            tv.inputAccessoryView = nil
        }
        let displayed = displayedText
        let fontChanged = context.coordinator.appliedFontSize != fontSize
        if tv.text != displayed || fontChanged {
            let selection = tv.selectedRange
            tv.font = SyntaxHighlighter.baseFont(ofSize: fontSize)
            container.gutter.fontSize = fontSize
            tv.attributedText = SyntaxHighlighter.highlight(
                displayed, language: language, fontSize: fontSize)
            let textLength = (displayed as NSString).length
            let location = min(selection.location, textLength)
            tv.selectedRange = NSRange(
                location: location,
                length: min(selection.length, textLength - location))
            context.coordinator.appliedFontSize = fontSize
            context.coordinator.appliedSearchKey = nil
            container.gutter.setNeedsDisplay()
        }
        applyFoldState(to: container)
        let searchKey = searchTerm + "|" + searchOptions.cacheKey
        if context.coordinator.appliedSearchKey != searchKey {
            context.coordinator.appliedSearchKey = searchKey
            if searchTerm.isEmpty {
                // 清空查找词要把黄色高亮也清掉，不能残留
                let selection = tv.selectedRange
                tv.attributedText = SyntaxHighlighter.highlight(
                    displayed, language: language, fontSize: fontSize)
                tv.selectedRange = selection
            } else {
                highlightSearch(in: tv)
            }
        }
        if let line = scrollToLine.wrappedValue {
            context.coordinator.scroll(toLine: line, in: container)
        }
        if let range = focusRange.wrappedValue {
            context.coordinator.focus(range: range, in: container)
        }
    }

    /// 把折叠状态同步给行号槽：真行号映射 + 哪些显示行可折/已折
    private func applyFoldState(to container: EditorContainerView) {
        let map = lineMap
        container.gutter.lineMap = map
        var foldable: [Int: Bool] = [:]   // 显示行(1起) -> 是否已折叠
        if !isEditable {
            for region in foldRegions {
                // 起始行被外层折叠隐藏时不在 map 里，不画箭头
                let displayLine: Int?
                if let map {
                    displayLine = map.firstIndex(of: region.startLine).map { $0 + 1 }
                } else {
                    displayLine = region.startLine
                }
                if let displayLine {
                    foldable[displayLine] = foldedStartLines.contains(region.startLine)
                }
            }
        }
        container.gutter.foldableLines = foldable
        container.gutter.setNeedsDisplay()
    }

    private func highlightSearch(in tv: UITextView) {
        guard let current = tv.attributedText else { return }
        let mutable = NSMutableAttributedString(attributedString: current)
        let full = NSRange(location: 0, length: mutable.length)
        mutable.removeAttribute(.backgroundColor, range: full)
        // 与计数/替换同一引擎：正则/大小写/全词都生效；正则写错不高亮（界面另有提示）
        if let ranges = try? FindReplaceEngine.matches(
            in: mutable.string, pattern: searchTerm, options: searchOptions) {
            for range in ranges where range.length > 0 {
                mutable.addAttribute(.backgroundColor,
                                     value: UIColor.systemYellow.withAlphaComponent(0.35),
                                     range: range)
            }
        }
        let selection = tv.selectedRange
        tv.attributedText = mutable
        tv.selectedRange = selection
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeEditorView
        /// 当前已应用到 UITextView 的字号，和 parent.fontSize 不一致时要重高亮
        var appliedFontSize: CGFloat = CGFloat(AppSettings.defaultEditorFontSize)
        var appliedSearchKey: String?
        private var highlightWork: DispatchWorkItem?
        private var flashWork: DispatchWorkItem?

        init(_ parent: CodeEditorView) { self.parent = parent }

        /// 滚动到指定行（1 起）并短暂高亮该行；大纲点选走这里。
        func scroll(toLine line: Int, in container: EditorContainerView) {
            // 先清绑定，避免后续 updateUIView 反复滚；异步清，不在视图更新中改状态
            let binding = parent.scrollToLine
            DispatchQueue.main.async { binding.wrappedValue = nil }

            let tv = container.textView
            let ns = tv.text as NSString
            guard ns.length > 0, line >= 1 else { return }
            // 折叠时入参是原始行号，先换成显示行；被折叠隐藏的行不滚（外层应先展开）
            var line = line
            if let map = parent.lineMap {
                guard let displayIndex = map.firstIndex(of: line) else { return }
                line = displayIndex + 1
            }

            // 数到目标行的字符范围
            var lineRange = NSRange(location: 0, length: 0)
            var current = 1
            var index = 0
            while index < ns.length {
                lineRange = ns.lineRange(for: NSRange(location: index, length: 0))
                if current == line { break }
                if lineRange.location + lineRange.length >= ns.length { break }
                index = lineRange.location + lineRange.length
                current += 1
            }

            tv.layoutManager.ensureLayout(for: tv.textContainer)
            let glyphRange = tv.layoutManager.glyphRange(
                forCharacterRange: lineRange, actualCharacterRange: nil)
            let rect = tv.layoutManager.boundingRect(
                forGlyphRange: glyphRange, in: tv.textContainer)
            let targetY = max(0, rect.minY + tv.textContainerInset.top - 8)
            tv.setContentOffset(CGPoint(x: tv.contentOffset.x, y: targetY), animated: true)
            tv.selectedRange = NSRange(location: lineRange.location, length: 0)
            container.gutter.setNeedsDisplay()

            // 短暂高亮该行，1.2 秒后恢复正常高亮（含查找高亮）
            flashWork?.cancel()
            if let currentText = tv.attributedText, lineRange.length > 0 {
                let mutable = NSMutableAttributedString(attributedString: currentText)
                mutable.addAttribute(.backgroundColor,
                                     value: UIColor.systemYellow.withAlphaComponent(0.35),
                                     range: lineRange)
                tv.attributedText = mutable
                tv.selectedRange = NSRange(location: lineRange.location, length: 0)
            }
            let work = DispatchWorkItem { [weak self, weak tv] in
                guard let self, let tv else { return }
                let selection = tv.selectedRange
                tv.attributedText = SyntaxHighlighter.highlight(
                    tv.text, language: self.parent.language,
                    fontSize: self.parent.fontSize)
                tv.selectedRange = selection
                self.appliedSearchKey = nil
                if !self.parent.searchTerm.isEmpty {
                    self.parent.highlightSearch(in: tv)
                    self.appliedSearchKey = self.parent.searchTerm + "|"
                        + self.parent.searchOptions.cacheKey
                }
            }
            flashWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }

        /// 定位到字符范围（查找上一个/下一个）：滚动到可见、选中该处。
        /// 范围是原文偏移；折叠显示时偏移对不上，外层跳转前会先展开遮挡区域，
        /// 这里再钳制一遍防越界。
        func focus(range: NSRange, in container: EditorContainerView) {
            let binding = parent.focusRange
            DispatchQueue.main.async { binding.wrappedValue = nil }
            let tv = container.textView
            let length = (tv.text as NSString).length
            guard length > 0, range.location >= 0, range.location < length else { return }
            let clamped = NSRange(location: range.location,
                                  length: min(range.length, length - range.location))
            tv.layoutManager.ensureLayout(for: tv.textContainer)
            let glyphRange = tv.layoutManager.glyphRange(
                forCharacterRange: clamped, actualCharacterRange: nil)
            let rect = tv.layoutManager.boundingRect(
                forGlyphRange: glyphRange, in: tv.textContainer)
            let targetY = max(0, rect.minY + tv.textContainerInset.top - 60)
            tv.setContentOffset(CGPoint(x: tv.contentOffset.x, y: targetY), animated: true)
            tv.selectedRange = clamped
            container.gutter.setNeedsDisplay()
        }

        // MARK: 快捷符号栏

        private weak var symbolBarTextView: UITextView?
        private weak var undoButton: UIButton?
        private weak var redoButton: UIButton?
        private weak var undoHintLabel: UILabel?

        /// 键盘上方横向滚动符号栏：{} () [] "" = ; 等触摸直达，
        /// 配对符号自动补闭合、有选区时包住选区（逻辑见 SymbolBar）。
        func makeSymbolBar(for textView: UITextView) -> UIView {
            symbolBarTextView = textView
            let bar = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 46))
            bar.backgroundColor = .secondarySystemBackground
            bar.autoresizingMask = [.flexibleWidth]

            let scroll = UIScrollView()
            scroll.showsHorizontalScrollIndicator = false
            scroll.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(scroll)

            let stack = UIStackView()
            stack.axis = .horizontal
            stack.spacing = 6
            stack.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(stack)

            // 撤销/重做 + 历史提示：系统 UndoManager 真接通，
            // 无可撤销时按钮禁用、提示如实显示，不编造步数
            let undo = makeUndoButton(systemImage: "arrow.uturn.backward",
                                      isUndo: true)
            undoButton = undo
            stack.addArrangedSubview(undo)
            let redo = makeUndoButton(systemImage: "arrow.uturn.forward",
                                      isUndo: false)
            redoButton = redo
            stack.addArrangedSubview(redo)
            let hint = UILabel()
            hint.font = .preferredFont(forTextStyle: .caption1)
            hint.textColor = .secondaryLabel
            undoHintLabel = hint
            stack.addArrangedSubview(hint)
            refreshUndoState()

            for item in SymbolBar.items {
                var config = UIButton.Configuration.gray()
                config.title = SymbolBar.displayText(for: item)
                config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
                    var attrs = $0
                    attrs.font = UIFont.monospacedSystemFont(ofSize: 16, weight: .medium)
                    return attrs
                }
                config.contentInsets = NSDirectionalEdgeInsets(
                    top: 6, leading: 12, bottom: 6, trailing: 12)
                config.cornerStyle = .medium
                let button = UIButton(configuration: config, primaryAction: UIAction {
                    [weak self] _ in self?.insertSymbol(item)
                })
                button.accessibilityLabel = item.symbol == "\t"
                    ? NSLocalizedString("缩进", comment: "") : item.symbol
                stack.addArrangedSubview(button)
            }

            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: bar.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
                stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
                stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 6),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -6),
                stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -12)
            ])
            return bar
        }

        private func makeUndoButton(systemImage: String,
                                    isUndo: Bool) -> UIButton {
            var config = UIButton.Configuration.gray()
            config.image = UIImage(systemName: systemImage)
            config.contentInsets = NSDirectionalEdgeInsets(
                top: 6, leading: 12, bottom: 6, trailing: 12)
            config.cornerStyle = .medium
            return UIButton(configuration: config, primaryAction: UIAction {
                [weak self] _ in
                guard let self else { return }
                if isUndo { self.undoTapped() } else { self.redoTapped() }
            })
        }

        private func undoTapped() {
            guard let tv = symbolBarTextView, tv.isEditable,
                  tv.undoManager?.canUndo == true else { return }
            tv.undoManager?.undo()
            refreshUndoState()
        }

        private func redoTapped() {
            guard let tv = symbolBarTextView, tv.isEditable,
                  tv.undoManager?.canRedo == true else { return }
            tv.undoManager?.redo()
            refreshUndoState()
        }

        /// 按系统撤销栈刷新按钮可用性、提示与无障碍标签。
        func refreshUndoState() {
            let manager = symbolBarTextView?.undoManager
            let state = EditorUndoLogic.State(
                canUndo: manager?.canUndo ?? false,
                canRedo: manager?.canRedo ?? false,
                undoActionName: manager?.undoActionName ?? "",
                redoActionName: manager?.redoActionName ?? "")
            undoButton?.isEnabled = state.canUndo
            redoButton?.isEnabled = state.canRedo
            undoHintLabel?.text = NSLocalizedString(
                EditorUndoLogic.hintKey(state), comment: "")
            let undoKey = EditorUndoLogic.undoLabelKey(state)
            undoButton?.accessibilityLabel = undoKey.contains("%@")
                ? String(format: NSLocalizedString(undoKey, comment: ""),
                         state.undoActionName)
                : NSLocalizedString(undoKey, comment: "")
            let redoKey = EditorUndoLogic.redoLabelKey(state)
            redoButton?.accessibilityLabel = redoKey.contains("%@")
                ? String(format: NSLocalizedString(redoKey, comment: ""),
                         state.redoActionName)
                : NSLocalizedString(redoKey, comment: "")
        }

        private func insertSymbol(_ item: SymbolBar.Item) {
            guard let tv = symbolBarTextView, tv.isEditable else { return }
            let selection = tv.selectedRange
            let ns = tv.text as NSString
            let selectedText = selection.length > 0 && NSMaxRange(selection) <= ns.length
                ? ns.substring(with: selection) : ""
            let (inserted, cursorOffset) = SymbolBar.insertion(
                item, selectedText: selectedText)
            // insertText 替换选区并登记撤销；程序化插入不走括号配对代理，不会双补
            tv.insertText(inserted)
            tv.selectedRange = NSRange(location: selection.location + cursorOffset,
                                       length: 0)
            refreshUndoState()
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            refreshUndoState()
            // 防抖重高亮，避免大文件每敲一字全量刷
            highlightWork?.cancel()
            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                let selection = textView.selectedRange
                textView.attributedText = SyntaxHighlighter.highlight(
                    textView.text, language: self.parent.language,
                    fontSize: self.parent.fontSize)
                textView.selectedRange = selection
                // 重高亮会洗掉查找黄底，查找开着时补回去
                if !self.parent.searchTerm.isEmpty {
                    self.parent.highlightSearch(in: textView)
                    self.appliedSearchKey = self.parent.searchTerm + "|"
                        + self.parent.searchOptions.cacheKey
                }
                (textView.superview as? EditorContainerView)?.gutter.setNeedsDisplay()
                // 程序化重高亮可能改变撤销栈，按钮状态重新对齐系统
                self.refreshUndoState()
            }
            highlightWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            (textView.superview as? EditorContainerView)?.gutter.setNeedsDisplay()
        }

        func textView(_ textView: UITextView,
                      shouldChangeTextIn range: NSRange,
                      replacementText text: String) -> Bool {
            // 自动缩进：回车后复制上一行缩进；{ 后多缩一层
            if text == "\n" {
                let ns = textView.text as NSString
                let lineStart = ns.lineRange(for: NSRange(location: range.location, length: 0)).location
                let lineSoFar = ns.substring(with: NSRange(location: lineStart,
                                                           length: range.location - lineStart))
                var indent = String(lineSoFar.prefix(while: { $0 == " " || $0 == "\t" }))
                if lineSoFar.trimmingCharacters(in: .whitespaces).hasSuffix("{") {
                    indent += "    "
                }
                textView.insertText("\n" + indent)
                return false
            }
            // 括号/引号配对
            let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'"]
            if let closing = pairs[text] {
                let ns = textView.text as NSString
                let nextChar = range.location < ns.length
                    ? ns.substring(with: NSRange(location: range.location, length: 1)) : ""
                if text == "\"" || text == "'", nextChar == text {
                    textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                    return false
                }
                textView.insertText(text + closing)
                textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                return false
            }
            // 输入闭合括号时跳过已有的
            if [")", "]", "}"].contains(text) {
                let ns = textView.text as NSString
                if range.location < ns.length,
                   ns.substring(with: NSRange(location: range.location, length: 1)) == text {
                    textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                    return false
                }
            }
            // Tab 键转 4 空格
            if text == "\t" {
                textView.insertText("    ")
                return false
            }
            return true
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            (scrollView.superview as? EditorContainerView)?.gutter.setNeedsDisplay()
        }
    }
}

/// 行号槽 + 文本区容器
final class EditorContainerView: UIView {
    let textView: UITextView
    let gutter = GutterView()
    var onScroll: (() -> Void)?

    /// 空白字符标记的绘制层（自定义 NSLayoutManager，只画不改原文）
    var whitespaceLayoutManager: WhitespaceLayoutManager? {
        textView.layoutManager as? WhitespaceLayoutManager
    }

    override init(frame: CGRect) {
        // 用自定义 layoutManager 建 UITextView，空白标记才能画在字形层
        let storage = NSTextStorage()
        let layoutManager = WhitespaceLayoutManager()
        storage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(
            size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)
        textView = UITextView(frame: .zero, textContainer: textContainer)
        super.init(frame: frame)
        backgroundColor = .clear  // 透出页面渐变底，玻璃工具栏才有折射

        textView.backgroundColor = .clear
        textView.font = SyntaxHighlighter.baseFont()
        textView.textColor = .label
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.keyboardType = .asciiCapable
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 12)
        textView.alwaysBounceVertical = true

        gutter.backgroundColor = .clear
        gutter.textView = textView

        addSubview(gutter)
        addSubview(textView)
        gutter.translatesAutoresizingMaskIntoConstraints = false
        textView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            gutter.leadingAnchor.constraint(equalTo: leadingAnchor),
            gutter.topAnchor.constraint(equalTo: topAnchor),
            gutter.bottomAnchor.constraint(equalTo: bottomAnchor),
            gutter.widthAnchor.constraint(equalToConstant: 54),
            textView.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
            textView.topAnchor.constraint(equalTo: topAnchor),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class GutterView: UIView {
    weak var textView: UITextView?
    /// 跟随编辑器字号，行号比正文小 1pt
    var fontSize: CGFloat = CGFloat(AppSettings.defaultEditorFontSize) {
        didSet { if fontSize != oldValue { setNeedsDisplay() } }
    }
    /// 显示行下标(0起) -> 原始行号；nil 表示没折叠，显示行即原始行
    var lineMap: [Int]?
    /// 显示行(1起) -> 是否已折叠；只有可折叠行才有箭头
    var foldableLines: [Int: Bool] = [:]
    /// 点中可折叠行时回调原始行号
    var onTapLine: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UITapGestureRecognizer(
            target: self, action: #selector(handleTap(_:))))
        isAccessibilityElement = true
        accessibilityLabel = NSLocalizedString("行号与代码折叠", comment: "")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let textView, !foldableLines.isEmpty else { return }
        let point = gesture.location(in: self)
        // 换算到文本坐标：加上滚动偏移、减掉顶部内边距
        let textY = point.y + textView.contentOffset.y - textView.textContainerInset.top
        let layoutManager = textView.layoutManager
        layoutManager.ensureLayout(for: textView.textContainer)
        let glyphIndex = layoutManager.glyphIndex(
            for: CGPoint(x: 0, y: max(0, textY)), in: textView.textContainer)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        let text = textView.text as NSString
        // 数到点中字符所在显示行
        var displayLine = 1
        var index = 0
        while index < charIndex, index < text.length {
            let lineRange = text.lineRange(for: NSRange(location: index, length: 0))
            if lineRange.location + lineRange.length > charIndex { break }
            index = lineRange.location + lineRange.length
            displayLine += 1
            if lineRange.length == 0 { break }
        }
        guard foldableLines[displayLine] != nil else { return }
        let originalLine = lineMap.flatMap {
            displayLine - 1 < $0.count ? $0[displayLine - 1] : nil
        } ?? displayLine
        onTapLine?(originalLine)
    }

    override func draw(_ rect: CGRect) {
        guard let textView else { return }
        let layoutManager = textView.layoutManager
        let textContainer = textView.textContainer
        let visibleRect = CGRect(x: 0, y: textView.contentOffset.y,
                                 width: textView.bounds.width,
                                 height: textView.bounds.height)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect,
                                                  in: textContainer)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: max(10, fontSize - 1), weight: .regular),
            .foregroundColor: UIColor.secondaryLabel
        ]
        var lineNumber = 1
        // 先数到可见区之前有多少行
        let text = textView.text as NSString
        var index = 0
        let firstChar = glyphRange.location < text.length
            ? layoutManager.characterIndexForGlyph(at: glyphRange.location) : text.length
        while index < firstChar {
            let lineRange = text.lineRange(for: NSRange(location: index, length: 0))
            if lineRange.location + lineRange.length > firstChar { break }
            index = lineRange.location + lineRange.length
            lineNumber += 1
            if lineRange.length == 0 { break }
        }

        var glyphIndex = glyphRange.location
        while glyphIndex < NSMaxRange(glyphRange) {
            var lineGlyphRange = NSRange()
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex,
                                                          effectiveRange: &lineGlyphRange)
            let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
            // 只在逻辑行首画行号（折行不重复）
            let isLineStart = charIndex == 0
                || text.substring(with: NSRange(location: charIndex - 1, length: 1)) == "\n"
            if isLineStart {
                let y = lineRect.minY + textView.textContainerInset.top - textView.contentOffset.y
                // 折叠时画原始行号，不是显示行序
                let originalLine = lineMap.flatMap {
                    lineNumber - 1 < $0.count ? $0[lineNumber - 1] : nil
                } ?? lineNumber
                let label = "\(originalLine)" as NSString
                let size = label.size(withAttributes: attrs)
                label.draw(at: CGPoint(x: bounds.width - size.width - 18, y: y),
                           withAttributes: attrs)
                // 可折叠行画箭头：已折 ▸ / 展开 ▾，点行号槽切换
                if let isFolded = foldableLines[lineNumber] {
                    let chevron = (isFolded ? "▸" : "▾") as NSString
                    let chevronAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: max(10, fontSize - 2)),
                        .foregroundColor: UIColor.tertiaryLabel
                    ]
                    chevron.draw(at: CGPoint(x: bounds.width - 15, y: y),
                                 withAttributes: chevronAttrs)
                }
                lineNumber += 1
            }
            glyphIndex = NSMaxRange(lineGlyphRange)
            if lineGlyphRange.length == 0 { break }
        }
    }
}

/// 空白字符标记绘制层：在字形画完后给空格画圆点、Tab 画箭头、
/// 不换行空格画 ⍽，行尾空白标橙色。只绘制、绝不改文本，
/// 所以编辑模式打开也不会把标记符号写进草稿。
final class WhitespaceLayoutManager: NSLayoutManager {
    var showsWhitespace = false {
        didSet {
            guard showsWhitespace != oldValue, let textStorage else { return }
            invalidateDisplay(forCharacterRange:
                NSRange(location: 0, length: textStorage.length))
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange,
                             at origin: CGPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard showsWhitespace, let textStorage, textStorage.length > 0 else {
            return
        }
        let text = textStorage.string as NSString
        let charRange = characterRange(forGlyphRange: glyphsToShow,
                                       actualGlyphRange: nil)
        guard charRange.length > 0, let container = textContainers.first else {
            return
        }
        let end = min(NSMaxRange(charRange), text.length)
        for index in charRange.location..<end {
            guard let mark = WhitespaceDisplayLogic.mark(
                for: text.character(at: index)) else { continue }
            let glyphIndex = glyphIndexForCharacter(at: index)
            guard glyphIndex >= glyphsToShow.location,
                  glyphIndex < NSMaxRange(glyphsToShow) else { continue }
            let lineRect = lineFragmentRect(forGlyphAt: glyphIndex,
                                            effectiveRange: nil)
            let glyphLocation = location(forGlyphAt: glyphIndex)
            let font = textStorage.attribute(.font, at: index,
                                             effectiveRange: nil) as? UIFont
                ?? UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            let isTrailing = WhitespaceDisplayLogic.isTrailingWhitespace(
                at: index, in: text)
            let color = isTrailing
                ? UIColor.systemOrange.withAlphaComponent(0.9)
                : UIColor.tertiaryLabel
            let symbol = WhitespaceDisplayLogic.symbol(for: mark) as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: color
            ]
            let size = symbol.size(withAttributes: attrs)
            // 字形在行内的基线位置：lineRect.minY + glyphLocation.y 是基线，
            // 标记顶边 = 基线 - 字高近似（ascender），空格圆点自然落在中部
            let baselineY = origin.y + lineRect.minY + glyphLocation.y
            // Tab 箭头左对齐画在制表位起点；空格圆点在空格宽度内居中
            let glyphWidth = boundingRect(
                forGlyphRange: NSRange(location: glyphIndex, length: 1),
                in: container).width
            let x = origin.x + lineRect.minX + glyphLocation.x
                + (mark == .tab ? 0 : max(0, (glyphWidth - size.width) / 2))
            symbol.draw(at: CGPoint(x: x, y: baselineY - font.ascender),
                        withAttributes: attrs)
        }
    }
}
