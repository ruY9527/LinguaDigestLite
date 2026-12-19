import Foundation

/// Vocabulary CRUD 操作扩展
extension DatabaseManager {

    func insertVocabulary(_ vocab: Vocabulary) throws {
        let groupedJSON: String?
        if let grouped = vocab.groupedDefinitions, let data = try? JSONEncoder().encode(grouped) {
            groupedJSON = String(data: data, encoding: .utf8)
        } else {
            groupedJSON = nil
        }

        let normalizedCategoryIds = uniqueCategoryIds(from: vocab.categoryIds + (vocab.categoryId.map { [$0] } ?? []))
        let categoryIdsJSON: String?
        if let data = try? JSONEncoder().encode(normalizedCategoryIds.map(\.uuidString)) {
            categoryIdsJSON = String(data: data, encoding: .utf8)
        } else {
            categoryIdsJSON = nil
        }

        let contextHistoryJSON: String?
        if !vocab.contextHistory.isEmpty, let data = try? JSONEncoder().encode(vocab.contextHistory) {
            contextHistoryJSON = String(data: data, encoding: .utf8)
        } else {
            contextHistoryJSON = nil
        }

        try db?.execute("""
            INSERT OR REPLACE INTO vocabulary
            (id, word, definition, phonetic, partOfSpeech, contextSnippet, exampleSentence,
             articleId, categoryId, categoryIds, englishDefinition, groupedDefinitions, masteredLevel,
             nextReviewDate, addedAt, lastReviewedAt, reviewCount, easeFactor, interval, contextHistoryJson)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, params: [
            vocab.id.uuidString, vocab.word, vocab.definition as Any,
            vocab.phonetic as Any, vocab.partOfSpeech as Any,
            vocab.contextSnippet as Any, vocab.exampleSentence as Any,
            vocab.articleId?.uuidString as Any, normalizedCategoryIds.first?.uuidString as Any, categoryIdsJSON as Any,
            vocab.englishDefinition as Any, groupedJSON as Any,
            vocab.masteredLevel,
            vocab.nextReviewDate?.timeIntervalSince1970 as Any,
            vocab.addedAt.timeIntervalSince1970,
            vocab.lastReviewedAt?.timeIntervalSince1970 as Any,
            vocab.reviewCount, vocab.easeFactor, vocab.interval,
            contextHistoryJSON as Any
        ])
    }

    func fetchAllVocabulary() -> [Vocabulary] {
        guard let rows = try? db?.query("SELECT * FROM vocabulary ORDER BY addedAt DESC") else { return [] }
        return rows.compactMap(vocabularyFromRow)
    }

    func fetchVocabulary(for categoryId: UUID?) -> [Vocabulary] {
        let allVocabulary = fetchAllVocabulary()
        guard let categoryId else { return allVocabulary }
        return allVocabulary.filter { $0.belongs(to: categoryId) }
    }

    func fetchTodayReviewVocabulary(for categoryId: UUID? = nil) -> [Vocabulary] {
        let now = Date().timeIntervalSince1970
        let sql = "SELECT * FROM vocabulary WHERE nextReviewDate IS NULL OR nextReviewDate <= ? ORDER BY addedAt DESC"
        let params: [Any] = [now]
        guard let rows = try? db?.query(sql, params: params) else { return [] }
        let dueVocabulary = rows.compactMap(vocabularyFromRow)
        guard let categoryId else { return dueVocabulary }
        return dueVocabulary.filter { $0.belongs(to: categoryId) }
    }

    func searchVocabulary(_ word: String) -> Vocabulary? {
        guard let rows = try? db?.query(
            "SELECT * FROM vocabulary WHERE LOWER(word) = ? LIMIT 1",
            params: [word.lowercased()]
        ) else { return nil }
        return rows.compactMap(vocabularyFromRow).first
    }

    @discardableResult
    func addVocabulary(_ vocabulary: Vocabulary) -> Vocabulary {
        let resolvedArticleTitle = vocabulary.articleId.flatMap { fetchArticle(by: $0)?.title }

        if let existing = searchVocabulary(vocabulary.word) {
            var updated = existing
            if let def = vocabulary.definition, !def.isEmpty { updated.definition = def }
            if updated.partOfSpeech == nil || updated.partOfSpeech?.isEmpty == true,
               let pos = vocabulary.partOfSpeech, !pos.isEmpty { updated.partOfSpeech = pos }
            if updated.phonetic == nil || updated.phonetic?.isEmpty == true,
               let ph = vocabulary.phonetic, !ph.isEmpty { updated.phonetic = ph }
            if updated.exampleSentence == nil,
               let ex = vocabulary.exampleSentence, !ex.isEmpty { updated.exampleSentence = ex }
            // P3-04: 一词多语境聚合，保留同词在不同外刊中的全部真实语境
            updated.appendContext(
                vocabulary.contextSnippet,
                articleId: vocabulary.articleId,
                articleTitle: resolvedArticleTitle
            )
            updated.categoryIds = uniqueCategoryIds(from: updated.categoryIds + vocabulary.categoryIds + (vocabulary.categoryId.map { [$0] } ?? []))
            updated.categoryId = updated.categoryIds.first
            if let grouped = vocabulary.groupedDefinitions, !grouped.isEmpty { updated.groupedDefinitions = grouped }
            if let engDef = vocabulary.englishDefinition, !engDef.isEmpty { updated.englishDefinition = engDef }
            try? insertVocabulary(updated)
            notifyVocabularyDidChange()
            return updated
        }

        var vocab = vocabulary
        vocab.word = vocabulary.word.lowercased()
        if vocab.contextHistory.isEmpty {
            vocab.appendContext(
                vocab.contextSnippet,
                articleId: vocab.articleId,
                articleTitle: resolvedArticleTitle
            )
        }
        try? insertVocabulary(vocab)
        notifyVocabularyDidChange()
        return vocab
    }

    func updateVocabulary(_ vocabulary: Vocabulary) {
        do {
            try insertVocabulary(vocabulary)
        } catch {
            print("❌ DatabaseManager.updateVocabulary failed: \(error)")
        }
        notifyVocabularyDidChange()
    }

    /// P0-06: 单事务静默批量更新，仅在 notify=true 时发通知。
    /// 用于释义补全等后台写入，避免 N 次通知造成主线程反复重载。
    func updateVocabularyBatch(_ items: [Vocabulary], notify: Bool = false) {
        guard !items.isEmpty else { return }
        do {
            try db?.inTransaction {
                for item in items {
                    try insertVocabulary(item)
                }
            }
        } catch {
            print("❌ DatabaseManager.updateVocabularyBatch failed: \(error)")
        }
        if notify {
            notifyVocabularyDidChange()
        }
    }

    func updateVocabularyCategory(_ vocabulary: Vocabulary, categoryId: UUID?) {
        var updatedVocabulary = vocabulary
        updatedVocabulary.categoryIds = categoryId.map { [$0] } ?? []
        updatedVocabulary.categoryId = categoryId
        updateVocabulary(updatedVocabulary)
    }

    func deleteVocabulary(_ vocabulary: Vocabulary) {
        _ = try? db?.execute("DELETE FROM vocabulary WHERE id = ?", params: [vocabulary.id.uuidString])
        notifyVocabularyDidChange()
    }

    func vocabularyCount(for categoryId: UUID? = nil) -> Int {
        if categoryId == nil {
            let rows = try? db?.query("SELECT COUNT(*) as cnt FROM vocabulary")
            return Int(rows?.first?["cnt"] as? Int64 ?? 0)
        }
        return fetchAllVocabulary().filter { $0.belongs(to: categoryId!) }.count
    }

    func masteredVocabularyCount(for categoryId: UUID? = nil) -> Int {
        if categoryId == nil {
            let rows = try? db?.query("SELECT COUNT(*) as cnt FROM vocabulary WHERE masteredLevel >= 4")
            return Int(rows?.first?["cnt"] as? Int64 ?? 0)
        }
        return fetchAllVocabulary().filter { $0.masteredLevel >= 4 && $0.belongs(to: categoryId!) }.count
    }

    private func vocabularyFromRow(_ row: [String: Any]) -> Vocabulary? {
        guard let idStr = row["id"] as? String, let id = UUID(uuidString: idStr),
              let word = row["word"] as? String else { return nil }

        let groupedDefs: [PosDefinitions]?
        if let jsonStr = row["groupedDefinitions"] as? String,
           let data = jsonStr.data(using: .utf8) {
            groupedDefs = try? JSONDecoder().decode([PosDefinitions].self, from: data)
        } else {
            groupedDefs = nil
        }

        let legacyCategoryId = (row["categoryId"] as? String).flatMap(UUID.init)
        let decodedCategoryIds: [UUID]
        if let jsonStr = row["categoryIds"] as? String,
           let data = jsonStr.data(using: .utf8),
           let rawIds = try? JSONDecoder().decode([String].self, from: data) {
            decodedCategoryIds = rawIds.compactMap(UUID.init)
        } else if let legacyCategoryId {
            decodedCategoryIds = [legacyCategoryId]
        } else {
            decodedCategoryIds = []
        }

        let decodedContextHistory: [VocabularyContextItem]
        if let jsonStr = row["contextHistoryJson"] as? String,
           let data = jsonStr.data(using: .utf8),
           let items = try? JSONDecoder().decode([VocabularyContextItem].self, from: data) {
            decodedContextHistory = items
        } else {
            decodedContextHistory = []
        }

        return Vocabulary(
            id: id,
            word: word,
            definition: row["definition"] as? String,
            phonetic: row["phonetic"] as? String,
            partOfSpeech: row["partOfSpeech"] as? String,
            exampleSentence: row["exampleSentence"] as? String,
            articleId: (row["articleId"] as? String).flatMap(UUID.init),
            categoryId: decodedCategoryIds.first ?? legacyCategoryId,
            categoryIds: decodedCategoryIds,
            contextSnippet: row["contextSnippet"] as? String,
            nextReviewDate: (row["nextReviewDate"] as? Double).map(Date.init(timeIntervalSince1970:)),
            reviewCount: Int(row["reviewCount"] as? Int64 ?? 0),
            easeFactor: row["easeFactor"] as? Double ?? 2.5,
            interval: Int(row["interval"] as? Int64 ?? 0),
            addedAt: (row["addedAt"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date(),
            lastReviewedAt: (row["lastReviewedAt"] as? Double).map(Date.init(timeIntervalSince1970:)),
            masteredLevel: Int(row["masteredLevel"] as? Int64 ?? 0),
            groupedDefinitions: groupedDefs,
            englishDefinition: row["englishDefinition"] as? String,
            contextHistory: decodedContextHistory
        )
    }

    func notifyVocabularyDidChange() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .vocabularyDidChange, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .vocabularyDidChange, object: nil)
            }
        }
    }
}
