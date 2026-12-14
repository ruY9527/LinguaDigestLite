//
//  ArticleReaderTextView.swift
//  LinguaDigestLite
//
//  Extracted from ReaderView.swift
//

import SwiftUI
import UIKit
import NaturalLanguage

/// 文章阅读器 UIViewRepresentable
struct ArticleReaderTextView: UIViewRepresentable {
    let content: String
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let paragraphSpacing: CGFloat
    let fontName: String?
    let textColor: UIColor
    let backgroundColor: UIColor
    /// P0-01：智能高亮（range 基于与 buildFullText 一致的拼接文本）
    let highlights: [HighlightToken]
    let autoHighlightEnabled: Bool
    /// P0-03：当前朗读句在拼接文本中的 UTF-16 范围（淡蓝底高亮 + 自动滚动，不改动 attributedText）
    let speakingSentenceRange: NSRange?
    /// P0-04：收藏句跳转原文的临时高亮范围（黄色底，2.5 秒后渐隐）
    let targetHighlightRange: NSRange?
    /// P0-04: 目标句在正文中的相对位置（0...1），供外层精确定位滚动
    let onTargetHighlightFraction: (CGFloat) -> Void
    /// 双击单词回调：单词、屏幕坐标、单词在全文 UTF-16 中的字符偏移
    let onWordDoubleTap: (String, CGPoint, Int) -> Void
    let onCloseWordDefinition: () -> Void
    let clearSelectionRequestID: Int
    let onTranslateSelection: (String, NSRange) -> Void
    let onSaveSentence: (String, NSRange, Int) -> Void
    /// P0-03: 长按句子菜单「从此处朗读」：句子在拼接文本中的 UTF-16 range
    let onSpeakFromSentence: (NSRange) -> Void
    /// P1-03: 长按句子菜单「AI 语法解析」：句子文本与该句在拼接文本中的 UTF-16 range
    let onAnalyzeSentence: (String, NSRange) -> Void
    /// P2-04: 长按句子菜单「跟读练习」：选中句子文本
    let onShadowSentence: (String) -> Void
    /// P0-03: 当前朗读句在正文中的相对位置（0...1），供外层 ScrollView 自动滚动
    let onSpeakingSentenceFraction: (CGFloat) -> Void

    func makeUIView(context: Context) -> ReaderTextView {
        let textView = ReaderTextView()
        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.isSelectable = true
        textView.dataDetectorTypes = .link
        textView.backgroundColor = backgroundColor
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0

        textView.attributedText = buildFullText()
        refreshCoordinator(context.coordinator, textView: textView)
        context.coordinator.fingerprint = Self.fingerprint(
            content: content, fontSize: fontSize, lineHeight: lineHeight,
            paragraphSpacing: paragraphSpacing, fontName: fontName, textColor: textColor,
            highlights: highlights, autoHighlightEnabled: autoHighlightEnabled
        )

        // 双击手势识别器（查单词）
        let doubleTapGesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTapGesture.numberOfTapsRequired = 2
        textView.addGestureRecognizer(doubleTapGesture)

        // 单击手势识别器（关闭查词卡）
        let singleTapGesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTapGesture.numberOfTapsRequired = 1
        singleTapGesture.require(toFail: doubleTapGesture)
        textView.addGestureRecognizer(singleTapGesture)

        // 长按快速选中当前句子
        let longPressGesture = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPressGesture.minimumPressDuration = 0.5
        textView.addGestureRecognizer(longPressGesture)

        return textView
    }

    func updateUIView(_ textView: ReaderTextView, context: Context) {
        textView.backgroundColor = backgroundColor

        // 始终同步最新闭包与正文，避免异步加载后闭包里捕获旧 content
        refreshCoordinator(context.coordinator, textView: textView)

        // 仅当正文或排版参数真正变化时才重绘，避免 SwiftUI 任意重绘清空用户选区
        let newFingerprint = Self.fingerprint(
            content: content, fontSize: fontSize, lineHeight: lineHeight,
            paragraphSpacing: paragraphSpacing, fontName: fontName, textColor: textColor,
            highlights: highlights, autoHighlightEnabled: autoHighlightEnabled
        )
        if context.coordinator.fingerprint != newFingerprint {
            textView.attributedText = buildFullText()
            context.coordinator.fingerprint = newFingerprint
        }

        // P0-03: 当前朗读句高亮与自动滚动（不重设 attributedText，避免清空选区）
        context.coordinator.updateSpeakingHighlight(
            range: speakingSentenceRange,
            textView: textView,
            onFraction: onSpeakingSentenceFraction
        )

        // P0-04: 收藏句跳转原文的临时高亮（同样用临时属性，渐隐由外层控制）
        context.coordinator.updateTargetHighlight(
            range: targetHighlightRange,
            textView: textView,
            onFraction: onTargetHighlightFraction
        )

        context.coordinator.handleClearSelectionIfNeeded(
            requestID: clearSelectionRequestID,
            textView: textView
        )
    }

