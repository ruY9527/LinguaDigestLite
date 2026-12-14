-- LinguaDigestLite SQLite Schema
-- Version: 1
-- Description: Local database schema for RSS feed reader app

PRAGMA journal_mode=WAL;
PRAGMA foreign_keys=ON;

-- ============================================================
-- Application metadata (migration version tracking)
-- ============================================================
CREATE TABLE IF NOT EXISTS app_meta (
    key TEXT PRIMARY KEY,
    value TEXT
);

-- ============================================================
-- RSS Feeds
-- ============================================================
CREATE TABLE IF NOT EXISTS feeds (
    id TEXT PRIMARY KEY,                  -- UUID string
    title TEXT NOT NULL,
    link TEXT,
    feedUrl TEXT NOT NULL UNIQUE,
    description TEXT,
    notes TEXT,                           -- User custom notes
    imageUrl TEXT,
    lastUpdated REAL,                     -- Unix timestamp
    isActive INTEGER DEFAULT 1,           -- 1=active, 0=disabled
    isBuiltIn INTEGER DEFAULT 0,          -- 1=built-in feed, 0=user-added
    createdAt REAL,                       -- Unix timestamp
    updateInterval INTEGER DEFAULT 60,    -- Refresh interval in minutes
    etag TEXT,                            -- ETag from last HTTP response
    lastModified TEXT,                    -- Last-Modified header value
    lastRefreshTime REAL,                 -- Actual last refresh timestamp
    consecutiveErrors INTEGER DEFAULT 0   -- Consecutive refresh failure count
);

-- ============================================================
-- Articles
-- ============================================================
CREATE TABLE IF NOT EXISTS articles (
    id TEXT PRIMARY KEY,                  -- UUID string
    feedId TEXT,                          -- FK to feeds.id
    title TEXT NOT NULL,
    link TEXT NOT NULL,                   -- Article URL
    author TEXT,
    summary TEXT,                         -- Short summary/preview
    content TEXT,                         -- Full article content
    htmlContent TEXT,                     -- Raw HTML content
    imageUrl TEXT,
    publishedAt REAL,                     -- Original publish date (Unix timestamp)
    fetchedAt REAL NOT NULL,              -- When article was fetched (Unix timestamp)
    isRead INTEGER DEFAULT 0,            -- 1=read, 0=unread
    isFavorite INTEGER DEFAULT 0,        -- 1=favorited, 0=not
    readingProgress REAL DEFAULT 0.0,    -- 0.0 to 1.0
    FOREIGN KEY (feedId) REFERENCES feeds(id) ON DELETE SET NULL
);

-- Unique index: same article URL in same feed = duplicate
CREATE UNIQUE INDEX IF NOT EXISTS idx_articles_link_feed
    ON articles(link, feedId);

-- Query optimization indexes
CREATE INDEX IF NOT EXISTS idx_articles_feedId ON articles(feedId);
CREATE INDEX IF NOT EXISTS idx_articles_published ON articles(publishedAt);
CREATE INDEX IF NOT EXISTS idx_articles_favorite ON articles(isFavorite);
CREATE INDEX IF NOT EXISTS idx_articles_read ON articles(isRead);

-- ============================================================
-- Vocabulary (words saved by user)
-- ============================================================
CREATE TABLE IF NOT EXISTS vocabulary (
    id TEXT PRIMARY KEY,                  -- UUID string
    word TEXT NOT NULL,                   -- Lowercased word
    definition TEXT,                      -- Chinese definition
    phonetic TEXT,                        -- IPA phonetic notation
    partOfSpeech TEXT,                    -- e.g., noun, verb, adj
    contextSnippet TEXT,                  -- Original context from article
    exampleSentence TEXT,
    articleId TEXT,                       -- FK to articles.id (optional)
    categoryId TEXT,                      -- FK to categories.id (optional)
    categoryIds TEXT,                     -- JSON array of category UUIDs
    englishDefinition TEXT,               -- English definition (from ECDICT)
    groupedDefinitions TEXT,              -- JSON: [{pos, definitions}]
    masteredLevel INTEGER DEFAULT 0,     -- 0-5 mastery level (SM-2)
    nextReviewDate REAL,                  -- Next SRS review date (Unix timestamp)
    addedAt REAL NOT NULL,                -- When word was added (Unix timestamp)
    lastReviewedAt REAL,                  -- Last review timestamp
    reviewCount INTEGER DEFAULT 0,       -- Total review count
    easeFactor REAL DEFAULT 2.5,         -- SM-2 ease factor
    interval INTEGER DEFAULT 0           -- SM-2 interval in days
);

