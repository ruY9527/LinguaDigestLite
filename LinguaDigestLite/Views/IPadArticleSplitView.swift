//
//  IPadArticleSplitView.swift
//  LinguaDigestLite
//
//  P2-03: iPad / 大屏横屏双栏布局（左侧文章列表，右侧直接渲染阅读器）。
//  仅在 horizontalSizeClass == .regular 时由 MainTabView 使用；
//  iPhone 仍走原 ArticleListView 的 sheet 全屏阅读器，行为不变。
//

import SwiftUI

/// iPad 双栏文章浏览：左列表 + 右阅读器，避免全屏 sheet 覆盖。
struct IPadArticleSplitView: View {
    @ObservedObject var articleViewModel: ArticleViewModel
    @ObservedObject var feedViewModel: FeedViewModel
    /// P0-04: 收藏句跳转原文的定位目标（跨 Tab 共享）
    @Binding var navigationTarget: ArticleNavigationTarget?
    /// P0-04: RSS 源页跨 Tab 筛选
    @Binding var selectedFeedFilterId: UUID?

    @State private var selectedArticleId: UUID?
    /// 传给阅读器的一次性定位目标；传入后清空，避免重复定位。
    @State private var detailTarget: ArticleNavigationTarget?
    @State private var searchText: String = ""
    /// P3-01: 导入本地文本 / Markdown / 剪贴板内容
    @State private var showingImportLocal: Bool = false

    private var feedsById: [UUID: Feed] {
        Dictionary(uniqueKeysWithValues: feedViewModel.feeds.map { ($0.id, $0) })
    }

    private var selectedArticle: Article? {
        articleViewModel.articles.first { $0.id == selectedArticleId }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar
        } detail: {
            detailPane
        }
        .navigationSplitViewStyle(.balanced)
        // 收藏句跳转：选中对应文章并把定位目标交给阅读器
        .onChange(of: navigationTarget) { target in
            guard let target else { return }
            selectedArticleId = target.articleId
            detailTarget = target
            navigationTarget = nil
        }
        // RSS 源页跨 Tab 筛选
        .onChange(of: selectedFeedFilterId) { feedId in
            guard let feedId else { return }
            articleViewModel.selectFeed(feedId: feedId)
            selectedFeedFilterId = nil
        }
        // P3-01: 导入本地文本 / Markdown / 剪贴板，成功后在左栏选中并打开阅读器
        .sheet(isPresented: $showingImportLocal) {
            ImportLocalTextSheet(articleViewModel: articleViewModel) { article in
                selectedArticleId = article.id
                detailTarget = nil
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        Group {
            if articleViewModel.isLoading {
                ProgressView(L("common.loading"))
            } else if articleViewModel.articles.isEmpty {
                Text(L("empty.noArticles"))
                    .foregroundColor(.secondary)
            } else {
                List(articleViewModel.articles, id: \.id, selection: $selectedArticleId) { article in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(article.title)
                            .font(.headline)
                            .lineLimit(2)

                        HStack(spacing: 8) {
                            if let feed = article.feedId.flatMap({ feedsById[$0] }) {
                                Text(feed.title)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            if !article.isRead {
                                Circle()
                                    .fill(Color.blue)
                                    .frame(width: 6, height: 6)
                            }
                            if article.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundColor(.yellow)
                            }
                        }

                        if article.readingProgress > 0 && article.readingProgress < 1 {
                            ProgressView(value: article.readingProgress)
                                .progressViewStyle(.linear)
                                .frame(height: 2)
                                .tint(.accentColor)
                        }
                    }
                    .padding(.vertical, 4)
                    .tag(article.id)
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(L("nav.articles"))
        .searchable(text: $searchText, prompt: L("search.articles"))
        .onChange(of: searchText) { newValue in
            articleViewModel.searchArticles(query: newValue)
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { articleViewModel.showAll() } label: {
                        Label(L("filter.all"), systemImage: "tray.full")
                    }
                    Button { articleViewModel.showUnread() } label: {
                        Label(L("filter.unread"), systemImage: "envelope.badge")
                    }
                    Button { articleViewModel.showFavorites() } label: {
                        Label(L("filter.favorites"), systemImage: "star.fill")
                    }
                    Divider()
                    // P3-01: 导入本地文本 / Markdown / 剪贴板
                    Button { showingImportLocal = true } label: {
                        Label(L("localImport.action"), systemImage: "doc.text")
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .accessibilityLabel(L("filter.bySource"))
                }
            }
        }
        .refreshable {
            await feedViewModel.refreshAllFeeds(force: true)
            await MainActor.run { articleViewModel.loadArticles() }
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailPane: some View {
        if let article = selectedArticle {
            ReaderView(article: article, navigationTarget: detailTarget)
                .id(article.id.uuidString + "-" + (detailTarget?.id.uuidString ?? "none"))
                .onAppear {
                    articleViewModel.markAsRead(article)
                    // 定位目标是一次性的：交给阅读器后立即清空，避免切换文章后重复定位
                    detailTarget = nil
                }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 44))
                    .foregroundColor(.secondary)
                Text(L("ipad.selectArticle"))
                    .font(.headline)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
