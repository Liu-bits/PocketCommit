import SwiftUI
import UIKit
import UniformTypeIdentifiers
import SafariServices

struct RootView: View {
    @EnvironmentObject var auth: AuthService
    @EnvironmentObject var drafts: DraftStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSplash = true
    /// 深链接（pocketcommit:// 或转发的 GitHub 链接）待打开的目标；
    /// 没登录时先存着，登录成功后自动打开，不丢链接。
    @State private var pendingDeepLink: DeepLinkTarget?
    @State private var deepLinkNotice: String?

    var body: some View {
        Group {
            if auth.isLoggedIn {
                // 演示图底部玻璃 Tab（iOS 26 系统液态玻璃悬浮栏）：
                // 只留仓库/草稿/下载/设置四项。通知/Gist 收进仓库页
                // 筛选菜单、个人主页走仓库页右上头像，功能不删。
                TabView {
                    Tab("仓库", systemImage: "folder.fill") {
                        NavigationStack { RepoListView() }
                    }
                    Tab("草稿", systemImage: "tray.full.fill") {
                        NavigationStack { DraftsInboxView() }
                    }
                    .badge(drafts.changes.count)
                    Tab("下载", systemImage: "arrow.down.circle.fill") {
                        NavigationStack { DownloadsView() }
                    }
                    Tab("设置", systemImage: "gearshape.fill") {
                        NavigationStack { SettingsView() }
                    }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
            } else {
                LoginView()
            }
        }
        .overlay {
            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .task {
            // 启动屏与系统 UILaunchScreen 同底同图，短暂停留后淡出；
            // 减弱动态效果时不淡入淡出、直接消失。
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 250 : 650))
            withAnimation(ThemeMotion.fade(reduceMotion: reduceMotion)) {
                showSplash = false
            }
        }
        .appBackground()
        .onOpenURL { url in
            if let target = DeepLinkParser.parse(url) {
                pendingDeepLink = target
                deepLinkNotice = auth.isLoggedIn ? nil : NSLocalizedString(
                    "登录后会自动打开这个链接", comment: "")
            } else {
                deepLinkNotice = NSLocalizedString(
                    "这个链接 PocketCommit 打不开", comment: "")
            }
        }
        .onChange(of: auth.user?.login) { _, _ in
            // 登录刚完成：之前存的深链接由下面的 sheet 条件自动弹出
            if auth.isLoggedIn { deepLinkNotice = nil }
        }
        .sheet(item: Binding<DeepLinkTarget?>(
            get: { auth.isLoggedIn ? pendingDeepLink : nil },
            set: { pendingDeepLink = $0 })) { target in
            DeepLinkDestinationView(target: target)
        }
        .overlay(alignment: .top) {
            if let deepLinkNotice {
                Text(deepLinkNotice)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.surfaceElevated)
                    .clipShape(Capsule())
                    .padding(.top, 12)
                    .task(id: deepLinkNotice) {
                        try? await Task.sleep(for: .seconds(3))
                        if !Task.isCancelled { self.deepLinkNotice = nil }
                    }
            }
        }
        // 设置真生效：主题（nil = 跟随系统）与语言 locale 立即应用到整棵视图树；
        // 语言字符串本身由 AppSettings 的 Bundle 覆盖按所选 .lproj 取
        .preferredColorScheme(settings.themeMode.colorScheme)
        .environment(\.locale, settings.locale)
    }
}

