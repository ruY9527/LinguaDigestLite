import Foundation

/// Article CRUD 操作扩展
extension DatabaseManager {

    func insertArticle(_ article: Article) throws {
        try db?.execute("""
            INSERT INTO articles
            (id, feedId, title, link, author, summary, content, htmlContent,
             imageUrl, publishedAt, fetchedAt, isRead, isFavorite, readingProgress,
             wordCount, difficultyRate)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                feedId = excluded.feedId,
                title = excluded.title,
                link = excluded.link,
                author = excluded.author,
                summary = excluded.summary,
                content = excluded.content,
                htmlContent = excluded.htmlContent,
                imageUrl = excluded.imageUrl,
                publishedAt = excluded.publishedAt,
                fetchedAt = excluded.fetchedAt,
                isRead = excluded.isRead,
                isFavorite = excluded.isFavorite,
                readingProgress = excluded.readingProgress,
                wordCount = CASE WHEN excluded.wordCount > 0 THEN excluded.wordCount ELSE articles.wordCount END,
                difficultyRate = CASE WHEN excluded.difficultyRate >= 0 THEN excluded.difficultyRate ELSE articles.difficultyRate END
        """, params: [
            article.id.uuidString, article.feedId?.uuidString as Any,
            article.title, article.link,
            article.author as Any, article.summary as Any,
            article.content as Any, article.htmlContent as Any,
            article.imageUrl as Any,
            article.publishedAt?.timeIntervalSince1970 as Any,
            article.fetchedAt.timeIntervalSince1970,
            article.isRead ? 1 : 0, article.isFavorite ? 1 : 0,
            article.readingProgress,
            article.wordCount,
            article.difficultyRate
        ])
    }

    func fetchAllArticles() -> [Article] {
        guard let rows = try? db?.query("SELECT * FROM articles ORDER BY publishedAt DESC, fetchedAt DESC") else { return [] }
        return rows.compactMap(articleFromRow)
    }

    func fetchArticles(for feedId: UUID) -> [Article] {
        guard let rows = try? db?.query(
            "SELECT * FROM articles WHERE feedId = ? ORDER BY publishedAt DESC",
            params: [feedId.uuidString]
        ) else { return [] }
        return rows.compactMap(articleFromRow)
    }

    /// P1-09: 按 ID 精确查询单篇文章，供句子跳转绕过当前列表筛选状态。
    func fetchArticle(by id: UUID) -> Article? {
        guard let rows = try? db?.query(
            "SELECT * FROM articles WHERE id = ? LIMIT 1",
            params: [id.uuidString]
        ) else { return nil }
        return rows.first.flatMap(articleFromRow)
    }

    func fetchFavoriteArticles() -> [Article] {
        guard let rows = try? db?.query("SELECT * FROM articles WHERE isFavorite = 1 ORDER BY fetchedAt DESC") else { return [] }
        return rows.compactMap(articleFromRow)
    }

    func fetchUnreadArticles() -> [Article] {
        guard let rows = try? db?.query("SELECT * FROM articles WHERE isRead = 0 ORDER BY publishedAt DESC") else { return [] }
        return rows.compactMap(articleFromRow)
    }

    /// P3-03: 筛选适合当前词汇量（i+1: 生词率 3%–12%）的未读文章
    func fetchIdealDifficultyArticles() -> [Article] {
        guard let rows = try? db?.query(
            "SELECT * FROM articles WHERE isRead = 0 AND difficultyRate >= 0.03 AND difficultyRate <= 0.12 ORDER BY publishedAt DESC, fetchedAt DESC"
        ) else { return [] }
        return rows.compactMap(articleFromRow)
    }

    @discardableResult
    func addArticle(_ article: Article) -> Article {
        try? insertArticle(article)
        return article
    }

    func updateArticle(_ article: Article) {
        _ = try? db?.execute("""
            UPDATE articles SET title = ?, author = ?, summary = ?, content = ?,
            htmlContent = ?, imageUrl = ?, isRead = ?, isFavorite = ?, readingProgress = ?
            WHERE id = ?
        """, params: [
            article.title, article.author as Any, article.summary as Any,
            article.content as Any, article.htmlContent as Any, article.imageUrl as Any,
            article.isRead ? 1 : 0, article.isFavorite ? 1 : 0, article.readingProgress,
            article.id.uuidString
        ])
    }

