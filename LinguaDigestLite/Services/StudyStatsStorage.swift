//
//  StudyStatsStorage.swift
//  LinguaDigestLite
//
//  P1-02: 学习统计数据采集与聚合
//

import Foundation

/// P1-02: 学习统计存储服务
final class StudyStatsStorage {
    static let shared = StudyStatsStorage()
    private let databaseManager = DatabaseManager.shared
    private let formatterLock = NSLock()
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private init() {}

    private func dateKey(for date: Date) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return dateFormatter.string(from: date)
    }

    // MARK: - 写入

    /// 记录一次阅读会话（过滤 <5 秒误触，单次上限 2 小时）
    @discardableResult
    func recordReadingSession(articleId: UUID?, startedAt: Date, wordsRead: Int) -> Bool {
        let elapsed = Date().timeIntervalSince(startedAt)
        guard elapsed >= 5 else { return false }
        let duration = min(Int(elapsed), 2 * 60 * 60)
        do {
            try databaseManager.db?.execute(
                "INSERT INTO reading_sessions (id, articleId, startedAt, durationSeconds, wordsRead, dateKey) VALUES (?, ?, ?, ?, ?, ?)",
                params: [
                    UUID().uuidString,
                    articleId?.uuidString ?? NSNull(),
                    startedAt.timeIntervalSince1970,
                    duration,
                    wordsRead,
                    dateKey(for: startedAt)
                ]
            )
            return true
        } catch {
            print("❌ StudyStatsStorage.recordReadingSession failed: \(error)")
            return false
        }
    }

    /// 记录一次复习评分
    @discardableResult
    func recordReview(vocabularyId: UUID?, quality: Int, at date: Date = Date()) -> Bool {
        do {
            try databaseManager.db?.execute(
                "INSERT INTO review_logs (id, vocabularyId, quality, reviewedAt, dateKey) VALUES (?, ?, ?, ?, ?)",
                params: [
                    UUID().uuidString,
                    vocabularyId?.uuidString ?? NSNull(),
                    quality,
                    date.timeIntervalSince1970,
                    dateKey(for: date)
                ]
            )
            return true
        } catch {
            print("❌ StudyStatsStorage.recordReview failed: \(error)")
            return false
        }
    }

    // MARK: - 聚合

    /// 读取近 N 天每日统计（含零值天，按日期升序）
    func dailyStats(lastDays days: Int) -> [DayStudyStats] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var result: [DayStudyStats] = []
        guard let db = databaseManager.db else { return [] }

        let startDate = calendar.date(byAdding: .day, value: -(max(days, 1) - 1), to: today) ?? today
        let startKey = dateKey(for: startDate)

        let readingRows = (try? db.query(
            "SELECT dateKey, SUM(durationSeconds) AS secs, SUM(wordsRead) AS words FROM reading_sessions WHERE dateKey >= ? GROUP BY dateKey",
            params: [startKey]
        )) ?? []
        let reviewRows = (try? db.query(
            "SELECT dateKey, COUNT(*) AS cnt FROM review_logs WHERE dateKey >= ? GROUP BY dateKey",
            params: [startKey]
        )) ?? []

        var readingMap: [String: (secs: Int, words: Int)] = [:]
        for row in readingRows {
            guard let key = row["dateKey"] as? String else { continue }
            let secs = (row["secs"] as? Int64).map(Int.init) ?? 0
            let words = (row["words"] as? Int64).map(Int.init) ?? 0
            readingMap[key] = (secs, words)
        }
        var reviewMap: [String: Int] = [:]
        for row in reviewRows {
            guard let key = row["dateKey"] as? String else { continue }
            reviewMap[key] = (row["cnt"] as? Int64).map(Int.init) ?? 0
        }

        for offset in stride(from: days - 1, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let key = dateKey(for: date)
            let r = readingMap[key]
            result.append(DayStudyStats(
                dateKey: key,
                readingSeconds: r?.secs ?? 0,
                wordsRead: r?.words ?? 0,
                reviewCount: reviewMap[key] ?? 0
            ))
        }
        return result
    }

    /// 计算当前连续学习天数（今天或昨天有活动起向前累计）
    func currentStreak() -> Int {
        let all = dailyStats(lastDays: 400)
        let todayKey = dateKey(for: Date())
        var index = all.count - 1
        // 今天没活动则从昨天开始算
        if index >= 0, all[index].dateKey == todayKey,
           all[index].readingSeconds == 0, all[index].reviewCount == 0 {
            index -= 1
        }
        var streak = 0
        while index >= 0 {
            let d = all[index]
            if d.readingSeconds > 0 || d.reviewCount > 0 {
                streak += 1
                index -= 1
            } else {
                break
            }
        }
        return streak
    }

    /// 汇总统计（全历史阅读总量、复习总量、文章数与词汇掌握度分布，口径统一）
    func aggregateStats(vocabulary: [Vocabulary]) -> StudyStats {
        var totalSecs = 0
        var totalWords = 0
        var totalReviews = 0
        var articles = 0

        if let rows = try? databaseManager.db?.query("SELECT COALESCE(SUM(durationSeconds), 0) AS secs, COALESCE(SUM(wordsRead), 0) AS words, COUNT(DISTINCT articleId) AS cnt FROM reading_sessions"),
           let row = rows.first {
            totalSecs = (row["secs"] as? Int64).map(Int.init) ?? 0
            totalWords = (row["words"] as? Int64).map(Int.init) ?? 0
            articles = (row["cnt"] as? Int64).map(Int.init) ?? 0
        }
        if let rows = try? databaseManager.db?.query("SELECT COUNT(*) AS cnt FROM review_logs"),
           let cnt = rows.first?["cnt"] as? Int64 {
            totalReviews = Int(cnt)
        }

        var unlearned = 0, learning = 0, familiar = 0, mastered = 0
        for word in vocabulary {
            switch word.masteredLevel {
            case 0: unlearned += 1
            case 1...3: learning += 1
            case 4: familiar += 1
            default: mastered += 1
            }
        }

        return StudyStats(
            currentStreak: currentStreak(),
            totalReadingSeconds: totalSecs,
            totalArticlesRead: articles,
            totalWordsRead: totalWords,
            totalReviews: totalReviews,
            mastery: MasteryDistribution(unlearned: unlearned, learning: learning, familiar: familiar, mastered: mastered),
            dailyStats: daily
        )
    }

    /// P3-03: 查询今日学习目标进度（篇数、复习词数、听读/阅读分钟数）
    func todayGoalProgress() -> TodayGoalProgress {
        let todayKey = dateKey(for: Date())
        var articlesToday = 0
        var minutesToday = 0
        var reviewsToday = 0

        if let rows = try? databaseManager.db?.query(
            "SELECT COUNT(DISTINCT articleId) AS cnt, COALESCE(SUM(durationSeconds), 0) AS secs FROM reading_sessions WHERE dateKey = ?",
            params: [todayKey]
        ), let row = rows.first {
            articlesToday = (row["cnt"] as? Int64).map(Int.init) ?? 0
            let secs = (row["secs"] as? Int64).map(Int.init) ?? 0
            minutesToday = secs / 60
        }

        if let rows = try? databaseManager.db?.query(
            "SELECT COUNT(*) AS cnt FROM review_logs WHERE dateKey = ?",
            params: [todayKey]
        ), let cnt = rows.first?["cnt"] as? Int64 {
            reviewsToday = Int(cnt)
        }

        return TodayGoalProgress(
            articlesReadToday: articlesToday,
            reviewWordsToday: reviewsToday,
            readingMinutesToday: minutesToday
        )
    }
}
