//
//  Article.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation

/// P3-03: 文章难度分级（基于 Krashen i+1 生词率区间）
enum ArticleDifficultyTier: String, Equatable {
    case easy
    case ideal
    case challenging

    var displayName: String {
        switch self {
        case .easy: return L("article.difficulty.easy")
        case .ideal: return L("article.difficulty.ideal")
        case .challenging: return L("article.difficulty.challenging")
        }
    }
}

/// 文章模型（简化版，不依赖GRDB）
struct Article: Identifiable, Codable {
    var id: UUID
    var feedId: UUID?
    var title: String
    var link: String
    var author: String?
    var summary: String?
    var content: String?
    var htmlContent: String?
    var imageUrl: String?
    var publishedAt: Date?
    var fetchedAt: Date
    var isRead: Bool
    var isFavorite: Bool
    var readingProgress: Double // 0.0 - 1.0
    /// P3-03: 缓存字数（0 表示尚未估算）
    var wordCount: Int
    /// P3-03: 缓存生词率（-1 表示尚未评估，0.0...1.0）
    var difficultyRate: Double
    
    init(
        id: UUID = UUID(),
        feedId: UUID? = nil,
        title: String,
        link: String,
        author: String? = nil,
        summary: String? = nil,
        content: String? = nil,
        htmlContent: String? = nil,
        imageUrl: String? = nil,
        publishedAt: Date? = nil,
        wordCount: Int = 0,
        difficultyRate: Double = -1
    ) {
        self.id = id
        self.feedId = feedId
        self.title = title
        self.link = link
        self.author = author
        self.summary = summary
        self.content = content
        self.htmlContent = htmlContent
        self.imageUrl = imageUrl
        self.publishedAt = publishedAt
        self.fetchedAt = Date()
        self.isRead = false
        self.isFavorite = false
        self.readingProgress = 0.0
        self.wordCount = wordCount
        self.difficultyRate = difficultyRate
    }
}

// MARK: - 文章扩展
extension Article {
    /// 获取预览文本
    var previewText: String {
        if let summary = summary, !summary.isEmpty {
            return String(FeedService.cleanHTMLContent(summary).prefix(200))
        }
        if let content = content, !content.isEmpty {
            return String(FeedService.cleanHTMLContent(content).prefix(200))
        }
        return L("article.noPreview")
    }
    
    /// P2-02: 共享 Formatter，避免每次渲染重建
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    /// 格式化的发布日期（publishedAt 为空时回退到 fetchedAt）
    var formattedDate: String {
        let date = publishedAt ?? fetchedAt
        return Self.relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    /// P3-03: 预计阅读分钟数（按 180 词/分钟估算，无字数时返回 nil）
    var estimatedReadingMinutes: Int? {
        guard wordCount > 0 else { return nil }
        return max(1, Int(ceil(Double(wordCount) / 180.0)))
    }

    /// P3-03: 难度分层（未评估返回 nil）
    var difficultyTier: ArticleDifficultyTier? {
        guard difficultyRate >= 0 else { return nil }
        if difficultyRate < 0.05 {
            return .easy
        } else if difficultyRate <= 0.12 {
            return .ideal
        } else {
            return .challenging
        }
    }

    /// P3-03: 是否符合 i+1 推荐区间（3%–12%）
    var isIdealDifficulty: Bool {
        difficultyRate >= 0.03 && difficultyRate <= 0.12
    }
}

/// P0-04: 文章导航目标（跨 Tab 从收藏句跳转到原文并精确定位）
/// - articleId: 目标文章
/// - targetParagraphIndex: 目标段落索引（可选）
/// - targetCharOffset: 目标句在正文拼接文本中的 UTF-16 偏移（可选）
/// - highlightText: 需要渐隐高亮的原句文本（可选）
struct ArticleNavigationTarget: Equatable, Identifiable {
    let id = UUID()
    let articleId: UUID
    var targetParagraphIndex: Int? = nil
    var targetCharOffset: Int? = nil
    var highlightText: String? = nil

    static func == (lhs: ArticleNavigationTarget, rhs: ArticleNavigationTarget) -> Bool {
        lhs.id == rhs.id
    }
}