    /// P0-01: `feedId == nil` used to be bound as NULL, so `feedId = ?` was
    /// always UNKNOWN and dedup silently failed. Use `IS ?`, which works for
    /// both NULL and non-NULL values.
    func articleExists(link: String, feedId: UUID?) -> Bool {
        let rows = try? db?.query(
            "SELECT COUNT(*) as cnt FROM articles WHERE link = ? AND feedId IS ?",
            params: [link, feedId?.uuidString as Any]
        )
        return (rows?.first?["cnt"] as? Int64 ?? 0) > 0
    }

    /// Batch add articles with dedup by (link, feedId). Updates existing articles' content if richer.
    /// P0-01: replaced the scattered `articleQueue` with a single SQLiteHelper
    /// transaction; all statements inside are serialized by SQLiteHelper's lock.
    @discardableResult
    func addArticles(_ articles: [Article]) -> Int {
        var addedCount = 0
        do {
            try db?.inTransaction {
                for article in articles {
                    let existing = try db?.query(
                        "SELECT id, content, imageUrl FROM articles WHERE link = ? AND feedId IS ?",
                        params: [article.link, article.feedId?.uuidString as Any]
                    )

                    if let existingRow = existing?.first {
                        let existingContentLen = (existingRow["content"] as? String)?.count ?? 0
                        let existingImageUrl = existingRow["imageUrl"] as? String

                        var shouldUpdateContent = false
                        var newContent: String? = nil
                        if let nc = article.content, !nc.isEmpty, nc.count > existingContentLen {
                            newContent = nc
                            shouldUpdateContent = true
                        }

                        var shouldUpdateImage = false
                        var newImageUrl: String? = nil
                        if let ni = article.imageUrl, !ni.isEmpty,
                           existingImageUrl == nil || existingImageUrl?.isEmpty == true {
                            newImageUrl = ni
                            shouldUpdateImage = true
                        }

                        try db?.execute("""
                            UPDATE articles SET title = ?,
                            summary = COALESCE(?, summary),
                            author = COALESCE(?, author),
                            content = CASE WHEN ? THEN ? ELSE content END,
                            imageUrl = CASE WHEN ? THEN ? ELSE imageUrl END
                            WHERE id = ?
                        """, params: [
                            article.title,
                            (article.summary?.isEmpty == false) ? article.summary! : NSNull(),
                            (article.author?.isEmpty == false) ? article.author! : NSNull(),
                            shouldUpdateContent ? 1 : 0, newContent as Any,
                            shouldUpdateImage ? 1 : 0, newImageUrl as Any,
                            (existingRow["id"] as? String) ?? ""
                        ])
                    } else {
                        try insertArticle(article)
                        addedCount += 1
                    }
                }
            }
        } catch {
            print("❌ ArticleStorage.addArticles failed: \(error)")
        }
        return addedCount
    }

    func markArticleAsRead(_ article: Article) {
        _ = try? db?.execute("UPDATE articles SET isRead = 1 WHERE id = ?", params: [article.id.uuidString])
    }

    /// P0-04: 批量把文章标记为已读；传入 feedId 时仅标记该源，nil 表示全部。
    /// 返回实际更新的行数。核心数据库操作显式捕捉错误，不静默吞错。
    @discardableResult
    func markAllArticlesAsRead(feedId: UUID?) -> Int {
        do {
            if let feedId {
                try db?.execute("UPDATE articles SET isRead = 1 WHERE isRead = 0 AND feedId = ?", params: [feedId.uuidString])
                return Int(db?.changes ?? 0)
            } else {
                try db?.execute("UPDATE articles SET isRead = 1 WHERE isRead = 0")
                return Int(db?.changes ?? 0)
            }
        } catch {
            print("❌ ArticleStorage.markAllArticlesAsRead failed: \(error)")
            return 0
        }
    }

    @discardableResult
    func toggleArticleFavorite(_ article: Article) -> Bool {
        var newStatus = article.isFavorite
        do {
            try db?.inTransaction {
                let rows = try db?.query("SELECT isFavorite FROM articles WHERE id = ?", params: [article.id.uuidString])
                guard let row = rows?.first else { return }
                let current = (row["isFavorite"] as? Int64) == 1
                newStatus = !current
                try db?.execute("UPDATE articles SET isFavorite = ? WHERE id = ?", params: [newStatus ? 1 : 0, article.id.uuidString])
            }
        } catch {
            print("❌ ArticleStorage.toggleArticleFavorite failed: \(error)")
        }
        return newStatus
    }