CREATE INDEX IF NOT EXISTS idx_vocab_word ON vocabulary(word);
CREATE INDEX IF NOT EXISTS idx_vocab_category ON vocabulary(categoryId);
CREATE INDEX IF NOT EXISTS idx_vocab_review ON vocabulary(nextReviewDate);

-- ============================================================
-- Vocabulary Categories
-- ============================================================
CREATE TABLE IF NOT EXISTS categories (
    id TEXT PRIMARY KEY,                  -- UUID string
    name TEXT NOT NULL,
    description TEXT,
    color TEXT DEFAULT '#007AFF',         -- Hex color code
    icon TEXT DEFAULT 'folder',           -- SF Symbol name
    createdAt REAL,                       -- Unix timestamp
    isDefault INTEGER DEFAULT 0,         -- 1=default category, 0=user-created
    "order" INTEGER DEFAULT 0            -- Display order
);

-- ============================================================
-- Saved Sentences
-- ============================================================
CREATE TABLE IF NOT EXISTS saved_sentences (
    id TEXT PRIMARY KEY,
    sentence TEXT NOT NULL,
    translation TEXT,
    notes TEXT,
    articleId TEXT,
    articleTitle TEXT,
    paragraphIndex INTEGER,
    charOffset INTEGER,
    categoryIds TEXT,
    savedAt REAL NOT NULL
);

-- ============================================================
-- Refresh Logs
-- ============================================================
CREATE TABLE IF NOT EXISTS refresh_logs (
    id TEXT PRIMARY KEY,                  -- UUID string
    feedId TEXT NOT NULL,                 -- FK to feeds.id
    feedTitle TEXT NOT NULL,              -- Denormalized for display
    isSuccess INTEGER NOT NULL,           -- 1=success, 0=failure
    errorMessage TEXT,
    statusCode INTEGER,                   -- HTTP status code if applicable
    addedCount INTEGER DEFAULT 0,        -- Number of new articles added
    timestamp REAL NOT NULL               -- When refresh occurred (Unix timestamp)
);

CREATE INDEX IF NOT EXISTS idx_logs_feedId ON refresh_logs(feedId);
CREATE INDEX IF NOT EXISTS idx_logs_timestamp ON refresh_logs(timestamp);

-- ============================================================
-- Learning Statistics (P1-02)
-- ============================================================
CREATE TABLE IF NOT EXISTS reading_sessions (
    id TEXT PRIMARY KEY,                  -- UUID string
    articleId TEXT,                       -- FK to articles.id (optional)
    startedAt REAL NOT NULL,              -- Unix timestamp of session start
    durationSeconds INTEGER NOT NULL DEFAULT 0,  -- Valid reading seconds
    wordsRead INTEGER NOT NULL DEFAULT 0, -- Approximate words read
    dateKey TEXT NOT NULL                 -- YYYY-MM-DD (local date)
);

CREATE INDEX IF NOT EXISTS idx_reading_sessions_date ON reading_sessions(dateKey);

CREATE TABLE IF NOT EXISTS review_logs (
    id TEXT PRIMARY KEY,                  -- UUID string
    vocabularyId TEXT,                    -- FK to vocabulary.id (optional)
    quality INTEGER NOT NULL,             -- SM-2 quality 0-5
    reviewedAt REAL NOT NULL,             -- Unix timestamp
    dateKey TEXT NOT NULL                 -- YYYY-MM-DD (local date)
);

CREATE INDEX IF NOT EXISTS idx_review_logs_date ON review_logs(dateKey);

