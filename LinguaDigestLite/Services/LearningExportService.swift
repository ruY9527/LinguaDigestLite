//
//  LearningExportService.swift
//  LinguaDigestLite
//
//  P1-01: 生词与收藏句导出（Anki TSV/CSV + Markdown 读书笔记）
//

import Foundation

/// P1-01: 学习数据导出范围
enum LearningExportScope: String, CaseIterable, Identifiable {
    case allVocabulary
    case currentCategory
    case allSentences

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .allVocabulary: return L("export.scope.allVocabulary")
        case .currentCategory: return L("export.scope.currentCategory")
        case .allSentences: return L("export.scope.allSentences")
        }
    }
}

/// P1-01: 学习数据导出格式
enum LearningExportFormat: String, CaseIterable, Identifiable {
    case ankiTSV
    case ankiCSV
    case markdown

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ankiTSV: return L("export.format.ankiTSV")
        case .ankiCSV: return L("export.format.ankiCSV")
        case .markdown: return L("export.format.markdown")
        }
    }

    var fileExtension: String {
        switch self {
        case .ankiTSV: return "tsv"
        case .ankiCSV: return "csv"
        case .markdown: return "md"
        }
    }
}

/// P1-01: 学习数据导出服务
enum LearningExportService {

    /// 生成导出内容并返回临时文件 URL
    /// - Parameters:
    ///   - scope: 导出范围
    ///   - format: 导出格式
    ///   - vocabulary: 当前生词列表（已按分类筛选）
    ///   - sentences: 收藏句列表
    ///   - categoryName: 当前分类名称（用于 currentCategory 范围标题）
    /// - Returns: 可分享的临时文件 URL
    @discardableResult
    static func export(
        scope: LearningExportScope,
        format: LearningExportFormat,
        vocabulary: [Vocabulary],
        sentences: [SavedSentence],
        categoryName: String? = nil
    ) -> URL? {
        let content: String
        let fileName: String

        switch format {
        case .ankiTSV, .ankiCSV:
            let separator = format == .ankiTSV ? "\t" : ","
            content = buildAnki(
                scope: scope,
                vocabulary: vocabulary,
                sentences: sentences,
                separator: separator,
                quoteFields: format == .ankiCSV
            )
            fileName = "LinguaDigest_Anki_\(timestamp).\(format.fileExtension)"
        case .markdown:
            content = buildMarkdown(scope: scope, vocabulary: vocabulary, sentences: sentences, categoryName: categoryName)
            fileName = "LinguaDigest_Notes_\(timestamp).md"
        }

        return writeToTemp(content: content, fileName: fileName)
    }

    // MARK: - Anki TSV / CSV

    /// Anki 导入列：Word / Phonetic / POS / Chinese Definition / English Definition / Context / Tags
    private static let ankiHeaders = [
        "Word", "Phonetic", "POS", "Chinese Definition",
        "English Definition", "Context", "Tags"
    ]

    private static func buildAnki(
        scope: LearningExportScope,
        vocabulary: [Vocabulary],
        sentences: [SavedSentence],
        separator: String,
        quoteFields: Bool
    ) -> String {
        var rows: [[String]] = []

        if scope != .allSentences {
            let categoryNamesById = Dictionary(
                uniqueKeysWithValues: DatabaseManager.shared.fetchAllCategories().map { ($0.id, $0.name) }
            )
            for word in vocabulary {
                let tags = word.categoryIds
                    .compactMap { categoryNamesById[$0] }
                    .map { $0.replacingOccurrences(of: " ", with: "_") }
                    .joined(separator: " ")
                let definitions = groupedDefinitionText(word)
                let chineseDef = (word.definition?.isEmpty == false) ? (word.definition ?? "") : definitions.chinese
                let englishDef = (word.englishDefinition?.isEmpty == false) ? (word.englishDefinition ?? "") : definitions.english
                let row = [
                    word.word,
                    word.phonetic ?? "",
                    word.partOfSpeech ?? "",
                    chineseDef,
                    englishDef,
                    word.contextSnippet ?? "",
                    tags
                ]
                rows.append(row)
            }
        }

        if scope == .allSentences {
            // 收藏句导出：Word 列放原句，中文释义列放译文，Context 列放批注
            for sentence in sentences {
                let row = [
                    sentence.sentence,
                    "",
                    "sentence",
                    sentence.translation ?? "",
                    "",
                    sentence.notes ?? "",
                    sentence.articleTitle ?? ""
                ]
                rows.append(row)
            }
        }

        var lines = [ankiHeaders.map { escape($0, separator: separator, quote: quoteFields) }.joined(separator: separator)]
        for row in rows {
            lines.append(row.map { escape($0, separator: separator, quote: quoteFields) }.joined(separator: separator))
        }
        return lines.joined(separator: "\n")
    }