/// 启动画面：与 UILaunchScreen 同一底色与 Logo 图，衔接无跳变。
/// 纯装饰，对 VoiceOver 隐藏，不挡任何操作（650ms 后自动消失）。
struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 18) {
                Image("LaunchLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 132, height: 132)
                    .scaleEffect(appeared || reduceMotion ? 1 : 0.92)
                    .opacity(appeared || reduceMotion ? 1 : 0.6)
                Text("PocketCommit")
                    .font(.title2.bold())
                    .foregroundStyle(Theme.textPrimary)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(ThemeMotion.animation(reduceMotion: reduceMotion)) {
                appeared = true
            }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var auth: AuthService
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var copied = false
    @State private var showAuthPage = false

    var body: some View {
        ZStack {
            AppBackground()
            // 无障碍大字号下内容会超过一屏，改可滚动而不是截断/挤压
            ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 24)
                Image("LaunchLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: DynamicTypeScaling.scaled(
                               base: 112, for: dynamicTypeSize, maxValue: 150),
                           height: DynamicTypeScaling.scaled(
                               base: 112, for: dynamicTypeSize, maxValue: 150))
                    .decorativeAccessibility()

                VStack(spacing: 8) {
                    Text("PocketCommit")
                        .font(.largeTitle.bold())
                        .foregroundStyle(Theme.textPrimary)
                        .headingAccessibility()
                    Text("在手机上浏览、编辑、提交代码\nActions 构建与下载，一站搞定")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }

                if let code = auth.userCode {
                    VStack(spacing: 12) {
                        Text("在 GitHub 官方页输入这个代码")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                        Text(code)
                            .font(.system(size: DynamicTypeScaling.scaled(
                                      base: 32, for: dynamicTypeSize, maxValue: 44),
                                      weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .tracking(4)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            // 逐字念代码，避免 VoiceOver 把代码读成一个词
                            .accessibilityLabel(Text(verbatim: code
                                .map(String.init).joined(separator: " ")))
                        Button {
                            UIPasteboard.general.string = code
                            copied = true
                        } label: {
                            Label(copied ? "已复制" : "复制代码",
                                  systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.glass)
                        .frame(minHeight: 44)
                        if auth.verificationURL != nil {
                            Button("打开 GitHub 官方授权页") { showAuthPage = true }
                                .font(.subheadline)
                        }
                        HStack(spacing: 8) {
                            ProgressView()
                                .decorativeAccessibility()
                            Text("等待你在官方页确认授权…")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .padding(20)
                    .cardStyle()
                    .padding(.horizontal, 24)
                } else {
                    Button {
                        Task { await auth.login() }
                    } label: {
                        HStack(spacing: 10) {
                            if auth.isLoggingIn {
                                ProgressView().tint(.white).decorativeAccessibility()
                            }
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .decorativeAccessibility()
                            Text("用 GitHub 登录").fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.green)
                    .controlSize(.large)
                    .padding(.horizontal, 24)
                    .disabled(auth.isLoggingIn)
                    .accessibilityHint("在 GitHub 官方页面完成授权，密码不会进入本应用")
                }

                if let error = auth.loginError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Theme.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Text("密码只在 GitHub 官方页输入，App 看不到。\n授权范围：仓库读写 + Actions 触发，授权页可见。\n凭据只存这台 iPhone 的钥匙串。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            }
        }
        .sheet(isPresented: $showAuthPage) {
            if let url = auth.verificationURL {
                SafariView(url: url).ignoresSafeArea()
            }
        }
        .onChange(of: auth.isLoggedIn) { _, loggedIn in
            if loggedIn { showAuthPage = false }
        }
        .onChange(of: auth.userCode) { _, _ in
            copied = false   // 新的一次性代码不能还显示「已复制」
        }
    }
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

struct SettingsView: View {
    @EnvironmentObject var auth: AuthService
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var settings: AppSettings
    @State private var showFolderPicker = false
    @State private var confirmLogout = false
    @State private var clipboardTarget: DeepLinkTarget?
    @State private var clipboardMessage: String?
    @State private var copiedDeepLink = false

    var body: some View {
        List {
            Section("账号") {
                if let user = auth.user {
                    HStack(spacing: 12) {
                        CachedAsyncImage(url: user.avatarUrl) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Circle().fill(Theme.surfaceElevated)
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(Circle())
                        .decorativeAccessibility()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name ?? user.login)
                                .foregroundStyle(Theme.textPrimary)
                            Text("@\(user.login)")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                } else {
                    Text("已登录").foregroundStyle(Theme.textPrimary)
                }
                NavigationLink {
                    RateLimitView()
                } label: {
                    Label("API 配额", systemImage: "gauge.with.dots.needle.33percent")
                }
                Button(role: .destructive) {
                    confirmLogout = true
                } label: {
                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("主题", systemImage: "circle.lefthalf.filled")
                    Picker("主题", selection: Binding<ThemeMode>(
                        get: { settings.themeMode },
                        set: { settings.themeMode = $0 })) {
                        ForEach(ThemeMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("主题")
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label("语言", systemImage: "globe")
                    Picker("语言", selection: Binding<LanguageMode>(
                        get: { settings.languageMode },
                        set: { settings.languageMode = $0 })) {
                        ForEach(LanguageMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("语言")
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("编辑器字号", systemImage: "textformat.size")
                        Spacer()
                        Text(verbatim: "\(Int(settings.editorFontSize)) pt")
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                    }
                    HStack(spacing: 12) {
                        Slider(value: Binding<Double>(
                            get: { settings.editorFontSize },
                            set: { settings.editorFontSize = $0 }),
                               in: AppSettings.editorFontSizeRange, step: 1)
                            .accessibilityLabel("编辑器字号")
                            .accessibilityValue(Text(verbatim:
                                "\(Int(settings.editorFontSize)) pt"))
                        Stepper("", value: Binding<Double>(
                            get: { settings.editorFontSize },
                            set: { settings.editorFontSize = $0 }),
                                in: AppSettings.editorFontSizeRange, step: 1)
                            .labelsHidden()
                            .accessibilityLabel("编辑器字号")
                            .accessibilityValue(Text(verbatim:
                                "\(Int(settings.editorFontSize)) pt"))
                    }
                    // 实时预览一行代码，拖动滑杆立刻变
                    Text(verbatim: "func hello() { print(\"PocketCommit\") }")
                        .font(.system(size: CGFloat(settings.editorFontSize),
                                      design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Theme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                Toggle(isOn: Binding(
                    get: { settings.showsWhitespace },
                    set: { settings.showsWhitespace = $0 })) {
                    Label("显示空白字符", systemImage: "space")
                }
                Text("编辑器里空格显示为圆点、Tab 显示为箭头、行尾空白标橙色，只显示不改文件内容。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } header: {
                Text("外观")
            } footer: {
                Text("切换立即生效，不用重启 App。主题和语言默认跟随系统，也可以手动固定。")
            }

            Section("下载") {
                HStack {
                    Label("保存路径", systemImage: "folder")
                    Spacer()
                    Text(downloads.destinationName ?? NSLocalizedString("App 文档目录", comment: ""))
                        .foregroundStyle(Theme.textSecondary)
                }
                Button {
                    showFolderPicker = true
                } label: {
                    Label("选择保存文件夹（文件 App / iCloud Drive）",
                          systemImage: "folder.badge.gearshape")
                }
            }

            Section {
                NavigationLink {
                    SettingsTransferView()
                } label: {
                    Label("设置导出/导入",
                          systemImage: "square.and.arrow.up.on.square")
                }
                NavigationLink {
                    CacheCleanupView()
                } label: {
                    Label("缓存清理", systemImage: "internaldrive")
                }
            } header: {
                Text("数据与存储")
            } footer: {
                Text("设置文件只含主题/语言/字号等偏好，不含账号与令牌；缓存清理只删缓存和历史记录，不动草稿与下载文件。")
            }

            Section {
                Button {
                    openClipboard()
                } label: {
                    Label("打开剪贴板里的 GitHub 链接",
                          systemImage: "doc.on.clipboard")
                }
                if let clipboardMessage {
                    Text(clipboardMessage)
                        .font(.subheadline)
                        .foregroundStyle(Theme.red)
                }
                Button {
                    UIPasteboard.general.string =
                        "pocketcommit://repo/Liu-bits/PocketCommit"
                    copiedDeepLink = true
                } label: {
                    Label(copiedDeepLink ? "已复制深链接示例"
                              : "复制深链接示例",
                          systemImage: copiedDeepLink
                              ? "checkmark" : "link")
                }
            } header: {
                Text("链接与分享")
            } footer: {
                Text("PocketCommit 还没有系统分享扩展（侧载的免费账号签名下扩展容易装不上），所以从别的 App 分享 GitHub 链接过来请走这两条路：一是复制链接后回来点「打开剪贴板里的 GitHub 链接」（仓库、文件、Issue、PR、个人主页都认，剪贴板只在你点按钮时读取）；二是 pocketcommit:// 深链接，如 pocketcommit://repo/owner/name、pocketcommit://issue/owner/name/123，点开直达对应页面，没登录会先存着、登录后自动打开。")
            }

            Section("关于") {
                NavigationLink {
                    HelpView()
                } label: {
                    Label("使用帮助", systemImage: "questionmark.circle")
                }
                HStack {
                    Text("PocketCommit")
                    Spacer()
                    Text("0.0.1 beta").foregroundStyle(Theme.textSecondary)
                }
                Text("开源协议：AGPL-3.0。修改后分发或通过网络提供服务，必须公开源码。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text("非 GitHub 官方应用，与 GitHub, Inc. 无隶属关系。")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("设置")
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker { url in
                downloads.setDestination(url)
            }
        }
        .sheet(item: $clipboardTarget) { target in
            DeepLinkDestinationView(target: target)
        }
        .confirmationDialog("退出登录？", isPresented: $confirmLogout,
                            titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { auth.logout() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后需要重新用 GitHub 授权登录，本地草稿和下载记录还在。")
        }
    }

    /// 只在用户点了按钮时读剪贴板（系统会弹粘贴提示，这是 iOS 的规矩）。
    private func openClipboard() {
        clipboardMessage = nil
        guard let text = UIPasteboard.general.string,
              let target = DeepLinkParser.extract(fromText: text) else {
            clipboardMessage = NSLocalizedString(
                "剪贴板里没有能打开的 GitHub 链接。先去复制一个仓库、文件、Issue 或 PR 链接再回来。", comment: "")
            return
        }
        clipboardTarget = target
    }
}

/// 选择保存文件夹（UIDocumentPicker，含 iCloud Drive）
struct FolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    @Environment(\.dismiss) var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: FolderPicker
        init(_ parent: FolderPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { parent.onPick(url) }
            parent.dismiss()
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}
