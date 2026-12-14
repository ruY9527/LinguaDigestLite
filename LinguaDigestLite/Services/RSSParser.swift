//
//  RSSParser.swift
//  LinguaDigestLite
//
//  Extracted from FeedService.swift
//  P1-06: 元素路径栈解析器，支持 RSS 2.0 / Atom 1.0 / RDF，兼容嵌套标签。
//

import Foundation

/// 自定义 RSS / Atom XML 解析器
///
/// P1-06: 使用元素路径栈替代脆弱的扁平 parsingState 枚举，彻底解决
/// `<image>`、`</image>`、`<media:content>`、`<author><name>` 等嵌套标签
/// 导致的元信息丢失与状态错乱；并支持 Atom `<link href="..."/>`。
class RSSParser: NSObject, XMLParserDelegate {
    private let data: Data
    private let feedUrl: String

    /// 当前打开的元素的完整小写名（含命名空间前缀），如 `["rss", "channel", "item", "title"]`
    private var elementStack: [String] = []
    private var currentText: String = ""
    /// 当前 `<link>` 的 URL 来自属性（Atom href），didEnd 时不再用元素文本覆盖
    private var currentLinkCameFromAttribute = false

    private var feed: Feed?
    private var articles: [Article] = []
    private var currentArticle: ArticleBuilder?

    struct ArticleBuilder {
        var title: String?
        var link: String?
        var author: String?
        var summary: String?
        var content: String?
        var imageUrl: String?
        var publishedAt: Date?
    }

    init(data: Data, feedUrl: String) {
        self.data = data
        self.feedUrl = feedUrl
    }

    /// P1-06: 解析失败且无任何有效文章时抛出底层 parserError（不再静默吞错）
    func parse() throws -> (feed: Feed?, articles: [Article]) {
        let parser = XMLParser(data: data)
        parser.delegate = self
        let succeeded = parser.parse()
        if !succeeded && articles.isEmpty {
            throw FeedError.parseError(parser.parserError?.localizedDescription ?? "XML parse failed")
        }
        return (feed, articles)
    }

    // MARK: - Helpers

    /// 去掉命名空间前缀取本地名，如 `content:encoded` -> `encoded`
    private static func localName(of fullName: String) -> String {
        if let index = fullName.lastIndex(of: ":") {
            return String(fullName[fullName.index(after: index)...])
        }
        return fullName
    }

    private var isInsideItem: Bool {
        elementStack.contains {
            let local = Self.localName(of: $0)
            return local == "item" || local == "entry"
        }
    }

    /// 栈中（不含当前元素）是否存在指定本地名的父元素
    private func parentHas(_ name: String) -> Bool {
        guard elementStack.count >= 2 else { return false }
        return elementStack.dropLast().contains { Self.localName(of: $0) == name }
    }

    private func updateFeed(_ mutate: (inout Feed) -> Void) {
        var current = feed ?? Feed(title: "", link: "", feedUrl: feedUrl, isBuiltIn: false)
        mutate(&current)
        feed = current
    }

    // MARK: - XMLParserDelegate