    private func refreshCoordinator(_ coordinator: Coordinator, textView: ReaderTextView) {
        coordinator.updateCallbacks(
            content: content,
            onWordDoubleTap: onWordDoubleTap,
            onCloseWordDefinition: onCloseWordDefinition,
            onTranslate: onTranslateSelection,
            onSave: onSaveSentence,
            onSpeakFromSentence: onSpeakFromSentence,
            onAnalyzeSentence: onAnalyzeSentence,
            onShadowSentence: onShadowSentence
        )
        coordinator.bindCallbacks(to: textView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ReaderTextView, context: Context) -> CGSize? {
        let fallbackWidth = (uiView.window?.windowScene?.screen.bounds.width ?? 390) - 36
        let targetWidth = proposal.width ?? fallbackWidth
        let fittingSize = uiView.sizeThatFits(CGSize(width: targetWidth, height: .greatestFiniteMagnitude))
        return CGSize(width: targetWidth, height: fittingSize.height)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    // MARK: - 渲染指纹

    private static func fingerprint(
        content: String, fontSize: CGFloat, lineHeight: CGFloat,
        paragraphSpacing: CGFloat, fontName: String?, textColor: UIColor,
        highlights: [HighlightToken], autoHighlightEnabled: Bool
    ) -> Coordinator.Fingerprint {
        Coordinator.Fingerprint(
            content: content,
            fontSize: fontSize,
            lineHeight: lineHeight,
            paragraphSpacing: paragraphSpacing,
            fontName: fontName,
            colorKey: Coordinator.colorKey(textColor),
            // 高亮关闭时忽略 token 内容，仅用开关状态参与指纹，避免关闭后切换 token 仍重绘
            highlightKey: autoHighlightEnabled ? Coordinator.highlightKey(highlights) : "off"
        )
    }

    // MARK: - 正文构建

    /// 构建正文文本
    private func buildFullText() -> NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraphs = Self.splitIntoParagraphs(content)
        let resolvedFont = fontName.flatMap { UIFont(name: $0, size: fontSize) } ?? UIFont.systemFont(ofSize: fontSize)

        for (index, paragraph) in paragraphs.enumerated() {
            let trimmedParagraph = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedParagraph.isEmpty { continue }

            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = max(0, fontSize * lineHeight - fontSize)
            paragraphStyle.paragraphSpacingBefore = index == 0 ? 0 : paragraphSpacing * 0.25
            paragraphStyle.paragraphSpacing = paragraphSpacing

            let paragraphText = index < paragraphs.count - 1 ? trimmedParagraph + "\n\n" : trimmedParagraph
            let paragraphAttr = NSMutableAttributedString(string: paragraphText)
            let fullRange = NSRange(location: 0, length: paragraphAttr.length)
            paragraphAttr.addAttribute(.font, value: resolvedFont, range: fullRange)
            paragraphAttr.addAttribute(.foregroundColor, value: textColor, range: fullRange)
            paragraphAttr.addAttribute(.paragraphStyle, value: paragraphStyle, range: fullRange)
            result.append(paragraphAttr)
        }

        // P0-01：应用智能高亮。token 的 range 基于与 composedText 一致的拼接文本，
        // 这里逐条裁剪到有效范围，避免越界崩溃。
        if autoHighlightEnabled && !highlights.isEmpty {
            let amber = UIColor(red: 0.85, green: 0.55, blue: 0.10, alpha: 1.0)
            let blue = UIColor(red: 0.20, green: 0.45, blue: 0.85, alpha: 0.75)
            for token in highlights {
                let location = max(0, token.range.location)
                let upperBound = min(result.length, token.range.location + token.range.length)
                guard upperBound > location else { continue }
                let safeRange = NSRange(location: location, length: upperBound - location)
                switch token.kind {
                case .savedVocabulary:
                    result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: safeRange)
                    result.addAttribute(.underlineColor, value: amber, range: safeRange)
                case .aboveLevel:
                    let style: NSUnderlineStyle = [.patternDot, .single]
                    result.addAttribute(.underlineStyle, value: style.rawValue, range: safeRange)
                    result.addAttribute(.underlineColor, value: blue, range: safeRange)
                }
            }
        }

        return result
    }

