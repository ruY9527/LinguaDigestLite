//
//  AIService.swift
//  LinguaDigestLite
//
//  P1-03: BYOK AI 流式服务层（URLSession.bytes SSE）
//

import Foundation

/// P1-03: AI 请求错误
enum AIError: LocalizedError {
    case noAPIKey
    case http(Int)
    case network(String)
    case parse

    var errorDescription: String? {
        switch self {
        case .noAPIKey: return L("ai.error.noKey")
        case .http(401), .http(403): return L("ai.error.401")
        case .http(429): return L("ai.error.429")
        case .http(let code): return String(format: L("ai.error.http"), code)
        case .network(let msg): return String(format: L("ai.error.network"), msg)
        case .parse: return L("ai.error.parse")
        }
    }
}

/// P1-03: 流式 AI 服务（主线程发布流式文本）
@MainActor
final class AIService: ObservableObject {
    static let shared = AIService()

    @Published var streamedText: String = ""
    @Published var isStreaming: Bool = false
    @Published var errorMessage: String?

    private var generation: UInt64 = 0
    private var activeStreamTask: Task<String?, Never>?
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    private init() {}

    func cancel() {
        generation &+= 1
        activeStreamTask?.cancel()
        activeStreamTask = nil
        isStreaming = false
    }

    // MARK: - 测试连接

