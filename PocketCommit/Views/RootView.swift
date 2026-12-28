import SwiftUI
import UIKit
import UniformTypeIdentifiers
import SafariServices

/// 新演示图深色主线配色：深底 #0A0A0F、主色 #0A84FF、卡片白 8% 玻璃。
/// 浅色模式保留白蓝等价色，不破坏设置里的主题跟随。
enum PocketPalette {
    static let blue = Color(red: 10 / 255, green: 132 / 255, blue: 1)
    static let deep = Color(red: 10 / 255, green: 10 / 255, blue: 15 / 255)
    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.72)
    }
    static func stroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06)
    }
}

/// 深色主线页面底：#0A0A0F 渐变 + 蓝紫柔光，玻璃卡浮在上面才有折射。
/// forceDark 用于登录/启动屏（演示图恒深色）；其余页面随主题切换。
struct PocketBackground: View {
    var forceDark = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = forceDark || colorScheme == .dark
        ZStack {
            LinearGradient(
                colors: dark
                    ? [PocketPalette.deep,
                       Color(red: 0.05, green: 0.07, blue: 0.16),
                       PocketPalette.deep]
                    : [Color(red: 0.96, green: 0.98, blue: 1.0),
                       Color(red: 0.90, green: 0.94, blue: 1.0),
                       Color(red: 0.95, green: 0.93, blue: 1.0)],
                startPoint: .top, endPoint: .bottom)
            if !reduceTransparency {
                Circle()
                    .fill(PocketPalette.blue.opacity(dark ? 0.26 : 0.14))
                    .frame(width: 360, height: 360)
                    .blur(radius: 100)
                    .offset(x: -150, y: -320)
                Circle()
                    .fill(Color.purple.opacity(dark ? 0.20 : 0.10))
                    .frame(width: 320, height: 320)
                    .blur(radius: 105)
                    .offset(x: 180, y: -160)
                Circle()
                    .fill(Color.cyan.opacity(dark ? 0.12 : 0.10))
                    .frame(width: 300, height: 300)
                    .blur(radius: 110)
                    .offset(x: -120, y: 360)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// 设置/草稿分组行左侧的彩色图标方块（演示图同款：渐变底 + 白图标）。
struct ColoredIconSquare: View {
    let icon: String
    let color: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.47, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [color, color.opacity(0.62)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .shadow(color: color.opacity(0.30), radius: 6, x: 0, y: 3)
            .decorativeAccessibility()
    }
}

/// 白 8% 玻璃卡：底色 + 高光描边 + 柔影，深浅色自动切换。
struct PocketGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background(PocketPalette.card(colorScheme), in: shape)
            .overlay { shape.strokeBorder(PocketPalette.stroke(colorScheme), lineWidth: 0.8) }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08),
                    radius: 14, x: 0, y: 7)
    }
}

