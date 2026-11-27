//
//  HTMLContentExtractor.swift
//  LinguaDigestLite
//
//  Extracted from FeedService.swift
//

import Foundation

/// HTML内容提取器 - 从HTML中提取文章正文
enum HTMLContentExtractor {

    // MARK: - 主入口

    /// 提取主要内容（根据URL选择策略）
    static func extractMainContent(from html: String, url: String) -> String {
        if url.contains("bbc.co.uk") || url.contains("bbc.com") {
            return extractBBCContent(from: html)
        } else if url.contains("guardian.com") {
            return extractGuardianContent(from: html)
        } else if url.contains("npr.org") {
            return extractNPRContent(from: html)
        } else if url.contains("technologyreview.com") {
            return extractMITTRContent(from: html)
        } else {
            return extractGenericContent(from: html)
        }
    }

    // MARK: - BBC

    static func extractBBCContent(from html: String) -> String {
        var content = html

        if let articleContent = extractTagContent(html: content, tagName: "article") {
            content = articleContent
        }

        if content.contains("data-component=\"text-block\"") {
            let blocks = extractBBCDataBlocks(html: content)
            if !blocks.isEmpty {
                return blocks.joined(separator: "\n\n")
            }
        }

        let paragraphs = extractParagraphs(html: content, minLength: 20)
        if !paragraphs.isEmpty {
            return paragraphs.joined(separator: "\n\n")
        }

        return extractGenericContent(from: content)
    }

    static func extractBBCDataBlocks(html: String) -> [String] {
        var blocks: [String] = []

        let pattern = "<div[^>]*data-component=\"text-block\"[^>]*>(.*?)</div>"

        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let range = NSRange(html.startIndex..., in: html)
            let matches = regex.matches(in: html, options: [], range: range)

            for match in matches {
                if let contentRange = Range(match.range(at: 1), in: html) {
                    let blockContent = String(html[contentRange])
                    let text = cleanHTMLTags(blockContent)
                    if text.count > 20 {
                        blocks.append(text)
                    }
                }
            }
        }

        if blocks.count < 3 {
            let pPattern = "<p[^>]*>(.*?)</p>"
            if let regex = try? NSRegularExpression(pattern: pPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                let range = NSRange(html.startIndex..., in: html)
                let matches = regex.matches(in: html, options: [], range: range)

                for match in matches {
                    if let contentRange = Range(match.range(at: 1), in: html) {
                        let paragraphContent = String(html[contentRange])
                        let text = cleanHTMLTags(paragraphContent)
                        if text.count > 20 && !blocks.contains(text) {
                            blocks.append(text)
                        }
                    }
                }
            }
        }

