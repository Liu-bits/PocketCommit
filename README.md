# PocketCommit

**在手机上编辑、提交、构建。** PocketCommit 是一个原生 iOS GitHub 客户端：登录自己的 GitHub 账号，打开任意仓库，在手机上浏览、编辑、提交代码，并用图形界面管理 GitHub Actions、下载构建产物。

**Edit, commit and ship from your phone.** PocketCommit is a native iOS GitHub client: sign in with your own GitHub account, open any repository, browse, edit and commit code from your phone, and manage GitHub Actions and artifact downloads with a graphical UI.

- 版本 / Version: **0.0.1 beta**
- 系统要求 / Requirements: **iOS 26+**（液态玻璃 Liquid Glass 界面）
- 协议 / License: **AGPL-3.0**（见 [LICENSE](LICENSE)）
- 语言 / Languages: 中文 / English（默认跟随系统，可在设置里手动切换 / follows system by default, switchable in Settings）
- 主题 / Theme: 黑色 / 白色默认跟随系统深色/浅色模式，可在设置里手动固定（dark/light follows system by default, can be pinned in Settings）

## 截图 / Screenshots

<!-- 把演示图放到 docs/screenshots/ 后在这里引用，例如：
![PocketCommit](docs/screenshots/mockup.png)
-->
演示图见 `docs/screenshots/`（待补充）。Screenshots live in `docs/screenshots/` (to be added).

## 功能 / Features

