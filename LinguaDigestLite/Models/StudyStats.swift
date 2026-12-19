//
//  StudyStats.swift
//  LinguaDigestLite
//
//  P1-02: 学习统计模型
//

import Foundation

/// P1-02: 单日学习聚合数据
struct DayStudyStats: Identifiable, Equatable {
    let dateKey: String
    let readingSeconds: Int
    let wordsRead: Int
    let reviewCount: Int

    var id: String { dateKey }

    var date: Date? {
        Self.dateFormatter.date(from: dateKey)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}

/// P1-02: 生词掌握度分布
struct MasteryDistribution: Equatable {
    let unlearned: Int      // masteredLevel == 0
    let learning: Int       // 1 ... 3
    let familiar: Int       // == 4
    let mastered: Int       // == 5
}

/// P1-02: 学习统计总览
struct StudyStats: Equatable {
    var currentStreak: Int = 0
    var totalReadingSeconds: Int = 0
    var totalArticlesRead: Int = 0
    var totalWordsRead: Int = 0
    var totalReviews: Int = 0
    var mastery: MasteryDistribution = MasteryDistribution(unlearned: 0, learning: 0, familiar: 0, mastered: 0)
    var dailyStats: [DayStudyStats] = []

    /// 词汇精通率（熟悉+精通 / 总数），0...1，空数据返回 0
    var masteryRate: Double {
        let total = mastery.unlearned + mastery.learning + mastery.familiar + mastery.mastered
        guard total > 0 else { return 0 }
        return Double(mastery.familiar + mastery.mastered) / Double(total)
    }

    var hasData: Bool {
        totalReadingSeconds > 0 || totalReviews > 0
    }
}

/// P3-03: 今日学习目标完成进度
struct TodayGoalProgress: Equatable {
    var articlesReadToday: Int = 0
    var reviewWordsToday: Int = 0
    var readingMinutesToday: Int = 0
}