    func parserDidStartDocument(_ parser: XMLParser) {
        elementStack = []
        currentText = ""
        currentLinkCameFromAttribute = false
        feed = nil
        articles = []
        currentArticle = nil
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let full = elementName.lowercased()
        let local = Self.localName(of: full)
        currentText = ""
        currentLinkCameFromAttribute = false

        // P1-06: Atom <link href="..." rel="alternate"/>（只要含 href 属性就标记为属性链接，
        // 避免 rel="self"/rel="enclosure" 的自闭合标签在 didEndElement 把已有 link 清空）
        if local == "link", let href = attributeDict["href"] {
            currentLinkCameFromAttribute = true
            let rel = attributeDict["rel"]?.lowercased()
            if rel == nil || rel == "alternate" {
                if isInsideItem {
                    if currentArticle?.link == nil || rel == "alternate" {
                        currentArticle?.link = href
                    }
                } else {
                    updateFeed {
                        if $0.link.isEmpty || rel == "alternate" {
                            $0.link = href
                        }
                    }
                }
            }
        }

        // RSS enclosure 图片
        if full == "enclosure", let url = attributeDict["url"] {
            let type = attributeDict["type"] ?? ""
            if type.hasPrefix("image") {
                currentArticle?.imageUrl = url
            }
        }

        // Media RSS 图片（media:content / media:thumbnail）
        if (full == "media:content" || full == "media:thumbnail"), let url = attributeDict["url"] {
            currentArticle?.imageUrl = url
        }

        // item / entry 开始一篇文章
        if local == "item" || local == "entry" {
            currentArticle = ArticleBuilder()
        }

        elementStack.append(full)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    /// P1-06: 部分 RSS 源正文放在 CDATA 块中
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            currentText += text
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let full = elementName.lowercased()
        let local = Self.localName(of: full)
        let decodedText = HTMLEntityDecoder.decodeHTMLEntities(
            currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        // item / entry 结束：收尾文章（此时内部子元素已各自结束并写入 builder）
        if local == "item" || local == "entry" {
            finalizeArticle()
            if !elementStack.isEmpty { elementStack.removeLast() }
            currentText = ""
            currentLinkCameFromAttribute = false
            return
        }

        if isInsideItem {
            handleItemElement(local: local, full: full, text: decodedText)
        } else {
            handleFeedElement(local: local, full: full, text: decodedText)
        }

        if !elementStack.isEmpty { elementStack.removeLast() }
        currentText = ""
        currentLinkCameFromAttribute = false
    }

    private func handleFeedElement(local: String, full: String, text: String) {
        switch local {
        case "title":
            guard !parentHas("image"), !full.hasPrefix("media:") else { return }
            let clean = HTMLContentExtractor.cleanHTMLContent(text)
            updateFeed { $0.title = clean }

        case "link":
            guard !parentHas("image") else { return }
            if !currentLinkCameFromAttribute, !text.isEmpty {
                updateFeed { $0.link = text }
            }

        case "description", "subtitle": // Atom 用 subtitle
            guard !parentHas("image"), !full.hasPrefix("media:") else { return }
            updateFeed { $0.description = text }

        case "url":
            // P1-06: 仅在 <image> 内部读取 URL，且栈机制保证 </image> 后自动回到 feed 上下文
            if parentHas("image") {
                updateFeed { $0.imageUrl = text }
            }

        default:
            break
        }
    }

    private func handleItemElement(local: String, full: String, text: String) {
        switch local {
        case "title":
            guard !full.hasPrefix("media:") else { return }
            currentArticle?.title = HTMLContentExtractor.cleanHTMLContent(text)

        case "link":
            if !currentLinkCameFromAttribute, !text.isEmpty {
                currentArticle?.link = text
            }

        case "author":
            // RSS <author>email</author>
            if !text.isEmpty { currentArticle?.author = text }

        case "name":
            // Atom <author><name>...</name></author>
            if parentHas("author") && !text.isEmpty { currentArticle?.author = text }

        case "creator":
            if full == "dc:creator" { currentArticle?.author = text }

        case "description", "summary":
            guard !full.hasPrefix("media:") else { return }
            if !text.isEmpty { currentArticle?.summary = text }

        case "pubdate", "published", "updated", "date":
            if currentArticle?.publishedAt == nil {
                currentArticle?.publishedAt = parseDate(text)
            }

        case "content", "encoded": // <content> 与 <content:encoded>（排除 <media:content/>）
            guard !full.hasPrefix("media:"), !text.isEmpty else { return }
            currentArticle?.content = text

        default:
            break
        }
    }

    private func finalizeArticle() {
        guard let builder = currentArticle,
              let title = builder.title, !title.isEmpty,
              let link = builder.link, !link.isEmpty else {
            currentArticle = nil
            return
        }

        let sanitizedSummary = HTMLContentExtractor.sanitizeReadableArticleText(builder.summary)
            ?? HTMLContentExtractor.cleanHTMLContent(builder.summary ?? "")
        let sanitizedContent = HTMLContentExtractor.sanitizeReadableArticleText(builder.content)
        let articleContent = sanitizedContent ?? sanitizedSummary

        let article = Article(
            feedId: feed?.id,
            title: title,
            link: link,
            author: builder.author,
            summary: sanitizedSummary.isEmpty ? nil : sanitizedSummary,
            content: articleContent,
            imageUrl: builder.imageUrl,
            publishedAt: builder.publishedAt
        )
        articles.append(article)
        currentArticle = nil
    }

    private static let dateFormatterLock = NSLock()
    private static let iso8601WithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds, .withColonSeparatorInTimeZone]
        return f
    }()
    private static let iso8601Standard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let cachedDateFormatters: [DateFormatter] = [
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEE, dd MMM yyyy HH:mm:ss",
        "EEE, dd MMM yyyy HH:mm Z",
        "EEE, dd MMM yyyy HH:mm zzz",
        "dd MMM yyyy HH:mm:ss Z",
        "dd MMM yyyy HH:mm:ss zzz",
        "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
        "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
        "yyyy-MM-dd'T'HH:mm:ss.SSSXXX",
        "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd'T'HH:mm:ssXXX",
        "yyyy-MM-dd'T'HH:mm:ss'Z'",
        "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd HH:mm:ss Z",
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd",
        "MM/dd/yyyy HH:mm:ss",
        "dd/MM/yyyy HH:mm:ss"
    ].map { format in
        let formatter = DateFormatter()
        formatter.dateFormat = format
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }

    private func parseDate(_ dateString: String) -> Date? {
        let trimmed = dateString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        Self.dateFormatterLock.lock()
        defer { Self.dateFormatterLock.unlock() }

        if let date = Self.iso8601WithFraction.date(from: trimmed) {
            return date
        }
        if let date = Self.iso8601Standard.date(from: trimmed) {
            return date
        }

        for formatter in Self.cachedDateFormatters {
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }

        if let timestamp = Double(trimmed), timestamp > 946684800, timestamp < 4102444800 {
            return Date(timeIntervalSince1970: timestamp)
        }

        return nil
    }
}
