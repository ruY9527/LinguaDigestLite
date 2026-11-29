//
//  Article.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation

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
        publishedAt: Date? = nil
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