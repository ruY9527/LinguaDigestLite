//
//  ArticleViewModel.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation
import Combine

/// 文章列表ViewModel
@MainActor
class ArticleViewModel: ObservableObject {
    @Published var articles: [Article] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var selectedFeedId: UUID?
    @Published var showingFavoritesOnly: Bool = false
    @Published var showingUnreadOnly: Bool = false
    /// P3-03: i+1 智能难度推荐筛选（生词率 3%–12% 的未读文章）
    @Published var showingIdealOnly: Bool = false

    /// P2-02: 缓存计数，避免 body 每次渲染都全表查库。仅在 loadArticles / 状态变更时刷新。
    @Published private(set) var totalCount: Int = 0
    @Published private(set) var unreadCount: Int = 0
    @Published private(set) var favoriteCount: Int = 0
    @Published private(set) var idealCount: Int = 0

    private let databaseManager = DatabaseManager.shared
    private let feedService = FeedService.shared

    init() {
        loadArticles()
    }

    /// 加载文章
    func loadArticles() {
        isLoading = true

        if showingFavoritesOnly {
            articles = databaseManager.fetchFavoriteArticles()
        } else if showingIdealOnly {
            articles = databaseManager.fetchIdealDifficultyArticles()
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
        idealCount = databaseManager.idealDifficultyArticleCount()
    }

    /// 选择RSS源
    func selectFeed(feedId: UUID?) {
        selectedFeedId = feedId
        showingFavoritesOnly = false
        showingUnreadOnly = false
        showingIdealOnly = false
        loadArticles()
    }

    /// 显示收藏文章
    func showFavorites() {
        showingFavoritesOnly = true
        showingUnreadOnly = false
        showingIdealOnly = false
        selectedFeedId = nil
        loadArticles()
    }

    /// 显示未读文章
    func showUnread() {
        showingFavoritesOnly = false
        showingUnreadOnly = true
        showingIdealOnly = false
        selectedFeedId = nil
        loadArticles()
    }

    /// P3-03: 显示适合当前词汇量（i+1）的未读文章
    func showIdealDifficulty() {
        showingFavoritesOnly = false
        showingUnreadOnly = false
        showingIdealOnly = true
        selectedFeedId = nil
        loadArticles()
    }

    /// 显示所有文章
    func showAll() {
        showingFavoritesOnly = false
        showingUnreadOnly = false
        showingIdealOnly = false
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
        if showingFavoritesOnly {
            let unreadFavorites = articles.filter { !$0.isRead }
            for article in unreadFavorites {
                databaseManager.markArticleAsRead(article)
            }
            loadArticles()
            return unreadFavorites.count
        }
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

        await MainActor.run {
            isLoading = true
        }

        do {
            let (content, htmlContent) = try await feedService.fetchFullArticleContent(from: article.link)

            var updatedArticle = article
            updatedArticle.content = content
            updatedArticle.htmlContent = htmlContent
            databaseManager.updateArticle(updatedArticle)

            await MainActor.run {
                isLoading = false
            }

            return updatedArticle
        } catch {
            await MainActor.run {
                isLoading = false
                errorMessage = String(format: L("error.fetchFailed"), error.localizedDescription)
            }
            return article
        }
    }

    /// P1-04: 导入任意英文网页文章（feedId = nil，归入"手动导入"）。
    /// 抓取成功即入库并返回文章，供 UI 直接打开阅读器。
    @discardableResult
    func importArticleFromURL(_ urlString: String) async -> Article? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            await MainActor.run { errorMessage = L("error.webImport.invalidURL") }
            return nil
        }
        await MainActor.run { isLoading = true; errorMessage = nil }
        do {
            let imported = try await feedService.importArticle(from: trimmed)
            let article = Article(
                feedId: nil,
                title: imported.title,
                link: trimmed,
                summary: imported.summary.isEmpty ? nil : imported.summary,
                content: imported.content
            )
            databaseManager.addArticle(article)
            await MainActor.run {
                isLoading = false
                loadArticles()
            }
            return article
        } catch {
            await MainActor.run {
                isLoading = false
                errorMessage = String(format: L("error.webImport.failed"), error.localizedDescription)
            }
            return nil
        }
    }

    // MARK: - P3-01: 本地文本 / Markdown 导入

    /// 清理 Markdown 标记，保留纯文本（标题符号、行内链接、粗斜体标记）。
    static func cleanLocalText(_ text: String) -> String {
        var result = text
        let linkRegex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^)]*\\)")
        result = linkRegex?.stringByReplacingMatches(
            in: result,
            range: NSRange(result.startIndex..., in: result),
            withTemplate: "$1"
        ) ?? result
        let headingRegex = try? NSRegularExpression(pattern: "(?m)^#{1,6}\\s*")
        result = headingRegex?.stringByReplacingMatches(
            in: result,
            range: NSRange(result.startIndex..., in: result),
            withTemplate: ""
        ) ?? result
        result = result.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从正文推断标题：取首个非空行（已清 Markdown），最多 40 字符。
    static func inferImportedTitle(from text: String) -> String {
        let cleaned = cleanLocalText(text)
        let firstLine = cleaned
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first.map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return L("localImport.untitled") }
        return String(trimmed.prefix(40))
    }

    /// P3-01: 把本地文本 / Markdown / 剪贴板内容保存为离线文章。
    /// 归入隐藏的 local://imports 源；link 带 local:// 前缀，阅读器据此跳过网络抓取。
    @discardableResult
    func importLocalText(title: String, body: String, source: String) -> Article? {
        let cleanedBody = Self.cleanLocalText(body)
        guard !cleanedBody.isEmpty else {
            errorMessage = L("error.localImport.empty")
            return nil
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty
            ? Self.inferImportedTitle(from: cleanedBody)
            : trimmedTitle
        let trimmedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedAuthor = trimmedSource.isEmpty
            ? L("localImport.defaultSource")
            : trimmedSource

        let localFeedId = databaseManager.ensureLocalImportsFeed()
        let articleId = UUID()
        let article = Article(
            id: articleId,
            feedId: localFeedId,
            title: resolvedTitle,
            link: "local://imports/\(articleId.uuidString)",
            author: resolvedAuthor,
            summary: String(cleanedBody.prefix(200)),
            content: cleanedBody
        )
        databaseManager.addArticle(article)

        isLoading = false
        errorMessage = nil
        loadArticles()
        return article
    }

    /// 搜索文章（尊重当前筛选条件：收藏/未读/指定源）
    func searchArticles(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            loadArticles()
            return
        }

        isLoading = true
        let lowered = trimmed.lowercased()

        let baseArticles: [Article]
        if showingFavoritesOnly {
            baseArticles = databaseManager.fetchFavoriteArticles()
        } else if showingUnreadOnly {
            baseArticles = databaseManager.fetchUnreadArticles()
        } else if let feedId = selectedFeedId {
            baseArticles = databaseManager.fetchArticles(for: feedId)
        } else {
            baseArticles = databaseManager.fetchAllArticles()
        }

        articles = baseArticles.filter { article in
            article.title.lowercased().contains(lowered) ||
            (article.summary?.lowercased().contains(lowered) ?? false)
        }

        isLoading = false
    }

}