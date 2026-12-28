import SwiftUI
import UIKit

/// README 徽章生成：勾选徽章、选样式与格式，
/// 复制 Markdown/HTML 粘进 README 顶部。
/// 预览图是 shields.io 实时生成的真图，加载不出就显示占位不假装。
struct RepoBadgesView: View {
    let repo: Repository
    let branch: String

    @State private var selected: Set<BadgeKind> = Set(
        BadgeKind.allCases.filter(\.defaultSelected))
    @State private var style: BadgeStyle = .flatSquare
    @State private var format: BadgeFormat = .markdown
    @State private var workflowFile = "build.yml"
    @State private var notice: String?
    @State private var copiedAll = false

    private var orderedSelected: [BadgeKind] {
        BadgeKind.allCases.filter { selected.contains($0) }
    }

    private var combined: String {
        BadgeLogic.combinedSnippet(
            kinds: orderedSelected, fullName: repo.fullName,
            branch: branch, workflowFile: workflowFile,
            style: style, format: format)
    }

    var body: some View {
        List {
            if repo.isPrivate {
                Section {
                    Label("这是私有仓库：shields.io 读不到私有仓库数据，徽章会显示错误。公开仓库才能正常显示。",
                          systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(Theme.orange)
                }
            }
            Section("样式与格式") {
                Picker("样式", selection: $style) {
                    ForEach(BadgeStyle.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                Picker("格式", selection: $format) {
                    ForEach(BadgeFormat.allCases) { f in
                        Text(f.title).tag(f)
                    }
                }
                if selected.contains(.workflow) {
                    TextField("工作流文件名，如 build.yml",
                              text: $workflowFile)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !BadgeLogic.isValidWorkflowFile(workflowFile) {
                        Text("文件名要以 .yml 或 .yaml 结尾、不含路径和空格，否则工作流徽章拼不出来。")
                            .font(.footnote)
                            .foregroundStyle(Theme.red)
                    }
                }
            }
            Section("选择徽章") {
                ForEach(BadgeKind.allCases) { kind in
                    badgeRow(kind)
                }
            }
            Section("粘贴到 README") {
                if combined.isEmpty {
                    Text("还没有勾选徽章，先在上面勾几个。")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Text(combined)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = combined
                        copiedAll = true
                        notice = NSLocalizedString(
                            "已复制全部徽章，粘到 README 顶部即可。",
                            comment: "")
                    } label: {
                        Label(copiedAll ? "已复制" : "复制全部徽章",
                              systemImage: copiedAll
                                ? "checkmark" : "doc.on.doc")
                    }
                    ShareLink(item: combined) {
                        Label("分享徽章代码", systemImage: "square.and.arrow.up")
                    }
                }
            }
            Section {
                Text("徽章图片由 shields.io（工作流状态由 GitHub）实时生成，数字随仓库变化自动更新；App 只拼地址。没有 Release/许可证的仓库对应徽章会显示无数据，先建好再贴。")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("README 徽章")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selected) { _, _ in copiedAll = false }
        .onChange(of: style) { _, _ in copiedAll = false }
        .onChange(of: format) { _, _ in copiedAll = false }
        .alert("提示", isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } })) {
            Button("好", role: .cancel) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
    }

    @ViewBuilder
    private func badgeRow(_ kind: BadgeKind) -> some View {
        let snippet = BadgeLogic.snippet(
            kind: kind, fullName: repo.fullName, branch: branch,
            workflowFile: workflowFile, style: style, format: format)
        HStack(spacing: 12) {
            Button {
                if selected.contains(kind) {
                    selected.remove(kind)
                } else {
                    selected.insert(kind)
                }
            } label: {
                Image(systemName: selected.contains(kind)
                      ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected.contains(kind)
                                     ? Theme.accent : Theme.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(LocalizedStringKey(kind.titleKey)))
            VStack(alignment: .leading, spacing: 4) {
                Text(LocalizedStringKey(kind.titleKey))
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                if let urlString = BadgeLogic.badgeURL(
                    kind: kind, fullName: repo.fullName, branch: branch,
                    workflowFile: workflowFile, style: style),
                   let url = URL(string: urlString) {
                    CachedAsyncImage(url: url) { image in
                        image.resizable().scaledToFit()
                            .frame(height: 20)
                    } placeholder: {
                        Text("预览加载中…")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Text("先填对工作流文件名才能预览。")
                        .font(.caption2)
                        .foregroundStyle(Theme.red)
                }
            }
            Spacer()
            Button {
                guard let snippet else { return }
                UIPasteboard.general.string = snippet
                notice = String(
                    format: NSLocalizedString("已复制「%@」徽章。",
                                              comment: ""),
                    NSLocalizedString(kind.titleKey, comment: ""))
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.plain)
            .disabled(snippet == nil)
            .accessibilityLabel(Text("复制单个徽章"))
        }
        .padding(.vertical, 2)
    }
}
