# Changelog

## 0.0.1 beta

首个公开测试版 / First public beta.

### 中文
- GitHub 官方授权登录（Device Flow）：点「用 GitHub 登录」，在 GitHub 官方页输入一次性代码确认，密码只在官方页输入，凭据存 iPhone 钥匙串，可退出登录。
- 仓库列表、搜索、排序，星标/取消星标与星标筛选；选分支、新建/删除分支、文件树、搜索文件；仓库内代码搜索（只搜默认分支）、文件历史与 Blame。
- 本地编辑全套：新建文件/文件夹、删除、改名、复制、多文件一起提交、提交前逐文件 diff、草稿本地保存离线可改、远程冲突提醒、删除/改名提交前单独确认；草稿箱集中查看所有仓库/分支的未提交草稿，可直达编辑或丢弃。
- 原生代码编辑器：行号、查找替换、自动缩进、括号配对，常见语言全语法高亮，未知语言退回纯文本可编辑；多标签页同时打开多个文件、最近文件快速重开、符号大纲点选跳行。
- 预览：Markdown 渲染、HTML 网页预览、图片、JSON 树状折叠。
- 仓库概览：描述、星标/Fork 数、语言占比条、README 渲染；Watch/忽略/取消 Watch；Fork 仓库、用模板新建仓库；分享仓库链接、复制 HTTPS/SSH 克隆地址、分享代码片段（选行号范围生成永久链接与分享卡）、下载/分享单个文件。
- 提交历史与单次提交详情（改动文件、增删行数、diff），提交签名验证徽章（已验证/未签名/签名无效等）。
- Issues / Pull Requests：开/关/全部筛选、详情、评论（发表、编辑、删除自己的评论）、关闭/重开 Issue；新建 Issue（标签/指派人多选）与新建 PR（选 head/base 分支、可建草稿 PR）；编辑 Issue/PR 的标签、指派人、里程碑；PR 文件改动、合并（Merge/Squash/Rebase）、提交审查（批准/请求修改/仅评论）与审查列表。
- Actions 图形界面：工作流列表、常用工作流收藏置顶、启用/禁用工作流、手动触发填参数（按 workflow 的 inputs 生成表单，含 choice/boolean/number）、运行进度与每步状态、失败标红、运行中自动刷新；日志查看/搜索高亮/只看命中行/复制错误段落/保存或分享日志文件；重跑、只重跑失败、取消运行。
- Actions 变量与环境：仓库变量查看/新建/编辑/删除；环境列表/新建/删除与环境变量管理（保护规则只展示，设置请去 GitHub 网页）；Actions 密钥可看名单与删除，**新建或更新密钥需要去 GitHub 网页完成**（需要 sealed box 加密，App 内如实提示并给直达链接，不假装能新建），密钥值永不回读。
- 下载选保存路径（文件 App / iCloud Drive），进度、暂停/继续、下载记录（可单条删除或清空）；Actions 产物 IPA 自动解压只留 IPA，可分享给 SideStore；Release 文件同流程；仓库源码 ZIP 下载，下载的 ZIP 可在 App 内解压浏览、预览文本文件并分享单个文件。
- Release 管理：列表、详情、新建、编辑、删除（只删 Release 不删 tag），附件选路径下载。
- 发现与全局搜索：跨仓库搜索仓库/用户/Issue·PR/代码，点开直达详情或文件；新建仓库；个人主页（资料、关注者/正在关注、关注/取消关注、仓库列表）；我的组织与组织详情、组织仓库。
- 通知收件箱：未读/全部筛选、标为已读、全部已读，点开进对应仓库。
- Gist：列表、查看、新建、编辑（多文件、改名、移除文件）、删除，公开/私密标记。
- 仓库设置：基本信息（描述、主页、主题标签）、可见性切换、归档/取消归档；标签管理（新建/编辑/删除、颜色预设）；里程碑（新建、关闭/重开、进度与截止日期）；危险区转让仓库与删除仓库（手输全名加二次确认；删仓需要 delete_repo 权限，当前登录权限没有时 GitHub 会拒绝，App 会如实显示原因，请到网页删除）。
- 仓库洞察：近 14 天流量（浏览/克隆迷你柱状图，需要 push 权限，没权限如实提示）、协作者与权限档位、贡献者排行。
- 设置：编辑器字号（滑杆+步进+实时预览）、主题（跟随系统/浅色/深色）、语言（跟随系统/中文/English），切换立即生效并持久保存；下载保存路径与退出登录也在设置里。
- 中英文双语自动跟随系统语言；黑白双主题自动跟随系统；完全液态玻璃（Liquid Glass）界面，列表骨架屏加载、失败可重试、默认空状态不带假数据，最低 iOS 26。
- 协议 AGPL-3.0。非 GitHub 官方应用。

