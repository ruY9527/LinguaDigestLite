//
//  TextHighlightAnalyzer.swift
//  LinguaDigestLite
//
//  P0-01：后台 NLP 分析，产出高亮范围与文章难度摘要。
//  使用 NLTagger 做词形还原，结合 WordDifficultyService 判断超纲词与生词本词。
//

import Foundation
import NaturalLanguage

/// 高亮类型
enum HighlightKind {
    /// 生词本中尚未精通的词（琥珀色下划线）
    case savedVocabulary
    /// 超出用户词汇等级的词（淡蓝点状下划线）
    case aboveLevel
}

/// 单个高亮词：range 相对于阅读器最终渲染的字符串（UTF-16 偏移）
struct HighlightToken {
    let range: NSRange
    let kind: HighlightKind
}

/// 文章难度摘要
struct ArticleDifficultyStats {
    let totalUniqueWords: Int
    let newWordCount: Int
    let savedWordCount: Int
    let difficultyRate: Double
    /// 已本地化的难度标签（如“较难/适中/容易”）
    let levelLabel: String
}

/// 分析结果
struct HighlightAnalysisResult {
    let tokens: [HighlightToken]
    let stats: ArticleDifficultyStats
}

/// P0-01：文本高亮分析器。无状态，调用方在后台任务中调用 `analyze`。
enum TextHighlightAnalyzer {

    /// 常见英文功能词/停用词（长度 >=3，避免把高频虚词当作超纲词高亮）
    private static let stopWords: Set<String> = [
        "the", "and", "for", "are", "but", "not", "you", "your", "with", "this", "that",
        "from", "they", "them", "their", "have", "has", "had", "was", "were", "will",
        "would", "could", "should", "can", "may", "might", "must", "shall", "into", "than",
        "then", "when", "where", "which", "while", "who", "whom", "whose", "what", "why",
        "how", "all", "any", "both", "each", "few", "more", "most", "other", "some", "such",
        "no", "nor", "only", "own", "same", "too", "very", "s", "t", "just", "don", "now",
        "about", "after", "before", "between", "during", "over", "under", "again", "further",
        "once", "here", "there", "because", "through", "above", "below", "up", "down", "out",
        "off", "again", "also", "did", "does", "doing", "been", "being", "get", "got", "one",
        "two", "three", "many", "much", "these", "those", "its", "it's", "he", "she", "his",
        "her", "him", "we", "us", "our", "ours", "you're", "they're", "i'm", "let", "say"
    ]

