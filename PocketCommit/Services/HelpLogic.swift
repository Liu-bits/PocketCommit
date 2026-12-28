import Foundation

/// App 内使用帮助的纯逻辑：主题目录 + 搜索过滤，可单测。
/// title/summary/body 存的是文案 key（中文源串），界面用 NSLocalizedString 取当前语言；
/// keywords 同时放中英文词，两种语言下搜都能命中。
enum HelpCategory: String, CaseIterable, Identifiable, Hashable {
    case gettingStarted
    case editing
    case collaboration
    case management

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .gettingStarted: return "开始使用"
        case .editing: return "编辑与构建"
        case .collaboration: return "协作"
        case .management: return "管理与设置"
        }
    }

    var icon: String {
        switch self {
        case .gettingStarted: return "sparkles"
        case .editing: return "pencil.and.scribble"
        case .collaboration: return "person.2"
        case .management: return "slider.horizontal.3"
        }
    }
}

struct HelpTopic: Identifiable, Hashable {
    let id: String
    let category: HelpCategory
    let icon: String
    let titleKey: String
    let summaryKey: String
    let bodyKey: String
    /// 中英文搜索词，空格分隔，不进文案库
    let keywords: String
}

enum HelpCatalog {
    static let topics: [HelpTopic] = [
        HelpTopic(
            id: "login", category: .gettingStarted, icon: "person.crop.circle.badge.checkmark",
            titleKey: "登录与账号",
            summaryKey: "用 GitHub 官方授权登录，密码只在 GitHub 页面输入",
            bodyKey: "点「用 GitHub 登录」后，App 会显示一次性代码并打开 GitHub 官方授权页，在页面里输入代码并确认授权即可。密码只在 GitHub 官方页面输入，PocketCommit 看不到也不会保存。登录凭据只存这台 iPhone 的钥匙串，授权范围是仓库读写加 Actions 触发，授权页上能看到。换账号或退出在「设置」里，退出后本地草稿和下载记录还在。授权完成后如果页面没自动回来，手动关掉授权页，App 会继续等授权结果，不用重新登录。",
            keywords: "登录 账号 授权 oauth device flow 一次性代码 钥匙串 退出 login sign in account token"),
        HelpTopic(
            id: "browse", category: .gettingStarted, icon: "folder",
            titleKey: "浏览仓库与分支",
            summaryKey: "仓库列表、分支切换、文件树与代码搜索",
            bodyKey: "首页是你的仓库列表，最近打开过的会置顶，也可以切换只看已星标的。点进仓库后顶部切换分支，概览页有语言占比和 README，文件页签是文件树，点文件查看内容。仓库内代码搜索在仓库页工具栏，输入关键词能搜全仓库代码并直达文件对应行。仓库页的分享菜单可以复制克隆地址、下载源码 ZIP、在 GitHub 网页打开。断网时仓库列表和打开过的文件会显示离线缓存，并标注缓存时间。",
            keywords: "仓库 分支 文件树 浏览 搜索 星标 克隆 zip 离线 repository branch files search clone"),
        HelpTopic(
            id: "edit", category: .editing, icon: "square.and.pencil",
            titleKey: "编辑与提交",
            summaryKey: "多文件编辑、本地草稿、一次提交、冲突提醒",
            bodyKey: "在文件页点编辑就能改代码，有语法高亮、行号、查找替换、符号大纲和键盘上方的快捷符号栏。改动会自动存成本地草稿，关掉 App 也不会丢；新建、删除、改名、复制文件都先记成草稿。点提交时能逐个文件看改动对比，确认后多个文件一次提交成一个 commit。如果远程分支在你编辑期间被别人推了新提交，App 会提醒冲突，不会悄悄覆盖别人的改动。草稿箱在仓库列表工具栏，可以集中查看和丢弃所有未提交草稿。",
            keywords: "编辑 提交 草稿 多文件 冲突 diff 新建 删除 改名 edit commit draft conflict"),
        HelpTopic(
            id: "preview", category: .editing, icon: "eye",
            titleKey: "预览文件",
            summaryKey: "Markdown、图片、JSON、HTML 的预览与缩放",
            bodyKey: "Markdown 文件可以切到预览看排版后的效果，表格、任务列表、代码块都支持，README 里的相对路径图片也能显示，私有仓库的图片同样可以。图片文件可以捏合缩放、双击放大、拖动查看。JSON 文件是可折叠的树形结构，能全部展开或收起，长按可以复制某个节点。HTML 文件有网页预览。预览和编辑随时切换，切换不会丢正在改的内容。",
            keywords: "预览 markdown 图片 json html 缩放 表格 preview image zoom"),
        HelpTopic(
            id: "actions", category: .editing, icon: "hammer",
            titleKey: "Actions 构建与下载 IPA",
            summaryKey: "触发工作流、看日志、选路径下载产物",
            bodyKey: "仓库的 Actions 页签里能看到所有工作流，点运行可以填参数手动触发，运行中能看每一步的进度，失败的步骤会标红，点进去看日志并搜索报错。构建产物和 Release 附件下载时可以选择保存路径（文件 App 或 iCloud Drive），有进度、可以暂停继续，下载记录都在「下载」页签。下载的 IPA 或 ZIP 会自动解压，可以分享给侧载工具安装。工作流可以收藏置顶，也可以启用、停用，变量和密钥在 Actions 页的仓库设置里管理。",
            keywords: "actions 构建 工作流 日志 下载 ipa 产物 侧载 workflow build log artifact download"),
        HelpTopic(
            id: "issues", category: .collaboration, icon: "exclamationmark.circle",
            titleKey: "Issue 与讨论",
            summaryKey: "新建、评论、标签指派、里程碑、讨论区",
            bodyKey: "仓库的 Issue 页签可以看和新建 Issue，新建时能选标签和指派人，仓库有 Issue 模板的话可以套用。详情里能评论、改标签和指派人、挂里程碑，自己的评论可以编辑和删除。标签和里程碑在仓库设置里管理，支持多选批量改色、关闭和删除。仓库开启了讨论区的话，概览页有讨论区入口，可以看帖子、回复和新建讨论。",
            keywords: "issue 讨论 评论 标签 里程碑 指派 模板 discussion comment label milestone"),
        HelpTopic(
            id: "pulls", category: .collaboration, icon: "arrow.triangle.pull",
            titleKey: "Pull Request 与审查",
            summaryKey: "新建 PR、检查状态、行内评论、审查与合并",
            bodyKey: "在 Issue 页签切换到 PR 可以新建 Pull Request，选择源分支和目标分支，还能存为草稿。PR 详情里先看检查状态（失败的排前面），再看行内评论线程，可以回复、编辑自己的评论。审查可以批准、请求修改或只评论。合并支持普通合并、Squash 和 Rebase 三种方式，合并前能看变更文件列表。跨 Fork 的 PR 需要在 GitHub 网页创建，App 里会如实说明。",
            keywords: "pr pull request 合并 审查 检查 行内评论 merge review checks"),
        HelpTopic(
            id: "notifications", category: .collaboration, icon: "bell",
            titleKey: "通知、搜索与深链接",
            summaryKey: "通知分类、全局快捷搜索、链接直达",
            bodyKey: "通知页签按提及、指派、审查请求分类，点一条直达对应 Issue 或 PR，可以单条或全部标为已读。仓库列表工具栏的放大镜是全局快捷搜索，一个输入框同时搜仓库、Issue、PR 和代码。复制的 GitHub 链接可以在设置里点「打开剪贴板里的 GitHub 链接」直达，pocketcommit:// 深链接点开也能直达仓库、文件和 Issue，没登录时会先存着，登录后自动打开。",
            keywords: "通知 搜索 深链接 剪贴板 提及 notification search deeplink clipboard"),
        HelpTopic(
            id: "gist", category: .collaboration, icon: "doc.text",
            titleKey: "Gist 代码片段",
            summaryKey: "多文件 Gist 的编辑、星标、Fork 与评论",
            bodyKey: "Gist 页签里是你的代码片段，可以新建多文件 Gist，公开或私密都能选，编辑时改文件名不会复制出一份旧文件。切换到「已星标」看收藏过的 Gist，详情里可以星标、取消星标，别人分享的 Gist 可以 Fork 一份到自己账号。每个 Gist 下面有评论区，可以发表、编辑和删除自己的评论。",
            keywords: "gist 片段 星标 fork 评论 snippet star"),
        HelpTopic(
            id: "repo-admin", category: .management, icon: "gearshape",
            titleKey: "仓库管理",
            summaryKey: "设置、协作者、分支保护、危险区",
            bodyKey: "仓库设置里能改描述、主页、主题标签、默认分支和可见性，改公开前会逐条列出影响并要求手输仓库全名确认。管理页签里有协作者邀请和移除、待接受邀请、分支保护规则、Webhook 和部署记录。危险区可以转让仓库和删除仓库；删除需要 delete_repo 权限，本 App 的登录授权没有这个权限，被 GitHub 拒绝时会显示原因并指引去网页删除，不会假装能删。",
            keywords: "设置 协作者 分支保护 转让 删除 可见性 归档 settings collaborator protection transfer delete"),
        HelpTopic(
            id: "security", category: .management, icon: "shield",
            titleKey: "安全与规则",
            summaryKey: "Dependabot 警报、依赖图、规则集、赞助",
            bodyKey: "仓库概览的「安全与规则」里有 Dependabot 警报（按严重度排序，未关闭的排前面）、安全公告、依赖图清单、仓库规则集（含组织继承的）和赞助链接。警报和依赖图需要仓库开启对应功能，没开启或没权限时会显示说明，不会刷一堆错误。处置警报需要去 GitHub 网页，App 里如实说明。",
            keywords: "安全 dependabot 警报 依赖 规则集 赞助 security alert dependency ruleset sponsor"),
        HelpTopic(
            id: "pages-stats", category: .management, icon: "chart.bar",
            titleKey: "Pages 与统计",
            summaryKey: "GitHub Pages、下载量、Actions 用量、流量",
            bodyKey: "仓库概览的「Pages 与统计」里能看和启用 GitHub Pages（选发布分支和目录）、改发布来源、停用站点，最近一次构建的状态和失败原因也能看到。下面是克隆与浏览统计、Release 下载量排行和 Actions 运行用量（成功率、近 7 天和 30 天次数、平均时长）。流量和克隆统计需要仓库 push 权限，没权限时会如实提示。计费分钟数没有仓库级接口，需要去 GitHub 网页账单看。",
            keywords: "pages 统计 下载量 流量 用量 克隆 stats traffic downloads usage"),
        HelpTopic(
            id: "downloads", category: .management, icon: "arrow.down.circle",
            titleKey: "下载与离线",
            summaryKey: "保存路径、下载记录、离线缓存",
            bodyKey: "所有下载（构建产物、Release 附件、源码 ZIP、单个文件、日志）都可以选保存路径，默认保存在 App 文档目录，在设置里可以改成文件 App 或 iCloud Drive 的文件夹。下载页签有全部记录，ZIP 可以点开看里面的文件。仓库列表、文件内容和头像有离线缓存，断网也能看上次的内容，界面会标注是离线缓存和缓存时间，联网后重新打开就是最新内容。",
            keywords: "下载 保存路径 记录 离线 缓存 download offline cache"),
        HelpTopic(
            id: "appearance", category: .management, icon: "paintbrush",
            titleKey: "外观、语言与字号",
            summaryKey: "主题、双语、编辑器字号都可手动固定",
            bodyKey: "主题黑白、语言中英文默认跟随系统，在设置里可以手动固定，切换立即生效不用重启。编辑器字号可以拖动调节，设置页有实时预览。界面是 iOS 26 的液态玻璃材质，深色浅色自动适配；系统开启「降低透明度」时玻璃会退回实色，保证看得清。VoiceOver 标签和动态字体都已适配。",
            keywords: "主题 深色 浅色 语言 中文 英文 字号 外观 theme language font dark"),
        HelpTopic(
            id: "faq", category: .gettingStarted, icon: "questionmark.circle",
            titleKey: "常见问题",
            summaryKey: "登录卡住、构建排队、权限被拒怎么办",
            bodyKey: "登录授权后显示网络断开：新版已改成 App 内授权页并自动重试，覆盖安装最新版再试。构建一直排队：GitHub 的 Mac 构建机容量紧张时要等十几分钟，排队太久会被系统取消，重新触发即可，代码本身没问题。操作被拒显示 403：多半是权限不够，比如删仓库需要 delete_repo 权限、流量统计需要 push 权限，界面会显示 GitHub 的拒绝原因。Secrets 可以在 App 内新建，值在本机加密后才上传，明文不出设备。",
            keywords: "常见问题 登录卡住 排队 403 权限 secrets 加密 faq queue permission"),
    ]

