import XCTest
@testable import PocketCommit

final class PreviewTests: XCTestCase {

    // MARK: Markdown 表格

    func testTableParseWithAlignmentsAndPadding() {
        let md = """
        | 名称 | 数量 | 备注 |
        | :--- | ---: | :---: |
        | 苹果 | 3 | 好 |
        | 梨 | 5 |
        """
        let blocks = MarkdownDocument.parse(md)
        XCTAssertEqual(blocks.count, 1)
        guard case .table(let header, let alignments, let rows) = blocks[0] else {
            return XCTFail("应解析为表格，实际 \(blocks)")
        }
        XCTAssertEqual(header, ["名称", "数量", "备注"])
        XCTAssertEqual(alignments, [.leading, .trailing, .center])
        XCTAssertEqual(rows, [["苹果", "3", "好"], ["梨", "5", ""]])
    }

    func testTableWithoutOuterPipesAndEscapedPipe() {
        let md = """
        a | b
        - | -
        x \\| y | z
        """
        let blocks = MarkdownDocument.parse(md)
        guard case .table(_, _, let rows) = blocks[0] else {
            return XCTFail("应解析为表格，实际 \(blocks)")
        }
        XCTAssertEqual(rows, [["x | y", "z"]])
    }

    func testPipeLineWithoutSeparatorIsNotTable() {
        let blocks = MarkdownDocument.parse("a | b\n普通段落")
        XCTAssertEqual(blocks, [.paragraph("a | b"), .paragraph("普通段落")])
    }

    // MARK: 任务 / 有序列表

    func testTaskItems() {
        let blocks = MarkdownDocument.parse("- [ ] 待办\n- [x] 已完成\n  - [X] 子任务")
        XCTAssertEqual(blocks, [
            .taskItem(done: false, text: "待办", indent: 0),
            .taskItem(done: true, text: "已完成", indent: 0),
            .taskItem(done: true, text: "子任务", indent: 1),
        ])
    }

    func testOrderedAndPlainList() {
        let blocks = MarkdownDocument.parse("1. 第一\n2) 第二\n- 无序")
        XCTAssertEqual(blocks, [
            .orderedItem(number: 1, text: "第一", indent: 0),
            .orderedItem(number: 2, text: "第二", indent: 0),
            .listItem(text: "无序", indent: 0),
        ])
    }

    func testCodeBlockLanguageAndUnclosedFence() {
        let blocks = MarkdownDocument.parse("```swift\nlet a = 1\n```\n尾")
        XCTAssertEqual(blocks, [.code(language: "swift", code: "let a = 1"),
                                .paragraph("尾")])
        let unclosed = MarkdownDocument.parse("~~~\nraw")
        XCTAssertEqual(unclosed, [.code(language: "", code: "raw")])
    }

    func testHeadingAndRule() {
        let blocks = MarkdownDocument.parse("## 标题 ##\n---\n#不是标题")
        XCTAssertEqual(blocks, [.heading(level: 2, text: "标题"),
                                .rule,
                                .paragraph("#不是标题")])
        // 收尾井号整段剥、紧贴文字的井号不剥（C#）、分隔线带空格也认
        XCTAssertEqual(MarkdownDocument.parse("# C#"), [.heading(level: 1, text: "C#")])
        XCTAssertEqual(MarkdownDocument.parse("### 标题 ###"),
                       [.heading(level: 3, text: "标题")])
        XCTAssertEqual(MarkdownDocument.parse("- - -"), [.rule])
        XCTAssertEqual(MarkdownDocument.parse("--"), [.paragraph("--")])
    }

    // MARK: 图片行解析

    func testStandaloneImages() {
        XCTAssertEqual(MarkdownDocument.parse("![截图](docs/shot.png)"),
                       [.image(alt: "截图", source: "docs/shot.png")])
        XCTAssertEqual(
            MarkdownDocument.parse("[![CI](https://img.shields.io/badge.svg)](https://ci.example)"),
            [.image(alt: "CI", source: "https://img.shields.io/badge.svg")])
        XCTAssertEqual(
            MarkdownDocument.parse("<img src=\"assets/logo.png\" alt=\"Logo\" width=\"80\">"),
            [.image(alt: "Logo", source: "assets/logo.png")])
        XCTAssertEqual(MarkdownDocument.parse("![a](x.png \"标题\")"),
                       [.image(alt: "a", source: "x.png")])
    }

    // MARK: 相对路径解析

    private var resolver: MarkdownImageResolver {
        MarkdownImageResolver(repoFullName: "Liu-bits/PocketCommit",
                              branch: "main", filePath: "docs/guide/README.md")
    }

