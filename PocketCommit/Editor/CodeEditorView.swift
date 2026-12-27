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
            text, language: language, fontSize: fontSize)
        context.coordinator.appliedFontSize = fontSize
        container.onScroll = { [weak container] in container?.gutter.setNeedsDisplay() }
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
        let fontChanged = context.coordinator.appliedFontSize != fontSize
        if tv.text != text || fontChanged {
            let selection = tv.selectedRange
            tv.font = SyntaxHighlighter.baseFont(ofSize: fontSize)
            container.gutter.fontSize = fontSize
            tv.attributedText = SyntaxHighlighter.highlight(
                text, language: language, fontSize: fontSize)
            let textLength = (text as NSString).length
            let location = min(selection.location, textLength)
            tv.selectedRange = NSRange(
                location: location,
                length: min(selection.length, textLength - location))
            context.coordinator.appliedFontSize = fontSize
            context.coordinator.appliedSearchTerm = nil
            container.gutter.setNeedsDisplay()
        }
        if context.coordinator.appliedSearchTerm != searchTerm {
            context.coordinator.appliedSearchTerm = searchTerm
            if searchTerm.isEmpty {
                // 清空查找词要把黄色高亮也清掉，不能残留
                let selection = tv.selectedRange
                tv.attributedText = SyntaxHighlighter.highlight(
                    text, language: language, fontSize: fontSize)
                tv.selectedRange = selection
            } else {
                highlightSearch(in: tv)
            }
        }
        if let line = scrollToLine.wrappedValue {
            context.coordinator.scroll(toLine: line, in: container)
        }
    }

    private func highlightSearch(in tv: UITextView) {
        guard let current = tv.attributedText else { return }
        let mutable = NSMutableAttributedString(attributedString: current)
        let full = NSRange(location: 0, length: mutable.length)
        mutable.removeAttribute(.backgroundColor, range: full)
        if let regex = try? NSRegularExpression(
            pattern: NSRegularExpression.escapedPattern(for: searchTerm),
            options: [.caseInsensitive]) {
            regex.enumerateMatches(in: mutable.string, range: full) { match, _, _ in
                if let match {
                    mutable.addAttribute(.backgroundColor,
                                         value: UIColor.systemYellow.withAlphaComponent(0.35),
                                         range: match.range)
                }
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
        var appliedSearchTerm: String?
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
                self.appliedSearchTerm = nil
                if !self.parent.searchTerm.isEmpty {
                    self.parent.highlightSearch(in: tv)
                    self.appliedSearchTerm = self.parent.searchTerm
                }
            }
            flashWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            // 防抖重高亮，避免大文件每敲一字全量刷
            highlightWork?.cancel()
            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                let selection = textView.selectedRange
                textView.attributedText = SyntaxHighlighter.highlight(
                    textView.text, language: self.parent.language,
                    fontSize: self.parent.fontSize)
                textView.selectedRange = selection
                (textView.superview as? EditorContainerView)?.gutter.setNeedsDisplay()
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
    let textView = UITextView()
    let gutter = GutterView()
    var onScroll: (() -> Void)?

    override init(frame: CGRect) {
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
            gutter.widthAnchor.constraint(equalToConstant: 44),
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
                let label = "\(lineNumber)" as NSString
                let size = label.size(withAttributes: attrs)
                label.draw(at: CGPoint(x: bounds.width - size.width - 8, y: y),
                           withAttributes: attrs)
                lineNumber += 1
            }
            glyphIndex = NSMaxRange(lineGlyphRange)
            if lineGlyphRange.length == 0 { break }
        }
    }
}
