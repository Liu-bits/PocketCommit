import XCTest
@testable import PocketCommit

final class MarkdownComposerTests: XCTestCase {

    // MARK: 触发检测

    func testDetectIssueTrigger() {
        XCTAssertEqual(MentionLogic.detectTrigger(in: "看看 #12"),
                       MentionTrigger(kind: .issue, query: "12", startOffset: 3))
        XCTAssertEqual(MentionLogic.detectTrigger(in: "#")?.query, "")
        XCTAssertEqual(MentionLogic.detectTrigger(in: "修复 (#3")?.query, "3")
        XCTAssertNil(MentionLogic.detectTrigger(in: "看看 #12 "))   // 已打完空格
        XCTAssertNil(MentionLogic.detectTrigger(in: "颜色 #fff"))   // # 后字母不认
        XCTAssertNil(MentionLogic.detectTrigger(in: "## 标题"))     // 标题
        XCTAssertNil(MentionLogic.detectTrigger(in: "a#b"))         // 紧贴字母
        XCTAssertNil(MentionLogic.detectTrigger(in: ""))
    }

    func testDetectUserTrigger() {
        XCTAssertEqual(MentionLogic.detectTrigger(in: "请 @liu 看")?.kind, nil)
        XCTAssertEqual(MentionLogic.detectTrigger(in: "请 @liu"),
                       MentionTrigger(kind: .user, query: "liu", startOffset: 2))
        XCTAssertEqual(MentionLogic.detectTrigger(in: "@")?.query, "")
        XCTAssertEqual(MentionLogic.detectTrigger(in: "cc：@a-b")?.query, "a-b")
        XCTAssertNil(MentionLogic.detectTrigger(in: "邮箱 a@b.com")) // 邮箱不触发
        XCTAssertNil(MentionLogic.detectTrigger(in: "请 @-bad"))     // 连字符开头
        XCTAssertNil(MentionLogic.detectTrigger(in: "请 @张三"))      // 中文不是用户名
        XCTAssertNil(MentionLogic.detectTrigger(in: "看看 #١٢"))     // 非 ASCII 数字
    }

    func testApplyingReplacesTrigger() {
        let t = MentionLogic.detectTrigger(in: "看看 #1")!
        XCTAssertEqual(MentionLogic.applying("#123", trigger: t, to: "看看 #1"),
                       "看看 #123 ")
        let u = MentionLogic.detectTrigger(in: "@li")!
        XCTAssertEqual(MentionLogic.applying("@liu", trigger: u, to: "@li"),
                       "@liu ")
    }

    // MARK: 候选过滤

    private func issue(_ number: Int, _ title: String, open: Bool,
                       updated: TimeInterval) -> Issue {
        Issue(id: number, number: number, title: title, body: nil,
              state: open ? "open" : "closed", labels: [], user: nil,
              comments: 0, createdAt: Date(timeIntervalSince1970: 0),
              updatedAt: Date(timeIntervalSince1970: updated),
              htmlUrl: nil, pullRequest: nil, assignees: nil,
              milestone: nil, locked: nil, activeLockReason: nil)
    }

    func testFilterIssues() {
        let list = [issue(12, "登录失败", open: true, updated: 100),
                    issue(123, "崩溃", open: false, updated: 300),
                    issue(5, "登录页样式", open: true, updated: 200)]
        // 空查询：打开的在前、按更新倒序
        XCTAssertEqual(MentionLogic.filterIssues(list, query: "").map(\.number),
                       [5, 12, 123])
        // 编号前缀优先于标题包含
        XCTAssertEqual(MentionLogic.filterIssues(list, query: "12").map(\.number),
                       [12, 123])
        XCTAssertEqual(MentionLogic.filterIssues(list, query: "登录").map(\.number),
                       [5, 12])
        XCTAssertTrue(MentionLogic.filterIssues(list, query: "不存在").isEmpty)
    }

    func testFilterUsers() {
        let users = ["Liu-bits", "alice", "alina", "ALICE", "bob"]
        XCTAssertEqual(MentionLogic.filterUsers(users, query: ""),
                       ["Liu-bits", "alice", "alina", "bob"]) // 去重保序
        XCTAssertEqual(MentionLogic.filterUsers(users, query: "ali"),
                       ["alice", "alina"])
        XCTAssertEqual(MentionLogic.filterUsers(users, query: "LIU"),
                       ["Liu-bits"]) // 大小写不敏感
        XCTAssertEqual(MentionLogic.filterUsers(["xalice", "alice"], query: "ali"),
                       ["alice", "xalice"]) // 前缀优先、包含在后
        XCTAssertTrue(MentionLogic.filterUsers(users, query: "zzz").isEmpty)
    }

    // MARK: 工具栏

    func testWrapLastWord() {
        let p = "文字"
        XCTAssertEqual(MarkdownToolbarLogic.apply(.bold, to: "这是 重点", placeholder: p),
                       "这是 **重点**")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.bold, to: "这是 **重点**", placeholder: p),
                       "这是 重点") // 再点取消
        XCTAssertEqual(MarkdownToolbarLogic.apply(.italic, to: "", placeholder: p),
                       "*文字*")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.inlineCode, to: "运行 build ", placeholder: p),
                       "运行 `build` ")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.strikethrough, to: "旧", placeholder: p),
                       "~~旧~~")
        // 加粗+斜体叠加时取消一层，不越点标记越多
        XCTAssertEqual(MarkdownToolbarLogic.apply(.bold, to: "***重点***", placeholder: p),
                       "*重点*")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.italic, to: "***重点***", placeholder: p),
                       "**重点**")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.italic, to: "**重点**", placeholder: p),
                       "***重点***")
    }

    func testLinePrefixToggle() {
        let p = "文字"
        XCTAssertEqual(MarkdownToolbarLogic.apply(.heading, to: "标题", placeholder: p),
                       "## 标题")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.heading, to: "## 标题", placeholder: p),
                       "标题")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.taskList, to: "- 事项", placeholder: p),
                       "- [ ] 事项") // 换列表类型替换旧前缀
        XCTAssertEqual(MarkdownToolbarLogic.apply(.quote, to: "第一行\n第二行", placeholder: p),
                       "第一行\n> 第二行") // 只动最后一行
        XCTAssertEqual(MarkdownToolbarLogic.apply(.numberedList, to: "", placeholder: p),
                       "1. ")
        // 已有任意序号：再点有序取消编号，点无序换掉编号，不叠前缀
        XCTAssertEqual(MarkdownToolbarLogic.apply(.numberedList, to: "2. 事项", placeholder: p),
                       "事项")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.bulletList, to: "10. 事项", placeholder: p),
                       "- 事项")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.heading, to: "### 标题", placeholder: p),
                       "## 标题")
    }

    func testBlockAndInlineInsert() {
        let p = "文字"
        XCTAssertEqual(MarkdownToolbarLogic.apply(.link, to: "看", placeholder: p),
                       "看 [文字](https://)")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.codeBlock, to: "说明", placeholder: p),
                       "说明\n\n```\n文字\n```\n")
        XCTAssertEqual(MarkdownToolbarLogic.apply(.horizontalRule, to: "上\n", placeholder: p),
                       "上\n\n---\n")
        XCTAssertTrue(MarkdownToolbarLogic.apply(.table, to: "", placeholder: p)
            .hasPrefix("| 文字 |"))
        XCTAssertTrue(MarkdownToolbarLogic.apply(.details, to: "", placeholder: p)
            .contains("<summary>"))
        XCTAssertEqual(MarkdownAction.allCases.count, 15)
    }
}