    /// 分析正文，产出高亮 token 与难度摘要。
    ///
    /// - Note: 该方法为纯计算，建议调用方通过 `Task.detached(priority: .userInitiated)` 在后台执行，
    ///   避免 3000 词长文阻塞主线程。range 基于与 `ArticleReaderTextView.buildFullText()` 完全一致
    ///   的拼接文本，因此可直接用于 attributedString 的属性标注。
    static func analyze(content: String, level: VocabularyLevel) -> HighlightAnalysisResult {
        let displayText = composedText(from: content)
        guard !displayText.isEmpty else {
            return HighlightAnalysisResult(
                tokens: [],
                stats: ArticleDifficultyStats(
                    totalUniqueWords: 0, newWordCount: 0, savedWordCount: 0,
                    difficultyRate: 0, levelLabel: difficultyLabel(for: 0)
                )
            )
        }

        // 1. 用 NLTagger 遍历所有词，收集 lemma + 词性 + 范围
        let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass, .nameType])
        tagger.string = displayText
        let fullRange = displayText.startIndex..<displayText.endIndex
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .omitOther, .joinNames]

        struct Candidate {
            let surface: String
            let lemma: String
            let nsRange: NSRange
        }
        var candidates: [Candidate] = []

        tagger.enumerateTags(in: fullRange, unit: .word, scheme: .lexicalClass, options: options) { lexicalTag, tokenRange in
            guard let lexicalTag else { return true }

            // 过滤专有名词（人名/地名/机构名）与数字
            if let nameTag = tagger.tag(at: tokenRange.lowerBound, unit: .word, scheme: .nameType).0,
               isProperName(nameTag) {
                return true
            }
            if lexicalTag == .number || lexicalTag == .whitespace || lexicalTag == .punctuation {
                return true
            }

            let surface = String(displayText[tokenRange])
            guard surface.count >= 3 else { return true } // 短于 3 字母视为停用词

            // 取词形还原结果，失败则退回原词小写
            let lemmaTag = tagger.tag(at: tokenRange.lowerBound, unit: .word, scheme: .lemma).0
            let rawLemma = lemmaTag?.rawValue ?? surface
            let lemma = rawLemma.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lemma.isEmpty, !stopWords.contains(lemma) else { return true }

            let tokenNSRange = NSRange(tokenRange, in: displayText)
            candidates.append(Candidate(surface: surface.lowercased(), lemma: lemma, nsRange: tokenNSRange))
            return true
        }

        guard !candidates.isEmpty else {
            return HighlightAnalysisResult(
                tokens: [],
                stats: ArticleDifficultyStats(
                    totalUniqueWords: 0, newWordCount: 0, savedWordCount: 0,
                    difficultyRate: 0, levelLabel: difficultyLabel(for: 0)
                )
            )
        }

        // 2. 批量查词频（一次性，避免 N+1）+ 生词本未掌握词
        let uniqueLemmas = Set(candidates.map { $0.lemma })
        let levels = WordDifficultyService.shared.batchQueryWordLevels(words: uniqueLemmas)
        let savedWords = WordDifficultyService.shared.unmasteredSavedWords()

        // 3. 生成高亮 token 与统计
        var tokens: [HighlightToken] = []
        tokens.reserveCapacity(candidates.count)
        var aboveLevelSet = Set<String>()
        var savedHitSet = Set<String>()

        for candidate in candidates {
            if savedWords.contains(candidate.lemma) || savedWords.contains(candidate.surface) {
                tokens.append(HighlightToken(range: candidate.nsRange, kind: .savedVocabulary))
                savedHitSet.insert(candidate.lemma)
            } else if let info = levels[candidate.lemma], info.isAboveLevel(level) {
                tokens.append(HighlightToken(range: candidate.nsRange, kind: .aboveLevel))
                aboveLevelSet.insert(candidate.lemma)
            }
        }

        let uniqueCount = uniqueLemmas.count
        let rate = uniqueCount > 0 ? Double(aboveLevelSet.count) / Double(uniqueCount) : 0

        let stats = ArticleDifficultyStats(
            totalUniqueWords: uniqueCount,
            newWordCount: aboveLevelSet.count,
            savedWordCount: savedHitSet.count,
            difficultyRate: min(1.0, max(0.0, rate)),
            levelLabel: difficultyLabel(for: rate)
        )
        return HighlightAnalysisResult(tokens: tokens, stats: stats)
    }

    /// 与 ArticleReaderTextView.buildFullText() 完全一致的文本拼接，确保 range 对齐。
    /// P0-03: 供朗读分句复用，使 currentSentenceRange 与正文 attributedText 的 UTF-16 偏移一致。
    static func composedText(from content: String) -> String {
        let paragraphs = ArticleReaderTextView.splitIntoParagraphs(content)
        var text = ""
        for (index, paragraph) in paragraphs.enumerated() {
            let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            text += trimmed
            if index < paragraphs.count - 1 {
                text += "\n\n"
            }
        }
        return text
    }

    private static func isProperName(_ tag: NLTag) -> Bool {
        // 用 rawValue 判断，兼容不同 SDK 版本下命名实体 tag 常量差异
        // （personalName / placeName / organizationName / otherName 等均含 "name"）
        let raw = tag.rawValue.lowercased()
        return raw.contains("name") || raw == "personal" || raw == "place" || raw == "organization"
    }

    /// 依据生词率给出已本地化难度标签
    private static func difficultyLabel(for rate: Double) -> String {
        if rate < 0.10 {
            return L("difficulty.easy")
        } else if rate < 0.25 {
            return L("difficulty.medium")
        }
        return L("difficulty.hard")
    }
}
