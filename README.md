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
- **Issues / PR**：Issue 与 Pull Request 列表（开/关筛选）、详情、评论；PR 可合并与提交审查意见，行内评论按线程查看/回复，检查状态（check runs + commit statuses）汇总展示；Issue/PR 可锁定/解锁讨论（置顶只能去 GitHub 网页，App 内如实说明）。
- **星标、通知与发现**：星标/取消星标仓库；最近访问仓库置顶；通知收件箱（未读筛选、提及/指派/审查请求分类、标为已读、全部已读）；全局搜索 GitHub 任意仓库并打开，也可直接新建仓库。
- **分支与代码搜索**：分支新建/删除；仓库内代码搜索，输入关键词搜函数名、字符串与注释。
- **Release 管理**：Release 列表、详情与新建，附件选路径下载（与 Actions 产物同一套下载流程）。
- **分支比较、Tag 与缓存**：选 base/head 两分支看领先/落后、独有提交与变更文件（点文件进对比分支查看）；Tag 列表、新建轻量 Tag（打在所选分支头）、删除 Tag；Actions 缓存列表（key/大小/分支/最近使用、总大小），删单个、按 key 删、清空全部。
- **Workflow 管理**：工作流启用/停用；Actions 变量查看、新建、修改与删除；Secrets 名单查看、新建、更新与删除（值在本机用仓库公钥 sealed box 加密后上传，明文不出设备）。
- **讨论区与活动动态**：仓库讨论区列表（分类筛选）、详情、评论与回复、新建讨论（仓库没开启讨论区时如实说明）；仓库活动动态（推送/PR/Issue/星标/Fork/Release 等，GitHub 只保留最近 90 天）。
- **个人主页与 Gist**：个人主页（资料、近一年贡献图格子与连续天数统计、仓库）；Gist 列表、查看、新建、编辑与删除。
- **仓库设置与洞察**：仓库设置、标签与里程碑管理；仓库洞察（语言构成、贡献者等）。
- **仓库管理**：邀请/移除协作者与待接受邀请、分支保护规则查看、Webhook 列表与测试 ping、部署记录与状态（多数需要仓库管理员权限，没权限如实提示）。
- **编辑器增强**：多标签页打开多个文件、最近文件快速重开；符号大纲列出类/结构体/函数等声明，点选跳到该行；编辑自动存草稿并显示状态，底部显示行数/字符/字节统计。
- **设置**：编辑器字号（11–20 pt，滑杆+步进+实时预览）、主题（跟随系统/浅色/深色）、语言（跟随系统/中文/English），切换立即生效并持久保存。
- **性能与离线**：仓库/Issue/PR/提交列表分页加载（提交滚到底自动续载）；头像图片内存+磁盘缓存，滚动不闪；仓库列表与看过的文件有离线缓存，断网也能打开并标注缓存时间；只读请求瞬时失败自动重试，限流时显示恢复时间。
- **快捷搜索与深链接**：仓库页放大镜（或 ⌘K）一个输入框同时搜仓库/Issue·PR/文件，空输入给最近访问与搜索历史，粘贴 GitHub 链接或输入 owner/repo 直接打开；`pocketcommit://repo/owner/name`、`pocketcommit://issue/owner/name/123` 等深链接点开直达（没登录先存着，登录后自动打开）；复制的 GitHub 链接可在快捷搜索或设置里点「打开剪贴板里的 GitHub 链接」打开（还没有系统分享扩展，设置里如实说明）。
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
- **Issues / PRs**: Issue and Pull Request lists (open/closed filters), details and comments; PRs can be merged and reviewed, review comments are shown as threads you can reply to, and check status (check runs + commit statuses) is summarized; issues/PRs can be locked/unlocked (pinning is website-only, explained honestly in the app).
- **Stars, notifications & explore**: star/unstar repositories; notification inbox (unread filter, mark read, mark all read); search any GitHub repository globally and open it, or create a new repository.
- **Branches & code search**: create/delete branches; in-repository code search across function names, strings and comments.
- **Releases**: release list, details and creation, with assets downloadable to a chosen folder (same download flow as Actions artifacts).
- **Branch compare, tags & caches**: pick base/head branches to see ahead/behind, unique commits and changed files (tap a file to view it on the head branch); list tags, create lightweight tags on a branch head, delete tags; list Actions caches (key, size, branch, last used, total size) and delete one, delete by key, or clear all.
- **Workflow management**: enable/disable workflows; view, create, edit and delete Actions variables; view, create, update and delete Secrets (values are sealed-box encrypted on-device with the repository public key before upload; plaintext never leaves the device).
- **Discussions & activity**: repository discussions with category filters, details, comments and replies, and creating discussions (with an honest notice when Discussions are not enabled); repository activity feed (pushes, PRs, issues, stars, forks, releases and more; GitHub only keeps the last 90 days).
- **Profile & Gists**: profile page (bio, last-year contribution graph with streak stats, repositories); Gist list, view, create, edit and delete.
- **Repository settings & insights**: repository settings, labels and milestones; repository insights (language breakdown, contributors, and more).
- **Repository administration**: invite/remove collaborators and manage pending invitations, view branch protection rules, list webhooks and send test pings, and browse deployments with their statuses (most of these need repository admin access, with an honest notice when you don't have it).
- **Editor extras**: multi-tab editing and recent files; symbol outline listing classes, structs, functions and other declarations — tap to jump to the line.
- **Settings**: editor font size (11–20 pt, slider + stepper + live preview), theme (System/Light/Dark) and language (System/中文/English), applied immediately and persisted.
- **Performance & offline**: paginated repository/Issue/PR/commit lists (commits auto-load at the bottom); in-memory + on-disk avatar image cache; offline cache for the repository list and files you've opened, with the cache time shown; read-only requests retry transient failures automatically, and rate limits show when they reset.
- **Quick search & deep links**: the magnifier on the repositories tab (or ⌘K) searches repositories, Issues/PRs and files from one field, shows recent repositories and search history when empty, and opens a pasted GitHub link or a typed owner/repo directly; `pocketcommit://repo/owner/name`, `pocketcommit://issue/owner/name/123` and friends open straight to the matching page (kept until sign-in if needed); copied GitHub links open via "Open GitHub link from clipboard" in quick search or Settings (there is no system share extension yet — Settings explains this honestly).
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
