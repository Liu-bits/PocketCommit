import SwiftUI

/// 收藏的全局搜索：点一条回到发现页按原范围+关键词重搜；
/// 左滑删除，可全部清空。只存本机，不同步 GitHub。
struct SavedSearchesView: View {
    let onPick: (SavedSearch) -> Void

    @ObservedObject private var store = SavedSearchStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    var body: some View {
        Group {
            if store.items.isEmpty {
                EmptyStateView(
                    icon: "bookmark",
                    title: "还没有收藏的搜索",
                    message: "在发现页搜完后点书签按钮收藏，下次一键重搜。")
            } else {
                List {
                    Section {
                        ForEach(store.items) { item in
                            Button {
                                onPick(item)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "bookmark.fill")
                                        .foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.query)
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(2)
                                        Text(LocalizedStringKey(item.scopeTitleKey))
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                    Text(item.createdAt, style: .date)
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                .padding(.vertical, 2)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    store.remove(item)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    } footer: {
                        Text("收藏只存在这台手机上，最多 50 条；点一条会按原范围和关键词重新搜索，结果以 GitHub 当前数据为准。")
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .appBackground()
        .navigationTitle("收藏的搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("全部清空", role: .destructive) {
                        confirmClear = true
                    }
                }
            }
        }
        .confirmationDialog("清空全部收藏的搜索？",
                            isPresented: $confirmClear,
                            titleVisibility: .visible) {
            Button("全部清空", role: .destructive) { store.clear() }
            Button("取消", role: .cancel) {}
        }
    }
}
