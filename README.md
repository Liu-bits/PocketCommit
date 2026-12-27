# PocketCommit

**在手机上编辑、提交、构建。** PocketCommit 是一个原生 iOS GitHub 客户端：登录自己的 GitHub 账号，打开任意仓库，在手机上浏览、编辑、提交代码，并用图形界面管理 GitHub Actions、下载构建产物。

**Edit, commit and ship from your phone.** PocketCommit is a native iOS GitHub client: sign in with your own GitHub account, open any repository, browse, edit and commit code from your phone, and manage GitHub Actions and artifact downloads with a graphical UI.

- 版本 / Version: **0.0.1 beta**
- 系统要求 / Requirements: **iOS 26+**（液态玻璃 Liquid Glass 界面）
- 协议 / License: **AGPL-3.0**（见 [LICENSE](LICENSE)）
- 语言 / Languages: 中文 / English（自动跟随系统语言 / follows system language）
- 主题 / Theme: 黑色 / 白色自动跟随系统深色/浅色模式（dark/light follows system）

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
- **编辑器**：原生编辑器，行号、查找替换、自动缩进、括号配对，不套网页。Swift、Kotlin、Java、C、C++、C#、Python、JavaScript、TypeScript、Go、Rust、PHP、Ruby、HTML、CSS、Vue、Dart、Shell、YAML、JSON、Markdown、SQL 等常见语言全语法高亮；小众语言退回纯文本，照样可编辑。
- **预览**：Markdown 渲染、HTML 网页预览、图片查看、JSON 树状折叠；代码在预览/代码/编辑之间切换。
- **Actions 全套**：工作流列表；手动触发并按 workflow 的 inputs 自动生成参数表单；运行进度与每步状态，失败标红；日志查看、搜索、一键复制错误段落；重新运行、只重跑失败、取消运行。
- **下载**：产物和 Release 文件都能选择保存路径（文件 App / iCloud Drive），带进度、暂停/继续和下载记录；Actions 产物 zip 自动解压、只保存 IPA，下载后可分享给 SideStore 装真机。
- **界面**：完全液态玻璃（Liquid Glass），对标 Apple 自家 App 体验；中英文双语跟随系统语言，黑白双主题跟随系统外观；默认空状态，不带假数据。

### English
- **Sign in**: tap "Sign in with GitHub", enter the one-time code on GitHub's official page and confirm (Device Flow). Your password is only entered on GitHub's page; credentials stay in the iPhone Keychain; sign out in Settings. Anyone can sign in with their own account.
- **Repositories**: list, search, sort by last update; branch picker, file tree, file search; any repository can be opened and edited.
- **Full editing**: create files/folders, delete, rename, copy; commit many files at once (Git Data API); per-file diff before committing; drafts stored locally for offline editing; conflict warning when the remote moved, never force-overwrites; deletions/renames confirmed separately before committing.
- **Editor**: native editor with line numbers, find & replace, auto-indent and bracket matching — no web wrapper. Syntax highlighting for Swift, Kotlin, Java, C, C++, C#, Python, JavaScript, TypeScript, Go, Rust, PHP, Ruby, HTML, CSS, Vue, Dart, Shell, YAML, JSON, Markdown, SQL and more; unknown languages fall back to editable plain text.
- **Previews**: rendered Markdown, HTML web preview, images, collapsible JSON tree; switch between Preview / Code / Edit.
- **Actions**: workflow list; manual dispatch with an auto-generated form from the workflow's inputs; run progress and per-step status with failures in red; log viewing, search and one-tap error-excerpt copy; re-run, re-run failed jobs, cancel.
- **Downloads**: artifacts and Release assets save to a folder you choose (Files / iCloud Drive), with progress, pause/resume and history; Actions artifact zips are auto-extracted keeping only the IPA, ready to share to SideStore.
- **UI**: full Liquid Glass, on par with Apple's own apps; Chinese/English following the system language; dark/light following the system appearance; empty states by default, no fake data.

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