        return blocks
    }

    // MARK: - Guardian

    static func extractGuardianContent(from html: String) -> String {
        var content = html

        if let articleContent = extractByClass(html: content, className: "article-body") {
            content = articleContent
        } else if let articleContent = extractByClass(html: content, className: "content-field") {
            content = articleContent
        }

        let paragraphs = extractParagraphs(html: content, minLength: 20)
        return paragraphs.joined(separator: "\n\n")
    }

    // MARK: - NPR

    static func extractNPRContent(from html: String) -> String {
        var content = html

        if let articleContent = extractByClass(html: content, className: "story-body") {
            content = articleContent
        } else if let articleContent = extractByClass(html: content, className: "transcript-text") {
            content = articleContent
        }

        let paragraphs = extractParagraphs(html: content, minLength: 20)
        return paragraphs.joined(separator: "\n\n")
    }

    // MARK: - MIT Technology Review

    static func extractMITTRContent(from html: String) -> String {
        var content = html

        if let articleContent = extractByClass(html: content, className: "article-content") {
            content = articleContent
        }

        let paragraphs = extractParagraphs(html: content, minLength: 20)
        return paragraphs.joined(separator: "\n\n")
    }

    // MARK: - Generic

    static func extractGenericContent(from html: String) -> String {
        var content = html

        // P1-07: 用 NSRegularExpression + dotMatchesLineSeparators 移除跨行脚本/样式/导航块，
        // replacingOccurrences 的 .regularExpression 默认不跨行，导致跨行块删不掉。
        let removePatterns = [
            "<script[^>]*>.*?</script>",
            "<style[^>]*>.*?</style>",
            "<noscript[^>]*>.*?</noscript>",
            "<nav[^>]*>.*?</nav>",
            "<header[^>]*>.*?</header>",
            "<footer[^>]*>.*?</footer>",
            "<aside[^>]*>.*?</aside>",
            "<form[^>]*>.*?</form>",
            "<svg[^>]*>.*?</svg>",
            "<!--.*?-->"
        ]

        for pattern in removePatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                content = regex.stringByReplacingMatches(
                    in: content,
                    options: [],
                    range: NSRange(content.startIndex..., in: content),
                    withTemplate: ""
                )
            }
        }

        if let articleContent = extractTagContent(html: content, tagName: "article") {
            content = articleContent
        }

        let paragraphs = extractParagraphs(html: content, minLength: 20)
        if !paragraphs.isEmpty {
            return paragraphs.joined(separator: "\n\n")
        }

        return ""
    }

    // MARK: - Tag & Class Extraction

    static func extractTagContent(html: String, tagName: String) -> String? {
        let openTag = "<\(tagName)"
        let closeTag = "</\(tagName)>"

        guard let openRange = html.range(of: openTag, options: .caseInsensitive),
              let closeRange = html.range(of: closeTag, options: [.caseInsensitive, .backwards]) else {
            return nil
        }

        let tagStart = html[openRange.lowerBound...].firstIndex(of: ">") ?? openRange.upperBound
        let start = html.index(after: tagStart)

        guard start < closeRange.lowerBound else { return nil }

        return String(html[start..<closeRange.lowerBound])
    }

    static func extractByClass(html: String, className: String) -> String? {
        let patterns = [
            "class=\"\(className)\"",
            "class='\(className)'",
            "class=\"[^\"]*\(className)[^\"]*\""
        ]

        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(html.startIndex..., in: html)
                let matches = regex.matches(in: html, options: [], range: range)

                for match in matches {
                    guard let matchRange = Range(match.range, in: html),
                          let tagStart = html[..<matchRange.lowerBound].lastIndex(of: "<"),
                          let tagClose = html[matchRange.lowerBound...].firstIndex(of: ">"),
                          let tagEnd = findTagEnd(html: html, from: tagStart) else {
                        continue
                    }

                    let contentStart = html.index(after: tagClose)
                    guard contentStart < tagEnd else { continue }
                    return String(html[contentStart..<tagEnd])
                }
            }
        }

        return nil
    }

    /// P1-07: 标签深度计数查找真正匹配的闭合标签位置，解决嵌套同名标签被提前截断。
    static func findTagEnd(html: String, from: String.Index) -> String.Index? {
        guard let tagClose = html[from...].firstIndex(of: ">") else { return nil }

        let tagDescriptor = html[html.index(after: from)..<tagClose]
        let tagName = tagDescriptor
            .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "/" })
            .first
            .map(String.init)?
            .lowercased()

        guard let tagName, !tagName.isEmpty else { return nil }

        let openPattern = "<\(tagName)(?:\\s|>)"
        let closePattern = "</\(tagName)>"
        guard let tagRegex = try? NSRegularExpression(pattern: openPattern, options: [.caseInsensitive]),
              let closeRegex = try? NSRegularExpression(pattern: closePattern, options: [.caseInsensitive]) else {
            return nil
        }

        // 从当前开标签闭合处之后开始扫描，遇同名开标签深度+1，闭标签深度-1，归零即真正结束
        let searchStart = html.index(after: tagClose)
        let fullRange = NSRange(html.startIndex..., in: html)
        let startLocation = searchStart.utf16Offset(in: html)
        guard startLocation <= fullRange.length else { return nil }
        let scanRange = NSRange(location: startLocation, length: fullRange.length - startLocation)

        // 收集同名开/闭标签在扫描区间内的位置并按出现顺序排序
        struct TagMark { let location: Int; let isOpen: Bool }
        var marks: [TagMark] = []
        for match in tagRegex.matches(in: html, options: [], range: scanRange) {
            marks.append(TagMark(location: match.range.location, isOpen: true))
        }
        for match in closeRegex.matches(in: html, options: [], range: scanRange) {
            marks.append(TagMark(location: match.range.location, isOpen: false))
        }
        marks.sort { $0.location < $1.location }

        var depth = 1 // 已经越过传入的开标签
        for mark in marks {
            if mark.isOpen {
                depth += 1
            } else {
                depth -= 1
                if depth == 0 {
                    // UTF-16 偏移需通过 NSRange 安全转换为 String.Index，避免中文/emoji 偏差
                    return Range(NSRange(location: mark.location, length: 0), in: html)?.lowerBound
                }
            }
        }
        return nil
    }

    // MARK: - Paragraph Extraction

    static func extractParagraphs(html: String, minLength: Int) -> [String] {
        var paragraphs: [String] = []

        let pPattern = "<p[^>]*>(.*?)</p>"
        if let regex = try? NSRegularExpression(pattern: pPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let range = NSRange(html.startIndex..., in: html)
            let matches = regex.matches(in: html, options: [], range: range)

            for match in matches {
                if let contentRange = Range(match.range(at: 1), in: html) {
                    let paragraphHTML = String(html[contentRange])
                    let text = cleanHTMLTags(paragraphHTML)

                    if text.count >= minLength && isLikelyReadableParagraph(text) {
                        paragraphs.append(text)
                    }
                }
            }
        }

        if paragraphs.count < 3 {
            let divPattern = "<div[^>]*(?:class=\"[^\"]*(?:content|article|body|text|story|post|entry)[^\"]*\"|id=\"[^\"]*(?:content|article|body|text|story|post|entry)[^\"]*\")[^>]*>(.*?)</div>"
            if let regex = try? NSRegularExpression(pattern: divPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                let range = NSRange(html.startIndex..., in: html)
                let matches = regex.matches(in: html, options: [], range: range)

                for match in matches {
                    if let contentRange = Range(match.range(at: 1), in: html) {
                        let divHTML = String(html[contentRange])
                        let innerParagraphs = extractParagraphsFromContainer(html: divHTML, minLength: minLength)
                        paragraphs.append(contentsOf: innerParagraphs)
                    }
                }
            }
        }

        if paragraphs.count < 3 {
            if let articleContent = extractTagContent(html: html, tagName: "article") {
                let innerParagraphs = extractParagraphsFromContainer(html: articleContent, minLength: minLength)
                paragraphs.append(contentsOf: innerParagraphs)
            }
        }

        if paragraphs.count < 2 {
            let allDivPattern = "<div[^>]*>(.*?)</div>"
            if let regex = try? NSRegularExpression(pattern: allDivPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                let range = NSRange(html.startIndex..., in: html)
                let matches = regex.matches(in: html, options: [], range: range)

                for match in matches {
                    if let contentRange = Range(match.range(at: 1), in: html) {
                        let divHTML = String(html[contentRange])
                        let text = cleanHTMLTags(divHTML)
                        if text.count >= 100 && !isNavigationOrSidebar(text) && isLikelyReadableParagraph(text) {
                            paragraphs.append(text)
                        }
                    }
                }
            }
        }

        var uniqueParagraphs: [String] = []
        var seen: Set<String> = []
        for p in paragraphs {
            let normalized = p.lowercased().trimmingCharacters(in: .whitespaces)
            if !seen.contains(normalized) && !normalized.isEmpty {
                seen.insert(normalized)
                uniqueParagraphs.append(p)
            }
        }
        return uniqueParagraphs
    }

    static func extractParagraphsFromContainer(html: String, minLength: Int) -> [String] {
        var paragraphs: [String] = []

        let pPattern = "<p[^>]*>(.*?)</p>"
        if let regex = try? NSRegularExpression(pattern: pPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let range = NSRange(html.startIndex..., in: html)
            let matches = regex.matches(in: html, options: [], range: range)

            for match in matches {
                if let contentRange = Range(match.range(at: 1), in: html) {
                    let paragraphHTML = String(html[contentRange])
                    let text = cleanHTMLTags(paragraphHTML)
                    if text.count >= minLength && isLikelyReadableParagraph(text) {
                        paragraphs.append(text)
                    }
                }
            }
        }

        return paragraphs
    }

    // MARK: - Text Analysis

    static func isNavigationOrSidebar(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        let navigationKeywords = ["menu", "nav", "sidebar", "footer", "header", "breadcrumb", "login", "sign up", "subscribe", "follow us", "share", "copyright", "©"]

        for keyword in navigationKeywords {
            if lowercased.contains(keyword) && text.count < 200 {
                return true
            }
        }

        return false
    }

    static func isLikelyReadableParagraph(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 20 else { return false }
        guard !looksLikeCodeSnippet(trimmed) else { return false }
        guard !isBoilerplateLine(trimmed) else { return false }

        let words = trimmed.split(whereSeparator: \.isWhitespace).count
        let punctuation = trimmed.filter { ".!?;,:".contains($0) }.count
        return words >= 6 && punctuation >= 1
    }

    static func looksLikeCodeSnippet(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        // P1-07: 仅保留强代码特征；移除 "let " / "return " / "import " / "export " /
        // "function " 等宽泛英文词，避免误杀 "let us" / "import tariffs" / "return to work"。
        let strongCodeMarkers = [
            "function(",
            "=>",
            "</script",
            "window.",
            "document.",
            "\"@context\"",
            "font-family",
            "display:flex"
        ]
        if strongCodeMarkers.contains(where: { lowercased.contains($0) }) {
            return true
        }

        // 声明 + 赋值同时出现才算代码（const x = / var x = / let x =）
        let hasDeclarationWithAssignment = ["const ", "var ", "let "].contains { marker in
            guard let range = lowercased.range(of: marker) else { return false }
            let tail = String(lowercased[range.upperBound...])
            return tail.contains("=")
        }
        if hasDeclarationWithAssignment { return true }

        // 花括号 + 分号同时出现，是典型代码块
        if lowercased.contains("{") && lowercased.contains(";") { return true }

        let punctuationHeavy = text.filter { "{}[]<>$".contains($0) }.count
        let wordCount = max(text.split(whereSeparator: \.isWhitespace).count, 1)
        return punctuationHeavy > max(6, wordCount / 2)
    }

    static func isBoilerplateLine(_ line: String) -> Bool {
        // P1-07: 仅对短行且命中完整套话时过滤，杜绝误杀长正文段落。
        guard line.count < 140 else { return false }
        let lowercased = line.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let phrases = [
            "sign up for our newsletter",
            "subscribe to continue reading",
            "subscribe to our newsletter",
            "all rights reserved",
            "share this article",
            "follow us on",
            "privacy policy",
            "terms of use",
            "cookie policy",
            "this article is sponsored"
        ]

        if phrases.contains(where: { lowercased.contains($0) }) { return true }

        // 独立的短套话行（整行就是该词）
        let exactShort: Set<String> = ["advertisement", "cookie", "newsletter", "subscribe", "sign up", "follow us"]
        return exactShort.contains(where: { lowercased == $0 || lowercased == "\($0)." })
    }

    // MARK: - HTML Cleaning

    /// 清理HTML标签，保留文本和段落结构
    static func cleanHTMLTags(_ html: String) -> String {
        guard !html.isEmpty else { return "" }

        var text = html

        let blockEndTags = ["</p>", "</div>", "</section>", "</article>", "</li>", "</h1>", "</h2>", "</h3>", "</h4>", "</h5>", "</h6>"]
        for tag in blockEndTags {
            text = text.replacingOccurrences(of: tag, with: "\n\n", options: .caseInsensitive)
        }

        text = text.replacingOccurrences(of: "<br[^>]*>", with: "\n", options: [.caseInsensitive, .regularExpression])

        text = text.replacingOccurrences(
            of: "<[^>]+>",
            with: "",
            options: .regularExpression
        )

        text = HTMLEntityDecoder.decodeHTMLEntities(text)

        text = text.replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        return text
    }

    /// 清理HTML内容（供 ReaderViewModel 使用）
    static func cleanHTMLContent(_ html: String) -> String {
        guard !html.isEmpty else { return "" }

        var text = html

        let blockEndTags = ["</p>", "</div>", "</section>", "</article>", "</li>", "</h1>", "</h2>", "</h3>", "</h4>", "</h5>", "</h6>"]
        for tag in blockEndTags {
            text = text.replacingOccurrences(of: tag, with: "\n\n", options: .caseInsensitive)
        }

        text = text.replacingOccurrences(of: "<br[^>]*>", with: "\n", options: [.caseInsensitive, .regularExpression])

        text = text.replacingOccurrences(
            of: "<[^>]+>",
            with: "",
            options: .regularExpression
        )

        text = HTMLEntityDecoder.decodeHTMLEntities(text)

        text = text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        text = text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                !line.isEmpty &&
                line.count > 1 &&
                !isBoilerplateLine(line)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return normalizePlainText(text)
    }

    static func sanitizeReadableArticleText(_ text: String?) -> String? {
        guard let text else { return nil }

        let cleaned = cleanHTMLContent(text)
        guard !cleaned.isEmpty else { return nil }

        let paragraphs = cleaned
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { isLikelyReadableParagraph($0) }

        let normalized = paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    static func normalizePlainText(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // P1-07: HTML 标签已在前序步骤剥离，不再粗暴丢弃含 < / > 的行，
        // 否则 "若通胀率 < 2%" 这类正文会被误杀；isBoilerplateLine 自身已收紧。
        let cleanedLines = normalized
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter {
                !$0.isEmpty && !isBoilerplateLine($0)
            }

        return cleanedLines.joined(separator: "\n\n")
    }
}
