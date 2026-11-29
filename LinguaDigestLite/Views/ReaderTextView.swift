//
//  ReaderTextView.swift
//  LinguaDigestLite
//
//  Extracted from ReaderView.swift
//

import UIKit

/// 文章阅读器 UITextView 子类
final class ReaderTextView: UITextView {
    var onTranslateSelectedText: ((String, NSRange) -> Void)?
    var onSaveSentence: ((String, NSRange) -> Void)?
    /// P0-03: 长按句子菜单「从此处朗读」
    var onSpeakFromSentence: ((NSRange) -> Void)?
    /// P1-03: 长按句子菜单「AI 语法解析」
    var onAnalyzeSentence: ((String, NSRange) -> Void)?
    /// P2-04: 长按句子菜单「跟读练习」
    var onShadowSentence: ((String) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        UIMenuController.shared.menuItems = [
            UIMenuItem(title: L("action.translateSentence"), action: #selector(translateSelectedText(_:))),
            UIMenuItem(title: L("action.save"), action: #selector(saveSelectedSentence(_:))),
            UIMenuItem(title: L("action.speakFromHere"), action: #selector(speakFromSelectedSentence(_:))),
            UIMenuItem(title: L("ai.action.analyzeSentence"), action: #selector(analyzeSelectedSentence(_:))),
            UIMenuItem(title: L("shadow.action.practice"), action: #selector(shadowSelectedSentence(_:))),
            UIMenuItem(title: L("action.clearSelection"), action: #selector(clearTextSelection(_:)))
        ]
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(translateSelectedText(_:)) ||
            action == #selector(saveSelectedSentence(_:)) ||
            action == #selector(speakFromSelectedSentence(_:)) ||
            action == #selector(analyzeSelectedSentence(_:)) ||
            action == #selector(shadowSelectedSentence(_:)) ||
            action == #selector(clearTextSelection(_:)) {
            return selectedRange.length > 0
        }
        // 隐藏系统"查询/定义/翻译"菜单项
        let selName = NSStringFromSelector(action).lowercased()
        if selName.contains("lookup") || selName.contains("define") || selName.contains("_share") || selName.contains("_translate") {
            return false
        }
        return super.canPerformAction(action, withSender: sender)
    }

    @available(iOS 16.0, *)
    override func editMenu(for textRange: UITextRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        // 过滤掉系统"查询/翻译"菜单项（UIAction 和 UIMenu 子菜单）
        func shouldKeep(_ element: UIMenuElement) -> Bool {
            let blocked = ["look up", "lookup", "查询", "define", "translate", "翻译"]
            if let uiAction = element as? UIAction {
                let title = uiAction.title.lowercased()
                return !blocked.contains { title.contains($0) }
            }
            if let menu = element as? UIMenu {
                let title = menu.title.lowercased()
                if blocked.contains(where: { title.contains($0) }) {
                    return false
                }
                let filteredChildren = menu.children.filter { shouldKeep($0) }
                return !filteredChildren.isEmpty
            }
            return true
        }

        // 过滤掉系统"拷贝"，用自定义替代（拷贝后自动取消选中）
        let filteredActions = suggestedActions.filter { shouldKeep($0) }.compactMap { element -> UIMenuElement? in
            if let action = element as? UIAction {
                let title = action.title.lowercased()
                if title.contains("copy") || title.contains("拷贝") || title.contains("复制") { return nil }
            }
            return element
        }

        let copyAction = UIAction(
            title: L("common.copy"),
            image: UIImage(systemName: "doc.on.doc")
        ) { [weak self] _ in
            self?.copyAndClearSelection()
        }

        let translateAction = UIAction(
            title: L("action.translateSentence"),
            image: UIImage(systemName: "character.bubble")
        ) { [weak self] _ in
            self?.translateSelectedText(nil)
        }

        let saveSentenceAction = UIAction(
            title: L("action.save"),
            image: UIImage(systemName: "bookmark.fill")
        ) { [weak self] _ in
            self?.saveSelectedSentence(nil)
        }

        // P0-03: 从选中句子开始朗读
        let speakFromHereAction = UIAction(
            title: L("action.speakFromHere"),
            image: UIImage(systemName: "play.circle")
        ) { [weak self] _ in
            self?.speakFromSelectedSentence(nil)
        }

        // P1-03: AI 语法解析
        let analyzeAction = UIAction(
            title: L("ai.action.analyzeSentence"),
            image: UIImage(systemName: "sparkles")
        ) { [weak self] _ in
            self?.analyzeSelectedSentence(nil)
        }

        // P2-04: 跟读练习
        let shadowAction = UIAction(
            title: L("shadow.action.practice"),
            image: UIImage(systemName: "mic.circle")
        ) { [weak self] _ in
            self?.shadowSelectedSentence(nil)
        }

        let clearSelectionAction = UIAction(
            title: L("action.clearSelection"),
            image: UIImage(systemName: "xmark.circle")
        ) { [weak self] _ in
            self?.clearTextSelection(nil)
        }

        return UIMenu(children: filteredActions + [copyAction, translateAction, saveSentenceAction, speakFromHereAction, analyzeAction, shadowAction, clearSelectionAction])
    }

    @objc func translateSelectedText(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }

        let sourceText = attributedText?.string ?? text ?? ""
        let selectedText = (sourceText as NSString).substring(with: selectedRange)
        onTranslateSelectedText?(selectedText, selectedRange)
    }

    @objc func saveSelectedSentence(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        let sourceText = attributedText?.string ?? text ?? ""
        let selectedText = (sourceText as NSString).substring(with: selectedRange)
        onSaveSentence?(selectedText, selectedRange)
    }

    /// P0-03: 从选中句子开始朗读（把选中段的首字符偏移回传给 Coordinator）
    @objc func speakFromSelectedSentence(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        onSpeakFromSentence?(selectedRange)
    }

    /// P1-03: AI 语法解析选中句子
    @objc func analyzeSelectedSentence(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        let sourceText = attributedText?.string ?? text ?? ""
        let selectedText = (sourceText as NSString).substring(with: selectedRange)
        onAnalyzeSentence?(selectedText, selectedRange)
    }

    /// P2-04: 跟读练习选中句子
    @objc func shadowSelectedSentence(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        let sourceText = attributedText?.string ?? text ?? ""
        let selectedText = (sourceText as NSString).substring(with: selectedRange)
        onShadowSentence?(selectedText)
    }

    @objc func clearTextSelection(_ sender: Any?) {
        selectedRange = NSRange(location: 0, length: 0)
        resignFirstResponder()
        UIMenuController.shared.hideMenu()
    }

    func copyAndClearSelection() {
        guard selectedRange.length > 0 else { return }
        let sourceText = attributedText?.string ?? text ?? ""
        let selectedText = (sourceText as NSString).substring(with: selectedRange)
        UIPasteboard.general.string = selectedText
        // 延迟到下一个 run loop 执行，避免系统在 action 结束后恢复选区
        DispatchQueue.main.async { [weak self] in
            self?.selectedRange = NSRange(location: 0, length: 0)
        }
    }
}