    /// 智能分割段落：保留原文标点，绝不改写 `.!?`
    static func splitIntoParagraphs(_ text: String) -> [String] {
        // 1. 已有的空行分段，直接采用
        let doubleNewlineParagraphs = text.components(separatedBy: "\n\n")
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if doubleNewlineParagraphs.count > 1 {
            return doubleNewlineParagraphs
        }

        // 2. 单行分段（列表/诗歌等）
        let singleNewlineParagraphs = text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if singleNewlineParagraphs.count > 1 {
            return singleNewlineParagraphs
        }

        // 3. 单段长文：按自然句切分后每 4 句成一段，保留原始标点
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { tokenRange, _ in
            let sentence = String(text[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
            return true
        }
        guard !sentences.isEmpty else { return [text] }

        var result: [String] = []
        var current = ""
        var count = 0
        for sentence in sentences {
            if !current.isEmpty { current += " " }
            current += sentence
            count += 1
            if count >= 4 {
                result.append(current)
                current = ""
                count = 0
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// 根据 UTF-16 字符偏移量计算所在段落索引（与 buildFullText 的 trim 逻辑保持一致）
    static func paragraphIndexForCharacterOffset(_ offset: Int, in text: String) -> Int {
        let trimmedParagraphs = splitIntoParagraphs(text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var cumulativeOffset = 0
        for (index, paragraph) in trimmedParagraphs.enumerated() {
            let paragraphLength = (paragraph as NSString).length
            if offset < cumulativeOffset + paragraphLength {
                return index
            }
            cumulativeOffset += paragraphLength + (index < trimmedParagraphs.count - 1 ? 2 : 0)
        }
        return max(0, trimmedParagraphs.count - 1)
    }

    // MARK: - Coordinator

    class Coordinator: NSObject {
        struct Fingerprint: Equatable {
            let content: String
            let fontSize: CGFloat
            let lineHeight: CGFloat
            let paragraphSpacing: CGFloat
            let fontName: String?
            let colorKey: String
            let highlightKey: String
        }

        var fingerprint: Fingerprint?
        private var handledClearSelectionRequestID: Int = 0

        // 回调始终保存最新引用；闭包经 bindCallbacks 转发，捕获的是属性读取时的最新值
        private var currentContent: String = ""
        private var onWordDoubleTap: ((String, CGPoint, Int) -> Void)?
        private var onCloseWordDefinition: (() -> Void)?
        private var onTranslate: ((String, NSRange) -> Void)?
        private var onSave: ((String, NSRange, Int) -> Void)?
        private var onSpeakFromSentence: ((NSRange) -> Void)?
        private var onAnalyzeSentence: ((String, NSRange) -> Void)?
        private var onShadowSentence: ((String) -> Void)?
        /// P0-03: 当前朗读句高亮的稳定属性标记
        private var speakingHighlightRange: NSRange?
        /// P0-04: 收藏句跳转原文临时高亮的稳定属性标记
        private var targetHighlightRange: NSRange?

        func updateCallbacks(
            content: String,
            onWordDoubleTap: @escaping (String, CGPoint, Int) -> Void,
            onCloseWordDefinition: @escaping () -> Void,
            onTranslate: @escaping (String, NSRange) -> Void,
            onSave: @escaping (String, NSRange, Int) -> Void,
            onSpeakFromSentence: @escaping (NSRange) -> Void,
            onAnalyzeSentence: @escaping (String, NSRange) -> Void,
            onShadowSentence: @escaping (String) -> Void
        ) {
            self.currentContent = content
            self.onWordDoubleTap = onWordDoubleTap
            self.onCloseWordDefinition = onCloseWordDefinition
            self.onTranslate = onTranslate
            self.onSave = onSave
            self.onSpeakFromSentence = onSpeakFromSentence
            self.onAnalyzeSentence = onAnalyzeSentence
            self.onShadowSentence = onShadowSentence
        }

        func bindCallbacks(to textView: ReaderTextView) {
            let content = currentContent
            textView.onTranslateSelectedText = { [weak self] text, range in
                self?.onTranslate?(text, range)
            }
            textView.onSaveSentence = { [weak self] text, range in
                guard let self, let onSave = self.onSave else { return }
                let paragraphIndex = ArticleReaderTextView.paragraphIndexForCharacterOffset(range.location, in: content)
                onSave(text, range, paragraphIndex)
            }
            textView.onSpeakFromSentence = { [weak self] range in
                self?.onSpeakFromSentence?(range)
            }
            textView.onAnalyzeSentence = { [weak self] text, range in
                self?.onAnalyzeSentence?(text, range)
            }
            textView.onShadowSentence = { [weak self] text in
                self?.onShadowSentence?(text)
            }
        }

        /// 统一重绘朗读句与跳转目标句的背景高亮，避免二者相互清除
        private func reapplyBackgroundHighlights(
            previousRange: NSRange?,
            on textView: UITextView
        ) {
            let storage = textView.textStorage
            let textLength = storage.length
            let savedSelection = textView.selectedRange

            storage.beginEditing()
            if let previous = previousRange {
                let upper = min(textLength, previous.location + previous.length)
                if upper > previous.location {
                    storage.removeAttribute(
                        .backgroundColor,
                        range: NSRange(location: previous.location, length: upper - previous.location)
                    )
                }
            }
            if let speaking = speakingHighlightRange, speaking.length > 0 {
                let upper = min(textLength, speaking.location + speaking.length)
                if upper > speaking.location {
                    let safe = NSRange(location: speaking.location, length: upper - speaking.location)
                    let highlight = UIColor(red: 0.85, green: 0.92, blue: 1.0, alpha: 0.55)
                    storage.addAttribute(.backgroundColor, value: highlight, range: safe)
                }
            }
            if let target = targetHighlightRange, target.length > 0 {
                let upper = min(textLength, target.location + target.length)
                if upper > target.location {
                    let safe = NSRange(location: target.location, length: upper - target.location)
                    let highlight = UIColor(red: 1.0, green: 0.85, blue: 0.35, alpha: 0.75)
                    storage.addAttribute(.backgroundColor, value: highlight, range: safe)
                }
            }
            storage.endEditing()

            if textView.selectedRange != savedSelection,
               savedSelection.location + savedSelection.length <= textLength {
                textView.selectedRange = savedSelection
            }
        }

        /// P0-03: 直接更新 textStorage 背景色属性给当前朗读句加淡蓝底色并自动滚动。
        /// 仅在 range 真正变化时回调 onFraction，避免触发 SwiftUI 重绘死循环。
        func updateSpeakingHighlight(
            range: NSRange?,
            textView: UITextView,
            onFraction: @escaping (CGFloat) -> Void
        ) {
            let rangeChanged = speakingHighlightRange?.location != range?.location
                || speakingHighlightRange?.length != range?.length
            let previous = speakingHighlightRange
            speakingHighlightRange = range

            reapplyBackgroundHighlights(previousRange: previous, on: textView)

            guard rangeChanged, let range, range.length > 0 else { return }
            let textLength = textView.textStorage.length
            let upper = min(textLength, range.location + range.length)
            guard upper > range.location else { return }
            let fraction = min(1, max(0, CGFloat(range.location) / CGFloat(max(textLength, 1))))
            DispatchQueue.main.async {
                onFraction(fraction)
            }
        }

        /// P0-04: 收藏句跳转原文的临时黄色底高亮；range 为 nil 时清除。
        /// 直接更新 textStorage 背景色属性，不动 attributedText，渐隐由外层把 range 置 nil 触发。
        func updateTargetHighlight(
            range: NSRange?,
            textView: UITextView,
            onFraction: ((CGFloat) -> Void)? = nil
        ) {
            let rangeChanged = targetHighlightRange?.location != range?.location
                || targetHighlightRange?.length != range?.length
            let previous = targetHighlightRange
            targetHighlightRange = range

            reapplyBackgroundHighlights(previousRange: previous, on: textView)

            guard rangeChanged, let range, range.length > 0 else { return }
            let textLength = textView.textStorage.length
            let upper = min(textLength, range.location + range.length)
            guard upper > range.location else { return }
            let fraction = min(1, max(0, CGFloat(range.location) / CGFloat(max(textLength, 1))))
            DispatchQueue.main.async {
                onFraction?(fraction)
            }
        }

        static func colorKey(_ color: UIColor) -> String {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return "\(r),\(g),\(b),\(a)"
        }

        /// 将高亮 token 列表序列化为稳定指纹字符串（顺序敏感）。
        static func highlightKey(_ tokens: [HighlightToken]) -> String {
            var parts: [String] = []
            parts.reserveCapacity(tokens.count)
            for token in tokens {
                let kind = token.kind == .savedVocabulary ? "s" : "a"
                parts.append("\(kind):\(token.range.location):\(token.range.length)")
            }
            return parts.joined(separator: "|")
        }

        func handleClearSelectionIfNeeded(requestID: Int, textView: UITextView) {
            guard requestID != handledClearSelectionRequestID else { return }

            handledClearSelectionRequestID = requestID
            if let textView = textView as? ReaderTextView {
                textView.clearTextSelection(nil)
            } else {
                textView.selectedRange = NSRange(location: 0, length: 0)
                textView.resignFirstResponder()
            }
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let textView = gesture.view as? UITextView else { return }

            let location = gesture.location(in: textView)
            guard let position = textView.closestPosition(to: location) else { return }
            let characterIndex = textView.offset(from: textView.beginningOfDocument, to: position)

            if characterIndex < textView.attributedText.length {
                let text = textView.attributedText.string as NSString
                let wordRange = wordRangeAt(characterIndex, in: text)
                let word = text.substring(with: wordRange)
                let cleanedWord = word.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces))

                if isLookupCandidate(cleanedWord) {
                    let globalPosition = textView.convert(location, to: textView.window)
                    onWordDoubleTap?(cleanedWord, globalPosition, characterIndex)
                    highlightWord(textView, range: wordRange)
                }
            }
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began else { return }
            guard let textView = gesture.view as? UITextView else { return }

            let location = gesture.location(in: textView)
            guard let position = textView.closestPosition(to: location) else { return }
            let characterIndex = textView.offset(from: textView.beginningOfDocument, to: position)

            if characterIndex < textView.attributedText.length {
                let text = textView.attributedText.string as NSString
                let sentenceRange = sentenceRangeAt(characterIndex, in: text)
                let sentence = text.substring(with: sentenceRange)
                let cleanedSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)

                if cleanedSentence.count >= 5 {
                    textView.selectedRange = sentenceRange
                    textView.becomeFirstResponder()
                    if let start = textView.position(from: textView.beginningOfDocument, offset: sentenceRange.location),
                       let end = textView.position(from: start, offset: sentenceRange.length),
                       let textRange = textView.textRange(from: start, to: end) {
                        let rect = textView.firstRect(for: textRange)
                        UIMenuController.shared.showMenu(from: textView, rect: rect)
                    }
                }
            }
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            onCloseWordDefinition?()
        }

        private func wordRangeAt(_ index: Int, in text: NSString) -> NSRange {
            var start = index
            var end = index

            while start > 0 {
                let char = text.character(at: start - 1)
                if isWordBoundary(char) { break }
                start -= 1
            }

            while end < text.length {
                let char = text.character(at: end)
                if isWordBoundary(char) { break }
                end += 1
            }

            return NSRange(location: start, length: end - start)
        }

        /// 获取句子范围
        private func sentenceRangeAt(_ index: Int, in text: NSString) -> NSRange {
            var start = index
            var end = index

            while start > 0 {
                let char = text.character(at: start - 1)
                if isSentenceBoundary(char) { break }
                start -= 1
            }

            while end < text.length {
                let char = text.character(at: end)
                if isSentenceBoundary(char) && end > index {
                    end += 1
                    break
                }
                end += 1
            }

            return NSRange(location: start, length: end - start)
        }

        /// 判断是否是句子边界
        private func isSentenceBoundary(_ char: UniChar) -> Bool {
            return char == 46 ||   // .
                   char == 63 ||   // ?
                   char == 33 ||   // !
                   char == 10 ||   // newline
                   char == 8226 || // • (bullet)
                   char == 13      // CR
        }

        /// 词边界：字母、数字、词内撇号（' ’）与词内连字符（-）属于词内，其余空白/标点/符号均为边界
        private func isWordBoundary(_ char: UniChar) -> Bool {
            guard let scalar = UnicodeScalar(char) else { return true }
            if scalar.properties.isAlphabetic || scalar.properties.numericType != nil { return false }
            if char == 39 || char == 8217 { return false } // ' ’
            if char == 45 { return false }                 // -
            if char == 8201 || char == 8211 { return false } // ‑ 不换行连字符 / – 连接号
            return true
        }

        private func isLookupCandidate(_ word: String) -> Bool {
            guard !word.isEmpty else { return false }
            return word.rangeOfCharacter(from: .letters) != nil
        }

        private func highlightWord(_ textView: UITextView, range: NSRange) {
            textView.selectedRange = range
        }
    }
}