### 中文
- **登录**：点「用 GitHub 登录」，打开 GitHub 官方页输入一次性代码并确认授权（Device Flow）。密码只在 GitHub 官方页输入，App 看不到；凭据存 iPhone 钥匙串；设置里可退出登录。任何人都能登录自己的账号。
- **仓库**：仓库列表、搜索、按更新时间排序；选分支、文件树浏览、搜索文件；各种仓库都能打开改。
- **编辑全套**：新建文件/文件夹、删除、改名、复制；多个文件一起提交（Git Data API 一次提交）；提交前逐文件看 diff；草稿存本地、没网也能改、重启不丢；远程有新提交时冲突提醒，不硬覆盖；删除/改名提交前单独列出确认。
- **编辑器**：原生编辑器，行号、查找替换（正则/区分大小写/全词、匹配计数、上下一个、替换一处或全部并报处数）、代码折叠（大括号与缩进块，点行号槽箭头或全部折叠/展开）、键盘上方快捷符号栏（{} () [] 等触摸直达、配对自动补闭合）、自动缩进、括号配对，不套网页。Swift、Kotlin、Java、C、C++、C#、Python、JavaScript、TypeScript、Go、Rust、PHP、Ruby、HTML、CSS、Vue、Dart、Shell、YAML、JSON、Markdown、SQL 等常见语言全语法高亮；小众语言退回纯文本，照样可编辑。
- **预览**：Markdown 渲染（表格、任务列表、代码块一键复制、相对路径图片按仓库位置解析、私有仓库图片也能看、点图全屏缩放）、HTML 网页预览、图片捏合/双击缩放拖动、JSON 树状折叠（全部展开/收起、长按复制子树）；代码在预览/代码/编辑之间切换。
- **Actions 全套**：工作流列表；手动触发并按 workflow 的 inputs 自动生成参数表单；运行进度与每步状态，失败标红；日志查看、搜索、一键复制错误段落；重新运行、只重跑失败、取消运行。
- **下载**：产物和 Release 文件都能选择保存路径（文件 App / iCloud Drive），带进度、暂停/继续和下载记录；Actions 产物 zip 自动解压、只保存 IPA，下载后可分享给 SideStore 装真机。
- **提交与文件历史**：分支提交历史、单次提交改动详情；文件历史与 Blame，逐行看是谁在哪次提交改的。
- **Issues / PR**：Issue 与 Pull Request 列表（开/关筛选）、详情、评论；PR 可合并与提交审查意见，行内评论按线程查看/回复，检查状态（check runs + commit statuses）汇总展示；Issue/PR 可锁定/解锁讨论（置顶只能去 GitHub 网页，App 内如实说明）；Issue/PR 正文与每条评论可加/取消 8 种表情反应，长按看谁点的。
- **星标、通知与发现**：星标/取消星标仓库；最近访问仓库置顶；通知收件箱（未读筛选、提及/指派/审查请求分类、标为已读、全部已读）；全局搜索 GitHub 任意仓库并打开，也可直接新建仓库；趋势仓库（今日/本周/本月+语言筛选，GitHub 无公开趋势接口，按近 N 天新建、总星标排序近似并如实标注）；话题探索（常用话题点选或手输话题、按话题找仓库、语言筛选、相关话题跳转，仓库概览的话题标签也可点开）；语言探索（常用语言点选或手输语言名、按语言找仓库、星标下限筛选、已加载仓库的星标/Fork/平均/中位数/主语言分布统计，仓库概览的语言也可点开）；仓库许可证详情（概览入口，GitHub 识别的许可证名/SPDX、目录里的允许/条件/限制人话说明、许可证文件正文展开、未识别与无许可证如实说明）；README 徽章生成（概览入口，星标/Fork/Watch/Issue/PR/贡献者/最近提交/Release/许可证/主要语言/仓库大小/工作流状态 12 种 shields.io 徽章，5 种样式、Markdown/HTML 格式、真图预览、勾选复制全部或单个，私有仓库如实警告 shields.io 读不到）；克隆与 .gitignore（概览入口，HTTPS/SSH/GitHub CLI 三种克隆命令，可选分支、浅克隆深度、子模块与目录名，参数不合法不拼假命令，复制/分享到电脑终端执行；.gitignore 生成器勾选 19 种常用模板加自定义规则、全局去重预览，可复制，也可合并到现有 .gitignore 或覆盖存为草稿走正常提交，模板为人工整理常用规则如实说明）。
- **分支与代码搜索**：分支新建/删除；仓库内代码搜索，输入关键词搜函数名、字符串与注释。
- **Release 管理**：Release 列表、详情与新建，附件选路径下载（与 Actions 产物同一套下载流程）。
- **分支比较、Tag 与缓存**：选 base/head 两分支看领先/落后、独有提交与变更文件（点文件进对比分支查看）；Tag 列表、新建轻量 Tag（打在所选分支头）、删除 Tag；Actions 缓存列表（key/大小/分支/最近使用、总大小），删单个、按 key 删、清空全部。
- **Workflow 管理**：工作流启用/停用；Actions 变量查看、新建、修改与删除；Secrets 名单查看、新建、更新与删除（值在本机用仓库公钥 sealed box 加密后上传，明文不出设备）。
- **讨论区与活动动态**：仓库讨论区列表（分类筛选）、详情、评论与回复、新建讨论（仓库没开启讨论区时如实说明）；仓库活动动态（推送/PR/Issue/星标/Fork/Release 等，GitHub 只保留最近 90 天）。
- **个人主页与 Gist**：个人主页（资料、近一年贡献图格子与连续天数统计、身份徽章与成就网页入口、仓库）；Gist 列表（我的/已星标）、查看、新建、编辑、删除、星标、Fork 与评论（发表/编辑/删除自己的）。
- **仓库设置与洞察**：仓库设置、标签与里程碑管理；仓库洞察（近 14 天流量与访客来源/热门页面、协作者、贡献者）。
- **仓库管理**：邀请/移除协作者、待接受邀请（分享提醒/复制链接/重新邀请）与我收到的邀请接受/拒绝、分支保护规则查看、Webhook 列表与测试 ping、部署记录与状态（多数需要仓库管理员权限，没权限如实提示）。
- **编辑器增强**：多标签页打开多个文件、最近文件快速重开；符号大纲列出类/结构体/函数等声明，点选跳到该行；行号跳转（行号/行:列/百分比、首行/中间/末行）；空白字符显示开关（空格圆点、Tab 箭头、行尾空白标橙，只显示不改内容）；编辑自动存草稿并显示状态，底部显示行数/字符/字节与文件编码·换行符（点按看详情，UTF-8/ASCII/BOM/UTF-16/GB18030 等编码都能打开，非 UTF-8 编辑提交会转 UTF-8 并提前警告，混合换行标出）。
- **设置**：编辑器字号（11–20 pt，滑杆+步进+实时预览）、主题（跟随系统/浅色/深色）、语言（跟随系统/中文/English），切换立即生效并持久保存。
- **性能与离线**：仓库/Issue/PR/提交列表分页加载（提交滚到底自动续载）；头像图片内存+磁盘缓存，滚动不闪；仓库列表与看过的文件有离线缓存，断网也能打开并标注缓存时间；只读请求瞬时失败自动重试，限流时显示恢复时间。
- **快捷搜索与深链接**：仓库页放大镜（或 ⌘K）一个输入框同时搜仓库/Issue·PR/文件，空输入给最近访问与搜索历史，粘贴 GitHub 链接或输入 owner/repo 直接打开；`pocketcommit://repo/owner/name`、`pocketcommit://issue/owner/name/123` 等深链接点开直达（没登录先存着，登录后自动打开）；复制的 GitHub 链接可在快捷搜索或设置里点「打开剪贴板里的 GitHub 链接」打开（还没有系统分享扩展，设置里如实说明）。
- **模板与 CODEOWNERS**：新建仓库可选 .gitignore 模板（Swift/Python/Node 等）和 LICENSE 模板（MIT/Apache-2.0/AGPL-3.0 等）；新建 Issue 自动识别仓库 `.github/ISSUE_TEMPLATE/` 模板（Markdown 与 YAML 表单，套用标题/标签/指派，仓库不允许空白 Issue 时必须先选模板），新建 PR 自动套用 PR 模板正文；仓库概览可查看 CODEOWNERS 规则并输入文件路径查最终所有者（最后一条匹配生效）。
- **Pages 与统计**：仓库概览查看 GitHub Pages 状态/站点地址/发布来源/最近构建，未启用可选分支与根目录或 /docs 启用（私有仓库限制被拒时如实显示原因），可改来源、停用（二次确认）；克隆/浏览近 14 天统计、Release 附件下载量排行（总下载量、每版占比、最热附件）、Actions 用量（总运行次数、成功率、近 7/30 天、平均/最长时长、按工作流计数，按最近 100 次运行样本统计，计费分钟无仓库级接口如实说明）。
- **安全与规则**：仓库概览「安全与规则」入口——Dependabot 警报（未关闭/已修复/已忽略筛选、严重度徽章、受影响与修复版本、详情与 GHSA/CVE/CVSS，需要管理员或安全权限，没权限如实提示）、仓库安全公告（GHSA 列表与详情、受影响的包）、依赖图（清单文件与依赖、包管理器统计，说明它是 Dependabot 警报的数据来源）、规则集（本仓库与组织继承的都列、生效/评估/停用状态，详情含适用范围、每条规则的人话说明与可绕过名单，修改请去网页）、代码扫描警报（CodeQL 等工具报出的问题、严重度/规则/位置/修复建议）、秘密扫描警报（泄露密钥类型/有效性/出现位置，明文永不显示）、赞助（.github/FUNDING.yml 链接按平台拼好点开、仓库所有者的 GitHub Sponsors 概况与赞助者列表，私密赞助者不露名）。
- **项目看板与批量操作**：仓库概览「项目看板」查看关联的 Projects（GraphQL projectsV2，只读，卡片按 Status 分组、已归档卡片不显示、超 100 张如实说明）；标签页多选批量删除/批量改色，里程碑页多选批量关闭/重开/删除（已是目标状态的跳过，结果报成功/失败/跳过数，失败的保留选中）；归档/取消归档先确认并逐条说明影响，可见性变更走影响说明页（改公开逐条列历史可见/密钥风险并要求手输仓库全名，改私有说明星标清零、Fork 与 Pages 影响）。
- **文件树与提交对比**：文件夹行显示递归文件数与总大小，文件行显示大小与占仓库比例；文件页菜单可打开「显示最后提交」，当前目录可见项逐个拉最后一次提交（作者、相对时间、标题，上限 50 项并缓存）；提交历史右上角可对比任意两个提交（从已加载提交选或手输 SHA/分支/Tag，含关系总结、独有提交与变更文件 diff，截断如实说明）；仓库洞察贡献者带占比条与集中度，并有近 26 周提交柱状图（GitHub 计算中时如实说明）。
- **使用帮助**：设置「关于」里的离线帮助，15 个主题分开始使用/编辑与构建/协作/管理与设置四类，可按中英文关键词搜索，含登录、提交、Actions 下载、权限被拒等常见问题，不用联网也能看。
- **健康检查与模板**：仓库概览检查 README/LICENSE/贡献指南/行为准则/安全策略/Issue 与 PR 模板/CODEOWNERS 等 12 项健康文件，给健康分和先补哪项最划算（组织默认健康文件查不到如实说明）；Issue/PR 模板全部列出点开预览正文与自动套用的标题/标签/指派（表单模板如实说明字段去网页填）。提交详情新增签名验证段：状态、GitHub 原因的人话解释、签名类型（GPG/SSH/S/MIME）、验证时间与作者/提交者邮箱，列表对签名有问题的提交标橙。
- **星标者、Fork 与关注动态**：仓库概览点星标/Fork 计数或「星标者与 Fork」入口看星标者列表（带星标时间，点人进主页）与 Fork 列表（最新/最早/星标最多排序，带 Fork 时间，点开进该 Fork 仓库），分页加载、总数口径如实标注；个人主页「关注动态」看关注的人与 Watch 的仓库的动态，可切本人动态，按推送/PR/Issue/Release/星标与 Fork 分类筛选（带计数）、按今天/昨天/更早分组，标明发生在哪个仓库，点开去网页（GitHub 只保留最近 90 天、最多 300 条，如实说明）。
- **我的权限与组织团队**：仓库概览「我的权限」查自己在这个仓库的权限档位（管理员/维护者/可推送/可分诊/只读/无权限）与能做什么的能力清单，也可输入用户名查其他人的权限（分支保护/规则集可能进一步限制，如实说明）；组织详情「组织团队」列出团队（公开在前、秘密团队标出、默认权限与上级团队），点开看团队成员与团队仓库（不是组织成员时如实提示看不到）。
- **订阅与通知细化**：仓库页眼睛菜单「订阅设置」三档逐档说明（全部动态/参与和提及时/忽略全部，含当前状态、订阅时间与原因），点选即生效；「自定义」只收某类动态是网页专属、公开接口没有，如实说明并给网页入口。眼睛菜单与通知页可进「我 Watch 的仓库」列表（分页、搜索、左滑取消 Watch 或改为忽略）；通知长按可忽略单个话题或取消订阅此话题，不影响仓库级设置。
- **PR 自动合并与分支清理**：PR 详情合并段可查看/开启/取消自动合并（GraphQL，含合并方式、开启人、仓库是否允许与合并后删分支设置，仓库没允许时如实说明去网页开）；仓库页分支菜单「清理已合并分支」逐个比对默认分支，独有提交为 0 的可多选批量删除，受保护分支不可删，Squash/Rebase 合并口径如实说明。
- **转移状态与 Fork 同步**：在 App 里发起转让后记在本机，「转移状态」逐条核查所有者是否已变成新所有者（GitHub 没有查待接受转移的接口，如实说明）；接收转移先核查新地址归谁，再打开网页点 Accept transfer（接口不能代替接受）。Fork 仓库概览「同步上游」看落后/分叉多少个提交，一键 merge-upstream 同步，冲突时如实说明去网页/PR 解决、不强行覆盖。
- **界面**：完全液态玻璃（Liquid Glass），对标 Apple 自家 App 体验；中英文双语与黑白双主题默认跟随系统，也可在设置里手动切换；列表加载用骨架屏、失败可一键重试；默认空状态，不带假数据；支持 VoiceOver、动态字体、减弱动态效果与降低透明度。

