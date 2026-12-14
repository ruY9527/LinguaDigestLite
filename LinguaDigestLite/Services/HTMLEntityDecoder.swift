//
//  HTMLEntityDecoder.swift
//  LinguaDigestLite
//
//  Extracted from FeedService.swift
//

import Foundation

/// HTML实体解码器
enum HTMLEntityDecoder {

    // P0-07: 正则预编译为 static，避免每次解码重复编译。
    private static let hexRegex = try? NSRegularExpression(pattern: "&#[xX]([0-9a-fA-F]+);", options: [])
    // P0-07: 原表达式 "&([0-9]+);" 漏掉了 '#'，标准十进制实体为 &#NNNN;
    private static let decimalRegex = try? NSRegularExpression(pattern: "&#([0-9]+);", options: [])
    // P0-07: 无分号实体仅在后面不跟字母/数字/下划线/分号时才解码，
    // 避免误伤 `?a=1&amp_id=2` 这类 URL 参数。
    private static let semicolonlessRegex = try? NSRegularExpression(
        pattern: "&(amp|lt|gt|quot|apos|nbsp)(?![a-zA-Z0-9_;])", options: []
    )

    /// 预排序命名实体表（长键优先，排除 &amp;），避免每次解码重复排序 115 个条目
    private static let sortedNamedEntities: [(key: String, value: String)] = namedEntities
        .filter { $0.key != "&amp;" }
        .sorted { $0.key.count > $1.key.count }