    func updateReadingProgress(_ article: Article, progress: Double) {
        _ = try? db?.execute("UPDATE articles SET readingProgress = ? WHERE id = ?", params: [progress, article.id.uuidString])
    }

    /// P3-03: 回写文章字数与难度缓存
    func updateArticleMetrics(id: UUID, wordCount: Int, difficultyRate: Double) {
        _ = try? db?.execute(
            "UPDATE articles SET wordCount = ?, difficultyRate = ? WHERE id = ?",
            params: [wordCount, difficultyRate, id.uuidString]
        )
    }

    func deleteArticle(_ article: Article) {
        _ = try? db?.execute("DELETE FROM articles WHERE id = ? AND isFavorite = 0", params: [article.id.uuidString])
    }

    func deleteFavoriteArticle(_ article: Article) {
        _ = try? db?.execute("DELETE FROM articles WHERE id = ?", params: [article.id.uuidString])
    }

    // MARK: - P2-02: 轻量计数查询（避免全表拉取后 .count）

    private func countArticles(matching sql: String) -> Int {
        guard let rows = try? db?.query(sql) else { return 0 }
        return (rows.first?["cnt"] as? Int64).map { Int($0) } ?? 0
    }

    /// 文章总数（SQL COUNT，不拉取整表）
    func articleTotalCount() -> Int {
        countArticles(matching: "SELECT COUNT(*) as cnt FROM articles")
    }

    /// 未读文章数（SQL COUNT）
    func unreadArticleCount() -> Int {
        countArticles(matching: "SELECT COUNT(*) as cnt FROM articles WHERE isRead = 0")
    }

    /// 收藏文章数（SQL COUNT）
    func favoriteArticleCount() -> Int {
        countArticles(matching: "SELECT COUNT(*) as cnt FROM articles WHERE isFavorite = 1")
    }

    /// P3-03: 符合 i+1 推荐区间的未读文章数
    func idealDifficultyArticleCount() -> Int {
        countArticles(matching: "SELECT COUNT(*) as cnt FROM articles WHERE isRead = 0 AND difficultyRate >= 0.03 AND difficultyRate <= 0.12")
    }

    // MARK: - Article Cleanup

    func cleanupOldArticles() {
        let thirtyDaysAgo = Date().addingTimeInterval(-30 * 24 * 3600).timeIntervalSince1970
        _ = try? db?.execute("""
            DELETE FROM articles WHERE isFavorite = 0 AND isRead = 1
            AND COALESCE(publishedAt, fetchedAt) < ?
        """, params: [thirtyDaysAgo])

        let sevenDaysAgo = Date().addingTimeInterval(-7 * 24 * 3600).timeIntervalSince1970
        _ = try? db?.execute("""
            DELETE FROM articles WHERE isFavorite = 0 AND isRead = 0
            AND COALESCE(publishedAt, fetchedAt) < ?
        """, params: [sevenDaysAgo])
    }

    // MARK: - Article Row Mapper

    private func articleFromRow(_ row: [String: Any]) -> Article? {
        guard let idStr = row["id"] as? String, let id = UUID(uuidString: idStr),
              let title = row["title"] as? String,
              let link = row["link"] as? String else { return nil }

        var article = Article(
            id: id,
            feedId: (row["feedId"] as? String).flatMap(UUID.init),
            title: title,
            link: link,
            author: row["author"] as? String,
            summary: row["summary"] as? String,
            content: row["content"] as? String,
            htmlContent: row["htmlContent"] as? String,
            imageUrl: row["imageUrl"] as? String,
            publishedAt: (row["publishedAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
        )
        article.fetchedAt = Date(timeIntervalSince1970: row["fetchedAt"] as? Double ?? 0)
        article.isRead = (row["isRead"] as? Int64) == 1
        article.isFavorite = (row["isFavorite"] as? Int64) == 1
        article.readingProgress = row["readingProgress"] as? Double ?? 0.0
        article.wordCount = Int(row["wordCount"] as? Int64 ?? 0)
        article.difficultyRate = row["difficultyRate"] as? Double ?? -1
        return article
    }
}
