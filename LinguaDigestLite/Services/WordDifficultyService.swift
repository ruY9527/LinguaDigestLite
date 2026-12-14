//
//  WordDifficultyService.swift
//  LinguaDigestLite
//
//  P0-01：智能生词高亮的词频/考纲分级查询层。
//  以 ECDICT 的 frq / bnc / oxford / collins / tag 为数据基础，
//  结合用户在设置页选择的 VocabularyLevel（已知词阈值）判断单词是否超纲。
//

import Foundation

/// 单个单词的分级信息（来自 ECDICT 原始词频字段）
struct WordDifficultyInfo {
    let word: String
    let frq: Int
    let bnc: Int
    let oxford: Int
    let collins: Int
    let tag: String?

    /// 该考纲标签是否包含指定标记（ECDICT tag 以空格分隔，如 "cet4 cet6 ky zk"）
    private func hasTag(_ markers: [String]) -> Bool {
        guard let tag else { return false }
        let parts = tag.split(whereSeparator: { $0 == " " || $0 == "/" || $0 == "," })
            .map { String($0).lowercased() }
        return parts.contains { candidate in
            markers.contains { marker in candidate == marker || candidate.hasPrefix(marker) }
        }
    }

    /// 词频是否落在 (0, max] 区间；frq==0 表示 ECDICT 未提供词频，不视为已知。
    private func frequency(_ value: Int, within max: Int) -> Bool {
        value > 0 && value <= max
    }

    /// 依据用户等级判断该词是否“超出已知范围”（需要高亮）。
    /// 严格保证单调性：等级越高，已知词集合严格扩大，高亮单调减少。
    func isAboveLevel(_ level: VocabularyLevel) -> Bool {
        switch level {
        case .beginner:
            // 仅保留最基础高频词（frq<=1000 或 bnc<=1000），其余高亮
            return !(frequency(frq, within: 1000) || frequency(bnc, within: 1000))

        case .elementary:
            // 包含 beginner + frq<=2000 或含中考 zk 视为已知
            return !(frequency(frq, within: 2000) || frequency(bnc, within: 1000) || hasTag(["zk"]))

        case .intermediate:
            // 包含 elementary + oxford==1 或 frq<=3500 或含 zk/gk/cet4 视为已知
            return !(oxford == 1 || frequency(frq, within: 3500) || frequency(bnc, within: 1000) || hasTag(["zk", "gk", "cet4"]))

        case .advanced:
            // 包含 intermediate + frq<=6000 或含 zk/gk/cet4/cet6 视为已知
            return !(oxford == 1 || frequency(frq, within: 6000) || frequency(bnc, within: 1000) || hasTag(["zk", "gk", "cet4", "cet6"]))

        case .expert:
            // 包含 advanced + ky；仅高亮非常规考纲的极低频词
            let knownByRegular = oxford == 1 || frequency(frq, within: 10000) || frequency(bnc, within: 1000)
                || hasTag(["zk", "gk", "cet4", "cet6", "ky"])
            if knownByRegular { return false }
            return frq > 10000 || collins <= 1
        }
    }

    /// 由 ECDICT 原始记录构造分级信息
    init(record: WordFrequencyRecord) {
        self.word = record.word
        self.frq = record.frq
        self.bnc = record.bnc
        self.oxford = record.oxford
        self.collins = record.collins
        self.tag = record.tag
    }
}

/// P0-01：词频分级服务（内存缓存 + 生词本未掌握词集合）
final class WordDifficultyService {
    static let shared = WordDifficultyService()

    /// ECDICT 分级结果缓存：单词 -> 分级信息。词频数据稳定，一旦取到长期复用。
    private var infoCache: [String: WordDifficultyInfo] = [:]
    /// 缓存保护锁：批量分析在后台任务执行，缓存读写需串行化。
    private let cacheLock = NSLock()

    /// 生词本中尚未精通（masteredLevel < 4）的单词缓存
    private var cachedUnmasteredWords: Set<String> = []
    /// 生词本缓存是否有效
    private var unmasteredWordsDirty = true
    /// 生词本缓存代次，用于消除并发 invalidate 引起的 TOCTOU 竞态
    private var unmasteredWordsGeneration: UInt64 = 0

    private init() {}

    /// 批量查询单词分级信息。命中缓存的单词不重复查库。
    /// - Parameter words: 待查询单词（大小写不敏感）
    /// - Returns: 命中词典的单词 -> 分级信息
    func batchQueryWordLevels(words: Set<String>) -> [String: WordDifficultyInfo] {
        let normalized = Set(words.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })
        guard !normalized.isEmpty else { return [:] }

        // 1. 先取缓存
        var result: [String: WordDifficultyInfo] = [:]
        var missing = Set<String>()
        cacheLock.lock()
        for word in normalized {
            if let cached = infoCache[word] {
                result[word] = cached
            } else {
                missing.insert(word)
            }
        }
        cacheLock.unlock()

        // 2. 未命中的一次性批量查库
        if !missing.isEmpty {
            let records = DictionaryDatabaseManager.shared.batchQueryWordFrequency(words: missing)
            var newInfos: [String: WordDifficultyInfo] = [:]
            for (word, record) in records {
                let info = WordDifficultyInfo(record: record)
                result[word] = info
                newInfos[word] = info
            }
            // 词典中不存在的单词也写入缓存（空结果用占位避免反复查库）
            // 这里仅缓存命中项；未命中项数量有限且分析不频繁，可接受重复查询。
            if !newInfos.isEmpty {
                cacheLock.lock()
                for (word, info) in newInfos {
                    infoCache[word] = info
                }
                cacheLock.unlock()
            }
        }

        return result
    }

    /// 生词本中尚未精通（masteredLevel < 4）的单词集合。
    /// 走 DatabaseManager.shared.db（内部递归锁），结果缓存，加入生词本后需调用 invalidateSavedWords()。
    func unmasteredSavedWords() -> Set<String> {
        cacheLock.lock()
        let dirty = unmasteredWordsDirty
        let cached = cachedUnmasteredWords
        let gen = unmasteredWordsGeneration
        cacheLock.unlock()
        if !dirty { return cached }

        guard let db = DatabaseManager.shared.db,
              let rows = try? db.query(
                "SELECT DISTINCT lower(word) AS word FROM vocabulary WHERE masteredLevel < 4"
              ) else {
            return cached
        }

        var words: Set<String> = []
        for row in rows {
            if let word = row["word"] as? String, !word.isEmpty {
                words.insert(word.lowercased())
            }
        }

        cacheLock.lock()
        if unmasteredWordsGeneration == gen {
            cachedUnmasteredWords = words
            unmasteredWordsDirty = false
        }
        cacheLock.unlock()
        return words
    }

    /// 生词本发生变化后调用，使未掌握词缓存失效并重新分析高亮。
    func invalidateSavedWords() {
        cacheLock.lock()
        unmasteredWordsGeneration &+= 1
        unmasteredWordsDirty = true
        cacheLock.unlock()
    }
}
