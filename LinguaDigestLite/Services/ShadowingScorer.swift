//
//  ShadowingScorer.swift
//  LinguaDigestLite
//
//  P3-05: 跟读语音识别逐词对齐与评分（纯 Swift 算法，零 UI 依赖）
//

import Foundation

/// 单个原句词的比对状态
struct ShadowingWordDiff: Identifiable, Equatable {
    let id: Int
    let displayWord: String
    let normalizedWord: String
    let isMatched: Bool
}

/// 跟读综合评分结果
struct ShadowingScoreResult: Equatable {
    let accuracyScore: Int
    let matchedCount: Int
    let totalCount: Int
    let estimatedWPM: Int
    let wordDiffs: [ShadowingWordDiff]
    let recognizedText: String
}

/// P3-05: 基于动态规划 LCS 的跟读逐词比对打分器
enum ShadowingScorer {

    private static let contractionMap: [String: [String]] = [
        "don't": ["do", "not"],
        "doesn't": ["does", "not"],
        "didn't": ["did", "not"],
        "can't": ["cannot"],
        "won't": ["will", "not"],
        "isn't": ["is", "not"],
        "aren't": ["are", "not"],
        "wasn't": ["was", "not"],
        "weren't": ["were", "not"],
        "i'm": ["i", "am"],
        "you're": ["you", "are"],
        "we're": ["we", "are"],
        "they're": ["they", "are"],
        "it's": ["it", "is"],
        "that's": ["that", "is"],
        "i've": ["i", "have"],
        "you've": ["you", "have"],
        "we've": ["we", "have"],
        "they've": ["they", "have"],
        "i'll": ["i", "will"],
        "you'll": ["you", "will"],
        "he's": ["he", "is"],
        "she's": ["she", "is"]
    ]

    /// 计算原句与转写文本的逐词匹配结果、准确度（0–100）及语速（WPM）
    static func score(
        referenceText: String,
        recognizedText: String,
        durationSeconds: TimeInterval
    ) -> ShadowingScoreResult {
        let rawRefTokens = referenceText
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { !normalizeToken($0).isEmpty }

        guard !rawRefTokens.isEmpty else {
            return ShadowingScoreResult(
                accuracyScore: 0,
                matchedCount: 0,
                totalCount: 0,
                estimatedWPM: 0,
                wordDiffs: [],
                recognizedText: recognizedText
            )
        }

        let refNorms = rawRefTokens.map { normalizeToken($0) }
        let recNorms = expandTokens(recognizedText)
        let refExpandedForMatch = refNorms.map { contractionMap[$0]?.first ?? $0 }

        // 动态规划求 LCS 长度表
        let m = refExpandedForMatch.count
        let n = recNorms.count
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)

        if m > 0 && n > 0 {
            for i in 1...m {
                for j in 1...n {
                    if refExpandedForMatch[i - 1] == recNorms[j - 1] || refNorms[i - 1] == recNorms[j - 1] {
                        dp[i][j] = dp[i - 1][j - 1] + 1
                    } else {
                        dp[i][j] = max(dp[i - 1][j], dp[i][j - 1])
                    }
                }
            }
        }

        // 回溯标记原句中命中的索引
        var matchedIndices = Set<Int>()
        var i = m
        var j = n
        while i > 0 && j > 0 {
            if refExpandedForMatch[i - 1] == recNorms[j - 1] || refNorms[i - 1] == recNorms[j - 1] {
                matchedIndices.insert(i - 1)
                i -= 1
                j -= 1
            } else if dp[i - 1][j] >= dp[i][j - 1] {
                i -= 1
            } else {
                j -= 1
            }
        }

        var diffs: [ShadowingWordDiff] = []
        diffs.reserveCapacity(m)
        for idx in 0..<m {
            diffs.append(ShadowingWordDiff(
                id: idx,
                displayWord: rawRefTokens[idx],
                normalizedWord: refNorms[idx],
                isMatched: matchedIndices.contains(idx)
            ))
        }

        let matchedCount = matchedIndices.count
        let accuracy = Int((Double(matchedCount) / Double(m) * 100.0).rounded())
        let spokenCount = max(recNorms.count, matchedCount)
        let wpm: Int
        if durationSeconds >= 1.0 && spokenCount > 0 {
            wpm = Int((Double(spokenCount) / (durationSeconds / 60.0)).rounded())
        } else {
            wpm = 0
        }

        return ShadowingScoreResult(
            accuracyScore: max(0, min(100, accuracy)),
            matchedCount: matchedCount,
            totalCount: m,
            estimatedWPM: wpm,
            wordDiffs: diffs,
            recognizedText: recognizedText
        )
    }

    /// 归一化单个英文词（小写、去首尾标点、统一智能撇号）
    static func normalizeToken(_ token: String) -> String {
        let unified = token
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'"))
        let scalars = unified.unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
    }

    private static func expandTokens(_ text: String) -> [String] {
        var result: [String] = []
        let parts = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        for part in parts {
            let norm = normalizeToken(String(part))
            guard !norm.isEmpty else { continue }
            if let expanded = contractionMap[norm] {
                result.append(contentsOf: expanded)
            } else {
                result.append(norm)
            }
        }
        return result
    }
}
