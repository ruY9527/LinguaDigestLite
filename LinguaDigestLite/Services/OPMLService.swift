//
//  OPMLService.swift
//  LinguaDigestLite
//
//  P1-04: OPML 1.0/2.0 导入导出（XMLParser，标准 outline xmlUrl/title/text）
//

import Foundation

/// P1-04: OPML 解析服务（无第三方依赖，基于 XMLParser）
enum OPMLService {

    /// OPML 大纲条目
    struct Outline: Equatable {
        var xmlUrl: String
        var title: String
        var text: String?

        init(xmlUrl: String, title: String, text: String? = nil) {
            self.xmlUrl = xmlUrl
            self.title = title
            self.text = text
        }
    }

    /// 解析结果
    struct ParseResult {
        var outlines: [Outline]
        var errorMessage: String?
    }

    // MARK: - 解析

    /// 从 OPML 数据解析所有订阅源 outline
    static func parse(data: Data) -> ParseResult {
        let parser = OPMLParser(data: data)
        guard parser.parse() else {
            return ParseResult(outlines: [], errorMessage: parser.parserError?.localizedDescription)
        }
        // 去重：同一 xmlUrl 仅保留首个
        var seen = Set<String>()
        let unique = parser.outlines.filter { outline in
            let key = outline.xmlUrl.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
        return ParseResult(outlines: unique, errorMessage: nil)
    }

    // MARK: - 导出

    /// 把订阅源导出为标准 OPML 2.0 文档
    static func generateOPML(feeds: [Feed]) -> String {
        var lines: [String] = []
        lines.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        lines.append("<opml version=\"2.0\">")
        lines.append("  <head>")
        lines.append("    <title>LinguaDigestLite Subscriptions</title>")
        lines.append("  </head>")
        lines.append("  <body>")
        for feed in feeds {
            let title = xmlEscape(feed.title)
            let text = xmlEscape(feed.title)
            let xmlUrl = xmlEscape(feed.feedUrl)
            let htmlUrl = xmlEscape(feed.link)
            lines.append("    <outline type=\"rss\" text=\"\(text)\" title=\"\(title)\" xmlUrl=\"\(xmlUrl)\" htmlUrl=\"\(htmlUrl)\" />")
        }
        lines.append("  </body>")
        lines.append("</opml>")
        return lines.joined(separator: "\n")
    }

    private static func xmlEscape(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

// MARK: - XMLParserDelegate

/// P1-04: OPML XMLParser 代理，收集所有 outline 的 xmlUrl/title/text
private final class OPMLParser: NSObject, XMLParserDelegate {
    private let parser: XMLParser
    private(set) var outlines: [OPMLService.Outline] = []

    init(data: Data) {
        self.parser = XMLParser(data: data)
        super.init()
        self.parser.delegate = self
    }

    func parse() -> Bool {
        parser.parse()
    }

    var parserError: Error? { parser.parserError }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        guard OPMLService.localName(elementName).lowercased() == "outline" else { return }
        var localAttrs: [String: String] = [:]
        for (rawKey, value) in attributeDict {
            let key = OPMLService.localName(rawKey).lowercased()
            if localAttrs[key] == nil {
                localAttrs[key] = value
            }
        }
        let xmlUrl = (localAttrs["xmlurl"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !xmlUrl.isEmpty else { return }
        let rawTitle = (localAttrs["title"] ?? localAttrs["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? xmlUrl : rawTitle
        let text = localAttrs["text"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        outlines.append(OPMLService.Outline(xmlUrl: xmlUrl, title: title, text: text))
    }
}

extension OPMLService {
    /// 去掉命名空间前缀（"rss:outline" → "outline"）
    static func localName(_ raw: String) -> String {
        if let idx = raw.lastIndex(of: ":") {
            return String(raw[raw.index(after: idx)...])
        }
        return raw
    }
}
