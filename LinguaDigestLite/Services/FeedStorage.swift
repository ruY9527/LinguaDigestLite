import Foundation

/// Feed CRUD 操作扩展
extension DatabaseManager {

    /// P0-02: `INSERT OR REPLACE` used to delete-then-insert, which fires the
    /// articles.feedId foreign key and silently fails for any feed that already
    /// has articles. SQLite's native UPSERT (3.24+) updates in place and keeps
    /// every foreign-key reference intact.
    func insertFeed(_ feed: Feed) throws {
        try db?.execute("""
            INSERT INTO feeds
            (id, title, link, feedUrl, description, notes, imageUrl, lastUpdated,
             isActive, isBuiltIn, createdAt, updateInterval, etag, lastModified, lastRefreshTime, consecutiveErrors)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                link = excluded.link,
                feedUrl = excluded.feedUrl,
                description = excluded.description,
                notes = excluded.notes,
                imageUrl = excluded.imageUrl,
                lastUpdated = excluded.lastUpdated,
                isActive = excluded.isActive,
                isBuiltIn = excluded.isBuiltIn,
                updateInterval = excluded.updateInterval,
                etag = excluded.etag,
                lastModified = excluded.lastModified,
                lastRefreshTime = excluded.lastRefreshTime,
                consecutiveErrors = excluded.consecutiveErrors
        """, params: [
            feed.id.uuidString, feed.title, feed.link, feed.feedUrl,
            feed.description as Any, feed.notes as Any, feed.imageUrl as Any,
            feed.lastUpdated?.timeIntervalSince1970 as Any,
            feed.isActive ? 1 : 0, feed.isBuiltIn ? 1 : 0,
            feed.createdAt.timeIntervalSince1970, feed.updateInterval,
            feed.etag as Any, feed.lastModified as Any,
            feed.lastRefreshTime?.timeIntervalSince1970 as Any,
            feed.consecutiveErrors
        ])
    }

    func fetchAllFeeds() -> [Feed] {
        guard let rows = try? db?.query("SELECT * FROM feeds ORDER BY isBuiltIn DESC, createdAt ASC") else { return [] }
        return rows.compactMap(feedFromRow)
    }

    /// P3-01: 隐藏的本地导入源地址；isActive = false，不参与 RSS 刷新。
    static let localImportsFeedURL = "local://imports"

    /// P3-01: 对外可见的订阅源（排除隐藏的本地导入源）。
    func fetchVisibleFeeds() -> [Feed] {
        fetchAllFeeds().filter { $0.feedUrl != Self.localImportsFeedURL }
    }
    private static let localImportsFeedID = "A1B2C3D4-0000-4000-8000-000000000001"

    /// 确保本地导入源存在，返回其稳定 UUID。重复调用幂等。
    @discardableResult
    func ensureLocalImportsFeed() -> UUID {
        let feedURL = Self.localImportsFeedURL
        if let existing = fetchAllFeeds().first(where: { $0.feedUrl == feedURL }) {
            return existing.id
        }

        let stableID = UUID(uuidString: Self.localImportsFeedID) ?? UUID()
        var feed = Feed(
            id: stableID,
            title: L("feed.localImports"),
            link: feedURL,
            feedUrl: feedURL,
            isBuiltIn: false
        )
        feed.isActive = false
        addFeed(feed)
        return stableID
    }

    func fetchActiveFeeds() -> [Feed] {
        guard let rows = try? db?.query("SELECT * FROM feeds WHERE isActive = 1 ORDER BY isBuiltIn DESC, createdAt ASC") else { return [] }
        return rows.compactMap(feedFromRow)
    }

    func addFeed(_ feed: Feed) -> Feed {
        do {
            try insertFeed(feed)
        } catch {
            print("❌ FeedStorage.addFeed failed: \(error)")
        }
        return feed
    }

    /// P0-02: updateFeed no longer routes through INSERT OR REPLACE (which used
    /// to trip the foreign key). It executes a plain UPDATE and logs failures.
    func updateFeed(_ feed: Feed) {
        do {
            try db?.execute("""
                UPDATE feeds SET title = ?, link = ?, feedUrl = ?, description = ?,
                notes = ?, imageUrl = ?, lastUpdated = ?, isActive = ?, isBuiltIn = ?,
                updateInterval = ?, etag = ?, lastModified = ?, lastRefreshTime = ?,
                consecutiveErrors = ?
                WHERE id = ?
            """, params: [
                feed.title, feed.link, feed.feedUrl,
                feed.description as Any, feed.notes as Any, feed.imageUrl as Any,
                feed.lastUpdated?.timeIntervalSince1970 as Any,
                feed.isActive ? 1 : 0, feed.isBuiltIn ? 1 : 0,
                feed.updateInterval, feed.etag as Any, feed.lastModified as Any,
                feed.lastRefreshTime?.timeIntervalSince1970 as Any,
                feed.consecutiveErrors, feed.id.uuidString
            ])
        } catch {
            print("❌ FeedStorage.updateFeed failed: \(error)")
        }
    }

