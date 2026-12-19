import Foundation

/// 数据库管理器 - 使用SQLite本地存储
class DatabaseManager {
    static let shared = DatabaseManager()

    private let dbAccessLock = NSLock()
    private var _db: SQLiteHelper?
    /// 线程安全的数据库句柄访问器，防止备份恢复切换句柄期间与后台读写竞态
    var db: SQLiteHelper? {
        get {
            dbAccessLock.lock()
            defer { dbAccessLock.unlock() }
            return _db
        }
        set {
            dbAccessLock.lock()
            _db = newValue
            dbAccessLock.unlock()
        }
    }
    let dbPath: String
    // P0-01: removed the scattered `articleQueue`. SQLiteHelper now serializes
    // every access to the single handle via its own recursive lock, so all
    // call sites (main thread, TaskGroups, notification callbacks) are safe.

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDir = appSupport.appendingPathComponent("LinguaDigestLite")
        if !FileManager.default.fileExists(atPath: appDir.path) {
            try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        }
        dbPath = appDir.appendingPathComponent("linguadigest.sqlite").path

        do {
            db = try SQLiteHelper(path: dbPath)
            try createTables()
            ensureVocabularyCategoryIdsColumn()
            ensureV19Schema()
            ensureCloudSyncSchema()
            try migrateFromUserDefaults()
            syncBuiltInFeeds()
            sanitizeLiteralNilValues()
            initializeCategories()
        } catch {
            print("❌ DatabaseManager init failed: \(error)")
        }
    }

    // MARK: - Table Creation

    private func createTables() throws {
        try db?.execute("""
            CREATE TABLE IF NOT EXISTS feeds (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                link TEXT,
                feedUrl TEXT NOT NULL UNIQUE,
                description TEXT,
                notes TEXT,
                imageUrl TEXT,
                lastUpdated REAL,
                isActive INTEGER DEFAULT 1,
                isBuiltIn INTEGER DEFAULT 0,
                createdAt REAL,
                updateInterval INTEGER DEFAULT 60,
                etag TEXT,
                lastModified TEXT,
                lastRefreshTime REAL,
                consecutiveErrors INTEGER DEFAULT 0
            )
        """)

        try db?.execute("""
            CREATE TABLE IF NOT EXISTS articles (
                id TEXT PRIMARY KEY,
                feedId TEXT,
                title TEXT NOT NULL,
                link TEXT NOT NULL,
                author TEXT,
                summary TEXT,
                content TEXT,
                htmlContent TEXT,
                imageUrl TEXT,
                publishedAt REAL,
                fetchedAt REAL NOT NULL,
                isRead INTEGER DEFAULT 0,
                isFavorite INTEGER DEFAULT 0,
                readingProgress REAL DEFAULT 0.0,
                FOREIGN KEY (feedId) REFERENCES feeds(id) ON DELETE SET NULL
            )
        """)

        try db?.execute("""
            CREATE UNIQUE INDEX IF NOT EXISTS idx_articles_link_feed
            ON articles(link, feedId)
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_articles_feedId ON articles(feedId)
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_articles_published ON articles(publishedAt)
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_articles_favorite ON articles(isFavorite)
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_articles_read ON articles(isRead)
        """)

        try db?.execute("""
            CREATE TABLE IF NOT EXISTS vocabulary (
                id TEXT PRIMARY KEY,
                word TEXT NOT NULL,
                definition TEXT,
                phonetic TEXT,
                partOfSpeech TEXT,
                contextSnippet TEXT,
                exampleSentence TEXT,
                articleId TEXT,
                categoryId TEXT,
                categoryIds TEXT,
                englishDefinition TEXT,
                groupedDefinitions TEXT,
                masteredLevel INTEGER DEFAULT 0,
                nextReviewDate REAL,
                addedAt REAL NOT NULL,
                lastReviewedAt REAL,
                reviewCount INTEGER DEFAULT 0,
                easeFactor REAL DEFAULT 2.5,
                interval INTEGER DEFAULT 0
            )
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_vocab_word ON vocabulary(word)
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_vocab_category ON vocabulary(categoryId)
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_vocab_review ON vocabulary(nextReviewDate)
        """)

        try db?.execute("""
            CREATE TABLE IF NOT EXISTS categories (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT,
                color TEXT DEFAULT '#007AFF',
                icon TEXT DEFAULT 'folder',
                createdAt REAL,
                isDefault INTEGER DEFAULT 0,
                "order" INTEGER DEFAULT 0
            )
        """)

        try db?.execute("""
            CREATE TABLE IF NOT EXISTS refresh_logs (
                id TEXT PRIMARY KEY,
                feedId TEXT NOT NULL,
                feedTitle TEXT NOT NULL,
                isSuccess INTEGER NOT NULL,
                errorMessage TEXT,
                statusCode INTEGER,
                addedCount INTEGER DEFAULT 0,
                timestamp REAL NOT NULL
            )
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_logs_feedId ON refresh_logs(feedId)
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_logs_timestamp ON refresh_logs(timestamp)
        """)

        try db?.execute("""
            CREATE TABLE IF NOT EXISTS app_meta (
                key TEXT PRIMARY KEY,
                value TEXT
            )
        """)

        try db?.execute("""
            CREATE TABLE IF NOT EXISTS saved_sentences (
                id TEXT PRIMARY KEY,
                sentence TEXT NOT NULL,
                translation TEXT,
                notes TEXT,
                articleId TEXT,
                articleTitle TEXT,
                paragraphIndex INTEGER DEFAULT 0,
                charOffset INTEGER DEFAULT 0,
                source TEXT,
                categoryIds TEXT,
                createdAt REAL NOT NULL
            )
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_sentences_articleId ON saved_sentences(articleId)
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_sentences_createdAt ON saved_sentences(createdAt)
        """)

        // P1-02: 学习统计数据表（幂等，兼容存量库）
        try db?.execute("""
            CREATE TABLE IF NOT EXISTS reading_sessions (
                id TEXT PRIMARY KEY,
                articleId TEXT,
                startedAt REAL NOT NULL,
                durationSeconds INTEGER NOT NULL DEFAULT 0,
                wordsRead INTEGER NOT NULL DEFAULT 0,
                dateKey TEXT NOT NULL
            )
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_reading_sessions_date ON reading_sessions(dateKey)
        """)

        try db?.execute("""
            CREATE TABLE IF NOT EXISTS review_logs (
                id TEXT PRIMARY KEY,
                vocabularyId TEXT,
                quality INTEGER NOT NULL,
                reviewedAt REAL NOT NULL,
                dateKey TEXT NOT NULL
            )
        """)

        try db?.execute("""
            CREATE INDEX IF NOT EXISTS idx_review_logs_date ON review_logs(dateKey)
        """)

        // P3-02: 段落级双语对照缓存表
        try db?.execute("""
            CREATE TABLE IF NOT EXISTS article_paragraph_translations (
                articleId TEXT NOT NULL,
                paragraphIndex INTEGER NOT NULL,
                sourceHash TEXT NOT NULL,
                translation TEXT NOT NULL,
                updatedAt REAL NOT NULL,
                PRIMARY KEY (articleId, paragraphIndex)
            )
        """)

        // P3-02: AI 全文导读缓存表
        try db?.execute("""
            CREATE TABLE IF NOT EXISTS article_summaries (
                articleId TEXT PRIMARY KEY,
                summaryText TEXT NOT NULL,
                keyPointsJson TEXT NOT NULL,
                keyWordsJson TEXT NOT NULL,
                updatedAt REAL NOT NULL
            )
        """)
    }

    func ensureVocabularyCategoryIdsColumn() {
        _ = try? db?.execute("ALTER TABLE vocabulary ADD COLUMN categoryIds TEXT")
    }

    /// v1.9: 幂等补列（文章字数/难度缓存 + 一词多语境历史）
    func ensureV19Schema() {
        _ = try? db?.execute("ALTER TABLE articles ADD COLUMN wordCount INTEGER DEFAULT 0")
        _ = try? db?.execute("ALTER TABLE articles ADD COLUMN difficultyRate REAL DEFAULT -1")
        _ = try? db?.execute("ALTER TABLE vocabulary ADD COLUMN contextHistoryJson TEXT")
    }

    // MARK: - Cloud Sync Schema (P2-02)

    /// Idempotently adds sync metadata (updatedAt / isDeleted) to every
    /// synchronisable table and installs triggers that maintain `updatedAt`
    /// automatically. This keeps every existing INSERT/UPDATE call site intact:
    /// the triggers stamp a new row on insert and refresh the stamp on update.
    func ensureCloudSyncSchema() {
        let tables = ["feeds", "articles", "vocabulary", "categories", "saved_sentences"]
        for table in tables {
            _ = try? db?.execute("ALTER TABLE \(table) ADD COLUMN updatedAt REAL DEFAULT 0")
            _ = try? db?.execute("ALTER TABLE \(table) ADD COLUMN isDeleted INTEGER DEFAULT 0")
            // SQLite triggers are non-recursive by default, so the inner UPDATE
            // does not re-fire; the WHEN guard also protects explicit stamps.
            _ = try? db?.execute("""
                CREATE TRIGGER IF NOT EXISTS trg_\(table)_sync_updated AFTER UPDATE ON \(table)
                WHEN NEW.updatedAt = OLD.updatedAt
                BEGIN
                    UPDATE \(table) SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id;
                END
                """)
            _ = try? db?.execute("""
                CREATE TRIGGER IF NOT EXISTS trg_\(table)_sync_inserted AFTER INSERT ON \(table)
                WHEN NEW.updatedAt = 0
                BEGIN
                    UPDATE \(table) SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id;
                END
                """)
            // Backfill pre-existing rows (created before P2-02, so stamped 0)
            // once so the incremental push (updatedAt > lastPush) includes them.
            _ = try? db?.execute(
                "UPDATE \(table) SET updatedAt = julianday('now') * 86400.0 WHERE updatedAt = 0"
            )
        }
    }

    // MARK: - Restore (P2-01)

    /// Atomically replaces the live database with a validated snapshot.
    /// Keeps a `.bak` hot backup of the current database and rolls back to it
    /// on any failure. Must be called from the main thread so view models can
    /// safely react to the reconnect.
    func replaceDatabase(with snapshotPath: String) throws {
        let fm = FileManager.default
        let backupPath = dbPath + ".bak"

        func removeSQLiteFiles(at basePath: String) {
            for suffix in ["", "-wal", "-shm"] {
                let path = basePath + suffix
                if fm.fileExists(atPath: path) {
                    try? fm.removeItem(atPath: path)
                }
            }
        }

        // 0. 清理上次可能遗留的 .bak 文件，避免 VACUUM INTO 失败
        removeSQLiteFiles(at: backupPath)

        // 1. Hot-backup the current database before touching anything.
        try db?.backup(to: backupPath)
        // 2. Drop the current handle so the file is no longer open.
        db = nil

        do {
            // 同时清理旧库的 -wal / -shm 伴随文件，防止旧 WAL 重放破坏恢复后的数据库
            removeSQLiteFiles(at: dbPath)
            // 清理快照校验时可能产生的 -wal / -shm
            try? fm.removeItem(atPath: snapshotPath + "-wal")
            try? fm.removeItem(atPath: snapshotPath + "-shm")

            try fm.moveItem(atPath: snapshotPath, toPath: dbPath)
            db = try SQLiteHelper(path: dbPath)
            try createTables()
            ensureVocabularyCategoryIdsColumn()
            ensureV19Schema()
            ensureCloudSyncSchema()
            sanitizeLiteralNilValues()
            syncBuiltInFeeds()
            // Restore succeeded; the rollback copy is no longer needed.
            removeSQLiteFiles(at: backupPath)
        } catch {
            // Roll back to the pre-restore hot backup.
            removeSQLiteFiles(at: dbPath)
            if fm.fileExists(atPath: backupPath) {
                try? fm.moveItem(atPath: backupPath, toPath: dbPath)
            }
            db = try? SQLiteHelper(path: dbPath)
            throw error
        }
    }

    func sanitizeLiteralNilValues() {
        let cleanupStatements = [
            "UPDATE feeds SET description = NULL WHERE description = 'nil'",
            "UPDATE feeds SET notes = NULL WHERE notes = 'nil'",
            "UPDATE feeds SET imageUrl = NULL WHERE imageUrl = 'nil'",
            "UPDATE feeds SET etag = NULL WHERE etag = 'nil'",
            "UPDATE feeds SET lastModified = NULL WHERE lastModified = 'nil'"
        ]

        for statement in cleanupStatements {
            _ = try? db?.execute(statement)
        }
    }

    func uniqueCategoryIds(from categoryIds: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return categoryIds.filter { seen.insert($0).inserted }
    }

    // MARK: - UserDefaults Migration

    private func migrateFromUserDefaults() throws {
        let defaults = UserDefaults.standard
        let versionRow = try db?.query("SELECT value FROM app_meta WHERE key = 'data_version'")
        let version = versionRow?.first?["value"] as? String

        guard version == nil else { return }

        print("📦 Migrating data from UserDefaults to SQLite...")

        let legacyKeys = [
            "linguadigest_feeds", "linguadigest_articles",
            "linguadigest_favorite_articles", "linguadigest_vocabulary",
            "linguadigest_categories", "linguadigest_refresh_logs"
        ]

        // P0-01: wrap the whole migration in a single transaction so a failure
        // rolls back everything instead of leaving a half-migrated database.
        try db?.inTransaction {
            // Migrate feeds
            var migratedFeedIds = Set<UUID>()
            if let data = defaults.data(forKey: "linguadigest_feeds"),
               let feeds = try? JSONDecoder().decode([Feed].self, from: data) {
                for feed in feeds {
                    try insertFeed(feed)
                    migratedFeedIds.insert(feed.id)
                }
                print("  ✅ Migrated \(feeds.count) feeds")
            }

            // Migrate articles (main + favorites)
            var allArticles: [Article] = []
            if let data = defaults.data(forKey: "linguadigest_articles"),
               let articles = try? JSONDecoder().decode([Article].self, from: data) {
                allArticles.append(contentsOf: articles)
            }
            if let data = defaults.data(forKey: "linguadigest_favorite_articles"),
               let favorites = try? JSONDecoder().decode([Article].self, from: data) {
                for fav in favorites {
                    if let idx = allArticles.firstIndex(where: { $0.id == fav.id }) {
                        allArticles[idx].isFavorite = true
                    } else {
                        var restored = fav
                        restored.isFavorite = true
                        allArticles.insert(restored, at: 0)
                    }
                }
            }
            for var article in allArticles {
                if let fid = article.feedId, !migratedFeedIds.contains(fid) {
                    article.feedId = nil
                }
                try insertArticle(article)
            }
            print("  ✅ Migrated \(allArticles.count) articles")

            // Migrate vocabulary
            if let data = defaults.data(forKey: "linguadigest_vocabulary"),
               let vocab = try? JSONDecoder().decode([Vocabulary].self, from: data) {
                for v in vocab {
                    try insertVocabulary(v)
                }
                print("  ✅ Migrated \(vocab.count) vocabulary items")
            }

            // Migrate categories
            if let data = defaults.data(forKey: "linguadigest_categories"),
               let cats = try? JSONDecoder().decode([VocabularyCategory].self, from: data) {
                for cat in cats {
                    try insertCategory(cat)
                }
                print("  ✅ Migrated \(cats.count) categories")
            }

            // Migrate refresh logs
            if let data = defaults.data(forKey: "linguadigest_refresh_logs"),
               let logs = try? JSONDecoder().decode([RefreshLogEntry].self, from: data) {
                for log in logs {
                    try insertRefreshLog(log)
                }
                print("  ✅ Migrated \(logs.count) refresh logs")
            }

            try db?.execute("INSERT OR REPLACE INTO app_meta (key, value) VALUES ('data_version', '1')")
        }

        // Only after a successful commit, drop the legacy UserDefaults payloads
        // so data is not duplicated in both stores.
        for key in legacyKeys {
            defaults.removeObject(forKey: key)
        }
        print("✅ Migration complete")
    }

    // MARK: - Category Initialization

    private func initializeCategories() {
        let stored = fetchAllCategories()
        if stored.isEmpty {
            for cat in VocabularyCategory.defaultCategories {
                try? insertCategory(cat)
            }
        }
    }

    // MARK: - Row Mapper Helpers

    func optionalString(_ value: Any?) -> String? {
        guard let string = value as? String, string != "nil", !string.isEmpty else { return nil }
        return string
    }
}