    static func topics(in category: HelpCategory) -> [HelpTopic] {
        topics.filter { $0.category == category }
    }

    static func topic(id: String) -> HelpTopic? {
        topics.first { $0.id == id }
    }
}

enum HelpSearch {
    /// 按当前语言的标题/摘要/正文加中英文关键词过滤。
    /// resolve 把文案 key 换成当前语言文本（界面传 NSLocalizedString，测试传恒等或字典）。
    /// 空查询返回全部；多个词空格分隔，必须全部命中（AND）。
    static func filter(_ topics: [HelpTopic], query: String,
                       resolve: (String) -> String) -> [HelpTopic] {
        let terms = query.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !terms.isEmpty else { return topics }
        return topics.filter { topic in
            let haystack = [
                resolve(topic.titleKey),
                resolve(topic.summaryKey),
                resolve(topic.bodyKey),
                topic.titleKey,
                topic.keywords,
            ].joined(separator: " ").lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    /// 搜索结果按分类分组，只保留有命中的分类，保持分类原顺序。
    static func grouped(_ topics: [HelpTopic],
                        query: String,
                        resolve: (String) -> String) -> [HelpGroup] {
        let matched = filter(topics, query: query, resolve: resolve)
        return HelpCategory.allCases.compactMap { category in
            let inCategory = matched.filter { $0.category == category }
            return inCategory.isEmpty ? nil
                : HelpGroup(category: category, topics: inCategory)
        }
    }
}


/// 帮助分组（Identifiable，避免元组 keypath）。
struct HelpGroup: Identifiable {
    let category: HelpCategory
    let topics: [HelpTopic]
    var id: String { category.id }
}