-- ============================================================
-- Cloud Sync Metadata (P2-02)
-- Mirrors DatabaseManager.ensureCloudSyncSchema(). Every synchronisable
-- table carries updatedAt (LWW timestamp) and isDeleted (tombstone).
-- Triggers keep updatedAt fresh without touching existing CRUD call sites.
-- These ALTERs are also run idempotently at app startup by the manager.
-- ============================================================
ALTER TABLE feeds ADD COLUMN updatedAt REAL DEFAULT 0;
ALTER TABLE feeds ADD COLUMN isDeleted INTEGER DEFAULT 0;
CREATE TRIGGER IF NOT EXISTS trg_feeds_sync_updated AFTER UPDATE ON feeds
  WHEN NEW.updatedAt = OLD.updatedAt
  BEGIN UPDATE feeds SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;
CREATE TRIGGER IF NOT EXISTS trg_feeds_sync_inserted AFTER INSERT ON feeds
  WHEN NEW.updatedAt = 0
  BEGIN UPDATE feeds SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;

ALTER TABLE articles ADD COLUMN updatedAt REAL DEFAULT 0;
ALTER TABLE articles ADD COLUMN isDeleted INTEGER DEFAULT 0;
CREATE TRIGGER IF NOT EXISTS trg_articles_sync_updated AFTER UPDATE ON articles
  WHEN NEW.updatedAt = OLD.updatedAt
  BEGIN UPDATE articles SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;
CREATE TRIGGER IF NOT EXISTS trg_articles_sync_inserted AFTER INSERT ON articles
  WHEN NEW.updatedAt = 0
  BEGIN UPDATE articles SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;

ALTER TABLE vocabulary ADD COLUMN updatedAt REAL DEFAULT 0;
ALTER TABLE vocabulary ADD COLUMN isDeleted INTEGER DEFAULT 0;
CREATE TRIGGER IF NOT EXISTS trg_vocabulary_sync_updated AFTER UPDATE ON vocabulary
  WHEN NEW.updatedAt = OLD.updatedAt
  BEGIN UPDATE vocabulary SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;
CREATE TRIGGER IF NOT EXISTS trg_vocabulary_sync_inserted AFTER INSERT ON vocabulary
  WHEN NEW.updatedAt = 0
  BEGIN UPDATE vocabulary SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;

ALTER TABLE categories ADD COLUMN updatedAt REAL DEFAULT 0;
ALTER TABLE categories ADD COLUMN isDeleted INTEGER DEFAULT 0;
CREATE TRIGGER IF NOT EXISTS trg_categories_sync_updated AFTER UPDATE ON categories
  WHEN NEW.updatedAt = OLD.updatedAt
  BEGIN UPDATE categories SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;
CREATE TRIGGER IF NOT EXISTS trg_categories_sync_inserted AFTER INSERT ON categories
  WHEN NEW.updatedAt = 0
  BEGIN UPDATE categories SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;

ALTER TABLE saved_sentences ADD COLUMN updatedAt REAL DEFAULT 0;
ALTER TABLE saved_sentences ADD COLUMN isDeleted INTEGER DEFAULT 0;
CREATE TRIGGER IF NOT EXISTS trg_saved_sentences_sync_updated AFTER UPDATE ON saved_sentences
  WHEN NEW.updatedAt = OLD.updatedAt
  BEGIN UPDATE saved_sentences SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;
CREATE TRIGGER IF NOT EXISTS trg_saved_sentences_sync_inserted AFTER INSERT ON saved_sentences
  WHEN NEW.updatedAt = 0
  BEGIN UPDATE saved_sentences SET updatedAt = julianday('now') * 86400.0 WHERE id = NEW.id; END;

-- ============================================================
-- Article Cleanup Queries (reference)
-- ============================================================
-- Delete read articles older than 30 days (except favorites):
-- DELETE FROM articles WHERE isFavorite = 0 AND isRead = 1
--   AND publishedAt IS NOT NULL AND publishedAt < strftime('%s', 'now', '-30 days');
--
-- Delete unread articles older than 7 days (except favorites):
-- DELETE FROM articles WHERE isFavorite = 0 AND isRead = 0
--   AND publishedAt IS NOT NULL AND publishedAt < strftime('%s', 'now', '-7 days');
--
-- Trim refresh logs to last 300:
-- DELETE FROM refresh_logs WHERE id NOT IN (
--   SELECT id FROM refresh_logs ORDER BY timestamp DESC LIMIT 300
-- );
