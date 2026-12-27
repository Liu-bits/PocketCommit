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

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> EditorContainerView {
        let container = EditorContainerView()
        container.textView.delegate = context.coordinator
        container.textView.isEditable = isEditable
        container.textView.attributedText = SyntaxHighlighter.highlight(text, language: language)
        container.onScroll = { [weak container] in container?.gutter.setNeedsDisplay() }
        return container
    }

    func updateUIView(_ container: EditorContainerView, context: Context) {
        context.coordinator.parent = self
        let tv = container.textView
        tv.isEditable = isEditable
        if tv.text != text {
            let selection = tv.selectedRange
            tv.attributedText = SyntaxHighlighter.highlight(text, language: language)
            tv.selectedRange = NSRange(location: min(selection.location, (text as NSString).length),
                                       length: 0)
            container.gutter.setNeedsDisplay()
        }
        if !searchTerm.isEmpty {
            highlightSearch(in: tv)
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
        private var highlightWork: DispatchWorkItem?

        init(_ parent: CodeEditorView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            // 防抖重高亮，避免大文件每敲一字全量刷
            highlightWork?.cancel()
            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                let selection = textView.selectedRange
                textView.attributedText = SyntaxHighlighter.highlight(
                    textView.text, language: self.parent.language)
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
        textView.font = SyntaxHighlighter.baseFont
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
            .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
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