    func testConnection() async -> Bool {
        errorMessage = nil
        let settings = AISettingsStore.shared.settings
        let key = KeychainHelper.shared.read(forKey: "ai.api.key")
        guard !key.isEmpty else {
            errorMessage = AIError.noAPIKey.errorDescription
            return false
        }
        do {
            let request = try makeTestRequest(settings: settings, key: key)
            let (_, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 {
                errorMessage = nil
                return true
            }
            throw AIError.http(code)
        } catch let e as AIError {
            errorMessage = e.errorDescription
            return false
        } catch {
            errorMessage = AIError.network(error.localizedDescription).errorDescription
            return false
        }
    }

    // MARK: - 三大能力

    func analyzeGrammar(sentence: String, context: String?) async -> String? {
        let settings = AISettingsStore.shared.settings
        if settings.provider == .deepl {
            return await stream(prompt: "", userContent: sentence)
        }
        var user = "Sentence: \(sentence)"
        if let ctx = context, !ctx.isEmpty { user += "\nContext: \(ctx)" }
        return await stream(prompt: settings.grammarPrompt, userContent: user)
    }

    func explainWordInContext(word: String, sentence: String) async -> String? {
        let settings = AISettingsStore.shared.settings
        if settings.provider == .deepl {
            return await stream(prompt: "", userContent: "\(word)\n\(sentence)")
        }
        let user = "Word: \(word)\nSentence: \(sentence)"
        return await stream(prompt: settings.wordPrompt, userContent: user)
    }

    func summarizeArticle(title: String, content: String) async -> String? {
        let settings = AISettingsStore.shared.settings
        let truncated = String(content.prefix(12000))
        if settings.provider == .deepl {
            return await stream(prompt: "", userContent: "\(title)\n\n\(truncated)")
        }
        let user = "Title: \(title)\n\nArticle:\n\(truncated)"
        return await stream(prompt: settings.summaryPrompt, userContent: user)
    }

    // MARK: - 流式核心

    private func stream(prompt: String, userContent: String) async -> String? {
        let settings = AISettingsStore.shared.settings
        let key = KeychainHelper.shared.read(forKey: "ai.api.key")
        guard !key.isEmpty else {
            errorMessage = AIError.noAPIKey.errorDescription
            return nil
        }

        cancel()
        let myGen = generation
        streamedText = ""
        errorMessage = nil
        isStreaming = true

        let task = Task<String?, Never> { [weak self] in
            guard let self else { return nil }
            defer {
                if self.generation == myGen {
                    self.isStreaming = false
                    self.activeStreamTask = nil
                }
            }

            do {
                if settings.provider == .deepl {
                    let text = try await self.deeplTranslate(text: userContent, settings: settings, key: key)
                    if self.generation == myGen { self.streamedText = text }
                    return text
                }
                let request = try self.makeStreamRequest(settings: settings, key: key, system: prompt, user: userContent)
                let (bytes, response) = try await self.session.bytes(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code < 200 || code >= 300 {
                    throw AIError.http(code)
                }

                var accumulated = ""
                for try await line in bytes.lines {
                    if self.generation != myGen || Task.isCancelled { return nil }
                    guard line.hasPrefix("data:") else { continue }
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if payload == "[DONE]" { break }
                    guard let data = payload.data(using: .utf8),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    if settings.provider == .anthropic,
                       let type = json["type"] as? String, type == "error",
                       let errObj = json["error"] as? [String: Any],
                       let msg = errObj["message"] as? String {
                        throw AIError.network(msg)
                    }
                    let piece = self.extractDelta(json, provider: settings.provider)
                    if !piece.isEmpty {
                        accumulated += piece
                        self.streamedText = accumulated
                    }
                }
                return accumulated
            } catch is CancellationError {
                return nil
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                return nil
            } catch let e as AIError {
                if self.generation == myGen { self.errorMessage = e.errorDescription }
                return nil
            } catch {
                if self.generation == myGen { self.errorMessage = AIError.network(error.localizedDescription).errorDescription }
                return nil
            }
        }
        activeStreamTask = task
        return await task.value
    }

    /// 校验 AI 接口地址：仅允许 https://（本地调试放行 localhost / 127.0.0.1），避免 API Key 明文传输
    private func validatedBaseURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            throw AIError.parse
        }
        let isLocal = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && isLocal) else {
            throw AIError.parse
        }
        return url
    }

    // MARK: - 请求构造

    private func makeStreamRequest(settings: AISettings, key: String, system: String, user: String) throws -> URLRequest {
        let url = try validatedBaseURL(settings.baseURL)
        switch settings.provider {
        case .openAICompatible:
            let endpoint = url.appendingPathComponent("chat/completions")
            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": settings.model,
                "stream": true,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            return req
        case .anthropic:
            let endpoint = url.appendingPathComponent("messages")
            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": settings.model,
                "stream": true,
                "max_tokens": 2048,
                "system": system,
                "messages": [["role": "user", "content": user]]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            return req
        case .deepl:
            throw AIError.parse // DeepL 走非流式分支
        }
    }

    private func makeTestRequest(settings: AISettings, key: String) throws -> URLRequest {
        let url = try validatedBaseURL(settings.baseURL)
        switch settings.provider {
        case .openAICompatible, .anthropic:
            var req = URLRequest(url: url.appendingPathComponent("models"))
            req.httpMethod = "GET"
            if settings.provider == .openAICompatible {
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            } else {
                req.setValue(key, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            }
            return req
        case .deepl:
            return try makeDeeplRequest(text: "Hello", settings: settings, key: key)
        }
    }

    private func makeDeeplRequest(text: String, settings: AISettings, key: String) throws -> URLRequest {
        let url = try validatedBaseURL(settings.baseURL)
        var req = URLRequest(url: url.appendingPathComponent("translate"))
        req.httpMethod = "POST"
        req.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["text": [text], "source_lang": "EN", "target_lang": "ZH"]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private func deeplTranslate(text: String, settings: AISettings, key: String) async throws -> String {
        let req = try makeDeeplRequest(text: text, settings: settings, key: key)
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code < 200 || code >= 300 { throw AIError.http(code) }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["translations"] as? [[String: Any]],
              let first = items.first,
              let translated = first["text"] as? String else { throw AIError.parse }
        return translated
    }

    // MARK: - SSE 增量解析

    private func extractDelta(_ json: [String: Any], provider: AIProvider) -> String {
        if provider == .anthropic {
            if let delta = json["delta"] as? [String: Any] {
                return (delta["text"] as? String) ?? ""
            }
            return ""
        }
        // OpenAI 兼容
        if let choices = json["choices"] as? [[String: Any]],
           let first = choices.first,
           let delta = first["delta"] as? [String: Any] {
            return (delta["content"] as? String) ?? ""
        }
        return ""
    }

    // MARK: - P3-02: 段落批量双语翻译 & 结构化全文导读

    /// 批量翻译文章段落（每批最多 5 段），返回段落索引到中文译文的映射
    func translateParagraphs(
        _ paragraphs: [(index: Int, text: String)],
        articleTitle: String
    ) async throws -> [Int: String] {
        guard !paragraphs.isEmpty else { return [:] }
        let settings = AISettingsStore.shared.settings
        let key = KeychainHelper.shared.read(forKey: "ai.api.key")
        guard !key.isEmpty else { throw AIError.noAPIKey }

        var allResults: [Int: String] = [:]

        if settings.provider == .deepl {
            for item in paragraphs {
                let translated = try await deeplTranslate(text: item.text, settings: settings, key: key)
                allResults[item.index] = translated.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return allResults
        }

        let batchSize = 5
        var offset = 0
        while offset < paragraphs.count {
            let end = min(offset + batchSize, paragraphs.count)
            let batch = Array(paragraphs[offset..<end])
            offset = end

            var payloadDict: [String: String] = [:]
            for item in batch {
                payloadDict[String(item.index)] = item.text
            }
            let jsonData = try JSONSerialization.data(withJSONObject: payloadDict, options: [.sortedKeys])
            let jsonInput = String(data: jsonData, encoding: .utf8) ?? "{}"

            let systemPrompt = """
            You are a professional English-to-Chinese editorial translator.
            Translate each numbered English paragraph into natural, accurate Simplified Chinese.
            Return ONLY a valid JSON object mapping the exact same string keys to their Chinese translations. No markdown fences, no extra commentary.
            """
            let userPrompt = "Article Title: \(articleTitle)\nParagraphs JSON:\n\(jsonInput)"

            let raw = try await completeOnce(system: systemPrompt, user: userPrompt, settings: settings, key: key)
            let cleaned = Self.stripCodeFences(raw)
            if let data = cleaned.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                for (k, v) in parsed {
                    if let idx = Int(k), let text = v as? String, !text.isEmpty {
                        allResults[idx] = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            } else if batch.count == 1 {
                // 单段回退：模型直接返回纯文本时仍可保留
                allResults[batch[0].index] = cleaned
            }
        }
        return allResults
    }

    /// 生成结构化 AI 全文导读（3 句核心摘要 + 要点列表 + 5–8 个核心词汇）
    func generateStructuredSummary(
        articleId: UUID,
        title: String,
        content: String
    ) async throws -> ArticleAISummary {
        let settings = AISettingsStore.shared.settings
        let key = KeychainHelper.shared.read(forKey: "ai.api.key")
        guard !key.isEmpty else { throw AIError.noAPIKey }

        let truncated = String(content.prefix(10000))
        if settings.provider == .deepl {
            let translated = try await deeplTranslate(text: String(truncated.prefix(1500)), settings: settings, key: key)
            return ArticleAISummary(
                articleId: articleId,
                summaryText: translated,
                keyPoints: [],
                keyWords: [],
                updatedAt: Date()
            )
        }

        let systemPrompt = """
        You are an English reading coach for Chinese learners.
        Analyze the English article and return ONLY a valid JSON object with this exact schema:
        {
          "summary": "3-sentence concise overview in Simplified Chinese",
          "keyPoints": ["key takeaway 1 in Chinese", "key takeaway 2", "key takeaway 3"],
          "keyWords": [
            {"word": "english word or phrase", "meaning": "concise Chinese meaning", "example": "short sentence from the article"}
          ]
        }
        Extract 5 to 8 high-value words or phrases. Output strict JSON only without markdown fences.
        """
        let userPrompt = "Title: \(title)\n\nArticle:\n\(truncated)"

        let raw = try await completeOnce(system: systemPrompt, user: userPrompt, settings: settings, key: key)
        let cleaned = Self.stripCodeFences(raw)

        struct RawSummaryPayload: Decodable {
            let summary: String
            let keyPoints: [String]?
            let keyWords: [ArticleKeyWord]?
        }

        if let data = cleaned.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(RawSummaryPayload.self, from: data) {
            return ArticleAISummary(
                articleId: articleId,
                summaryText: decoded.summary.trimmingCharacters(in: .whitespacesAndNewlines),
                keyPoints: decoded.keyPoints ?? [],
                keyWords: decoded.keyWords ?? [],
                updatedAt: Date()
            )
        }

        // 若模型未严格输出 JSON，降级展示纯文本摘要
        return ArticleAISummary(
            articleId: articleId,
            summaryText: cleaned,
            keyPoints: [],
            keyWords: [],
            updatedAt: Date()
        )
    }

    /// 非流式单次补全请求（用于结构化 JSON 翻译与导读）
    private func completeOnce(
        system: String,
        user: String,
        settings: AISettings,
        key: String
    ) async throws -> String {
        let url = try validatedBaseURL(settings.baseURL)
        var req: URLRequest
        switch settings.provider {
        case .openAICompatible:
            req = URLRequest(url: url.appendingPathComponent("chat/completions"))
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": settings.model,
                "stream": false,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        case .anthropic:
            req = URLRequest(url: url.appendingPathComponent("messages"))
            req.httpMethod = "POST"
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": settings.model,
                "stream": false,
                "max_tokens": 2048,
                "system": system,
                "messages": [["role": "user", "content": user]]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        case .deepl:
            return try await deeplTranslate(text: user, settings: settings, key: key)
        }

        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code < 200 || code >= 300 { throw AIError.http(code) }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIError.parse
        }

        if settings.provider == .anthropic {
            if let contentArr = json["content"] as? [[String: Any]],
               let first = contentArr.first,
               let text = first["text"] as? String {
                return text
            }
            throw AIError.parse
        } else {
            if let choices = json["choices"] as? [[String: Any]],
               let first = choices.first,
               let message = first["message"] as? [String: Any],
               let text = message["content"] as? String {
                return text
            }
            throw AIError.parse
        }
    }

    private static func stripCodeFences(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            }
            if text.hasSuffix("```") {
                text = String(text.dropLast(3))
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
