//
//  ReaderViewModel.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation
import AVFoundation
import Combine

/// 单词分析结果
struct WordAnalysis {
    var partOfSpeech: String?
    var lemma: String?
}

/// 阅读器ViewModel
class ReaderViewModel: ObservableObject {
    @Published private(set) var article: Article

    @Published var content: String = ""
    @Published var isLoadingContent: Bool = true
    @Published var isFavorite: Bool = false
    @Published private(set) var isSpeaking: Bool = false
    @Published private(set) var isPaused: Bool = false
    @Published private(set) var speakingProgress: Double = 0.0
    /// 发布日期静态格式化器，避免每次属性读取重复分配
    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static let publishedDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.setLocalizedDateFormatFromTemplate("yMMMMd")
        return formatter
    }()

    /// 缓存的正文字数与拼接文本，避免在 SwiftUI body 中重复分割/拼接
    @Published private(set) var wordCount: Int = 0
    private(set) var composedContent: String = ""

    private var loadTask: Task<Void, Never>?
    private var highlightTask: Task<Void, Never>?

    // P0-03: 分句听读同步状态（镜像 SpeechService）
    @Published private(set) var currentSentenceRange: NSRange?
    @Published private(set) var currentSentenceIndex: Int = 0
    @Published private(set) var totalSentences: Int = 0
    @Published private(set) var isRepeatCurrentSentence: Bool = false

    // P0-01：智能生词高亮与难度评估
    @Published private(set) var highlights: [HighlightToken] = []
    @Published private(set) var difficultyStats: ArticleDifficultyStats?

    // P3-02：段落级双语对照（SQLite 本地缓存）
    @Published var isBilingualMode: Bool = false
    @Published private(set) var paragraphs: [String] = []
    @Published private(set) var paragraphTranslations: [Int: String] = [:]
    @Published private(set) var translatingParagraphIndices: Set<Int> = []
    @Published private(set) var isTranslatingAllParagraphs: Bool = false
    @Published var bilingualErrorMessage: String?

    // 单词查询相关
    @Published var showingWordDefinition: Bool = false
    @Published var showingSystemDictionarySheet: Bool = false
    @Published var selectedWord: String?
    @Published var selectedWordDefinition: String?
    @Published var selectedWordDefinitions: [String] = []
    @Published var selectedWordPhonetic: String?
    @Published var selectedWordPartOfSpeech: String?
    @Published var selectedWordContext: String?
    @Published var wordAnalysis: WordAnalysis?
    @Published var selectedCategoryIdsForWord: Set<UUID> = []
    @Published var categories: [VocabularyCategory] = []
    @Published var selectedWordGroupedDefinitions: [(pos: String, definitions: [String])] = []
    @Published var selectedWordEnglishDefinition: String?

    // 句子收藏相关
    @Published var showingSentenceSaveSheet: Bool = false
    @Published var pendingSentence: String = ""
    @Published var pendingTranslation: String?
    @Published var pendingParagraphIndex: Int = 0
    @Published var pendingSentenceRange: NSRange = NSRange()
    @Published var selectedCategoryIdsForSentence: Set<UUID> = []
    @Published var clearSelectionRequestID: Int = 0

    private let databaseManager = DatabaseManager.shared
    private let feedService = FeedService.shared
    private let dictionaryService = DictionaryService.shared
    private let speechService = SpeechService.shared
    /// P0-01：监听设置变化以实时刷新高亮（autoHighlightNewWords / vocabularyLevel）
    private let userSettings = UserSettings.shared
    private var cancellables = Set<AnyCancellable>()
    /// P0-01：高亮分析任务递增令牌，避免旧任务结果覆盖新内容
    private var analysisToken: UInt64 = 0

    /// P2-02: 初始化时缓存来源名称，避免每次渲染都 fetchAllFeeds()
    private let cachedSourceName: String

    init(article: Article) {
        self.article = article
        self.isFavorite = article.isFavorite

        // 一次性解析来源名称
        if let feedId = article.feedId,
           let feed = databaseManager.fetchAllFeeds().first(where: { $0.id == feedId }) {
            self.cachedSourceName = feed.title
        } else {
            self.cachedSourceName = L("source.unknown")
        }

        loadContent()
        loadCategories()
        paragraphTranslations = databaseManager.fetchParagraphTranslations(articleId: article.id)

        // 朗读状态统一由 SpeechService.shared 驱动
        speechService.$isSpeaking
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.isSpeaking = $0 }
            .store(in: &cancellables)
        speechService.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.isPaused = $0 }
            .store(in: &cancellables)
        speechService.$speakingProgress
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.speakingProgress = $0 }
            .store(in: &cancellables)

        // P0-03: 镜像分句朗读状态，驱动正文逐句高亮与控制栏
        speechService.$currentSentenceRange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.currentSentenceRange = $0 }
            .store(in: &cancellables)
        speechService.$currentSentenceIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.currentSentenceIndex = $0 }
            .store(in: &cancellables)
        speechService.$totalSentences
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.totalSentences = $0 }
            .store(in: &cancellables)
        speechService.$isRepeatCurrentSentence
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.isRepeatCurrentSentence = $0 }
            .store(in: &cancellables)

        // 监听清除选中通知
        NotificationCenter.default.publisher(for: .clearTextSelection)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.clearSelectionRequestID += 1
            }
            .store(in: &cancellables)

        // P0-01：设置变化（高亮开关 / 词汇等级）时后台重新分析，实时更新高亮
        let highlightSettingChanges = userSettings.$readingSettings
            .map { (settings: ReadingSettings) -> (Bool, VocabularyLevel) in
                (settings.autoHighlightNewWords, settings.vocabularyLevel)
            }
            .removeDuplicates { (lhs: (Bool, VocabularyLevel), rhs: (Bool, VocabularyLevel)) -> Bool in
                lhs.0 == rhs.0 && lhs.1 == rhs.1
            }
            .dropFirst()
            .receive(on: DispatchQueue.main)
        highlightSettingChanges
            .sink { [weak self] _ in
                self?.scheduleHighlightAnalysis()
            }
            .store(in: &cancellables)
    }

    // MARK: - 文章内容

    /// 加载文章全文内容
    func loadContent() {
        loadTask?.cancel()
        isLoadingContent = true

        loadTask = Task { [weak self] in
            guard let self else { return }
            let existingContent = self.bestAvailableLocalContent()

            // P3-01: 本地导入文章（local://）直接使用本地正文，不触发任何网络抓取。
            if self.article.link.hasPrefix("local://") {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.applyLoadedContent(existingContent)
                    self.isLoadingContent = false
                }
                self.scheduleHighlightAnalysis()
                return
            }

            let shouldFetchRemoteFullContent = existingContent.count < 800 ||
                existingContent.components(separatedBy: "\n\n").count < 4

            if !shouldFetchRemoteFullContent {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.applyLoadedContent(existingContent)
                    self.isLoadingContent = false
                }
                self.scheduleHighlightAnalysis()
            } else {
                do {
                    let (fullContent, htmlContent) = try await self.feedService.fetchFullArticleContent(from: self.article.link)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        let cleanedContent = FeedService.sanitizeReadableArticleText(fullContent) ?? FeedService.cleanHTMLContent(fullContent)
                        let finalContent = cleanedContent.isEmpty ? self.bestAvailableLocalContent() : cleanedContent
                        self.applyLoadedContent(finalContent)
                        self.article.content = finalContent
                        self.article.htmlContent = htmlContent
                        self.databaseManager.updateArticle(self.article)
                        self.isLoadingContent = false
                    }
                    self.scheduleHighlightAnalysis()
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self.applyLoadedContent(self.bestAvailableLocalContent())
                        self.isLoadingContent = false
                    }
                    self.scheduleHighlightAnalysis()
                }
            }
        }
    }

    @MainActor
    private func applyLoadedContent(_ newContent: String) {
        self.content = newContent
        self.wordCount = newContent.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        self.composedContent = TextHighlightAnalyzer.composedText(from: newContent)
        self.paragraphs = Self.splitParagraphs(from: newContent)
    }

    /// P3-02: 段落切分（与精排正文段落保持一致）
    private static func splitParagraphs(from text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// P3-02: 翻译单段并写入 SQLite 本地缓存
    @MainActor
    func translateParagraph(at index: Int) async {
        guard index >= 0, index < paragraphs.count else { return }
        guard !translatingParagraphIndices.contains(index) else { return }
        bilingualErrorMessage = nil
        translatingParagraphIndices.insert(index)
        defer { translatingParagraphIndices.remove(index) }

        let text = paragraphs[index]
        do {
            let map = try await AIService.shared.translateParagraphs([(index: index, text: text)], articleTitle: article.title)
            if let translated = map[index], !translated.isEmpty {
                paragraphTranslations[index] = translated
                databaseManager.saveParagraphTranslation(
                    articleId: article.id,
                    paragraphIndex: index,
                    sourceHash: String(text.hashValue),
                    translation: translated
                )
            }
        } catch {
            bilingualErrorMessage = error.localizedDescription
        }
    }

    /// P3-02: 一键翻译所有尚未缓存的段落
    @MainActor
    func translateAllRemainingParagraphs() async {
        guard !isTranslatingAllParagraphs else { return }
        let pending: [(index: Int, text: String)] = paragraphs.enumerated().compactMap { idx, text in
            paragraphTranslations[idx] == nil ? (index: idx, text: text) : nil
        }
        guard !pending.isEmpty else { return }

        bilingualErrorMessage = nil
        isTranslatingAllParagraphs = true
        defer { isTranslatingAllParagraphs = false }

        do {
            let map = try await AIService.shared.translateParagraphs(pending, articleTitle: article.title)
            var toSave: [(index: Int, sourceHash: String, translation: String)] = []
            for item in pending {
                if let translated = map[item.index], !translated.isEmpty {
                    paragraphTranslations[item.index] = translated
                    toSave.append((index: item.index, sourceHash: String(item.text.hashValue), translation: translated))
                }
            }
            databaseManager.saveParagraphTranslations(articleId: article.id, items: toSave)
        } catch {
            bilingualErrorMessage = error.localizedDescription
        }
    }

    /// 取消后台加载与高亮分析任务（视图离开时调用）
    func cancelBackgroundTasks() {
        loadTask?.cancel()
        highlightTask?.cancel()
    }

    // MARK: - 智能高亮分析（P0-01）

    /// 在后台任务中分析正文高亮与难度，完成后回主线程写回 @Published。
    /// 关闭高亮开关时清空已有高亮，跳过后台计算。
    func scheduleHighlightAnalysis() {
        // 所有 @Published 与令牌读写统一在主 actor 执行，后台仅做纯计算。
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            self.analysisToken &+= 1
            let token = self.analysisToken

            let settings = self.userSettings.readingSettings
            let text = self.content
            guard settings.autoHighlightNewWords, !text.isEmpty else {
                self.highlights = []
                self.difficultyStats = nil
                return
            }
            let level = settings.vocabularyLevel

            // NLP 分析放到后台，3000 词长文不阻塞主线程
            self.highlightTask?.cancel()
            self.highlightTask = Task.detached(priority: .userInitiated) { [weak self] in
                let result = TextHighlightAnalyzer.analyze(content: text, level: level)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, token == self.analysisToken else { return } // 丢弃过期结果
                    self.highlights = result.tokens
                    self.difficultyStats = result.stats
                    // P3-03: 回写文章字数与生词率缓存，供列表难度徽标与 i+1 筛选使用
                    let words = self.wordCount
                    let rate = result.stats.difficultyRate
                    self.article.wordCount = words
                    self.article.difficultyRate = rate
                    self.databaseManager.updateArticleMetrics(id: self.article.id, wordCount: words, difficultyRate: rate)
                }
            }
        }
    }

    /// 标记文章为已读
    func markAsRead() {
        databaseManager.markArticleAsRead(article)
        article.isRead = true
    }

    /// P0-02: 持久化阅读进度（由 View 防抖后在主线程调用）
    func updateReadingProgress(_ progress: Double) {
        let clamped = min(1.0, max(0.0, progress))
        databaseManager.updateReadingProgress(article, progress: clamped)
        article.readingProgress = clamped
    }

    /// 切换收藏状态
    func toggleFavorite() {
        // 确保文章包含最新内容再收藏（快照会保存完整内容）
        if !content.isEmpty {
            article.content = content
            databaseManager.updateArticle(article)
        }
        let newFavoriteStatus = databaseManager.toggleArticleFavorite(article)
        isFavorite = newFavoriteStatus
        article.isFavorite = newFavoriteStatus
    }

    // MARK: - 朗读

    /// 朗读文章（P0-03: 分句模式，正文逐句高亮；range 基于与正文一致的 composedText）
    func speakArticle() {
        guard !content.isEmpty else { return }
        // 正文渲染用的拼接文本，保证朗读句 range 与 attributedText 的 UTF-16 偏移一致
        let readingText = TextHighlightAnalyzer.composedText(from: content)
        speechService.speakBySentences(
            readingText,
            onSentenceComplete: { [weak self] index in
                guard let self else { return }
                NowPlayingService.shared.update(
                    title: self.article.title,
                    sourceName: self.sourceName,
                    sentenceIndex: index + 1,
                    total: self.totalSentences
                )
            },
            onCompletion: { [weak self] in
                guard let self else { return }
                NowPlayingService.shared.stop()
                self.isSpeaking = false
            }
        )
        NowPlayingService.shared.start(title: article.title, sourceName: sourceName)
    }

    /// 停止朗读
    func stopSpeaking() {
        speechService.stop()
        NowPlayingService.shared.stop()
    }

    /// 暂停 / 继续朗读切换
    func togglePauseSpeaking() {
        if speechService.isPaused {
            speechService.resume()
            NowPlayingService.shared.setPlaying(true)
        } else {
            speechService.pause()
            NowPlayingService.shared.setPlaying(false)
        }
    }

    /// P0-03: 上一句
    func speakPreviousSentence() {
        speechService.speakPreviousSentence()
    }

    /// P0-03: 下一句
    func speakNextSentence() {
        speechService.speakNextSentence()
    }

    /// P0-03: 从指定句开始朗读（长按菜单；尚未进入分句模式时先建立句子列表）
    func speakFromSentence(_ index: Int) {
        if speechService.totalSentences == 0 {
            speakArticle()
        }
        speechService.speakFromSentence(index)
    }

    /// P0-03: 从正文 UTF-16 字符偏移所在句开始朗读（先确保分句表已建立，避免首次永远从 0 句起播）
    func speakFromCharacterOffset(_ offset: Int) {
        if speechService.totalSentences == 0 {
            speakArticle()
        }
        let index = speechService.sentenceIndex(forCharacterOffset: offset)
        speechService.speakFromSentence(index)
    }

    /// P0-03: 正文字符偏移 → 朗读句索引（供长按「从此处朗读」）
    func sentenceIndex(for offset: Int) -> Int {
        speechService.sentenceIndex(forCharacterOffset: offset)
    }

    /// P0-03: 单句复读开关
    func toggleRepeatCurrentSentence() {
        speechService.setRepeatCurrentSentence(!speechService.isRepeatCurrentSentence)
    }

    /// P0-03: 实时调速（0.75/1.0/1.25/1.5 倍 → AVSpeechUtterance.rate）
    func setSpeechRateMultiplier(_ multiplier: Double) {
        let base: Float = 0.5
        speechService.updateSpeechRate(Float(base * Float(multiplier)))
        speechService.replayCurrentSentence()
    }

    /// 朗读单个单词
    func speakWord(_ word: String) {
        speechService.speakWord(word)
    }

    /// 朗读句子
    func speakSentence(_ sentence: String) {
        speechService.speakParagraph(sentence)
    }

    // MARK: - 单词查询

    /// 查询单词
    /// - Parameters:
    ///   - word: 目标单词
    ///   - near: 双击位置在全文中的 UTF-16 偏移，用于提取最近的一处上下文
    func lookupWord(_ word: String, near: Int? = nil) {
        selectedWord = word

        // P1-04: 读取音标（美式优先），供悬浮卡片展示与写入生词本
        selectedWordPhonetic = dictionaryService.dictionaryEntries(for: word).first?.phoneticUS

        // 获取单词分析（词性、原形等）
        let pos = dictionaryService.getPartOfSpeech(for: word)
        let lemma = dictionaryService.getLemma(for: word)
        wordAnalysis = WordAnalysis(partOfSpeech: pos, lemma: lemma)

        // 使用离线词典的词性（更准确）
        if let dictPos = dictionaryService.getPartOfSpeechFromDictionary(for: word) {
            selectedWordPartOfSpeech = dictPos
        } else {
            selectedWordPartOfSpeech = pos
        }

        // 获取按词性分组的释义（支持一词多义）
        let grouped = dictionaryService.getGroupedDefinitions(for: word)
        selectedWordGroupedDefinitions = grouped

        // 获取英文释义
        selectedWordEnglishDefinition = dictionaryService.getEnglishDefinition(for: word)

        // 获取中文释义（优先使用离线词典）
        let definitions = dictionaryService.getDefinitions(for: word)
        if !definitions.isEmpty {
            selectedWordDefinitions = definitions
            selectedWordDefinition = definitions.joined(separator: "；")
        } else {
            // P1-04: 绝不把提示语写入释义，保持 nil，UI 层按空态显示提示
            selectedWordDefinitions = []
            selectedWordDefinition = nil
        }

        // 获取上下文（优先按点击位置就近提取）
        selectedWordContext = extractContextForWord(word, near: near)

        // P1-04: 无论是否查到释义，都展示悬浮卡片；无离线释义时卡片内提示并允许打开系统词典
        showingWordDefinition = true
        showingSystemDictionarySheet = false
    }

    /// 关闭单词定义卡片
    func closeWordDefinition() {
        showingWordDefinition = false
        showingSystemDictionarySheet = false
        selectedWord = nil
        selectedWordDefinition = nil
        selectedWordDefinitions = []
        selectedWordPhonetic = nil
        selectedWordGroupedDefinitions = []
        selectedWordEnglishDefinition = nil
        selectedWordPartOfSpeech = nil
        selectedWordContext = nil
        wordAnalysis = nil
        selectedCategoryIdsForWord = []
    }
    
    /// 从文章中提取单词上下文（P0-08 安全重写）
    /// - Parameters:
    ///   - word: 目标单词
    ///   - offset: 用户点击位置在全文中的 UTF-16 偏移；传入后选择距离最近的匹配项
    ///
    /// 全程使用 `Range(nsRange, in: content)` 把 UTF-16 位置转换为 String.Index，
    /// 再用 `index(_:offsetBy:limitedBy:)` 安全裁剪，杜绝把 UTF-16 location
    /// 当 Character 偏移使用导致的越界闪退；词边界匹配避免 "in" 命中 "into"。
    private func extractContextForWord(_ word: String, near offset: Int? = nil) -> String? {
        guard !content.isEmpty, !word.isEmpty else { return nil }

        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        let fullRange = NSRange(content.startIndex..., in: content)
        let matches = regex.matches(in: content, options: [], range: fullRange)
        guard var bestMatch = matches.first else { return nil }

        // 若给出点击偏移，选择最近的匹配
        if let offset {
            var bestDistance = Int.max
            for match in matches {
                let distance = abs(match.range.location - offset)
                if distance < bestDistance {
                    bestDistance = distance
                    bestMatch = match
                }
            }
        }

        // UTF-16 NSRange -> String.Index 安全转换
        guard let matchRange = Range(bestMatch.range, in: content) else { return nil }

        let contextLength = 50
        let startIndex = content.index(matchRange.lowerBound, offsetBy: -contextLength, limitedBy: content.startIndex) ?? content.startIndex
        let endIndex = content.index(matchRange.upperBound, offsetBy: contextLength, limitedBy: content.endIndex) ?? content.endIndex

        guard startIndex < endIndex else { return nil }
        let context = content[startIndex..<endIndex]
        return "...\(context)..."
    }

    // MARK: - 生词本

    /// 加载分类列表
    func loadCategories() {
        categories = databaseManager.fetchAllCategories()
        selectedCategoryIdsForWord = []
    }

    /// 添加单词到生词本
    func addToVocabulary(word: String, context: String?, categoryIds: [UUID]) {
        // 获取释义（优先使用离线词典）
        var definitionToSave: String? = nil

        // 如果当前有释义且不为空，使用它
        if let currentDef = selectedWordDefinition, !currentDef.isEmpty {
            definitionToSave = currentDef
        } else {
            // 否则尝试从离线词典获取
            definitionToSave = dictionaryService.getDefinition(for: word)
        }

        // 转换分组释义为可存储格式
        let posDefs: [PosDefinitions]? = selectedWordGroupedDefinitions.isEmpty ? nil :
            selectedWordGroupedDefinitions.map { PosDefinitions(pos: $0.pos, definitions: $0.definitions) }

        // 获取英文释义
        let englishDef = selectedWordEnglishDefinition ?? dictionaryService.getEnglishDefinition(for: word)

        let vocabulary = Vocabulary(
            word: word,
            definition: definitionToSave,
            phonetic: selectedWordPhonetic,
            partOfSpeech: selectedWordPartOfSpeech,
            exampleSentence: context,
            articleId: article.id,
            categoryIds: categoryIds,
            contextSnippet: context,
            groupedDefinitions: posDefs,
            englishDefinition: englishDef
        )

        databaseManager.addVocabulary(vocabulary)

        // P0-01：加入生词本后立即使未掌握词缓存失效并重分析，
        // 文中该词的样式从「超纲高亮」更新为「生词本高亮」。
        WordDifficultyService.shared.invalidateSavedWords()
        scheduleHighlightAnalysis()
    }

    var selectableCategoriesForWord: [VocabularyCategory] {
        categories.filter { !$0.isAllCategory }
    }

    func toggleCategorySelection(for category: VocabularyCategory) {
        guard !category.isAllCategory else { return }

        if selectedCategoryIdsForWord.contains(category.id) {
            selectedCategoryIdsForWord.remove(category.id)
        } else {
            selectedCategoryIdsForWord.insert(category.id)
        }
    }

    func isCategorySelectedForWord(_ category: VocabularyCategory) -> Bool {
        selectedCategoryIdsForWord.contains(category.id)
    }

    var selectedCategoriesForWord: [VocabularyCategory] {
        selectableCategoriesForWord.filter { selectedCategoryIdsForWord.contains($0.id) }
    }

    // MARK: - 句子收藏

    /// 开始收藏句子流程
    func saveSentence(_ sentence: String, paragraphIndex: Int, range: NSRange) {
        pendingSentence = sentence
        pendingParagraphIndex = paragraphIndex
        pendingSentenceRange = range
        selectedCategoryIdsForSentence = []

        // 自动翻译
        pendingTranslation = TranslationService.shared.quickTranslateSentence(sentence)

        showingSentenceSaveSheet = true
    }

    /// 确认保存句子
    func confirmSaveSentence(translation: String?, notes: String?, categoryIds: [UUID]) {
        let savedSentence = SavedSentence(
            sentence: pendingSentence,
            translation: translation,
            notes: notes,
            articleId: article.id,
            articleTitle: article.title,
            paragraphIndex: pendingParagraphIndex,
            charOffset: pendingSentenceRange.location,
            source: sourceName,
            categoryIds: categoryIds
        )
        _ = databaseManager.addSentence(savedSentence)
        cancelSaveSentence()
    }

    /// 取消收藏句子
    func cancelSaveSentence() {
        showingSentenceSaveSheet = false
        pendingSentence = ""
        pendingTranslation = nil
        pendingParagraphIndex = 0
        pendingSentenceRange = NSRange()
        selectedCategoryIdsForSentence = []
    }

    func toggleCategorySelectionForSentence(_ category: VocabularyCategory) {
        guard !category.isAllCategory else { return }
        if selectedCategoryIdsForSentence.contains(category.id) {
            selectedCategoryIdsForSentence.remove(category.id)
        } else {
            selectedCategoryIdsForSentence.insert(category.id)
        }
    }

    func isCategorySelectedForSentence(_ category: VocabularyCategory) -> Bool {
        selectedCategoryIdsForSentence.contains(category.id)
    }

    // MARK: - 文章信息

    /// 来源名称（init 时缓存，O(1) 读取）
    var sourceName: String {
        cachedSourceName
    }

    /// 发布日期描述（publishedAt 为空时回退到 fetchedAt）
    var publishedDateDescription: String {
        let date = article.publishedAt ?? article.fetchedAt
        return Self.relativeDateFormatter.localizedString(for: date, relativeTo: Date())
    }

    /// 发布日期格式化显示（publishedAt 为空时回退到 fetchedAt）
    var publishedDate: String {
        let date = article.publishedAt ?? article.fetchedAt
        return Self.publishedDateFormatter.string(from: date)
    }

    var displaySummary: String? {
        guard let summary = article.summary else { return nil }
        let cleaned = FeedService.cleanHTMLContent(summary)
        guard !cleaned.isEmpty, cleaned != content else { return nil }
        return cleaned
    }

    var estimatedReadingMinutes: Int {
        let count = max(wordCount, 1)
        return max(1, Int(ceil(Double(count) / 220.0)))
    }

    private func bestAvailableLocalContent() -> String {
        let candidates = [
            article.content,
            article.summary,
            article.htmlContent
        ]

        for candidate in candidates {
            let cleaned = FeedService.sanitizeReadableArticleText(candidate) ?? FeedService.cleanHTMLContent(candidate ?? "")
            if !cleaned.isEmpty {
                return cleaned
            }
        }

        return ""
    }
}
