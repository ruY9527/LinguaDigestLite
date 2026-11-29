//
//  ArticleViewModel.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation
import Combine

/// 文章列表ViewModel
class ArticleViewModel: ObservableObject {
    @Published var articles: [Article] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var selectedFeedId: UUID?
    @Published var showingFavoritesOnly: Bool = false
    @Published var showingUnreadOnly: Bool = false

    /// P2-02: 缓存计数，避免 body 每次渲染都全表查库。仅在 loadArticles / 状态变更时刷新。
    @Published private(set) var totalCount: Int = 0
    @Published private(set) var unreadCount: Int = 0
    @Published private(set) var favoriteCount: Int = 0

    private let databaseManager = DatabaseManager.shared
    private let feedService = FeedService.shared
    private var cancellables = Set<AnyCancellable>()

    init() {
        loadArticles()
    }

    /// 加载文章
    func loadArticles() {
        isLoading = true

        if showingFavoritesOnly {
            articles = databaseManager.fetchFavoriteArticles()
        } else if showingUnreadOnly {
            articles = databaseManager.fetchUnreadArticles()
        } else if let feedId = selectedFeedId {
            articles = databaseManager.fetchArticles(for: feedId)
        } else {
            articles = databaseManager.fetchAllArticles()
        }

        refreshCounts()

        isLoading = false
    }

    /// P2-02: 从 SQL COUNT 刷新缓存计数
    private func refreshCounts() {
        totalCount = databaseManager.articleTotalCount()
        unreadCount = databaseManager.unreadArticleCount()
        favoriteCount = databaseManager.favoriteArticleCount()
    }

    /// 选择RSS源
    func selectFeed(feedId: UUID?) {
        selectedFeedId = feedId
        showingFavoritesOnly = false
        showingUnreadOnly = false
        loadArticles()
    }

    /// 显示收藏文章
    func showFavorites() {
        showingFavoritesOnly = true
        showingUnreadOnly = false
        selectedFeedId = nil
        loadArticles()
    }

    /// 显示未读文章
    func showUnread() {
        showingFavoritesOnly = false
        showingUnreadOnly = true
        selectedFeedId = nil
        loadArticles()
    }

    /// 显示所有文章
    func showAll() {
        showingFavoritesOnly = false
        showingUnreadOnly = false
        selectedFeedId = nil
        loadArticles()
    }

    /// 标记文章为已读
    func markAsRead(_ article: Article) {
        databaseManager.markArticleAsRead(article)
        loadArticles()
    }

    /// P0-04: 一键把当前筛选范围内的文章全部标为已读
    @discardableResult
    func markAllAsRead() -> Int {
        let count = databaseManager.markAllArticlesAsRead(feedId: selectedFeedId)
        loadArticles()
        return count
    }

    /// 切换收藏状态
    func toggleFavorite(_ article: Article) {
        databaseManager.toggleArticleFavorite(article)
        loadArticles()
    }

    /// 删除文章（跳过收藏文章）
    func deleteArticle(_ article: Article) {
        databaseManager.deleteArticle(article)
        loadArticles()
    }

    /// 真正删除收藏文章（从收藏存储和普通存储中同时移除）
    func deleteFavoriteArticle(_ article: Article) {
        databaseManager.deleteFavoriteArticle(article)
        loadArticles()
    }

    /// 获取文章全文内容
    func fetchFullContent(for article: Article) async -> Article {
        guard article.content == nil || article.content?.isEmpty == true else {
            return article
        }

        isLoading = true

        do {
            let (content, htmlContent) = try await feedService.fetchFullArticleContent(from: article.link)

            await MainActor.run {
                isLoading = false
            }

            var updatedArticle = article
            updatedArticle.content = content
            updatedArticle.htmlContent = htmlContent

            return updatedArticle
        } catch {
            await MainActor.run {
                isLoading = false
                errorMessage = String(format: L("error.fetchFailed"), error.localizedDescription)
            }
            return article
        }
    }

    /// 搜索文章
    func searchArticles(query: String) {
        guard !query.isEmpty else {
            loadArticles()
            return
        }

        isLoading = true

        articles = databaseManager.fetchAllArticles().filter { article in
            article.title.lowercased().contains(query.lowercased()) ||
            article.summary?.lowercased().contains(query.lowercased()) ?? false
        }

        isLoading = false
    }

}