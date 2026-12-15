//
//  FeedService.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation

/// RSS解析服务（简化版，使用XMLParser）
class FeedService {
    static let shared = FeedService()

    private let session: URLSession
    private let timeout: TimeInterval = 30

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config)
    }

    // MARK: - RSS 解析

    /// 解析RSS源（支持条件请求）
    func parseFeed(from feedUrl: String, etag: String? = nil, lastModified: String? = nil) async throws -> FeedFetchResult {
        guard let url = URL(string: feedUrl),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw FeedError.invalidURL
        }

        let fetchResult = try await fetchData(from: url, etag: etag, lastModified: lastModified)

        if fetchResult.notModified {
            return FeedFetchResult(feed: nil, articles: [], etag: nil, lastModified: nil, notModified: true)
        }

        // P1-06: parse() 现可抛出底层解析错误，错误向上透传而非静默吞掉
        let parser = RSSParser(data: fetchResult.data, feedUrl: feedUrl)
        let result = try parser.parse()

        return FeedFetchResult(
            feed: result.feed,
            articles: result.articles,
            etag: fetchResult.responseEtag,
            lastModified: fetchResult.responseLastModified,
            notModified: false
        )
    }

    /// 获取数据（支持条件请求）
    /// - Parameter acceptHeader: P1-06: 按 RSS / HTML 场景使用不同 Accept，避免部分站点返回 406
    private func fetchData(from url: URL, etag: String? = nil, lastModified: String? = nil, acceptHeader: String = "application/rss+xml, application/atom+xml, application/xml, text/xml;q=0.9, */*;q=0.8") async throws -> (data: Data, responseEtag: String?, responseLastModified: String?, responseCharset: String?, notModified: Bool) {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (compatible; LinguaDigestLite/1.0)", forHTTPHeaderField: "User-Agent")
        request.setValue(acceptHeader, forHTTPHeaderField: "Accept")

        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw FeedError.invalidResponse
        }

        if httpResponse.statusCode == 304 {
            return (Data(), nil, nil, nil, true)
        }

        guard httpResponse.statusCode == 200 else {
            throw FeedError.httpError(httpResponse.statusCode)
        }

        let responseEtag = httpResponse.value(forHTTPHeaderField: "ETag")
        let responseLastModified = httpResponse.value(forHTTPHeaderField: "Last-Modified")
        let responseCharset = Self.charsetFromContentType(httpResponse.value(forHTTPHeaderField: "Content-Type"))

        return (data, responseEtag, responseLastModified, responseCharset, false)
    }

    /// 从 Content-Type 中提取 charset 参数
    private static func charsetFromContentType(_ contentType: String?) -> String? {
        guard let contentType else { return nil }
        let parts = contentType.split(separator: ";")
        for part in parts {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("charset=") {
                var name = String(trimmed.dropFirst("charset=".count))
                name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    /// 将 IANA 字符集名称（如 "utf-8" / "iso-8859-1" / "windows-1252"）转为 String.Encoding
    private static func stringEncoding(fromCharsetName charsetName: String) -> String.Encoding? {
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(charsetName as CFString)
        guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
        return String.Encoding(rawValue: nsEncoding)
    }

    /// P1-06: 按 charset -> UTF-8 -> Windows-1252 -> ISO-Latin-1 顺序解码 HTML
    private static func decodeHTMLData(_ data: Data, charsetHeader: String?) -> String? {
        if let charsetHeader,
           let encoding = Self.stringEncoding(fromCharsetName: charsetHeader),
           let decoded = String(data: data, encoding: encoding) {
            return decoded
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let cp1252 = String(data: data, encoding: .windowsCP1252) {
            return cp1252
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        return nil
    }

    // MARK: - 全文提取

    /// 提取文章全文内容
    func fetchFullArticleContent(from url: String) async throws -> (content: String, htmlContent: String?) {
        guard let articleURL = URL(string: url),
              let scheme = articleURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw FeedError.invalidURL
        }

        // P1-06: HTML 全文抓取使用 HTML Accept
        let fetchResult = try await fetchData(
            from: articleURL,
            acceptHeader: "text/html, application/xhtml+xml, application/xml;q=0.9, */*;q=0.8"
        )
        let data = fetchResult.data
        // P1-06: 按响应头 charset -> UTF-8 -> ISO-Latin-1 -> Windows-1252 顺序解码
        guard let html = Self.decodeHTMLData(data, charsetHeader: fetchResult.responseCharset) else {
            throw FeedError.invalidEncoding
        }

        let extracted = extractArticleContent(from: html, url: url)
        return (extracted.content, html)
    }

    /// P1-04: 从任意英文网页抓取文章标题 + 正文摘要（供"导入网页文章"使用）
    /// - Returns: (title, content, summary)
    func importArticle(from urlString: String) async throws -> (title: String, content: String, summary: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let articleURL = URL(string: trimmed),
              articleURL.scheme?.lowercased().hasPrefix("http") == true,
              articleURL.host != nil else {
            throw FeedError.invalidURL
        }
        let fetchResult = try await fetchData(
            from: articleURL,
            acceptHeader: "text/html, application/xhtml+xml, application/xml;q=0.9, */*;q=0.8"
        )
        guard let html = Self.decodeHTMLData(fetchResult.data, charsetHeader: fetchResult.responseCharset) else {
            throw FeedError.invalidEncoding
        }
        var rawTitle = extractMetaContent(from: html, keys: [
            "property=\"og:title\"", "name=\"twitter:title\""
        ])
        if rawTitle.isEmpty,
           let titleRegex = try? NSRegularExpression(pattern: "<title[^>]*>([\\s\\S]*?)</title>", options: [.caseInsensitive]),
           let match = titleRegex.firstMatch(in: html, options: [], range: NSRange(html.startIndex..., in: html)),
           let range = Range(match.range(at: 1), in: html) {
            rawTitle = String(html[range])
        }
        let title = FeedService.cleanHTMLContent(rawTitle)
        let extracted = extractArticleContent(from: html, url: trimmed)
        let content = extracted.content
        guard !content.isEmpty else { throw FeedError.parseError(L("error.webImport.empty")) }
        let rawSummary = extractMetaContent(from: html, keys: [
            "property=\"og:description\"", "name=\"description\""
        ])
        let summary = FeedService.cleanHTMLContent(rawSummary)
        let resolvedTitle = title.isEmpty ? (articleURL.host ?? trimmed) : title
        return (resolvedTitle, content, summary)
    }

    /// 从HTML提取文章正文（仅对已知专用站点同时对比专用提取与通用提取，避免普通站点重复解析两次）
    private func extractArticleContent(from html: String, url: String) -> (content: String, htmlContent: String?) {
        let lowerURL = url.lowercased()
        let isSpecializedSite = lowerURL.contains("bbc.com") || lowerURL.contains("bbc.co.uk")
            || lowerURL.contains("theguardian.com") || lowerURL.contains("npr.org")
            || lowerURL.contains("technologyreview.com")

        let primary = HTMLContentExtractor.extractMainContent(from: html, url: url)
        let secondary = isSpecializedSite ? HTMLContentExtractor.extractGenericContent(from: html) : ""
        let metaDescription = extractMetaContent(
            from: html,
            keys: [
                "property=\"og:description\"",
                "name=\"description\"",
                "name=\"twitter:description\""
            ]
        )

        let candidates = [primary, secondary, metaDescription]
            .map { normalizeArticleText($0) }
            .filter { !$0.isEmpty }

        let bestContent = chooseBestContent(from: candidates)
        return (bestContent, nil)
    }

    // MARK: - Content Scoring

    private func chooseBestContent(from candidates: [String]) -> String {
        let best = candidates.max { scoreContentCandidate($0) < scoreContentCandidate($1) }
        return best ?? ""
    }

    private func scoreContentCandidate(_ candidate: String) -> Int {
        let paragraphs = candidate.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let words = candidate.split(whereSeparator: \.isWhitespace).count
        let punctuationCount = candidate.filter { ".!?;:".contains($0) }.count
        let boilerplatePenalty = containsBoilerplate(text: candidate) ? 180 : 0
        let shortPenalty = words < 120 ? 120 : 0
        let denseBonus = min(words, 1800) + paragraphs.count * 45 + punctuationCount

        return denseBonus - boilerplatePenalty - shortPenalty
    }

    private func normalizeArticleText(_ text: String) -> String {
        HTMLContentExtractor.normalizePlainText(HTMLContentExtractor.cleanHTMLContent(text))
    }

    private func extractMetaContent(from html: String, keys: [String]) -> String {
        let contentPatterns = [
            "content=\"([^\"]+)\"",
            "content='([^']+)'"
        ]
        for key in keys {
            for contentPattern in contentPatterns {
                let pattern1 = "<meta[^>]*\(key)[^>]*\(contentPattern)[^>]*>"
                if let regex = try? NSRegularExpression(pattern: pattern1, options: [.caseInsensitive]),
                   let match = regex.firstMatch(in: html, options: [], range: NSRange(html.startIndex..., in: html)),
                   let contentRange = Range(match.range(at: 1), in: html) {
                    return String(html[contentRange])
                }
                let pattern2 = "<meta[^>]*\(contentPattern)[^>]*\(key)[^>]*>"
                if let regex = try? NSRegularExpression(pattern: pattern2, options: [.caseInsensitive]),
                   let match = regex.firstMatch(in: html, options: [], range: NSRange(html.startIndex..., in: html)),
                   let contentRange = Range(match.range(at: 1), in: html) {
                    return String(html[contentRange])
                }
            }
        }

        return ""
    }

    private func containsBoilerplate(text: String) -> Bool {
        text
            .components(separatedBy: "\n")
            .contains { HTMLContentExtractor.isBoilerplateLine($0) }
    }

    // MARK: - 静态方法（向后兼容，委托到新类）

    /// 解码HTML实体
    static func decodeHTMLEntities(_ text: String) -> String {
        HTMLEntityDecoder.decodeHTMLEntities(text)
    }

    /// 清理HTML内容
    static func cleanHTMLContent(_ html: String) -> String {
        HTMLContentExtractor.cleanHTMLContent(html)
    }

    /// 清理可读文章文本
    static func sanitizeReadableArticleText(_ text: String?) -> String? {
        HTMLContentExtractor.sanitizeReadableArticleText(text)
    }
}

// MARK: - Feed Fetch Result

/// Result of a feed fetch operation, supporting conditional GET
struct FeedFetchResult {
    let feed: Feed?
    let articles: [Article]
    let etag: String?
    let lastModified: String?
    let notModified: Bool
}

// MARK: - 错误类型

enum FeedError: LocalizedError {
    case invalidURL
    case invalidResponse
    case httpError(Int)
    case parseError(String)
    case invalidEncoding
    case networkError(Error)

    var errorDescription: String? {
        // P2-03: 面向用户的错误文案统一走本地化
        switch self {
        case .invalidURL:
            return L("error.feed.invalidURL")
        case .invalidResponse:
            return L("error.feed.invalidResponse")
        case .httpError(let code):
            return String(format: L("error.feed.httpError"), code)
        case .parseError(let message):
            return String(format: L("error.feed.parseError"), message)
        case .invalidEncoding:
            return L("error.feed.invalidEncoding")
        case .networkError(let error):
            return String(format: L("error.feed.networkError"), error.localizedDescription)
        }
    }
}
