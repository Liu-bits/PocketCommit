import SwiftUI
import UniformTypeIdentifiers
import SafariServices

struct RootView: View {
    @EnvironmentObject var auth: AuthService

    var body: some View {
        Group {
            if auth.isLoggedIn {
                TabView {
                    NavigationStack { RepoListView() }
                        .tabItem { Label("仓库", systemImage: "folder.fill") }
                    NavigationStack { NotificationsView() }
                        .tabItem { Label("通知", systemImage: "bell.fill") }
                    NavigationStack { GistsView() }
                        .tabItem { Label("Gist", systemImage: "doc.text.fill") }
                    NavigationStack { DownloadsView() }
                        .tabItem { Label("下载", systemImage: "arrow.down.circle.fill") }
                    NavigationStack { ProfileView() }
                        .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }
                    NavigationStack { SettingsView() }
                        .tabItem { Label("设置", systemImage: "gearshape.fill") }
                }
            } else {
                LoginView()
            }
        }
        .appBackground()
    }
}

struct LoginView: View {
    @EnvironmentObject var auth: AuthService
    @State private var copied = false
    @State private var showAuthPage = false

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 24) {
                Spacer()
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(Theme.green)
                    .padding(28)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32, style: .continuous))

                VStack(spacing: 8) {
                    Text("PocketCommit")
                        .font(.largeTitle.bold())
                        .foregroundStyle(Theme.textPrimary)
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
                            .font(.system(size: 32, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .tracking(4)
                        Button {
                            UIPasteboard.general.string = code
                            copied = true
                        } label: {
                            Label(copied ? "已复制" : "复制代码",
                                  systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.glass)
                        if auth.verificationURL != nil {
                            Button("打开 GitHub 官方授权页") { showAuthPage = true }
                                .font(.subheadline)
                        }
                        HStack(spacing: 8) {
                            ProgressView()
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
                            if auth.isLoggingIn { ProgressView().tint(.white) }
                            Image(systemName: "person.crop.circle.badge.checkmark")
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
                Spacer()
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
    @State private var showFolderPicker = false

    var body: some View {
        List {
            Section("账号") {
                if let user = auth.user {
                    HStack(spacing: 12) {
                        AsyncImage(url: user.avatarUrl) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Circle().fill(Theme.surfaceElevated)
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(Circle())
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
                Button(role: .destructive) {
                    auth.logout()
                } label: {
                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                }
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

            Section("关于") {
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
