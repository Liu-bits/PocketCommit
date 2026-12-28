import SwiftUI

/// App 内使用帮助：分类列表 + 搜索 + 主题详情，全部离线可用。
struct HelpView: View {
    @State private var query = ""

    private var groups: [(HelpCategory, [HelpTopic])] {
        HelpSearch.grouped(HelpCatalog.topics, query: query) {
            NSLocalizedString($0, comment: "")
        }
    }

    var body: some View {
        Group {
            if groups.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: "没有找到相关帮助",
                    message: "换个关键词试试，比如「登录」「下载」「合并」。",
                    actionTitle: "清空搜索",
                    actionIcon: "xmark.circle") {
                        query = ""
                    }
            } else {
                List {
                    ForEach(groups, id: \.0) { category, topics in
                        Section {
                            ForEach(topics) { topic in
                                NavigationLink {
                                    HelpTopicView(topic: topic)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: topic.icon)
                                            .foregroundStyle(Theme.accent)
                                            .frame(width: 30, height: 30)
                                            .glassEffect(.regular, in: Circle())
                                            .decorativeAccessibility()
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(NSLocalizedString(topic.titleKey, comment: ""))
                                                .foregroundStyle(Theme.textPrimary)
                                            Text(NSLocalizedString(topic.summaryKey, comment: ""))
                                                .font(.caption)
                                                .foregroundStyle(Theme.textSecondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        } header: {
                            Label(NSLocalizedString(category.titleKey, comment: ""),
                                  systemImage: category.icon)
                        }
                    }

                    Section {
                    } footer: {
                        Text("帮助内容随 App 一起离线保存，不用联网也能看。功能细节以 App 内实际界面为准，权限不足或需要去 GitHub 网页的操作，界面里都会如实说明。")
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("使用帮助")
        .searchable(text: $query, prompt: "搜索帮助，比如：登录、下载、合并")
    }
}

struct HelpTopicView: View {
    let topic: HelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: topic.icon)
                        .font(.title2)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 56, height: 56)
                        .glassEffect(.regular, in: Circle())
                        .decorativeAccessibility()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(NSLocalizedString(topic.titleKey, comment: ""))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.textPrimary)
                            .headingAccessibility()
                        Text(NSLocalizedString(topic.summaryKey, comment: ""))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .cardStyle()

                Text(NSLocalizedString(topic.bodyKey, comment: ""))
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                    .lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .cardStyle()
                    .textSelection(.enabled)
            }
            .padding(16)
        }
        .appBackground()
        .navigationTitle(NSLocalizedString(topic.titleKey, comment: ""))
        .navigationBarTitleDisplayMode(.inline)
    }
}