    /// 解码HTML实体（完整版）
    static func decodeHTMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }

        // 1. 十六进制 &#xNNNN; / 十进制 &#NNNN; 数字实体
        var result = decodeNumericEntities(text, regex: hexRegex, radix: 16)
        result = decodeNumericEntities(result, regex: decimalRegex, radix: 10)

        // 2. 命名实体：区分大小写（&eacute; 与 &Eacute; 不再互相干扰），
        //    长键优先，且跳过 &amp; —— 留到最后解码，避免 &amp;lt; 被二次解码为 "<"。
        for (entity, replacement) in sortedNamedEntities {
            result = result.replacingOccurrences(of: entity, with: replacement, options: [])
        }

        // 3. 无分号实体（安全匹配，后跟字母/数字/下划线/分号时不解码）
        result = decodeSemicolonlessEntities(result)

        // 4. &amp; 必须最后解码，避免 &amp;lt; 被二次解码
        result = result.replacingOccurrences(of: "&amp;", with: "&", options: [])
        return result
    }

    /// 解码不带分号的遗留实体（&amp &lt &gt &quot &apos &nbsp）
    private static func decodeSemicolonlessEntities(_ text: String) -> String {
        guard let regex = semicolonlessRegex else { return text }
        let replacements: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "
        ]
        var result = text
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, options: [], range: range)

        for match in matches.reversed() {
            guard let nameRange = Range(match.range(at: 1), in: text),
                  let fullRange = Range(match.range, in: text),
                  let replacement = replacements[String(text[nameRange])] else { continue }
            result.replaceSubrange(fullRange, with: replacement)
        }
        return result
    }

    /// 数字实体通用解码（从后往前替换，避免索引失效）
    private static func decodeNumericEntities(_ text: String, regex: NSRegularExpression?, radix: Int) -> String {
        guard let regex else { return text }
        var result = text
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, options: [], range: range)

        for match in matches.reversed() {
            guard let numRange = Range(match.range(at: 1), in: text),
                  let fullRange = Range(match.range, in: text) else { continue }
            let numString = String(text[numRange])
            guard let codePoint = UInt32(numString, radix: radix),
                  let scalar = UnicodeScalar(codePoint) else { continue }
            result.replaceSubrange(fullRange, with: String(Character(scalar)))
        }
        return result
    }

    /// 解码十六进制HTML实体 &#xNNNN;
    static func decodeHexEntities(_ text: String) -> String {
        decodeNumericEntities(text, regex: hexRegex, radix: 16)
    }

    /// 解码十进制HTML实体 &#NNNN;
    static func decodeDecimalEntities(_ text: String) -> String {
        decodeNumericEntities(text, regex: decimalRegex, radix: 10)
    }

    // MARK: - Named Entities

    static let namedEntities: [String: String] = [
        "&nbsp;": " ",
        "&amp;": "&",
        "&lt;": "<",
        "&gt;": ">",
        "&quot;": "\"",
        "&apos;": "'",
        "&mdash;": "—",
        "&ndash;": "–",
        "&hellip;": "…",
        "&copy;": "©",
        "&reg;": "®",
        "&trade;": "™",
        "&bull;": "•",
        "&middot;": "·",
        "&para;": "¶",
        "&sect;": "§",
        "&deg;": "°",
        "&plusmn;": "±",
        "&times;": "×",
        "&divide;": "÷",
        "&frac12;": "½",
        "&frac14;": "¼",
        "&frac34;": "¾",
        "&euro;": "€",
        "&pound;": "£",
        "&yen;": "¥",
        "&cent;": "¢",
        "&dollar;": "$",
        "&rsquo;": "'",
        "&lsquo;": "'",
        "&rdquo;": "\"",
        "&ldquo;": "\"",
        "&sbquo;": "‚",
        "&bdquo;": "„",
        "&circ;": "ˆ",
        "&tilde;": "˜",
        "&acute;": "´",
        "&cedil;": "¸",
        "&uml;": "¨",
        "&laquo;": "«",
        "&raquo;": "»",
        "&iexcl;": "¡",
        "&iquest;": "¿",
        "&brvbar;": "¦",
        "&curren;": "¤",
        "&not;": "¬",
        "&ordf;": "ª",
        "&ordm;": "º",
        "&macr;": "¯",
        "&micro;": "µ",
        "&sup1;": "¹",
        "&sup2;": "²",
        "&sup3;": "³",
        "&agrave;": "à",
        "&aacute;": "á",
        "&acirc;": "â",
        "&atilde;": "ã",
        "&auml;": "ä",
        "&aring;": "å",
        "&aelig;": "æ",
        "&ccedil;": "ç",
        "&egrave;": "è",
        "&eacute;": "é",
        "&ecirc;": "ê",
        "&euml;": "ë",
        "&igrave;": "ì",
        "&iacute;": "í",
        "&icirc;": "î",
        "&iuml;": "ï",
        "&eth;": "ð",
        "&ntilde;": "ñ",
        "&ograve;": "ò",
        "&oacute;": "ó",
        "&ocirc;": "ô",
        "&otilde;": "õ",
        "&ouml;": "ö",
        "&oslash;": "ø",
        "&ugrave;": "ù",
        "&uacute;": "ú",
        "&ucirc;": "û",
        "&uuml;": "ü",
        "&yacute;": "ý",
        "&thorn;": "þ",
        "&yuml;": "ÿ",
        "&Agrave;": "À",
        "&Aacute;": "Á",
        "&Acirc;": "Â",
        "&Atilde;": "Ã",
        "&Auml;": "Ä",
        "&Aring;": "Å",
        "&AElig;": "Æ",
        "&Ccedil;": "Ç",
        "&Egrave;": "È",
        "&Eacute;": "É",
        "&Ecirc;": "Ê",
        "&Euml;": "Ë",
        "&Igrave;": "Ì",
        "&Iacute;": "Í",
        "&Icirc;": "Î",
        "&Iuml;": "Ï",
        "&ETH;": "Ð",
        "&Ntilde;": "Ñ",
        "&Ograve;": "Ò",
        "&Oacute;": "Ó",
        "&Ocirc;": "Ô",
        "&Otilde;": "Õ",
        "&Ouml;": "Ö",
        "&Oslash;": "Ø",
        "&Ugrave;": "Ù",
        "&Uacute;": "Ú",
        "&Ucirc;": "Û",
        "&Uuml;": "Ü",
        "&Yacute;": "Ý",
        "&THORN;": "Þ",
        "&szlig;": "ß"
    ]
}
