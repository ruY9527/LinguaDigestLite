//
//  DictionaryDatabaseManager.swift
//  LinguaDigestLite
//
//  词典数据库管理服务 - 基于 ECDICT 开源词库
//

import Foundation
import SQLite3

/// ECDICT 原始词频 / 考纲数据（供智能生词高亮批量查询使用）
struct WordFrequencyRecord {
    let word: String
    let oxford: Int
    let collins: Int
    let frq: Int
    let bnc: Int
    let tag: String?
}

/// 词典数据库管理服务
class DictionaryDatabaseManager {
    static let shared = DictionaryDatabaseManager()

    /// P0-03: SQLITE_TRANSIENT tells SQLite to copy the bound bytes before
    /// sqlite3_step, so the temporary NSString bridge can never dangle.
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// P0-03: all access to ecdictDb/customDb is serialized through this queue.
    /// Public entry points wrap their work in `dbQueue.sync`; private
    /// `...Unlocked` helpers never touch the queue and may call each other
    /// freely without re-entrant deadlock.
    private let dbQueue = DispatchQueue(label: "com.linguadigest.dictdb.queue")

    /// ECDICT 数据库是否已就绪
    private(set) var isInitialized: Bool = false

    /// 词条总数（后台异步计算，不阻塞冷启动）
    private var _entryCount: Int = 0
    var entryCount: Int {
        dbQueue.sync { _entryCount }
    }

    /// ECDICT 数据库路径
    private let ecdictDbPath: String

    /// ECDICT 数据库连接
    private var ecdictDb: OpaquePointer?

    /// 自定义词条数据库路径
    private let customDbPath: String

    /// 自定义词条数据库连接
    private var customDb: OpaquePointer?

    // MARK: - 初始化

    private init() {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        ecdictDbPath = documentsPath.path + "/ecdict.db"
        customDbPath = documentsPath.path + "/custom_dictionary.db"

        // 复制 ECDICT 从 bundle 到 Documents（首次启动）
        copyECDICTFromBundleIfNeeded()

        // 打开数据库（init 阶段单线程，尚未有并发访问）
        openECDICTDatabase()
        openCustomDatabase()

        isInitialized = ecdictDb != nil
        if isInitialized {
            // 后台异步统计总词条数，避免冷启动时在主线程同步全表扫描 86MB 数据库
            dbQueue.async { [weak self] in
                guard let self else { return }
                self._entryCount = self.ecdictEntryCountUnlocked()
            }
        }
    }

    // MARK: - 通用安全绑定/读取辅助（P0-03）

