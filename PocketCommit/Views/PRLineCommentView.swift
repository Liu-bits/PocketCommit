import SwiftUI

/// 在 PR diff 某一行新建行内评论的填写页。
/// 成功后回调 onCreated 并关闭；失败保留已写文字并在页内报错。
struct PRLineCommentComposer: View {
    let repo: Repository
    let number: Int
    let headSHA: String
    let path: String
    let line: PatchCommentLine
    var onCreated: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var bodyText = ""
    @State private var sending = false
    @State private var errorMessage: String?
    @State private var created = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(path)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(Theme.textPrimary)
                        if let target = line.commentTarget {
                            Text(String(format: NSLocalizedString(
                                target.side == "LEFT"
                                    ? "旧文件第 %lld 行" : "新文件第 %lld 行",
                                comment: ""), target.line))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.caption.monospaced())
                            .foregroundStyle(lineColor)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardStyle(cornerRadius: 14)
                    }
                    .padding(.vertical, 4)
                }
                Section("行内评论") {
                    TextField("写下对这一行的意见…", text: $bodyText,
                              axis: .vertical)
                        .lineLimit(3...8)
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(Theme.red)
                    }
                    if created {
                        Label("已发表，回到 PR 详情的行内评论区可以看到。",
                              systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.green)
                    }
                    Button {
                        Task { await send() }
                    } label: {
                        if sending {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在发表…")
                            }
                        } else {
                            Label("发表行内评论", systemImage: "text.bubble")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.green)
                    .disabled(sending || created || !canSubmit)
                    Text("评论会挂在当前 PR 最新提交的这一行上；之后代码再改，这条评论可能变成已过期。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .appBackground()
            .navigationTitle("在这一行评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(created ? "完成" : "取消") { dismiss() }
                        .disabled(sending)
                }
            }
            .interactiveDismissDisabled(sending)
        }
    }

    private var canSubmit: Bool {
        PRLineCommentLogic.canSubmit(path: path, headSHA: headSHA,
                                     line: line, body: bodyText)
    }

    private var lineColor: Color {
        switch line.kind {
        case .addition: return Theme.green
        case .deletion: return Theme.red
        default: return Theme.textSecondary
        }
    }

    private func send() async {
        guard let target = line.commentTarget, canSubmit, !sending else {
            return
        }
        sending = true
        defer { sending = false }
        do {
            _ = try await GitHubAPI.shared.createReviewComment(
                repo: repo, number: number, commitID: headSHA,
                path: path, line: target.line, side: target.side,
                body: bodyText.trimmingCharacters(
                    in: .whitespacesAndNewlines))
            created = true
            errorMessage = nil
            onCreated()
        } catch {
            if error.isCancellationError { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// sheet(item:) 用的选中行包装：文件路径 + patch 行。
struct PRLineCommentTarget: Identifiable {
    let path: String
    let line: PatchCommentLine
    var id: String { "\(path)#\(line.index)" }
}
