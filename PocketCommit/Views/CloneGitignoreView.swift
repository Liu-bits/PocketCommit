import SwiftUI
import UIKit

/// 克隆命令生成 + .gitignore 生成器。
/// 克隆命令在电脑终端里粘贴执行；.gitignore 可复制，
/// 也可合并/覆盖存成本地草稿，走正常提交流程。
struct CloneGitignoreView: View {
    let repo: Repository
    let branch: String

    @EnvironmentObject var drafts: DraftStore

    // 克隆选项
    @State private var method: CloneMethod = .https
    @State private var cloneBranch: String
    @State private var shallow = false
    @State private var depth = 1
    @State private var recurseSubmodules = false
    @State private var directory: String
    @State private var copiedCommand = false

    // .gitignore 选项
    @State private var selectedTemplates: Set<String> = []
    @State private var customText = ""
    @State private var mergeIntoExisting = true
    @State private var savingDraft = false
    @State private var notice: String?
    @State private var errorMessage: String?

    init(repo: Repository, branch: String) {
        self.repo = repo
        self.branch = branch
        _cloneBranch = State(initialValue: branch)
        _directory = State(initialValue:
            CloneCommandLogic.repoName(fullName: repo.fullName) ?? repo.name)
    }

    private var command: String? {
        CloneCommandLogic.command(
            fullName: repo.fullName, method: method,
            branch: cloneBranch, defaultBranch: repo.defaultBranch,
            depth: shallow ? depth : nil, directory: directory,
            recurseSubmodules: recurseSubmodules)
    }

    private var generatedGitignore: String {
        GitignoreLogic.generate(selectedIDs: selectedTemplates,
                                customText: customText)
    }

    var body: some View {
        List {
            cloneSection
            gitignoreSection
            Section {
                Text("克隆命令复制到电脑终端里执行。HTTPS 私有仓库需要登录凭据，SSH 需要先把公钥加到 GitHub，GitHub CLI 需要先 gh auth login。")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                Text(".gitignore 模板是人工整理的常用规则，不是 GitHub 官方模板全文；存为草稿后在提交页确认再提交，不会直接改远程仓库。")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("克隆与 .gitignore")
        .alert("提示", isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
        .alert("出错了", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - 克隆命令

    private var cloneSection: some View {
        Section("克隆命令") {
            Picker("方式", selection: $method) {
                ForEach(CloneMethod.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)
            HStack {
                Text("分支")
                Spacer()
                TextField(repo.defaultBranch, text: $cloneBranch)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if !cloneBranch.trimmingCharacters(in: .whitespaces).isEmpty,
               !InputValidation.isValidBranchName(
                cloneBranch.trimmingCharacters(in: .whitespaces)) {
                Text("分支名不合法，命令拼不出来。")
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
            }
            Toggle("浅克隆（只拉最近提交）", isOn: $shallow)
            if shallow {
                Stepper("深度：\(depth) 层提交", value: $depth, in: 1...100)
            }
            Toggle("连同子模块一起克隆", isOn: $recurseSubmodules)
            HStack {
                Text("目录名")
                Spacer()
                TextField(CloneCommandLogic.repoName(fullName: repo.fullName)
                            ?? repo.name, text: $directory)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if !directory.trimmingCharacters(in: .whitespaces).isEmpty,
               !CloneCommandLogic.isValidDirectory(
                directory.trimmingCharacters(in: .whitespaces)) {
                Text("目录名只能是单段名字、不含斜杠、不以 - 开头。")
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
            }
            if let command {
                Text(command)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = command
                        copiedCommand = true
                    } label: {
                        Label(copiedCommand ? "已复制" : "复制命令",
                              systemImage: copiedCommand
                                ? "checkmark" : "doc.on.doc")
                    }
                    ShareLink(item: command) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
                .onChange(of: command) { _, _ in copiedCommand = false }
            } else {
                Text("参数不合法，先改上面标红的地方。")
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
            }
        }
    }

    // MARK: - .gitignore 生成器

    private var gitignoreSection: some View {
        Section(".gitignore 生成器") {
            ForEach(GitignoreLogic.catalog) { template in
                Button {
                    if selectedTemplates.contains(template.id) {
                        selectedTemplates.remove(template.id)
                    } else {
                        selectedTemplates.insert(template.id)
                    }
                } label: {
                    HStack {
                        Image(systemName: selectedTemplates.contains(template.id)
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(
                                selectedTemplates.contains(template.id)
                                    ? Theme.accent : Theme.textSecondary)
                        Text(template.title)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text("\(template.patterns.count) 条")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .accessibilityLabel(template.title)
                .accessibilityValue(selectedTemplates.contains(template.id)
                    ? NSLocalizedString("已选", comment: "")
                    : NSLocalizedString("未选", comment: ""))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("自定义规则（每行一条）")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                TextEditor(text: $customText)
                    .font(.caption.monospaced())
                    .frame(minHeight: 64)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if generatedGitignore.isEmpty {
                Text("还没有勾选模板，也没有自定义规则。")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text(String(format: NSLocalizedString(
                    "预览（共 %lld 条规则）", comment: ""),
                    GitignoreLogic.patternCount(in: generatedGitignore)))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                Text(generatedGitignore)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Picker("存草稿方式", selection: $mergeIntoExisting) {
                    Text("合并到现有 .gitignore").tag(true)
                    Text("覆盖现有 .gitignore").tag(false)
                }
                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = generatedGitignore
                        notice = NSLocalizedString("已复制 .gitignore 内容",
                                                   comment: "")
                    } label: {
                        Label("复制内容", systemImage: "doc.on.doc")
                    }
                    Button {
                        Task { await saveAsDraft() }
                    } label: {
                        if savingDraft {
                            ProgressView()
                        } else {
                            Label("存为草稿", systemImage: "tray.and.arrow.down")
                        }
                    }
                    .disabled(savingDraft)
                }
            }
        }
    }

    /// 拉现有 .gitignore（没有就是新建）+ 分支头，合并或覆盖后存草稿。
    private func saveAsDraft() async {
        guard !savingDraft, !generatedGitignore.isEmpty else { return }
        savingDraft = true
        defer { savingDraft = false }
        do {
            let headSHA = try await GitHubAPI.shared.branchHeadSHA(
                repo: repo, branch: branch)
            var existing: String?
            do {
                let file = try await GitHubAPI.shared.fileContent(
                    repo: repo, path: ".gitignore", branch: branch)
                existing = file.decodedText
                if existing == nil {
                    errorMessage = NSLocalizedString(
                        "现有 .gitignore 不是文本或太大了，读不出来，没敢动它。",
                        comment: "")
                    return
                }
            } catch let error as GitHubError where error.isNotFound {
                existing = nil
            }
            let finalContent: String
            let kind: DraftChange.Kind
            if let existing {
                finalContent = mergeIntoExisting
                    ? GitignoreLogic.merged(existing: existing,
                                            generated: generatedGitignore)
                    : generatedGitignore
                kind = .modify
                if finalContent == existing {
                    notice = NSLocalizedString(
                        "现有 .gitignore 已经包含这些规则了，不用改。",
                        comment: "")
                    return
                }
            } else {
                finalContent = generatedGitignore
                kind = .create
            }
            drafts.upsert(DraftChange(
                repoFullName: repo.fullName, branch: branch,
                baseHeadSHA: headSHA, kind: kind, path: ".gitignore",
                content: finalContent, originalContent: existing))
            notice = String(format: NSLocalizedString(
                "已存为草稿（%@ 分支的 .gitignore），去文件页提交。",
                comment: ""), branch)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