    /// Bind a string, binding SQL NULL when `value` is nil. Uses SQLITE_TRANSIENT
    /// so the bridged UTF8 buffer is copied before sqlite3_step.
    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        guard let value = value else {
            sqlite3_bind_null(stmt, index)
            return
        }
        sqlite3_bind_text(stmt, index, (value as NSString).utf8String, -1, SQLITE_TRANSIENT)
    }

    /// Read a text column safely; returns nil for SQL NULL instead of feeding a
    /// null pointer into String(cString:).
    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cString)
    }

    private func beginTransaction(_ database: OpaquePointer?) -> Bool {
        guard let database = database else { return false }
        return sqlite3_exec(database, "BEGIN TRANSACTION", nil, nil, nil) == SQLITE_OK
    }

    private func commitTransaction(_ database: OpaquePointer?) {
        guard let database = database else { return }
        sqlite3_exec(database, "COMMIT", nil, nil, nil)
    }

    private func rollbackTransaction(_ database: OpaquePointer?) {
        guard let database = database else { return }
        sqlite3_exec(database, "ROLLBACK", nil, nil, nil)
    }

    // MARK: - 数据库操作

    /// 从 bundle 复制 ECDICT 到 Documents
    private func copyECDICTFromBundleIfNeeded() {
        guard let bundlePath = Bundle.main.path(forResource: "ecdict", ofType: "db") else {
            print("Bundle 中未找到 ecdict.db，请将 ECDICT 数据库文件添加到项目中")
            return
        }

        guard FileManager.default.fileExists(atPath: ecdictDbPath) else {
            do {
                try FileManager.default.copyItem(atPath: bundlePath, toPath: ecdictDbPath)
                print("ECDICT 数据库已从 bundle 复制到 Documents")
            } catch {
                print("复制 ECDICT 数据库失败: \(error)")
            }
            return
        }

        // 使用 O(1) 的 SELECT 1 LIMIT 1 校验表可读性，替代全表 SELECT COUNT(*) 消除冷启动卡顿
        var checkDb: OpaquePointer?
        if sqlite3_open_v2(ecdictDbPath, &checkDb, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
            var stmt: OpaquePointer?
            let valid = sqlite3_prepare_v2(checkDb, "SELECT 1 FROM stardict LIMIT 1", -1, &stmt, nil) == SQLITE_OK
                && sqlite3_step(stmt) == SQLITE_ROW
            sqlite3_finalize(stmt)
            sqlite3_close(checkDb)

            if valid {
                print("ECDICT 数据库已存在于 Documents 且有效")
                return
            }
        } else if let db = checkDb {
            sqlite3_close(db)
        }

        print("Documents 中的 ECDICT 数据库无效，重新复制")
        try? FileManager.default.removeItem(atPath: ecdictDbPath)
        do {
            try FileManager.default.copyItem(atPath: bundlePath, toPath: ecdictDbPath)
            print("ECDICT 数据库已重新复制到 Documents")
        } catch {
            print("重新复制 ECDICT 数据库失败: \(error)")
        }
    }

    /// 打开 ECDICT 数据库
    private func openECDICTDatabase() {
        guard FileManager.default.fileExists(atPath: ecdictDbPath) else {
            print("ECDICT 数据库文件不存在: \(ecdictDbPath)")
            return
        }

        if sqlite3_open(ecdictDbPath, &ecdictDb) == SQLITE_OK {
            print("ECDICT 数据库已打开")
        } else {
            print("无法打开 ECDICT 数据库")
            if let db = ecdictDb {
                sqlite3_close(db)
                ecdictDb = nil
            }
        }
    }

    /// 打开自定义词条数据库
    private func openCustomDatabase() {
        if sqlite3_open(customDbPath, &customDb) == SQLITE_OK {
            sqlite3_exec(customDb, "PRAGMA foreign_keys = ON", nil, nil, nil)
            createCustomTablesIfNeeded()
        } else {
            print("无法打开自定义词条数据库")
            if let db = customDb {
                sqlite3_close(db)
                customDb = nil
            }
        }
    }

    /// 创建自定义词条表
    private func createCustomTablesIfNeeded() {
        guard let database = customDb else { return }

        let createSQL = """
        CREATE TABLE IF NOT EXISTS words (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            word TEXT NOT NULL,
            phonetic TEXT,
            frequency INTEGER DEFAULT 3,
            level TEXT,
            source TEXT DEFAULT 'custom',
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS definitions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            word_id INTEGER NOT NULL,
            pos TEXT,
            definition TEXT NOT NULL,
            example TEXT,
            FOREIGN KEY (word_id) REFERENCES words(id) ON DELETE CASCADE
        );

        CREATE INDEX IF NOT EXISTS idx_words_word ON words(word);
        CREATE INDEX IF NOT EXISTS idx_definitions_word_id ON definitions(word_id);
        CREATE UNIQUE INDEX IF NOT EXISTS idx_words_word_source ON words(word, source);
        """

        if sqlite3_exec(database, createSQL, nil, nil, nil) != SQLITE_OK {
            print("创建自定义词条表失败: \(String(cString: sqlite3_errmsg(database)))")
        }
    }

    // MARK: - ECDICT 状态

    /// ECDICT 是否可用
    var isECDICTAvailable: Bool {
        dbQueue.sync { ecdictDb != nil }
    }

    /// ECDICT 词条数量
    var ecdictEntryCount: Int {
        dbQueue.sync { ecdictEntryCountUnlocked() }
    }

    private func ecdictEntryCountUnlocked() -> Int {
        guard let database = ecdictDb else { return 0 }
        var statement: OpaquePointer?
        let query = "SELECT COUNT(*) FROM stardict"
        if sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) == SQLITE_ROW {
                let count = Int(sqlite3_column_int(statement, 0))
                sqlite3_finalize(statement)
                return count
            }
            sqlite3_finalize(statement)
        }
        return 0
    }

    // MARK: - 批量词频查询（P0-01 智能高亮）

    /// 批量查询 ECDICT 词频/考纲数据，分批 `IN (?, ...)` 以避免 N+1。
    /// 结果按小写规范化后的单词作为 key。全程走 dbQueue 串行化。
    /// - Parameter words: 待查询单词集合（大小写不敏感）。
    /// - Returns: 命中单词 -> 词频记录字典。
    func batchQueryWordFrequency(words: Set<String>) -> [String: WordFrequencyRecord] {
        let normalized = Set(words.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })
        guard !normalized.isEmpty else { return [:] }

        return dbQueue.sync {
            guard let database = ecdictDb else { return [:] }

            var result: [String: WordFrequencyRecord] = [:]
            let allWords = Array(normalized)
            let batchSize = 400 // 远低于 SQLite 变量上限，兼顾语句长度

            var cursor = 0
            while cursor < allWords.count {
                let end = min(cursor + batchSize, allWords.count)
                let slice = Array(allWords[cursor..<end])
                let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
                let sql = "SELECT word, oxford, collins, frq, bnc, tag FROM stardict WHERE word IN (\(placeholders))"

                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(database, sql, -1, &stmt, nil) == SQLITE_OK {
                    for (index, word) in slice.enumerated() {
                        bindText(stmt, Int32(index + 1), word)
                    }
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        guard let word = columnText(stmt, 0) else { continue }
                        let record = WordFrequencyRecord(
                            word: word,
                            oxford: Int(sqlite3_column_int(stmt, 1)),
                            collins: Int(sqlite3_column_int(stmt, 2)),
                            frq: Int(sqlite3_column_int(stmt, 3)),
                            bnc: Int(sqlite3_column_int(stmt, 4)),
                            tag: columnText(stmt, 5)
                        )
                        // 低频词/重复词保留有效词频（>0）中最小的那条，避免无排名（frq==0）覆盖有效排名
                        if let existing = result[word] {
                            if record.frq > 0 && (existing.frq == 0 || record.frq < existing.frq) {
                                result[word] = record
                            }
                        } else {
                            result[word] = record
                        }
                    }
                }
                sqlite3_finalize(stmt)
                cursor = end
            }

            return result
        }
    }

    // MARK: - ECDICT 查询

    /// 从 ECDICT 查询单词（支持一词多义，按词性分组）
    private func queryECDICTUnlocked(word: String) -> [DictionaryEntry] {
        guard let database = ecdictDb else { return [] }

        let normalizedWord = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedWord.isEmpty else { return [] }

        var results: [DictionaryEntry] = []

        let querySQL = "SELECT word, phonetic, definition, translation, pos, collins, oxford, tag, bnc, frq FROM stardict WHERE word = ?"

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(database, querySQL, -1, &stmt, nil) == SQLITE_OK {
            bindText(stmt, 1, normalizedWord)

            while sqlite3_step(stmt) == SQLITE_ROW {
                let entryWord = columnText(stmt, 0) ?? normalizedWord
                let phonetic = columnText(stmt, 1)
                let englishDefRaw = columnText(stmt, 2)
                let translation = columnText(stmt, 3)
                let pos = columnText(stmt, 4)
                let collins = Int(sqlite3_column_int(stmt, 5))
                let tag = columnText(stmt, 7)

                guard let translationText = translation, !translationText.isEmpty else { continue }

                let englishDefinition: String? = englishDefRaw.flatMap { raw in
                    let normalized = raw.replacingOccurrences(of: "\\n", with: "\n")
                    let parts = normalized.components(separatedBy: "\n")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    return parts.isEmpty ? nil : parts.joined(separator: "\n")
                }

                let normalizedTranslation = translationText.replacingOccurrences(of: "\\n", with: "\n")
                let definitions = normalizedTranslation.components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }

                // P0-03: normalize the DB pos field, then prefer the POS
                // extracted from this very definition line. ECDICT's `pos`
                // column is often "" or "n:80/v:20", which used to shadow the
                // accurate per-line value.
                let normalizedDbPos = parseECDICTPrimaryPOS(pos)

                for def in definitions {
                    let (extractedPos, cleanDef) = extractPOSFromDefinition(def)
                    let finalPos = extractedPos ?? normalizedDbPos

                    results.append(DictionaryEntry(
                        word: entryWord,
                        phoneticUS: phonetic,
                        phoneticUK: nil,
                        partOfSpeech: finalPos,
                        definition: cleanDef,
                        definitionSimple: cleanDef,
                        englishDefinition: englishDefinition,
                        example: nil,
                        frequency: collins > 0 ? collins : nil,
                        level: tag
                    ))
                }
            }
            sqlite3_finalize(stmt)
        }

        return results
    }

    /// 解析 ECDICT 的 pos 字段：忽略空串，解析 "n:80/v:20" 取占比最高的主词性
    private func parseECDICTPrimaryPOS(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }

        let posMap: [String: String] = [
            "n": "noun", "noun": "noun",
            "v": "verb", "vt": "verb", "vi": "verb", "verb": "verb",
            "a": "adjective", "adj": "adjective", "adjective": "adjective",
            "ad": "adverb", "adv": "adverb", "adverb": "adverb",
            "prep": "preposition", "conj": "conjunction", "pron": "pronoun",
            "int": "interjection", "det": "determiner", "num": "numeral",
            "art": "article", "aux": "verb"
        ]

        let segments = raw.components(separatedBy: "/")
        var bestPos: String?
        var bestFreq = -1
        for segment in segments {
            let parts = segment.components(separatedBy: ":")
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let freq = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
            if freq > bestFreq, let mapped = posMap[key] {
                bestFreq = freq
                bestPos = mapped
            }
        }

        if bestPos == nil, let mapped = posMap[raw.lowercased()] {
            return mapped
        }
        return bestPos
    }

    /// 从释义文本中提取词性前缀，返回 (词性, 清理后的释义)
    private func extractPOSFromDefinition(_ def: String) -> (pos: String?, cleanDef: String) {
        let trimmed = def.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.hasPrefix("[") {
            if let closeBracket = trimmed.firstIndex(of: "]") {
                let tag = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket])
                let rest = trimmed[trimmed.index(after: closeBracket)...].trimmingCharacters(in: .whitespacesAndNewlines)
                let pos: String
                switch tag {
                case "计": pos = "computer"
                case "医": pos = "medical"
                case "网络": pos = "slang"
                case "电": pos = "electronics"
                case "法律": pos = "legal"
                case "经": pos = "economics"
                case "化": pos = "chemistry"
                case "物": pos = "physics"
                case "数": pos = "math"
                case "生": pos = "biology"
                case "药": pos = "pharmacy"
                default: pos = tag
                }
                return (pos, rest.isEmpty ? trimmed : rest)
            }
        }

        let posPatterns: [(prefix: String, pos: String)] = [
            ("adv.", "adverb"), ("adj.", "adjective"), ("prep.", "preposition"),
            ("conj.", "conjunction"), ("pron.", "pronoun"), ("det.", "determiner"),
            ("int.", "interjection"), ("vt.", "verb"), ("vi.", "verb"),
            ("v.", "verb"), ("n.", "noun"), ("a.", "adjective"),
        ]

        for pattern in posPatterns {
            if trimmed.hasPrefix(pattern.prefix) {
                let rest = trimmed.dropFirst(pattern.prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
                return (pattern.pos, rest)
            }
        }

        return (nil, trimmed)
    }

    // MARK: - 统一查询接口

    /// 自定义词条查询（不含队列，供 queryAllEntries 在同队列内调用）
    private func queryCustomEntriesUnlocked(word: String) -> [DictionaryEntry] {
        guard let database = customDb else { return [] }

        var results: [DictionaryEntry] = []
        let querySQL = """
        SELECT w.word, w.phonetic, w.frequency, w.level, d.pos, d.definition, d.example
        FROM words w
        INNER JOIN definitions d ON d.word_id = w.id
        WHERE w.word = ?
        ORDER BY d.id ASC
        """

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(database, querySQL, -1, &stmt, nil) == SQLITE_OK {
            bindText(stmt, 1, word)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let entryWord = columnText(stmt, 0) ?? word
                let phonetic = columnText(stmt, 1)
                let frequency = Int(sqlite3_column_int(stmt, 2))
                let level = columnText(stmt, 3)
                let pos = columnText(stmt, 4)
                let definition = columnText(stmt, 5) ?? ""
                let example = columnText(stmt, 6)

                results.append(DictionaryEntry(
                    word: entryWord, phoneticUS: phonetic, phoneticUK: nil,
                    partOfSpeech: pos, definition: definition,
                    definitionSimple: definition, example: example,
                    frequency: frequency, level: level
                ))
            }
            sqlite3_finalize(stmt)
        }

        return results
    }

    /// 查询单词的所有释义（自定义词条优先，其次 ECDICT）
    /// P1-08: 自定义词条排在 ECDICT 之前，保证 overwrite 模式真正覆盖——
    /// getDefinition / queryEntry 取 first 时拿到的是用户自定义后的释义。
    func queryAllEntries(word: String) -> [DictionaryEntry] {
        let normalizedWord = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return dbQueue.sync {
            let custom = queryCustomEntriesUnlocked(word: normalizedWord)
            let ecdict = queryECDICTUnlocked(word: normalizedWord)

            var results = custom
            // 与自定义释义完全相同的 ECDICT 条目不再重复展示
            var seenDefinitions: Set<String> = Set(
                custom.compactMap { $0.definition }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            )
            for entry in ecdict {
                if let def = entry.definition,
                   seenDefinitions.contains(def.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    continue
                }
                results.append(entry)
                if let def = entry.definition {
                    seenDefinitions.insert(def.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            return results
        }
    }

    /// 查询单词（兼容旧接口）
    func query(word: String) -> [(pos: String?, definition: String)] {
        let entries = queryAllEntries(word: word)
        return entries.map { (pos: $0.partOfSpeech, definition: $0.definition ?? "") }
    }

    /// 查询单词的单个释义
    func querySingle(word: String) -> (pos: String?, definition: String)? {
        let entries = queryAllEntries(word: word)
        guard let first = entries.first else { return nil }
        return (pos: first.partOfSpeech, definition: first.definition ?? "")
    }

    /// 查询词条详情
    func queryEntry(word: String) -> DictionaryEntry? {
        return queryAllEntries(word: word).first
    }

    /// 检查单词是否存在
    func hasWord(word: String) -> Bool {
        let normalizedWord = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return dbQueue.sync {
            if let database = ecdictDb {
                var statement: OpaquePointer?
                let querySQL = "SELECT 1 FROM stardict WHERE word = ? LIMIT 1"
                if sqlite3_prepare_v2(database, querySQL, -1, &statement, nil) == SQLITE_OK {
                    bindText(statement, 1, normalizedWord)
                    let result = sqlite3_step(statement)
                    sqlite3_finalize(statement)
                    if result == SQLITE_ROW { return true }
                }
            }

            if let database = customDb {
                var statement: OpaquePointer?
                let querySQL = "SELECT 1 FROM words WHERE word = ? LIMIT 1"
                if sqlite3_prepare_v2(database, querySQL, -1, &statement, nil) == SQLITE_OK {
                    bindText(statement, 1, normalizedWord)
                    let result = sqlite3_step(statement)
                    sqlite3_finalize(statement)
                    return result == SQLITE_ROW
                }
            }

            return false
        }
    }

    // MARK: - 自定义词条操作

    /// 插入单条自定义词条（不含事务，供批量导入/更新在同事务内复用）
    @discardableResult
    private func addCustomEntryUnlocked(word: String, phonetic: String?, pos: String?, definition: String, example: String?) -> Bool {
        guard let database = customDb else { return false }

        let normalizedWord = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedWord.isEmpty else { return false }

        var stmt: OpaquePointer?
        let insertSQL = "INSERT OR IGNORE INTO words (word, phonetic, source) VALUES (?, ?, 'custom')"
        guard sqlite3_prepare_v2(database, insertSQL, -1, &stmt, nil) == SQLITE_OK else { return false }
        bindText(stmt, 1, normalizedWord)
        bindText(stmt, 2, phonetic)
        let insertOk = sqlite3_step(stmt) == SQLITE_DONE
        sqlite3_finalize(stmt)
        guard insertOk else { return false }

        var wordId: Int64 = 0
        let selectSQL = "SELECT id FROM words WHERE word = ? AND source = 'custom' LIMIT 1"
        if sqlite3_prepare_v2(database, selectSQL, -1, &stmt, nil) == SQLITE_OK {
            bindText(stmt, 1, normalizedWord)
            if sqlite3_step(stmt) == SQLITE_ROW {
                wordId = sqlite3_column_int64(stmt, 0)
            }
            sqlite3_finalize(stmt)
        }
        guard wordId > 0 else { return false }

        let defSQL = "INSERT INTO definitions (word_id, pos, definition, example) VALUES (?, ?, ?, ?)"
        guard sqlite3_prepare_v2(database, defSQL, -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_int64(stmt, 1, wordId)
        bindText(stmt, 2, pos)
        bindText(stmt, 3, definition)
        bindText(stmt, 4, example)
        let defOk = sqlite3_step(stmt) == SQLITE_DONE
        sqlite3_finalize(stmt)
        return defOk
    }

    /// 添加自定义词条
    @discardableResult
    func addCustomEntry(word: String, phonetic: String?, pos: String?, definition: String, example: String?) -> Bool {
        dbQueue.sync {
            guard let database = customDb else { return false }
            guard beginTransaction(database) else { return false }
            let ok = addCustomEntryUnlocked(
                word: word, phonetic: phonetic, pos: pos,
                definition: definition, example: example
            )
            if ok {
                commitTransaction(database)
            } else {
                rollbackTransaction(database)
            }
            return ok
        }
    }

    /// 更新自定义词条
    @discardableResult
    func updateCustomEntry(word: String, phonetic: String?, pos: String?, definition: String, example: String?) -> Bool {
        dbQueue.sync {
            guard let database = customDb else { return false }
            let normalizedWord = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard beginTransaction(database) else { return false }

            var wordId: Int64 = 0
            var stmt: OpaquePointer?
            let findSQL = "SELECT id FROM words WHERE word = ? AND source = 'custom' LIMIT 1"
            if sqlite3_prepare_v2(database, findSQL, -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, normalizedWord)
                if sqlite3_step(stmt) == SQLITE_ROW {
                    wordId = sqlite3_column_int64(stmt, 0)
                }
                sqlite3_finalize(stmt)
            }

            var ok = true
            if wordId > 0 {
                let delSQL = "DELETE FROM definitions WHERE word_id = ?"
                if sqlite3_prepare_v2(database, delSQL, -1, &stmt, nil) == SQLITE_OK {
                    sqlite3_bind_int64(stmt, 1, wordId)
                    ok = sqlite3_step(stmt) == SQLITE_DONE
                    sqlite3_finalize(stmt)
                } else {
                    ok = false
                }

                if ok {
                    let updateSQL = "UPDATE words SET phonetic = ? WHERE id = ?"
                    if sqlite3_prepare_v2(database, updateSQL, -1, &stmt, nil) == SQLITE_OK {
                        bindText(stmt, 1, phonetic)
                        sqlite3_bind_int64(stmt, 2, wordId)
                        ok = sqlite3_step(stmt) == SQLITE_DONE
                        sqlite3_finalize(stmt)
                    } else {
                        ok = false
                    }
                }

                if ok {
                    let defSQL = "INSERT INTO definitions (word_id, pos, definition, example) VALUES (?, ?, ?, ?)"
                    if sqlite3_prepare_v2(database, defSQL, -1, &stmt, nil) == SQLITE_OK {
                        sqlite3_bind_int64(stmt, 1, wordId)
                        bindText(stmt, 2, pos)
                        bindText(stmt, 3, definition)
                        bindText(stmt, 4, example)
                        ok = sqlite3_step(stmt) == SQLITE_DONE
                        sqlite3_finalize(stmt)
                    } else {
                        ok = false
                    }
                }
            } else {
                // 复用同一事务，避免原本 COMMIT 后再开新事务造成的嵌套/重复提交
                ok = addCustomEntryUnlocked(
                    word: word, phonetic: phonetic, pos: pos,
                    definition: definition, example: example
                )
            }

            if ok {
                commitTransaction(database)
            } else {
                rollbackTransaction(database)
            }
            return ok
        }
    }

    /// 获取自定义词条数量
    func getCustomEntryCount() -> Int {
        dbQueue.sync {
            guard let database = customDb else { return 0 }

            var statement: OpaquePointer?
            let query = "SELECT COUNT(*) FROM words"
            if sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK {
                if sqlite3_step(statement) == SQLITE_ROW {
                    let count = Int(sqlite3_column_int(statement, 0))
                    sqlite3_finalize(statement)
                    return count
                }
                sqlite3_finalize(statement)
            }
            return 0
        }
    }

    /// 清除自定义词条
    func clearCustomEntries() {
        dbQueue.sync {
            guard let database = customDb else { return }
            guard beginTransaction(database) else { return }
            let ok1 = sqlite3_exec(database, "DELETE FROM definitions", nil, nil, nil) == SQLITE_OK
            let ok2 = sqlite3_exec(database, "DELETE FROM words", nil, nil, nil) == SQLITE_OK
            if ok1 && ok2 {
                commitTransaction(database)
            } else {
                rollbackTransaction(database)
            }
        }
    }

    /// 查询所有自定义词条
    func queryAllCustomEntries() -> [DictionaryEntry] {
        dbQueue.sync {
            guard let database = customDb else { return [] }

            var results: [DictionaryEntry] = []
            let querySQL = """
            SELECT w.word, w.phonetic, w.frequency, w.level, d.pos, d.definition, d.example
            FROM words w
            INNER JOIN definitions d ON d.word_id = w.id
            ORDER BY w.word, d.id ASC
            """

            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(database, querySQL, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let entryWord = columnText(stmt, 0) ?? ""
                    let phonetic = columnText(stmt, 1)
                    let frequency = Int(sqlite3_column_int(stmt, 2))
                    let level = columnText(stmt, 3)
                    let pos = columnText(stmt, 4)
                    let definition = columnText(stmt, 5) ?? ""
                    let example = columnText(stmt, 6)

                    results.append(DictionaryEntry(
                        word: entryWord, phoneticUS: phonetic, phoneticUK: nil,
                        partOfSpeech: pos, definition: definition,
                        definitionSimple: definition, example: example,
                        frequency: frequency, level: level
                    ))
                }
                sqlite3_finalize(stmt)
            }

            return results
        }
    }

    /// 批量导入自定义词条（P0-03: 单次事务，不再嵌套 BEGIN/COMMIT）
    func importCustomEntries(_ entries: [DictionaryEntry]) {
        dbQueue.sync {
            guard let database = customDb else { return }
            guard beginTransaction(database) else { return }

            var ok = true
            for entry in entries {
                let added = addCustomEntryUnlocked(
                    word: entry.word,
                    phonetic: entry.phoneticUS,
                    pos: entry.partOfSpeech,
                    definition: entry.definition ?? "",
                    example: entry.example
                )
                if !added {
                    ok = false
                    break
                }
            }

            if ok {
                commitTransaction(database)
            } else {
                rollbackTransaction(database)
            }
        }
    }

    // MARK: - 兼容旧接口

    /// 批量导入词条（兼容旧接口，实际导入到自定义数据库）
    func importEntries(_ entries: [DictionaryEntry], source: String = "custom") {
        importCustomEntries(entries)
    }

    /// 查询所有指定 source 的词条
    func queryAll(source: String) -> [DictionaryEntry] {
        if source == "custom" {
            return queryAllCustomEntries()
        }
        return []
    }

    /// 重新初始化数据库（P0-03: 只重建 customDb，保留 ECDICT 连接）
    func reinitializeDatabase() {
        dbQueue.sync {
            if let db = customDb {
                sqlite3_close(db)
                customDb = nil
            }
            try? FileManager.default.removeItem(atPath: customDbPath)
            openCustomDatabase()
            _entryCount = ecdictEntryCountUnlocked()
        }
    }

    // MARK: - 关闭

    /// 关闭所有数据库
    func closeDatabases() {
        dbQueue.sync {
            if let db = ecdictDb {
                sqlite3_close(db)
                ecdictDb = nil
            }
            if let db = customDb {
                sqlite3_close(db)
                customDb = nil
            }
            isInitialized = false
        }
    }

    /// 获取数据库信息
    func getDatabaseInfo() -> (path: String, totalEntries: Int, ecdictEntries: Int, customEntries: Int) {
        // 不在此处再套 dbQueue.sync，避免与 ecdictEntryCount / getCustomEntryCount 重入
        let ecdictCount = ecdictEntryCount
        let customCount = getCustomEntryCount()
        return (ecdictDbPath, ecdictCount + customCount, ecdictCount, customCount)
    }
}