extension View {
    func pocketGlassCard(cornerRadius: CGFloat = 18) -> some View {
        modifier(PocketGlassCardModifier(cornerRadius: cornerRadius))
    }
}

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
                .tint(PocketPalette.blue)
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
        .background(PocketBackground())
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
                    .pocketGlassCard(cornerRadius: 999)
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
            PocketBackground(forceDark: true)
            VStack(spacing: 18) {
                Image("LaunchLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 132, height: 132)
                    .scaleEffect(appeared || reduceMotion ? 1 : 0.92)
                    .opacity(appeared || reduceMotion ? 1 : 0.6)
                Text("PocketCommit")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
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
    @State private var showHelp = false

    var body: some View {
        ZStack {
            PocketBackground(forceDark: true)
            // 无障碍大字号下内容会超过一屏，改可滚动而不是截断/挤压
            ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 36)
                Image("LaunchLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: DynamicTypeScaling.scaled(
                               base: 118, for: dynamicTypeSize, maxValue: 150),
                           height: DynamicTypeScaling.scaled(
                               base: 118, for: dynamicTypeSize, maxValue: 150))
                    .padding(10)
                    .background(Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 32,
                                                     style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                    }
                    .shadow(color: PocketPalette.blue.opacity(0.45),
                            radius: 28, x: 0, y: 12)
                    .decorativeAccessibility()

                Text("PocketCommit")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.top, 26)
                    .headingAccessibility()
                Text("口袋里的 Git 提交")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.top, 8)
                Text("随时随地，管理你的代码仓库")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 5)

                featureCard
                    .padding(.top, 30)

                if let code = auth.userCode {
                    VStack(spacing: 12) {
                        Text("在 GitHub 官方页输入这个代码")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.65))
                        Text(code)
                            .font(.system(size: DynamicTypeScaling.scaled(
                                      base: 32, for: dynamicTypeSize, maxValue: 44),
                                      weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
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
                                .foregroundStyle(PocketPalette.blue)
                        }
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(.white)
                                .decorativeAccessibility()
                            Text("等待你在官方页确认授权…")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.60))
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 20,
                                                     style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                    }
                    .padding(.top, 18)
                } else {
                    Button {
                        Task { await auth.login() }
                    } label: {
                        HStack(spacing: 10) {
                            if auth.isLoggingIn {
                                ProgressView().tint(.black)
                                    .decorativeAccessibility()
                            }
                            Image(systemName: "person.crop.circle.fill")
                                .font(.title3)
                                .decorativeAccessibility()
                            Text("使用 GitHub 登录")
                                .font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.black.opacity(0.35))
                                .decorativeAccessibility()
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity)
                        .frame(height: 58)
                        .background(Color.white,
                                    in: RoundedRectangle(cornerRadius: 17,
                                                         style: .continuous))
                        .shadow(color: Color.white.opacity(0.22),
                                radius: 18, x: 0, y: 8)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 18)
                    .disabled(auth.isLoggingIn)
                    .opacity(auth.isLoggingIn ? 0.75 : 1)
                    .accessibilityHint("在 GitHub 官方页面完成授权，密码不会进入本应用")

                    Button {
                        showHelp = true
                    } label: {
                        Text("查看使用指南")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 17,
                                                             style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 17,
                                                 style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14),
                                                  lineWidth: 0.8)
                            }
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 12)
                }

                if let error = auth.loginError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.42))
                        .multilineTextAlignment(.center)
                        .padding(.top, 14)
                }

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .padding(.top, 2)
                        .decorativeAccessibility()
                    Text("密码只在 GitHub 官方页输入，App 看不到。授权范围：仓库读写 + Actions 触发，授权页可见。凭据只存这台 iPhone 的钥匙串。")
                        .multilineTextAlignment(.center)
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.50))
                .padding(.top, 20)
                .padding(.horizontal, 8)

                Spacer(minLength: 28)
                Text(verbatim: "PocketCommit 0.0.1 beta")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            }
        }
        .sheet(isPresented: $showAuthPage) {
            if let url = auth.verificationURL {
                SafariView(url: url).ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showHelp) {
            NavigationStack { HelpView() }
        }
        .onChange(of: auth.isLoggedIn) { _, loggedIn in
            if loggedIn { showAuthPage = false }
        }
        .onChange(of: auth.userCode) { _, _ in
            copied = false   // 新的一次性代码不能还显示「已复制」
        }
    }

    /// 演示图特性列表卡：三行图标 + 标题 + 说明，白 8% 玻璃底。
    private var featureCard: some View {
        VStack(spacing: 0) {
            featureRow(icon: "chevron.left.forwardslash.chevron.right",
                       color: PocketPalette.blue,
                       title: "轻量高效", subtitle: "原生 Swift 构建")
            featureDivider
            featureRow(icon: "lock.shield.fill",
                       color: Color(red: 0.38, green: 0.82, blue: 0.55),
                       title: "安全同步", subtitle: "凭据只存本机钥匙串")
            featureDivider
            featureRow(icon: "bolt.fill",
                       color: Color(red: 0.75, green: 0.35, blue: 0.95),
                       title: "随时提交", subtitle: "灵感不等待")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
        }
    }

    private var featureDivider: some View {
        Divider()
            .overlay(Color.white.opacity(0.08))
            .padding(.leading, 52)
    }

    private func featureRow(icon: String, color: Color,
                            title: LocalizedStringKey,
                            subtitle: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            ColoredIconSquare(icon: icon, color: color, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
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
    @Environment(\.colorScheme) private var colorScheme
    @State private var showFolderPicker = false
    @State private var confirmLogout = false
    @State private var clipboardTarget: DeepLinkTarget?
    @State private var clipboardMessage: String?
    @State private var copiedDeepLink = false

    var body: some View {
        List {
            Section("账号") {
                if let user = auth.user {
                    HStack(spacing: 14) {
                        CachedAsyncImage(url: user.avatarUrl) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Circle().fill(Theme.surfaceElevated)
                        }
                        .frame(width: 52, height: 52)
                        .clipShape(Circle())
                        .decorativeAccessibility()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name ?? user.login)
                                .font(.headline)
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
                    settingLabel("API 配额", icon: "gauge.with.dots.needle.33percent",
                                 color: PocketPalette.blue)
                }
                Button(role: .destructive) {
                    confirmLogout = true
                } label: {
                    settingLabel("退出登录", icon: "rectangle.portrait.and.arrow.right",
                                 color: Theme.red)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        settingLabel("主题", icon: "circle.lefthalf.filled",
                                     color: Color(red: 0.75, green: 0.35, blue: 0.95))
                        Spacer()
                        Text(settings.themeMode.label)
                            .foregroundStyle(Theme.textSecondary)
                    }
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
                    HStack {
                        settingLabel("语言", icon: "globe",
                                     color: Color(red: 0.20, green: 0.72, blue: 0.95))
                        Spacer()
                        Text(settings.languageMode.label)
                            .foregroundStyle(Theme.textSecondary)
                    }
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
                        settingLabel("编辑器字号", icon: "textformat.size",
                                     color: Color(red: 0.38, green: 0.82, blue: 0.55))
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
                    settingLabel("显示空白字符", icon: "space",
                                 color: Color(red: 0.55, green: 0.55, blue: 0.62))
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
                    settingLabel("保存路径", icon: "folder.fill",
                                 color: Color(red: 0.98, green: 0.62, blue: 0.16))
                    Spacer()
                    Text(downloads.destinationName ?? NSLocalizedString("App 文档目录", comment: ""))
                        .foregroundStyle(Theme.textSecondary)
                }
                Button {
                    showFolderPicker = true
                } label: {
                    settingLabel("选择保存文件夹（文件 App / iCloud Drive）",
                                 icon: "folder.badge.gearshape",
                                 color: PocketPalette.blue)
                }
            }

            Section {
                NavigationLink {
                    SettingsTransferView()
                } label: {
                    settingLabel("设置导出/导入",
                                 icon: "square.and.arrow.up.on.square",
                                 color: Color(red: 0.75, green: 0.35, blue: 0.95))
                }
                NavigationLink {
                    CacheCleanupView()
                } label: {
                    settingLabel("缓存清理", icon: "internaldrive.fill",
                                 color: Color(red: 0.55, green: 0.55, blue: 0.62))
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
                    settingLabel("打开剪贴板里的 GitHub 链接",
                                 icon: "doc.on.clipboard.fill",
                                 color: Color(red: 0.20, green: 0.72, blue: 0.95))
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
                    settingLabel(copiedDeepLink ? "已复制深链接示例"
                                     : "复制深链接示例",
                                 icon: copiedDeepLink ? "checkmark" : "link",
                                 color: Color(red: 0.38, green: 0.82, blue: 0.55))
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
                    settingLabel("使用帮助", icon: "questionmark.circle.fill",
                                 color: PocketPalette.blue)
                }
                HStack {
                    settingLabel("PocketCommit", icon: "info.circle.fill",
                                 color: Color(red: 0.55, green: 0.55, blue: 0.62))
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
        .listStyle(.insetGrouped)
        .listRowBackground(PocketPalette.card(colorScheme))
        .scrollContentBackground(.hidden)
        .background(PocketBackground())
        .tint(PocketPalette.blue)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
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

    /// 分组卡行：彩色图标方块 + 标题（演示图设置页同款）。
    private func settingLabel(_ title: LocalizedStringKey, icon: String,
                              color: Color) -> some View {
        HStack(spacing: 12) {
            ColoredIconSquare(icon: icon, color: color)
            Text(title)
                .foregroundStyle(Theme.textPrimary)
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
