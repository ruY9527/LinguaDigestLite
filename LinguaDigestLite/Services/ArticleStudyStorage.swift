//
//  ArticleStudyStorage.swift
//  LinguaDigestLite
//
//  P3-02: 段落级双语对照 & AI 全文导读 SQLite 本地缓存
//

import Foundation

/// P3-02: AI 全文导读推荐核心词
struct ArticleKeyWord: Codable, Identifiable, Equatable {
    var id: String { word.lowercased() }
    let word: String
    let meaning: String
    let example: String?
}

/// P3-02: AI 全文导读缓存模型
struct ArticleAISummary: Codable, Equatable {
    let articleId: UUID
    let summaryText: String
    let keyPoints: [String]
    let keyWords: [ArticleKeyWord]
    let updatedAt: Date
}

/// P3-02: 段落译文与 AI 全文导读 SQLite 持久化扩展
extension DatabaseManager {

    /// 读取文章已缓存的所有段落译文（key: paragraphIndex）
    func fetchParagraphTranslations(articleId: UUID) -> [Int: String] {
        guard let rows = try? db?.query(
            "SELECT paragraphIndex, translation FROM article_paragraph_translations WHERE articleId = ?",
            params: [articleId.uuidString]
        ) else { return [:] }

        var result: [Int: String] = [:]
        for row in rows {
            if let idx = row["paragraphIndex"] as? Int64,
               let text = row["translation"] as? String,
               !text.isEmpty {
                result[Int(idx)] = text
            }
        }
        return result
    }

    /// 保存单段译文
    func saveParagraphTranslation(
        articleId: UUID,
        paragraphIndex: Int,
        sourceHash: String,
        translation: String
    ) {
        _ = try? db?.execute("""
            INSERT OR REPLACE INTO article_paragraph_translations
            (articleId, paragraphIndex, sourceHash, translation, updatedAt)
            VALUES (?, ?, ?, ?, ?)
        """, params: [
            articleId.uuidString,
            paragraphIndex,
            sourceHash,
            translation,
            Date().timeIntervalSince1970
        ])
    }

    /// 批量保存多段译文（单事务）
    func saveParagraphTranslations(
        articleId: UUID,
        items: [(index: Int, sourceHash: String, translation: String)]
    ) {
        guard !items.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        do {
            try db?.inTransaction {
                for item in items {
                    try db?.execute("""
                        INSERT OR REPLACE INTO article_paragraph_translations
                        (articleId, paragraphIndex, sourceHash, translation, updatedAt)
                        VALUES (?, ?, ?, ?, ?)
                    """, params: [
                        articleId.uuidString,
                        item.index,
                        item.sourceHash,
                        item.translation,
                        now
                    ])
                }
            }
        } catch {
            print("❌ ArticleStudyStorage.saveParagraphTranslations failed: \(error)")
        }
    }

    /// 读取已缓存的 AI 全文导读
    func fetchArticleSummary(articleId: UUID) -> ArticleAISummary? {
        guard let rows = try? db?.query(
            "SELECT summaryText, keyPointsJson, keyWordsJson, updatedAt FROM article_summaries WHERE articleId = ? LIMIT 1",
            params: [articleId.uuidString]
        ), let row = rows.first,
              let summaryText = row["summaryText"] as? String else {
            return nil
        }

        let keyPoints: [String]
        if let json = row["keyPointsJson"] as? String,
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            keyPoints = decoded
        } else {
            keyPoints = []
        }

        let keyWords: [ArticleKeyWord]
        if let json = row["keyWordsJson"] as? String,
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([ArticleKeyWord].self, from: data) {
            keyWords = decoded
        } else {
            keyWords = []
        }

        let updatedAt = (row["updatedAt"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
        return ArticleAISummary(
            articleId: articleId,
            summaryText: summaryText,
            keyPoints: keyPoints,
            keyWords: keyWords,
            updatedAt: updatedAt
        )
    }

    /// 缓存 AI 全文导读
    func saveArticleSummary(_ summary: ArticleAISummary) {
        let keyPointsJson: String
        if let data = try? JSONEncoder().encode(summary.keyPoints),
           let str = String(data: data, encoding: .utf8) {
            keyPointsJson = str
        } else {
            keyPointsJson = "[]"
        }

        let keyWordsJson: String
        if let data = try? JSONEncoder().encode(summary.keyWords),
           let str = String(data: data, encoding: .utf8) {
            keyWordsJson = str
        } else {
            keyWordsJson = "[]"
        }

        _ = try? db?.execute("""
            INSERT OR REPLACE INTO article_summaries
            (articleId, summaryText, keyPointsJson, keyWordsJson, updatedAt)
            VALUES (?, ?, ?, ?, ?)
        """, params: [
            summary.articleId.uuidString,
            summary.summaryText,
            keyPointsJson,
            keyWordsJson,
            summary.updatedAt.timeIntervalSince1970
        ])
    }
}