    /// 从按词性分组释义中拆出中英两栏（尽力而为，无法区分时都放中文栏）
    private static func groupedDefinitionText(_ word: Vocabulary) -> (chinese: String, english: String) {
        var chineseParts: [String] = []
        var englishParts: [String] = []

        if let grouped = word.groupedDefinitions {
            for group in grouped {
                for def in group.definitions {
                    if containsChinese(def) {
                        chineseParts.append(def)
                    } else {
                        englishParts.append(def)
                    }
                }
            }
        }

        return (
            chineseParts.joined(separator: "; "),
            englishParts.joined(separator: "; ")
        )
    }

    // MARK: - Markdown

    private static func buildMarkdown(
        scope: LearningExportScope,
        vocabulary: [Vocabulary],
        sentences: [SavedSentence],
        categoryName: String?
    ) -> String {
        var lines: [String] = []
        let title: String
        switch scope {
        case .allVocabulary:
            title = L("export.md.title.allVocabulary")
        case .currentCategory:
            title = String(format: L("export.md.title.category"), categoryName ?? "")
        case .allSentences:
            title = L("export.md.title.allSentences")
        }
        lines.append("# \(title)")
        lines.append("")
        lines.append(String(format: L("export.md.generatedAt"), Date().formatted(date: .abbreviated, time: .shortened)))
        lines.append("")

        if scope != .allSentences {
            lines.append("## \(L("export.md.section.vocabulary"))")
            lines.append("")
            let grouped = Dictionary(grouping: vocabulary) { $0.articleId }
            let sortedKeys = grouped.keys.sorted { ($0?.uuidString ?? "") < ($1?.uuidString ?? "") }
            for articleId in sortedKeys {
                let words = grouped[articleId] ?? []
                if let articleId {
                    lines.append("### \(L("export.md.fromArticle")) \(articleId.uuidString.prefix(8))")
                } else {
                    lines.append("### \(L("export.md.noSource"))")
                }
                lines.append("")
                for word in words {
                    let phoneticText = word.phonetic.map { " /\($0)/" } ?? ""
                    lines.append("- **\(word.word)**\(phoneticText)")
                    if let def = word.definition, !def.isEmpty {
                        lines.append("  - \(L("export.md.definition")): \(def)")
                    }
                    if let ctx = word.contextSnippet, !ctx.isEmpty {
                        lines.append("  - \(L("export.md.context")): \(ctx)")
                    }
                }
                lines.append("")
            }
        }

        if scope == .allSentences {
            lines.append("## \(L("export.md.section.sentences"))")
            lines.append("")
            for sentence in sentences {
                lines.append("- **\(sentence.sentence)**")
                if let translation = sentence.translation, !translation.isEmpty {
                    lines.append("  - \(L("export.md.translation")): \(translation)")
                }
                if let notes = sentence.notes, !notes.isEmpty {
                    lines.append("  - \(L("export.md.notes")): \(notes)")
                }
                if let title = sentence.articleTitle, !title.isEmpty {
                    lines.append("  - \(L("export.md.source")): \(title)")
                }
                lines.append("")
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    /// CSV/TSV 字段转义：分隔符、制表符、双引号、换行及电子表格公式前缀都要处理
    private static func escape(_ value: String, separator: String, quote: Bool) -> String {
        var normalized = value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        if let first = normalized.first, ["=", "+", "-", "@"].contains(first) {
            normalized = "'" + normalized
        }
        guard quote else { return normalized }
        let doubled = normalized.replacingOccurrences(of: "\"", with: "\"\"")
        if doubled.contains(separator) || doubled.contains("\"") {
            return "\"\(doubled)\""
        }
        return doubled
    }

    private static func containsChinese(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x4E00 && scalar.value <= 0x9FFF {
                return true
            }
        }
        return false
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter
    }()

    private static var timestamp: String {
        timestampFormatter.string(from: Date())
    }

    private static func writeToTemp(content: String, fileName: String) -> URL? {
        let tempDir = FileManager.default.temporaryDirectory
        let url = tempDir.appendingPathComponent(fileName)
        guard let data = content.data(using: .utf8) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            print("❌ LearningExportService.writeToTemp failed: \(error)")
            return nil
        }
    }
}
