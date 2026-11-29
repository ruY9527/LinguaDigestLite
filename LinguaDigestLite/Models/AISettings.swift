//
//  AISettings.swift
//  LinguaDigestLite
//
//  P1-03: BYOK AI 配置（API Key 存 Keychain，其余配置存 UserDefaults）
//

import Foundation

/// P1-03: AI Provider 类型
enum AIProvider: String, Codable, CaseIterable, Identifiable {
    case openAICompatible
    case anthropic
    case deepl

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAICompatible: return L("ai.provider.openai")
        case .anthropic: return L("ai.provider.anthropic")
        case .deepl: return L("ai.provider.deepl")
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openAICompatible: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .deepl: return "https://api-free.deepl.com/v2"
        }
    }

    var defaultModel: String {
        switch self {
        case .openAICompatible: return "gpt-4o-mini"
        case .anthropic: return "claude-3-5-haiku-latest"
        case .deepl: return ""
        }
    }
}

/// P1-03: AI 配置（不含密钥，密钥单独存 Keychain）
struct AISettings: Codable {
    var provider: AIProvider = .openAICompatible
    var baseURL: String = AIProvider.openAICompatible.defaultBaseURL
    var model: String = AIProvider.openAICompatible.defaultModel
    var isEnabled: Bool = false

    // 可编辑 Prompt 模板
    var grammarPrompt: String = "You are an English grammar expert. Analyze the sentence's core structure (subject/predicate/object), clauses, key phrases, and provide a natural Chinese translation. Respond in Markdown."
    var wordPrompt: String = "You are an English lexicographer. Explain the exact meaning and usage of the word in the given sentence, including nuance and common collocations. Respond in Chinese Markdown."
    var summaryPrompt: String = "You are a reading assistant. Produce a structured bilingual (Chinese/English) summary, key points, and 3 thought-provoking questions for the article. Respond in Markdown."

    private enum CodingKeys: String, CodingKey {
        case provider, baseURL, model, isEnabled, grammarPrompt, wordPrompt, summaryPrompt
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = (try c.decodeIfPresent(AIProvider.self, forKey: .provider)) ?? .openAICompatible
        baseURL = (try c.decodeIfPresent(String.self, forKey: .baseURL)) ?? provider.defaultBaseURL
        model = (try c.decodeIfPresent(String.self, forKey: .model)) ?? provider.defaultModel
        isEnabled = (try c.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? false
        grammarPrompt = (try c.decodeIfPresent(String.self, forKey: .grammarPrompt)) ?? AISettings().grammarPrompt
        wordPrompt = (try c.decodeIfPresent(String.self, forKey: .wordPrompt)) ?? AISettings().wordPrompt
        summaryPrompt = (try c.decodeIfPresent(String.self, forKey: .summaryPrompt)) ?? AISettings().summaryPrompt
    }
}

/// P1-03: AI 配置存储（UserDefaults 存配置，Keychain 存密钥）
final class AISettingsStore {
    static let shared = AISettingsStore()
    private let defaults = UserDefaults.standard
    private let settingsKey = "aiSettings"

    private init() {}

    var settings: AISettings {
        get {
            guard let data = defaults.data(forKey: settingsKey),
                  let decoded = try? JSONDecoder().decode(AISettings.self, from: data) else {
                return AISettings()
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: settingsKey)
            }
        }
    }

    var hasAPIKey: Bool {
        !KeychainHelper.shared.read(forKey: "ai.api.key").isEmpty
    }

    /// 是否已完整配置（开启 + 有密钥）
    var isConfigured: Bool {
        settings.isEnabled && hasAPIKey
    }
}
