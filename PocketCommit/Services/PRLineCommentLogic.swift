import Foundation

/// PR diff 里一行可评论的位置。side/line 直接对应 GitHub
/// POST /pulls/{n}/comments 的 side 与 line 参数：
/// 新增行与上下文行挂在新文件行号（RIGHT），删除行挂在旧文件行号（LEFT）。
struct PatchCommentLine: Identifiable, Hashable {
    enum Kind: Hashable {
        case context
        case addition
        case deletion
        case hunkHeader
        case other
    }

    /// 在 patch 里的序号，保证 Identifiable 唯一。
    let index: Int
    let text: String
    let kind: Kind
    let oldLine: Int?
    let newLine: Int?

    var id: Int { index }

    /// 能挂行内评论时返回 (side, line)，hunk 头和其它行返回 nil。
    var commentTarget: (side: String, line: Int)? {
        switch kind {
        case .addition, .context:
            guard let newLine else { return nil }
            return ("RIGHT", newLine)
        case .deletion:
            guard let oldLine else { return nil }
            return ("LEFT", oldLine)
        case .hunkHeader, .other:
            return nil
        }
    }

    var isCommentable: Bool { commentTarget != nil }
}

enum PatchLineParser {
    /// 解析 unified diff 的 patch 文本，算出每行的新/旧行号。
    /// hunk 头形如 @@ -10,3 +12,4 @@，后面的行按 +/-/空格推进计数；
    /// "\ No newline at end of file" 不是内容行，不推进也不评论。
    /// patch 不含 hunk 头（不该发生）时内容行没有行号，不可评论，不编造。
    static func parse(_ patch: String) -> [PatchCommentLine] {
        var result: [PatchCommentLine] = []
        var oldNext: Int?
        var newNext: Int?
        let rawLines = patch.components(separatedBy: "\n")
        for (index, raw) in rawLines.enumerated() {
            if raw.hasPrefix("@@") {
                let starts = hunkStarts(raw)
                oldNext = starts?.old
                newNext = starts?.new
                result.append(PatchCommentLine(
                    index: index, text: raw, kind: .hunkHeader,
                    oldLine: nil, newLine: nil))
                continue
            }
            if raw.hasPrefix("\\") {
                result.append(PatchCommentLine(
                    index: index, text: raw, kind: .other,
                    oldLine: nil, newLine: nil))
                continue
            }
            if raw.hasPrefix("+") {
                result.append(PatchCommentLine(
                    index: index, text: raw, kind: .addition,
                    oldLine: nil, newLine: newNext))
                if let value = newNext { newNext = value + 1 }
            } else if raw.hasPrefix("-") {
                result.append(PatchCommentLine(
                    index: index, text: raw, kind: .deletion,
                    oldLine: oldNext, newLine: nil))
                if let value = oldNext { oldNext = value + 1 }
            } else if oldNext != nil || newNext != nil {
                // 上下文行以空格开头；空行在 patch 里是只有空格的行，
                // components 后可能变成空串，同样按上下文推进。
                result.append(PatchCommentLine(
                    index: index, text: raw, kind: .context,
                    oldLine: oldNext, newLine: newNext))
                if let value = oldNext { oldNext = value + 1 }
                if let value = newNext { newNext = value + 1 }
            } else {
                result.append(PatchCommentLine(
                    index: index, text: raw, kind: .other,
                    oldLine: nil, newLine: nil))
            }
        }
        // patch 末尾换行切出的空串不是真行，去掉以免多一行空白。
        if let last = result.last, last.text.isEmpty, last.kind == .context,
           patch.hasSuffix("\n") {
            result.removeLast()
        }
        return result
    }

    /// 从 "@@ -10,3 +12,4 @@ func f()" 取旧/新起始行号。
    /// 省略行数时（@@ -10 +12 @@）同样认。解析不出返回 nil。
    static func hunkStarts(_ header: String) -> (old: Int, new: Int)? {
        let parts = header.split(separator: " ")
        var oldStart: Int?
        var newStart: Int?
        for part in parts {
            if part.hasPrefix("-"), oldStart == nil {
                oldStart = startNumber(String(part.dropFirst()))
            } else if part.hasPrefix("+"), newStart == nil {
                newStart = startNumber(String(part.dropFirst()))
            }
        }
        guard let oldStart, let newStart else { return nil }
        return (oldStart, newStart)
    }

    private static func startNumber(_ text: String) -> Int? {
        let digits = text.split(separator: ",").first.map(String.init) ?? text
        return Int(digits)
    }
}

enum PRLineCommentLogic {
    /// 评论正文校验：去掉首尾空白后不能为空。
    static func isValidBody(_ body: String) -> Bool {
        !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 选中的行是否还能发评论：目标存在、文件路径与 head SHA 都齐。
    /// head SHA 缺失时 GitHub 会拒绝，不拼假请求。
    static func canSubmit(path: String, headSHA: String,
                          line: PatchCommentLine, body: String) -> Bool {
        !path.isEmpty && !headSHA.isEmpty && line.isCommentable
            && isValidBody(body)
    }
}