    func testRelativeImageRepoPath() {
        XCTAssertEqual(resolver.repoPath(forSource: "img/a.png"),
                       "docs/guide/img/a.png")
        XCTAssertEqual(resolver.repoPath(forSource: "../assets/a.png"),
                       "docs/assets/a.png")
        XCTAssertEqual(resolver.repoPath(forSource: "./a.png?v=2#frag"),
                       "docs/guide/a.png")
        // 越过仓库根钳在根，不产生 ../
        XCTAssertEqual(resolver.repoPath(forSource: "../../../a.png"), "a.png")
        XCTAssertNil(resolver.repoPath(forSource: "https://example.com/a.png"))
        XCTAssertNil(resolver.repoPath(forSource: "#anchor"))
    }

    func testRootRelativeAndRawURL() {
        XCTAssertEqual(
            resolver.repoPath(forSource: "/Liu-bits/PocketCommit/blob/main/docs/shot.png"),
            "docs/shot.png")
        XCTAssertEqual(
            resolver.resolvedURL(forSource: "../shot 图.png")?.absoluteString,
            "https://raw.githubusercontent.com/Liu-bits/PocketCommit/main/docs/shot%20%E5%9B%BE.png")
        XCTAssertEqual(
            resolver.resolvedURL(forSource: "//cdn.example.com/a.png")?.absoluteString,
            "https://cdn.example.com/a.png")
        XCTAssertEqual(
            resolver.resolvedURL(forSource: "https://example.com/a.png")?.absoluteString,
            "https://example.com/a.png")
    }

    // MARK: 缩放数学

    func testZoomMath() {
        XCTAssertEqual(ZoomMath.clampScale(0.5), 1)
        XCTAssertEqual(ZoomMath.clampScale(99), 6)
        XCTAssertEqual(ZoomMath.clampScale(2), 2)
        XCTAssertEqual(ZoomMath.toggledScale(current: 1), 2.5)
        XCTAssertEqual(ZoomMath.toggledScale(current: 3), 1)
        // 未放大偏移归零
        XCTAssertEqual(
            ZoomMath.clampOffset(CGSize(width: 50, height: 50), scale: 1,
                                 container: CGSize(width: 400, height: 800),
                                 image: CGSize(width: 400, height: 400)),
            .zero)
        // 放大 2 倍、方形图在 400x800 容器：横向最多拖 200，纵向图高 800 不用拖
        let clamped = ZoomMath.clampOffset(
            CGSize(width: 999, height: 999), scale: 2,
            container: CGSize(width: 400, height: 800),
            image: CGSize(width: 400, height: 400))
        XCTAssertEqual(clamped.width, 200)
        XCTAssertEqual(clamped.height, 0)
    }

    // MARK: JSON 折叠

    func testJSONExpansionPaths() {
        let root = JSONNode.parse(#"{"a":{"b":1},"c":[1,{"d":2}],"e":"x"}"#)
        XCTAssertNotNil(root)
        XCTAssertEqual(root?.containerPaths(),
                       ["", "/a", "/c", "/c/[1]"])
        XCTAssertEqual(root?.defaultExpandedPaths(), ["", "/a", "/c"])
    }

    func testJSONCollapsedSummaryAndText() {
        let root = JSONNode.parse(#"{"name":"pc","tags":["a"],"ok":true,"n":null}"#)
        XCTAssertEqual(root?.collapsedSummary, #"{ "n", "name", "ok", … }"#)
        let text = root?.jsonText() ?? ""
        // 还原的 JSON 能被重新解析且等值
        XCTAssertEqual(JSONNode.parse(text), root)
        XCTAssertTrue(text.contains(#""ok": true"#))
    }

    func testJSONLeafAndInvalid() {
        XCTAssertEqual(JSONNode.parse("123"), .number("123"))
        XCTAssertEqual(JSONNode.parse("true"), .bool(true))
        XCTAssertEqual(JSONNode.parse("false"), .bool(false))
        XCTAssertEqual(JSONNode.parse("\"hi\""), .string("hi"))
        XCTAssertEqual(JSONNode.parse("null"), .null)
        XCTAssertEqual(JSONNode.parse("-1.5"), .number("-1.5"))
        XCTAssertNil(JSONNode.parse("{不是 json"))
        XCTAssertEqual(JSONNode.array([]).collapsedSummary, "[ ]")
        XCTAssertEqual(JSONNode.object([]).jsonText(), "{}")
    }
}
