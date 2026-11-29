//
//  ReviewMode.swift
//  LinguaDigestLite
//
//  P1-01: 多元化复习模式定义
//

import Foundation

/// P1-01: 词汇/句子复习模式
enum ReviewMode: String, CaseIterable, Codable, Identifiable {
    case flashcard
    case cloze
    case listening
    case spelling
    case sentence

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .flashcard: return L("review.mode.flashcard")
        case .cloze: return L("review.mode.cloze")
        case .listening: return L("review.mode.listening")
        case .spelling: return L("review.mode.spelling")
        case .sentence: return L("review.mode.sentence")
        }
    }

    var icon: String {
        switch self {
        case .flashcard: return "rectangle.on.rectangle"
        case .cloze: return "text.badge.checkmark"
        case .listening: return "ear"
        case .spelling: return "keyboard"
        case .sentence: return "quote.bubble"
        }
    }

    var hint: String {
        switch self {
        case .flashcard: return L("review.mode.flashcard.hint")
        case .cloze: return L("review.mode.cloze.hint")
        case .listening: return L("review.mode.listening.hint")
        case .spelling: return L("review.mode.spelling.hint")
        case .sentence: return L("review.mode.sentence.hint")
        }
    }

    /// 是否为词汇复习模式（sentence 走独立的句子复习会话）
    var isVocabularyMode: Bool { self != .sentence }
}