### English
- **Sign in**: tap "Sign in with GitHub", enter the one-time code on GitHub's official page and confirm (Device Flow). Your password is only entered on GitHub's page; credentials stay in the iPhone Keychain; sign out in Settings. Anyone can sign in with their own account.
- **Repositories**: list, search, sort by last update; branch picker, file tree, file search; any repository can be opened and edited.
- **Full editing**: create files/folders, delete, rename, copy; commit many files at once (Git Data API); per-file diff before committing; drafts stored locally for offline editing; conflict warning when the remote moved, never force-overwrites; deletions/renames confirmed separately before committing.
- **Editor**: native editor with line numbers, find & replace (regex / case-sensitive / whole-word, match counts, previous/next, replace one or all with a count), code folding (brace and indent blocks, tap the gutter chevron or fold/unfold all), a symbol bar above the keyboard ({} () [] and more, pairs auto-close), auto-indent and bracket matching — no web wrapper. Syntax highlighting for Swift, Kotlin, Java, C, C++, C#, Python, JavaScript, TypeScript, Go, Rust, PHP, Ruby, HTML, CSS, Vue, Dart, Shell, YAML, JSON, Markdown, SQL and more; unknown languages fall back to editable plain text.
- **Previews**: rendered Markdown (tables, task lists, one-tap code-block copy, relative image paths resolved against the repository — private-repo images included — and tap-to-zoom images), HTML web preview, pinch/double-tap image zoom with panning, and a collapsible JSON tree (expand/collapse all, long-press to copy a subtree); switch between Preview / Code / Edit.
- **Actions**: workflow list; manual dispatch with an auto-generated form from the workflow's inputs; run progress and per-step status with failures in red; log viewing, search and one-tap error-excerpt copy; re-run, re-run failed jobs, cancel.
- **Downloads**: artifacts and Release assets save to a folder you choose (Files / iCloud Drive), with progress, pause/resume and history; Actions artifact zips are auto-extracted keeping only the IPA, ready to share to SideStore.
- **Commits & file history**: branch commit history and per-commit change details; file history and Blame to see who changed each line in which commit.
- **Issues / PRs**: Issue and Pull Request lists (open/closed filters), details and comments; PRs can be merged and reviewed, review comments are shown as threads you can reply to, and check status (check runs + commit statuses) is summarized; issues/PRs can be locked/unlocked (pinning is website-only, explained honestly in the app); add or remove any of the 8 emoji reactions on issue/PR bodies and comments, long-press to see who reacted.
- **Stars, notifications & explore**: star/unstar repositories; notification inbox (unread filter, mark read, mark all read); search any GitHub repository globally and open it, or create a new repository; trending repositories (today/week/month plus language filter — GitHub has no public trending API, approximated by recently created repositories sorted by total stars, labeled as such); topic exploration (tap a popular topic or type your own, find repositories by topic with language filter and related-topic jumps; topic tags on a repository overview are tappable too); language exploration (tap a popular language or type one, find repositories by language with star-threshold filters and loaded statistics — total/average/median stars, forks, primary-language breakdown; languages on a repository overview are tappable too); repository license details (overview entry: recognized license name/SPDX, plain-language permissions/conditions/limitations from the GitHub catalog, expandable license text, unrecognized and missing licenses stated honestly); README badge generation (overview entry, 12 shields.io/GitHub workflow badges, 5 styles, Markdown/HTML, live preview, copy all or one, private repositories warned honestly); clone & .gitignore (overview entry, HTTPS/SSH/GitHub CLI clone commands with branch, shallow depth, submodules and directory options — invalid options build no fake command — copy/share to run in a terminal; .gitignore generator with 19 common templates plus custom rules, de-duplicated preview, copy, or merge into / replace the existing .gitignore as a draft through the normal commit flow, templates stated as hand-picked common rules).
- **Branches & code search**: create/delete branches; in-repository code search across function names, strings and comments.
- **Releases**: release list, details and creation, with assets downloadable to a chosen folder (same download flow as Actions artifacts).
- **Branch compare, tags & caches**: pick base/head branches to see ahead/behind, unique commits and changed files (tap a file to view it on the head branch); list tags, create lightweight tags on a branch head, delete tags; list Actions caches (key, size, branch, last used, total size) and delete one, delete by key, or clear all.
- **Workflow management**: enable/disable workflows; view, create, edit and delete Actions variables; view, create, update and delete Secrets (values are sealed-box encrypted on-device with the repository public key before upload; plaintext never leaves the device).
- **Discussions & activity**: repository discussions with category filters, details, comments and replies, and creating discussions (with an honest notice when Discussions are not enabled); repository activity feed (pushes, PRs, issues, stars, forks, releases and more; GitHub only keeps the last 90 days).
- **Profile & Gists**: profile page (bio, last-year contribution graph with streak stats, profile badges with a web link for achievements, repositories); Gist list (mine/starred), view, create, edit, delete, star, fork and comments (post/edit/delete your own).
- **Repository settings & insights**: repository settings, labels and milestones; repository insights (last-14-days traffic with referrers and popular pages, collaborators, contributors).
- **Repository administration**: invite/remove collaborators, manage pending invitations (share reminder / copy link / re-invite), accept or decline invitations sent to you, view branch protection rules, list webhooks and send test pings, and browse deployments with their statuses (most of these need repository admin access, with an honest notice when you don't have it).
- **Transfer status & fork sync**: transfers started in the app are recorded on-device and checked against the current owner (GitHub has no API to list pending transfers, stated honestly); receiving a transfer checks who owns the new address, then opens the web page to click Accept transfer. Forks get a Sync upstream entry showing behind/diverged counts and one-tap merge-upstream sync, with conflicts explained instead of force-overwriting.
- **Editor extras**: multi-tab editing and recent files; symbol outline listing classes, structs, functions and other declarations — tap to jump to the line; go-to-line (line, line:column, percentage, first/middle/last); optional whitespace marks (space dots, tab arrows, trailing whitespace in orange, display only); the status bar shows line/character/byte counts plus detected encoding and line endings (tap for details; UTF-8/ASCII/BOM/UTF-16/GB18030 and more open fine, non-UTF-8 files warn that committing converts them to UTF-8, mixed line endings are flagged).
- **Settings**: editor font size (11–20 pt, slider + stepper + live preview), theme (System/Light/Dark) and language (System/中文/English), applied immediately and persisted.
- **Performance & offline**: paginated repository/Issue/PR/commit lists (commits auto-load at the bottom); in-memory + on-disk avatar image cache; offline cache for the repository list and files you've opened, with the cache time shown; read-only requests retry transient failures automatically, and rate limits show when they reset.
- **Quick search & deep links**: the magnifier on the repositories tab (or ⌘K) searches repositories, Issues/PRs and files from one field, shows recent repositories and search history when empty, and opens a pasted GitHub link or a typed owner/repo directly; `pocketcommit://repo/owner/name`, `pocketcommit://issue/owner/name/123` and friends open straight to the matching page (kept until sign-in if needed); copied GitHub links open via "Open GitHub link from clipboard" in quick search or Settings (there is no system share extension yet — Settings explains this honestly).
- **Templates & CODEOWNERS**: creating a repository can include a .gitignore template (Swift/Python/Node, …) and a LICENSE template (MIT/Apache-2.0/AGPL-3.0, …); new issues pick up the repository's `.github/ISSUE_TEMPLATE/` templates (Markdown and YAML forms — title, labels and assignees apply, and blank issues are blocked when the repository disables them), and new PRs start from the PR template body; the repository overview shows CODEOWNERS rules and looks up the effective owner for any file path (last matching rule wins).
- **File tree & commit compare**: folder rows show recursive file counts and total size, file rows show size and share of the repository; "Show last commit" in the file menu loads the latest commit (author, relative time, title) for up to 50 visible items with caching; compare any two commits from commit history (pick loaded commits or type a SHA/branch/tag) with ahead/behind summary, unique commits and file diffs; contributor insights add share bars, concentration, and a last-26-weeks commit chart (with an honest notice while GitHub computes it).
- **Pages & stats**: the repository overview shows GitHub Pages status, site URL, publishing source and latest build; enable Pages from a branch root or /docs folder (refusals such as private-repository limits are shown as-is), change the source, or disable it with confirmation. Also clone/view traffic for the last 14 days, Release asset download rankings (total, per-release share, top asset), and Actions usage (total runs, success rate, last 7/30 days, average/longest duration, per-workflow counts, sampled from the latest 100 runs; billing minutes have no per-repository API and that is stated plainly).
- **Security & rules**: a "Security & rules" entry on the repository overview — Dependabot alerts (open/fixed/dismissed filter, severity badges, affected and fixed versions, GHSA/CVE/CVSS details; needs admin or security access, with an honest notice otherwise), repository security advisories (GHSA list and details with affected packages), the dependency graph (manifest files and their dependencies with per-manager counts, explained as the data source behind Dependabot alerts), rulesets (repository and inherited organization rulesets with active/evaluate/disabled state; details show the ref patterns, each rule in plain language, and the bypass list — editing stays on the web), code scanning alerts (problems from CodeQL and other scanners with severity, rule, location and fix guidance), secret scanning alerts (leaked secret type, validity and locations — values are never shown), and sponsors (.github/FUNDING.yml links built per platform, plus the owner’s GitHub Sponsors status and sponsor list with private sponsors kept anonymous).
- **Projects & batch operations**: a "Projects" entry on the repository overview lists linked ProjectV2 boards (GraphQL, read-only, cards grouped by Status, archived cards hidden, honest note past 100 cards); labels support multi-select batch delete and batch recolor, milestones support batch close/reopen/delete (already-in-state items are skipped, results report succeeded/failed/skipped, failures stay selected); archiving and unarchiving ask first with each impact listed, and visibility changes go through an impact page (going public lists history exposure and secret risks and requires typing the full repository name; going private explains removed stars, forks, and Pages).
- **In-app help**: offline help under Settings → About, 15 topics in Getting Started / Editing & Building / Collaboration / Management & Settings, searchable by Chinese or English keywords, including sign-in, committing, Actions downloads, and permission-denied FAQs — works without a connection.
- **Health check & templates**: the repository overview checks 12 health files (README, LICENSE, contributing guide, code of conduct, security policy, issue/PR templates, CODEOWNERS, and more), scores them, and suggests the best next fix (organization default health files can't be seen and that is stated plainly); all issue/PR templates are listed with previews of their body and auto-applied title/labels/assignees (form templates honestly note that fields need the website). Commit details gain a signature verification section: status, a plain-language explanation of GitHub's reason, signature type (GPG/SSH/S/MIME), verification time, and author/committer emails; commits with signature problems are flagged orange in the list.
- **Stargazers, forks & following feed**: tap the star/fork counts or the "Stargazers & forks" entry on the repository overview for the stargazer list (with star times, tap through to profiles) and the fork list (newest/oldest/most-starred sorting, fork dates, tap through to each fork), paginated with totals stated plainly; "Following feed" on a profile shows activity from people followed and repositories watched, switchable to the person's own activity, filterable by pushes/PRs/issues/releases/stars & forks with counts, grouped by today/yesterday/earlier, each item naming its repository and opening on the web (GitHub keeps only the last 90 days / 300 events, stated plainly).
- **My permission & organization teams**: "My permission" on the repository overview shows your permission level (admin/maintain/write/triage/read/none) with a capability checklist, and can check any other username (branch protection/rulesets may restrict further, stated plainly); "Organization teams" on an organization page lists teams (public first, secret teams marked, default permission and parent team), opening to team members and team repositories (non-members are told plainly they cannot see the list).
- **Subscriptions & notifications**: "Subscription settings" in the repository eye menu explains the three levels (all activity / participating and @mentions / ignore all) with current state, since when and why, applied on tap; web-only "Custom" watch is stated plainly with a web link since the public API lacks it. "Repositories I watch" (from the eye menu or notifications) lists watched repositories with paging, search, and swipe to unwatch or ignore; long-press a notification to ignore or unsubscribe from that single thread without touching repository settings.
- **PR auto-merge & branch cleanup**: view/enable/disable auto-merge in the PR merge section (GraphQL, with merge method, who enabled it, whether the repository allows it, and delete-branch-on-merge setting; stated plainly when the repository has it off), and "Clean up merged branches" in the branch menu compares each branch with the default branch and batch-deletes those with 0 unique commits; protected branches cannot be deleted and the squash/rebase caveat is stated.
- **UI**: full Liquid Glass, on par with Apple's own apps; Chinese/English and dark/light follow the system by default and can be switched manually in Settings; skeleton loading and one-tap retry on failure; empty states by default, no fake data; VoiceOver, Dynamic Type, Reduce Motion and Reduce Transparency supported.

## OAuth 注册（开发者必做一次）/ OAuth setup (one-time, for the developer)

登录使用 GitHub Device Flow，只需要 Client ID，**不需要也不应该把 Client Secret 放进 App**。

Sign-in uses GitHub's Device Flow and needs only a Client ID. **Never put a Client Secret in the app.**

1. 打开 GitHub → Settings → Developer settings → OAuth Apps → **New OAuth App**。
   Go to GitHub → Settings → Developer settings → OAuth Apps → **New OAuth App**.
2. Application name 填 `PocketCommit`；Homepage URL 填本仓库地址；Authorization callback URL 随便填一个合法地址（Device Flow 不用回调），例如仓库地址。
   Name it `PocketCommit`; set Homepage URL to this repository; the Authorization callback URL can be any valid URL (Device Flow does not use it), e.g. the repository URL.
3. 创建后在该 OAuth App 页面勾选 **Enable Device Flow** 并保存。**这一步不做，登录会失败。**
   After creating it, tick **Enable Device Flow** on the app's page and save. **Sign-in will fail without this.**
4. 复制页面上的 **Client ID**，填到 `PocketCommit/App/AppConfig.swift` 的 `gitHubClientID`，替换占位符 `YOUR_GITHUB_OAUTH_CLIENT_ID`。
   Copy the **Client ID** into `gitHubClientID` in `PocketCommit/App/AppConfig.swift`, replacing the `YOUR_GITHUB_OAUTH_CLIENT_ID` placeholder.
5. 授权范围 scope 为 `repo workflow`（仓库读写 + Actions 触发），用户在 GitHub 官方授权页能看到。
   Scopes are `repo workflow` (repository read/write + Actions dispatch), shown to users on GitHub's authorization page.

## 构建与侧载安装 / Build & sideload

- 推送到 `main`、手动触发 workflow、或打 `v*` tag，GitHub Actions 会在 macOS runner 上用 XcodeGen 生成工程、未签名构建并打包 `PocketCommit.ipa`；tag 构建还会创建 Release 并附上 IPA。
  Pushing to `main`, running the workflow manually, or pushing a `v*` tag builds an unsigned `PocketCommit.ipa` on a macOS runner (XcodeGen + xcodebuild); tag builds also publish a Release with the IPA attached.
- 本地构建（需要 Mac + Xcode 26 + XcodeGen）：`xcodegen generate` 后打开 `PocketCommit.xcodeproj` 运行。
  Local build (Mac + Xcode 26 + XcodeGen): run `xcodegen generate`, then open `PocketCommit.xcodeproj`.
- 侧载：从 Release 或 Actions 产物下载 IPA，用 SideStore（或同类工具）以自己的 Apple ID 签名安装。免费 Apple ID 签名 7 天过期、最多 3 个侧载 App，记得及时续签。
  Sideload: download the IPA from a Release or Actions artifact and install it with SideStore (or similar) signed with your own Apple ID. Free Apple ID signing expires after 7 days with at most 3 sideloaded apps — refresh in time.

## 已知限制 / Known limitations

- 最低 iOS 26（液态玻璃系统材质），旧系统装不了。Requires iOS 26+ (Liquid Glass system materials).
- 登录前必须完成上面的 OAuth 注册并填入 Client ID，否则登录按钮会提示未配置。The OAuth setup above must be completed and the Client ID filled in before sign-in works.
- 大仓库文件树可能被 GitHub 截断（truncated），界面会提示，搜索结果可能不全。Very large repositories may return a truncated file tree; the app warns and search may be incomplete.
- 二进制文件（图片除外）暂不支持查看/编辑/改名/复制。Binary files (except images) cannot be viewed, edited, renamed or copied yet.
- 草稿冲突时只提醒并停止提交，不做自动合并；需刷新后对照最新内容重新编辑。On conflict the app warns and stops; there is no auto-merge — refresh and re-edit against the latest content.
- workflow_dispatch 参数表单是轻量 YAML 解析，复杂写法可能解析不到，此时按无参数触发。The dispatch input form uses a lightweight YAML parser; exotic YAML may fall back to no-input dispatch.
- 未签名 IPA 需自签侧载，未上 App Store。The IPA is unsigned and must be sideloaded with your own signing; it is not on the App Store.

## 协议 / License

AGPL-3.0。修改后分发或通过网络提供服务，必须公开完整源码。详见 [LICENSE](LICENSE)。

Licensed under AGPL-3.0. If you distribute a modified version or offer it as a network service, you must publish the complete source. See [LICENSE](LICENSE).

PocketCommit 不是 GitHub 官方应用，与 GitHub, Inc. 无隶属关系。PocketCommit is not an official GitHub app and is not affiliated with GitHub, Inc.
