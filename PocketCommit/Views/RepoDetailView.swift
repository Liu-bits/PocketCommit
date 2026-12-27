import SwiftUI

struct RepoDetailView: View {
    let repo: Repository
    @EnvironmentObject var drafts: DraftStore
    @State private var branch: String
    @State private var branches: [Branch] = []
    @State private var tab = 0

    init(repo: Repository) {
        self.repo = repo
        _branch = State(initialValue: repo.defaultBranch)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("页签", selection: $tab) {
                Text("文件").tag(0)
                Text("提交").tag(1)
                Text("Issues").tag(2)
                Text("Actions").tag(3)
                Text("Release").tag(4)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            switch tab {
            case 0:
                FileBrowserView(repo: repo, branch: branch)
            case 1:
                CommitsView(repo: repo, branch: branch)
            case 2:
                IssuesView(repo: repo)
            case 3:
                ActionsView(repo: repo, branch: branch)
            default:
                ReleasesView(repo: repo)
            }
        }
        .appBackground()
        .navigationTitle(repo.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(branches) { b in
                        Button {
                            branch = b.name
                        } label: {
                            if b.name == branch {
                                Label(b.name, systemImage: "checkmark")
                            } else {
                                Text(b.name)
                            }
                        }
                    }
                } label: {
                    Label(branch, systemImage: "arrow.triangle.branch")
                        .font(.subheadline)
                }
            }
        }
        .task {
            branches = (try? await GitHubAPI.shared.branches(repo: repo)) ?? []
            if !branches.contains(where: { $0.name == branch }),
               let first = branches.first {
                branch = first.name
            }
        }
    }
}