### English
- Sign in with GitHub via the official Device Flow: tap "Sign in with GitHub", enter the one-time code on GitHub's official page and confirm. Your password is only entered on GitHub's page; credentials stay in the iPhone Keychain. Sign out anytime.
- Repository list with search, sorting, star/unstar and a starred filter; branch picker with create/delete branch, file tree and file search; in-repository code search (default branch only), file history and Blame.
- Full local editing: create files/folders, delete, rename, copy, commit many files at once, per-file diff before committing, offline drafts, remote-conflict warnings, and separate confirmation for deletions/renames; a drafts inbox collects uncommitted changes across repositories and branches, with jump-to-edit and discard.
- Native code editor: line numbers, find & replace, auto-indent, bracket matching, syntax highlighting for common languages, plain-text fallback for the rest; multi-tab editing, recent files, and a symbol outline you can tap to jump to a line.
- Previews: rendered Markdown, HTML web preview, images, collapsible JSON tree.
- Repository overview: description, star/fork counts, language breakdown bar and rendered README; Watch / ignore / unwatch; fork a repository or generate one from a template; share the repository link, copy HTTPS/SSH clone URLs, share code snippets (pick a line range for a permalink and share card), and download or share individual files.
- Commit history and per-commit details (changed files, additions/deletions, diffs), with commit signature verification badges (verified / unsigned / invalid, and more).
- Issues / Pull Requests: open/closed/all filters, details, comments (post, edit and delete your own), close/reopen issues; create issues (multi-select labels and assignees) and pull requests (pick head/base branches, optional draft); edit labels, assignees and milestone on issues and PRs; PR changed files, merging (Merge/Squash/Rebase), submitting reviews (approve / request changes / comment) and the review list.
- Graphical Actions: workflow list with favorite workflows pinned on top, enable/disable workflows, manual dispatch with a form generated from the workflow's inputs (choice/boolean/number included), run progress and per-step status with failures in red, and auto-refresh while a run is in progress; log viewing with search highlighting, matches-only filter, error-excerpt copy, and saving or sharing the log file; re-run, re-run failed jobs, and cancel.
- Actions variables and environments: view, create, edit and delete repository variables; list, create and delete environments and manage environment variables (protection rules are shown read-only; configure them on the GitHub website); view and delete Actions secrets — **creating or updating a secret must be done on the GitHub website** (it requires sealed-box encryption; the app says so and links straight there instead of pretending), and secret values are never read back.
- Downloads to a folder you choose (Files / iCloud Drive) with progress, pause/resume and history (delete single records or clear all); Actions IPA artifacts are auto-extracted and can be shared to SideStore; Release assets use the same flow; download the repository source ZIP, and browse downloaded ZIPs in the app with text preview and per-file sharing.
- Release management: list, details, create, edit and delete (deleting a Release does not delete its tag), with assets downloadable to a chosen folder.
- Explore and global search: search repositories, users, issues/PRs and code across GitHub and jump straight to the detail or file; create a new repository; profile pages (bio, followers/following, follow/unfollow, repositories); your organizations, organization details and organization repositories.
- Notification inbox: unread/all filter, mark as read, mark all as read, and tap through to the repository.
- Gists: list, view, create, edit (multiple files, rename, remove files) and delete, with public/secret badges.
- Repository settings: basic info (description, homepage, topics), visibility switching, archive/unarchive; label management (create/edit/delete with color presets); milestones (create, close/reopen, progress and due dates); danger-zone repository transfer and deletion (type the full name plus a second confirmation; deletion needs the delete_repo permission, which the current sign-in does not include, so GitHub may refuse — the app shows the reason and you can delete on the website).
- Repository insights: last-14-days traffic (views/clones mini bar charts; requires push access, with an honest notice when you don't have it), collaborators with permission levels, and contributor rankings.
- Settings: editor font size (slider, stepper and live preview), theme (System/Light/Dark) and language (System/中文/English), applied immediately and persisted; download folder and sign-out live in Settings too.
- Bilingual Chinese/English following the system language; dark/light themes following the system; full Liquid Glass UI with skeleton loading, retry on failure and empty states by default (no fake data); requires iOS 26+.
- Licensed under AGPL-3.0. Not an official GitHub app.