    /// P0-02: the old order (DELETE feeds first) always hit a foreign-key
    /// conflict for feeds with articles — even worse for favorite articles.
    /// Delete in FK-safe order inside one transaction and keep favorites by
    /// nulling their feedId.
    private func safeDeleteFeed(feedId: String) throws {
        try db?.inTransaction {
            try db?.execute("DELETE FROM articles WHERE feedId = ? AND isFavorite = 0", params: [feedId])
            try db?.execute("UPDATE articles SET feedId = NULL WHERE feedId = ? AND isFavorite = 1", params: [feedId])
            try db?.execute("DELETE FROM refresh_logs WHERE feedId = ?", params: [feedId])
            try db?.execute("DELETE FROM feeds WHERE id = ?", params: [feedId])
        }
    }

    func deleteFeed(_ feed: Feed) {
        do {
            try safeDeleteFeed(feedId: feed.id.uuidString)
        } catch {
            print("❌ FeedStorage.deleteFeed failed: \(error)")
        }
    }

    func syncBuiltInFeeds() {
        let catalog = Feed.builtInFeeds
        let catalogByURL = Dictionary(uniqueKeysWithValues: catalog.map { ($0.feedUrl, $0) })

        // Update existing built-in feeds
        let existing = fetchAllFeeds().filter { $0.isBuiltIn }
        for feed in existing {
            if let catalogFeed = catalogByURL[feed.feedUrl] {
                var updated = feed
                updated.title = catalogFeed.title
                updated.link = catalogFeed.link
                updated.description = catalogFeed.description
                updated.isBuiltIn = true
                do {
                    try insertFeed(updated)
                } catch {
                    print("❌ FeedStorage.syncBuiltInFeeds update failed: \(error)")
                }
            }
        }

        // Add missing built-in feeds (check against ALL feeds including user-added ones to avoid UNIQUE violation on feedUrl)
        let allFeeds = fetchAllFeeds()
        let existingURLs = Set(allFeeds.map { $0.feedUrl.lowercased() })
        for catalogFeed in catalog where !existingURLs.contains(catalogFeed.feedUrl.lowercased()) {
            do {
                try insertFeed(catalogFeed)
            } catch {
                print("❌ FeedStorage.syncBuiltInFeeds insert failed: \(error)")
            }
        }

        // Remove built-in feeds no longer in catalog, using the same FK-safe path
        let catalogURLs = Set(catalog.map(\.feedUrl))
        for feed in existing where !catalogURLs.contains(feed.feedUrl) {
            do {
                try safeDeleteFeed(feedId: feed.id.uuidString)
            } catch {
                print("❌ FeedStorage.syncBuiltInFeeds delete failed: \(error)")
            }
        }
    }

    /// P0-02/P0-05: reset built-in feeds so the immediately following forced
    /// refresh really re-fetches articles instead of being skipped by the
    /// smart interval or answered with a stale 304.
    func resetBuiltInFeeds() {
        syncBuiltInFeeds()
        do {
            try db?.inTransaction {
                try db?.execute("""
                    DELETE FROM articles WHERE isFavorite = 0
                    AND feedId IN (SELECT id FROM feeds WHERE isBuiltIn = 1)
                """)
                try db?.execute("""
                    UPDATE feeds SET etag = NULL, lastModified = NULL,
                    lastRefreshTime = NULL, consecutiveErrors = 0, isActive = 1
                    WHERE isBuiltIn = 1
                """)
            }
        } catch {
            print("❌ FeedStorage.resetBuiltInFeeds failed: \(error)")
        }
    }

    private func feedFromRow(_ row: [String: Any]) -> Feed? {
        guard let idStr = row["id"] as? String, let id = UUID(uuidString: idStr),
              let title = row["title"] as? String,
              let feedUrl = row["feedUrl"] as? String else { return nil }

        var feed = Feed(
            id: id,
            title: title,
            link: (row["link"] as? String) ?? "",
            feedUrl: feedUrl,
            description: optionalString(row["description"]),
            notes: optionalString(row["notes"]),
            imageUrl: optionalString(row["imageUrl"]),
            isBuiltIn: (row["isBuiltIn"] as? Int64) == 1,
            updateInterval: Int(row["updateInterval"] as? Int64 ?? 60),
            etag: optionalString(row["etag"]),
            lastModified: optionalString(row["lastModified"]),
            lastRefreshTime: (row["lastRefreshTime"] as? Double).map { Date(timeIntervalSince1970: $0) },
            consecutiveErrors: Int(row["consecutiveErrors"] as? Int64 ?? 0)
        )
        feed.isActive = (row["isActive"] as? Int64) == 1
        feed.lastUpdated = (row["lastUpdated"] as? Double).map { Date(timeIntervalSince1970: $0) }
        if let createdAtTs = row["createdAt"] as? Double {
            feed.createdAt = Date(timeIntervalSince1970: createdAtTs)
        }
        return feed
    }
}
