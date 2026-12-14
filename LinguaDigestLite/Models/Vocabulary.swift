//
//  Vocabulary.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation

/// 按词性分组的释义
struct PosDefinitions: Codable, Equatable {
    let pos: String
    let definitions: [String]
}

/// 生词模型（简化版，不依赖GRDB）
struct Vocabulary: Identifiable, Codable {
    var id: UUID
    var word: String
    var definition: String?
    var phonetic: String?
    var partOfSpeech: String?
    var exampleSentence: String?
    var articleId: UUID?
    var categoryId: UUID? // 分类ID
    var categoryIds: [UUID] // 多个分类ID
    var contextSnippet: String? // 原文上下文片段
    var nextReviewDate: Date?
    var reviewCount: Int
    var easeFactor: Double // SM-2算法的难度因子
    var interval: Int // 复习间隔（天）
    var addedAt: Date
    var lastReviewedAt: Date?
    var masteredLevel: Int // 0-5 掌握程度
    var groupedDefinitions: [PosDefinitions]? // 按词性分组的多个释义
    var englishDefinition: String? // 英文释义

    init(
        id: UUID = UUID(),
        word: String,
        definition: String? = nil,
        phonetic: String? = nil,
        partOfSpeech: String? = nil,
        exampleSentence: String? = nil,
        articleId: UUID? = nil,
        categoryId: UUID? = nil,
        categoryIds: [UUID] = [],
        contextSnippet: String? = nil,
        nextReviewDate: Date? = nil,
        reviewCount: Int = 0,
        easeFactor: Double = 2.5,
        interval: Int = 0,
        addedAt: Date = Date(),
        lastReviewedAt: Date? = nil,
        masteredLevel: Int = 0,
        groupedDefinitions: [PosDefinitions]? = nil,
        englishDefinition: String? = nil
    ) {
        self.id = id
        self.word = word.lowercased()
        self.definition = definition
        self.phonetic = phonetic
        self.partOfSpeech = partOfSpeech
        self.exampleSentence = exampleSentence
        self.articleId = articleId
        let normalizedCategoryIds = Self.uniqueCategoryIds(from: categoryIds + (categoryId.map { [$0] } ?? []))
        self.categoryIds = normalizedCategoryIds
        self.categoryId = normalizedCategoryIds.first ?? categoryId
        self.contextSnippet = contextSnippet
        self.nextReviewDate = nextReviewDate
        self.reviewCount = reviewCount
        self.easeFactor = easeFactor
        self.interval = interval
        self.addedAt = addedAt
        self.lastReviewedAt = lastReviewedAt
        self.masteredLevel = masteredLevel
        self.groupedDefinitions = groupedDefinitions
        self.englishDefinition = englishDefinition
    }
}

extension Vocabulary {
    private static func uniqueCategoryIds(from categoryIds: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return categoryIds.filter { seen.insert($0).inserted }
    }

    func belongs(to categoryId: UUID) -> Bool {
        categoryIds.contains(categoryId) || self.categoryId == categoryId
    }
}

// MARK: - SRS（间隔重复）算法
extension Vocabulary {
    /// 更新复习进度（基于SM-2算法）
    /// - Parameter quality: 复习质量评分 (0-5)
    mutating func updateReview(quality: Int) {
        let q = max(0, min(5, quality))

        // 更新难度因子（SM-2 标准公式）
        easeFactor = max(1.3, easeFactor + 0.1 - Double(5 - q) * (0.08 + Double(5 - q) * 0.02))

        // 计算新间隔：
        // 遗忘（q<3）将 interval 归零，下次答对从 1 天重新开始；
        // 这样答错后重新答对的序列为 1 -> 6 -> 6*EF，而不是错误地跳到 6*EF。
        if q < 3 {
            interval = 0
            masteredLevel = max(0, masteredLevel - 1)
        } else {
            if interval == 0 {
                interval = 1
            } else if interval == 1 {
                interval = 6
            } else {
                interval = max(1, Int(round(Double(interval) * easeFactor)))
            }

            // 掌握程度：首次答对至少进入 2（学习中）；间隔达到 6 天且评分 ≥ 4 时先进入 4（熟悉），
            // 已熟悉后再次高质量答对升级到 5（已掌握），使 0~5 五级均可达。
            if q >= 4 && interval >= 6 {
                masteredLevel = masteredLevel >= 4 ? 5 : 4
            } else if q >= 4 {
                masteredLevel = min(4, max(masteredLevel + 1, 2))
            } else {
                masteredLevel = max(masteredLevel, 2)
            }
        }

        // interval == 0 表示当天需重学；nextReviewDate 保持为当前时间。
        nextReviewDate = Calendar.current.date(byAdding: .day, value: interval, to: Date())
        reviewCount += 1
        lastReviewedAt = Date()
    }

    /// 是否需要今天复习
    var needsReviewToday: Bool {
        guard let nextReview = nextReviewDate else {
            return true // 新词需要复习
        }
        return nextReview <= Date()
    }

    /// P2-02: 共享 Formatter，避免每次渲染重建
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    /// 获取下一次复习的相对时间描述
    var nextReviewDescription: String {
        guard let nextReview = nextReviewDate else {
            return L("mastery.notStarted")
        }

        return Self.relativeFormatter.localizedString(for: nextReview, relativeTo: Date())
    }

    /// 格式化的掌握程度描述
    var masteredLevelDescription: String {
        switch masteredLevel {
        case 0: return L("mastery.unlearned")
        case 1: return L("mastery.poor")
        case 2: return L("mastery.learning")
        case 3: return L("mastery.familiar")
        case 4: return L("mastery.proficient")
        case 5: return L("mastery.mastered")
        default: return L("mastery.unknown")
        }
    }
}
