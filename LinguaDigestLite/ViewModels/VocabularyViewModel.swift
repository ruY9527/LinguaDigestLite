//
//  VocabularyViewModel.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation
import Combine

/// 生词筛选状态类型
enum VocabularyFilterType: String, CaseIterable {
    case all = "all"
    case mastered = "mastered"
    case learning = "learning"
    case reviewToday = "reviewToday"

    var displayName: String {
        switch self {
        case .all: return L("stat.total")
        case .mastered: return L("stat.mastered")
        case .learning: return L("stat.learning")
        case .reviewToday: return L("stat.reviewDue")
        }
    }

    var color: String {
        switch self {
        case .all: return "#007AFF"      // 蓝色
        case .mastered: return "#34C759" // 绿色
        case .learning: return "#FF9500" // 橙色
        case .reviewToday: return "#FF3B30" // 红色
        }
    }
    
    var icon: String {
        switch self {
        case .all: return "book.fill"
        case .mastered: return "checkmark.seal.fill"
        case .learning: return "book.pages.fill"
        case .reviewToday: return "clock.fill"
        }
    }
}

/// P3-04: 生词列表排序选项
enum VocabularySortOption: String, CaseIterable {
    case addedDesc
    case nextReviewAsc
    case masteryAsc
    case alphabetical

    var displayName: String {
        switch self {
        case .addedDesc: return L("vocab.sort.added")
        case .nextReviewAsc: return L("vocab.sort.nextReview")
        case .masteryAsc: return L("vocab.sort.mastery")
        case .alphabetical: return L("vocab.sort.alpha")
        }
    }
}

/// P3-04: 生词列表快速筛选
enum VocabularyListFilter: String, CaseIterable {
    case all
    case unmastered
    case hardWords

    var displayName: String {
        switch self {
        case .all: return L("vocab.filter.all")
        case .unmastered: return L("vocab.filter.unmastered")
        case .hardWords: return L("vocab.filter.hardWords")
        }
    }
}

/// P3-04: 本次复习战报统计
struct ReviewSessionSummary: Equatable {
    var totalReviewed: Int = 0
    var correctCount: Int = 0
    var totalQuality: Int = 0
    var leveledUpWords: [String] = []

    var accuracyRate: Double {
        guard totalReviewed > 0 else { return 0 }
        return Double(correctCount) / Double(totalReviewed)
    }

    var averageQuality: Double {
        guard totalReviewed > 0 else { return 0 }
        return Double(totalQuality) / Double(totalReviewed)
    }
}

/// 生词本ViewModel
@MainActor
class VocabularyViewModel: ObservableObject {
    @Published var vocabulary: [Vocabulary] = []
    @Published var todayReviewWords: [Vocabulary] = []
    @Published var categories: [VocabularyCategory] = []
    @Published var selectedCategory: VocabularyCategory?
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var showingReviewMode: Bool = false
    @Published var showingCategoryManagement: Bool = false
    @Published var currentReviewWord: Vocabulary?
    @Published var reviewCompletedCount: Int = 0

    /// P0-06: 独立复习会话队列。评分期间只索引该快照，完全不受后台
    /// vocabulary 刷新影响，杜绝"每评一个词就跳过下一个词"。
    @Published private(set) var reviewSessionWords: [Vocabulary] = []
    @Published private(set) var reviewSessionIndex: Int = 0

    /// P1-01: 当前复习模式与模式选择器
    @Published var reviewMode: ReviewMode = .flashcard
    @Published var showingReviewModePicker: Bool = false

    /// P3-04: 列表排序、快捷筛选与本轮复习战报
    @Published var sortOption: VocabularySortOption = .addedDesc
    @Published var listFilter: VocabularyListFilter = .all
    @Published private(set) var sessionSummary: ReviewSessionSummary = ReviewSessionSummary()
    @Published private(set) var isHardWordReviewSession: Bool = false

    /// 筛选状态
    @Published var filterType: VocabularyFilterType = .all
    @Published var showingFilteredList: Bool = false
    @Published private(set) var hasAnyVocabulary: Bool = false

    private let databaseManager = DatabaseManager.shared
    private let dictionaryService = DictionaryService.shared
    private let speechService = SpeechService.shared
    private var cancellables = Set<AnyCancellable>()

    init() {
        observeVocabularyChanges()
        loadCategories()
        loadVocabulary()
    }

    private func observeVocabularyChanges() {
        NotificationCenter.default.publisher(for: .vocabularyDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                // P0-06: 复习进行中不打断会话状态；仅刷新底层数据。
                Task { @MainActor [weak self] in
                    guard let self, !self.showingReviewMode else { return }
                    self.reloadData()
                }
            }
            .store(in: &cancellables)
    }

    /// 加载分类
    func loadCategories() {
        categories = databaseManager.fetchAllCategories()
        // 如果当前选中的分类不在列表中，或者没有选中，默认选中“全部”
        if selectedCategory == nil || !categories.contains(where: { $0.id == selectedCategory?.id }) {
            selectedCategory = allCategory
        }
    }

    /// 缓存各分类生词数与全库总数，避免视图渲染期查 SQLite
    @Published private(set) var categoryCounts: [UUID: Int] = [:]
    @Published private(set) var allVocabularyCount: Int = 0

    /// 已尝试过离线释义回填的词条 ID（生命周期内记忆化，避免反复查询无离线词条的单词）
    private var attemptedBackfillWordIds = Set<UUID>()
    private var backfillTask: Task<Void, Never>?

    /// 加载所有生词
    func loadVocabulary() {
        let allWords = databaseManager.fetchAllVocabulary()
        allVocabularyCount = allWords.count
        hasAnyVocabulary = !allWords.isEmpty

        var counts: [UUID: Int] = [:]
        for word in allWords {
            for cid in word.categoryIds {
                counts[cid, default: 0] += 1
            }
        }
        categoryCounts = counts

        let categoryId = selectedCategory?.isAllCategory == true ? nil : selectedCategory?.id
        if let categoryId {
            vocabulary = allWords.filter { $0.belongs(to: categoryId) }
        } else {
            vocabulary = allWords
        }

        guard !vocabulary.isEmpty else {
            todayReviewWords = []
            return
        }

        scheduleBackfillVocabularyDefinitionsIfNeeded()
        todayReviewWords = vocabulary.filter { $0.needsReviewToday }
    }

    /// 下拉刷新：重新加载分类和生词数据
    func reloadData() {
        loadCategories()
        loadVocabulary()
        // P2-03: 生词数据变化后刷新 Widget 快照
        WidgetSnapshotService.shared.refresh()
    }
    
    /// 根据筛选类型获取单词列表
    func filteredVocabularyForType(_ type: VocabularyFilterType) -> [Vocabulary] {
        switch type {
        case .all:
            return vocabulary
        case .mastered:
            return vocabulary.filter { $0.masteredLevel >= 4 }
        case .learning:
            return vocabulary.filter { $0.masteredLevel > 0 && $0.masteredLevel < 4 }
        case .reviewToday:
            return todayReviewWords
        }
    }
    
    /// 设置筛选类型并打开筛选列表
    func setFilterAndShowList(_ type: VocabularyFilterType) {
        filterType = type
        showingFilteredList = true
    }
    
    /// 获取筛选状态的单词数量
    func countForFilterType(_ type: VocabularyFilterType) -> Int {
        switch type {
        case .all:
            return totalVocabularyCount
        case .mastered:
            return masteredVocabularyCount
        case .learning:
            return learningVocabularyCount
        case .reviewToday:
            return todayReviewCount
        }
    }
    
    /// 学习中单词数量（与 filteredVocabularyForType(.learning) 口径完全一致，绝不为负）
    var learningVocabularyCount: Int {
        vocabulary.filter { $0.masteredLevel > 0 && $0.masteredLevel < 4 }.count
    }

    /// 选择分类
    func selectCategory(_ category: VocabularyCategory) {
        guard selectedCategory?.id != category.id else { return }
        selectedCategory = category

        // 全局没有任何生词时，切回“全部”只需要切换空态，不必重复走数据库加载链路。
        if category.isAllCategory && !hasAnyVocabulary {
            vocabulary = []
            todayReviewWords = []
            return
        }

        loadVocabulary()
    }

    /// 切换到“全部”分类
    func showAllVocabulary() {
        guard let category = allCategory else { return }
        selectCategory(category)
    }

    /// 添加分类
    func addCategory(name: String, description: String?, color: String, icon: String) {
        let category = VocabularyCategory(
            name: name,
            description: description,
            color: color,
            icon: icon,
            isDefault: false
        )
        databaseManager.addCategory(category)
        loadCategories()
    }

    /// 更新分类
    func updateCategory(_ category: VocabularyCategory) {
        databaseManager.updateCategory(category)
        loadCategories()
    }

    /// 删除分类
    func deleteCategory(_ category: VocabularyCategory) {
        let wasSelected = (selectedCategory?.id == category.id)
        databaseManager.deleteCategory(category)
        loadCategories()
        // 如果删除的是当前选中的分类，切换到全部并刷新生词列表
        if wasSelected {
            selectedCategory = allCategory
            loadVocabulary()
        }
    }

    /// 添加生词
    func addVocabulary(word: String, definition: String? = nil, phonetic: String? = nil, partOfSpeech: String? = nil, context: String? = nil, articleId: UUID? = nil, categoryId: UUID? = nil) {
        let vocab = Vocabulary(
            word: word,
            definition: definition,
            phonetic: phonetic,
            partOfSpeech: partOfSpeech,
            exampleSentence: nil,
            articleId: articleId,
            categoryId: categoryId,
            contextSnippet: context
        )

        databaseManager.addVocabulary(vocab)
        loadVocabulary()
    }

    /// 更新生词分类（单分类，保留旧接口）
    func updateVocabularyCategory(_ vocab: Vocabulary, categoryId: UUID?) {
        databaseManager.updateVocabularyCategory(vocab, categoryId: categoryId)
        loadVocabulary()
    }

    /// P1-05: 将生词移动到多选分类集合，主分类取第一个。
    func moveVocabulary(_ vocab: Vocabulary, to categoryIds: [UUID]) {
        var updated = vocab
        var seen = Set<UUID>()
        let uniqueIds = categoryIds.filter { seen.insert($0).inserted }
        updated.categoryIds = uniqueIds
        updated.categoryId = uniqueIds.first
        databaseManager.updateVocabulary(updated)
        loadVocabulary()
    }

    /// 删除生词
    func deleteVocabulary(_ vocab: Vocabulary) {
        databaseManager.deleteVocabulary(vocab)
        loadVocabulary()
    }

    /// 搜索生词
    func searchVocabulary(_ word: String) -> Vocabulary? {
        return vocabulary.first { $0.word.lowercased() == word.lowercased() }
    }

    /// 检查单词是否在生词本中
    func isInVocabulary(_ word: String) -> Bool {
        return vocabulary.contains { $0.word.lowercased() == word.lowercased() }
    }

    /// 开始今日复习：从 todayReviewWords 拷贝独立快照。
    /// P1-01: 支持指定复习模式并记忆用户选择。
    func startReview(mode: ReviewMode? = nil) {
        if let mode {
            reviewMode = mode
            UserSettings.shared.lastReviewMode = mode
        }

        guard !todayReviewWords.isEmpty else {
            showingReviewMode = false
            return
        }

        reviewSessionWords = todayReviewWords
        reviewSessionIndex = 0
        reviewCompletedCount = 0
        sessionSummary = ReviewSessionSummary()
        isHardWordReviewSession = false
        cachedListeningChoices.removeAll()
        showingReviewMode = true
        currentReviewWord = reviewSessionWords.first
    }

    /// P3-04: 易错词专项攻坚复习
    func startHardWordReview() {
        let words = hardWords
        guard !words.isEmpty else {
            showingReviewMode = false
            return
        }
        reviewMode = UserSettings.shared.lastReviewMode == .sentence ? .flashcard : UserSettings.shared.lastReviewMode
        reviewSessionWords = words
        reviewSessionIndex = 0
        reviewCompletedCount = 0
        sessionSummary = ReviewSessionSummary()
        isHardWordReviewSession = true
        cachedListeningChoices.removeAll()
        showingReviewMode = true
        currentReviewWord = reviewSessionWords.first
    }

    /// P3-04: 当前分类下的易错词列表
    var hardWords: [Vocabulary] {
        vocabulary.filter { $0.isHardWord }
    }

    /// P3-04: 当前分类下的易错词数量
    var hardWordCount: Int {
        hardWords.count
    }

    /// P1-01: 打开模式选择器（记住上次选择）
    func presentReviewModePicker() {
        reviewMode = UserSettings.shared.lastReviewMode
        showingReviewModePicker = true
    }

    // MARK: - P1-01 多元复习模式辅助

    /// 语境完形填空：把 contextSnippet 中的目标词（含简单形态变化）替换为下划线。
    /// 无上下文时返回 nil，调用方应回退闪卡。
    func clozeText(for word: Vocabulary) -> String? {
        guard let context = word.contextSnippet, !context.isEmpty else { return nil }
        let target = word.word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }

        // 收集目标词及其简单形态变化（复数 -s/-es、过去式 -ed、进行式 -ing）
        var forms = Set<String>([target.lowercased()])
        if target.count > 3 {
            forms.insert(target + "s")
            forms.insert(target + "es")
            forms.insert(target + "ed")
            forms.insert(target + "d")
            if target.hasSuffix("e") {
                forms.insert(String(target.dropLast()) + "ing")
            } else {
                forms.insert(target + "ing")
            }
        }

        var result = context
        // 按长度降序替换，避免短词先替换破坏长词
        for form in forms.sorted(by: { $0.count > $1.count }) {
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: form) + "\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            let matches = regex.matches(in: result, options: [], range: range)
            if !matches.isEmpty {
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "_____")
            }
        }

        return result.contains("_____") ? result : nil
    }

    /// 缓存每个复习词的听音选义选项，避免用户点选触发重绘时选项被重新随机打乱
    private var cachedListeningChoices: [UUID: [String]] = [:]

    /// 听音辨义：4 选 1 释义，干扰项从本地生词本随机抽取并按词缓存。
    /// 不足 4 个不同释义时返回 nil，调用方回退闪卡。
    func listeningChoices(for word: Vocabulary) -> [String]? {
        if let cached = cachedListeningChoices[word.id] {
            return cached
        }

        let correct = firstDefinition(of: word)
        guard !correct.isEmpty else { return nil }

        var candidates = vocabulary
            .filter { $0.id != word.id }
            .compactMap { firstDefinition(of: $0) }
            .filter { $0 != correct }
        candidates = Array(Set(candidates)).shuffled()

        guard candidates.count >= 3 else { return nil }
        var choices = Array(candidates.prefix(3)) + [correct]
        choices.shuffle()
        cachedListeningChoices[word.id] = choices
        return choices
    }

    /// 拼写自测的首字母提示：保留首字母与词长，其余以下划线显示。
    func spellingHint(for word: Vocabulary) -> String {
        let chars = Array(word.word)
        guard let first = chars.first else { return "" }
        if chars.count == 1 { return String(first) }
        return String(first) + String(repeating: "_", count: chars.count - 1)
    }

    /// 校验用户拼写（忽略大小写与首尾空格）
    func isSpellingCorrect(_ input: String, for word: Vocabulary) -> Bool {
        input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == word.word.lowercased()
    }

    private func firstDefinition(of word: Vocabulary) -> String {
        if let def = word.definition, !def.isEmpty {
            return DictionaryService.shared.splitDefinitions(def).first ?? def
        }
        if let grouped = word.groupedDefinitions, let first = grouped.first, let def = first.definitions.first {
            return def
        }
        return DictionaryService.shared.getDefinition(for: word.word) ?? ""
    }

    /// P0-06: 会话队列游标前移；完成后保留弹窗展示完成页并刷新数据与 Widget 快照。
    private func advanceReviewSession(counted: Bool) {
        if counted {
            reviewCompletedCount += 1
        }
        reviewSessionIndex += 1

        if reviewSessionIndex < reviewSessionWords.count {
            currentReviewWord = reviewSessionWords[reviewSessionIndex]
        } else {
            currentReviewWord = nil
            reloadData()
        }
    }

    /// 完成当前单词复习
    /// - Parameter quality: 复习质量评分 (0-5)
    func completeCurrentReview(quality: Int) {
        guard let word = currentReviewWord else { return }

        let previousLevel = word.masteredLevel
        var updatedWord = word
        updatedWord.updateReview(quality: quality)
        databaseManager.updateVocabulary(updatedWord)
        // P1-02: 记录一条复习日志用于统计看板
        StudyStatsStorage.shared.recordReview(vocabularyId: word.id, quality: quality)

        // P3-04: 累积本轮复习战报数据
        sessionSummary.totalReviewed += 1
        sessionSummary.totalQuality += quality
        if quality >= 3 {
            sessionSummary.correctCount += 1
        }
        if updatedWord.masteredLevel > previousLevel,
           !sessionSummary.leveledUpWords.contains(word.word) {
            sessionSummary.leveledUpWords.append(word.word)
        }

        // 同步会话快照中的同一词条，保证连续评分使用最新状态。
        if reviewSessionIndex < reviewSessionWords.count {
            reviewSessionWords[reviewSessionIndex] = updatedWord
        }

        advanceReviewSession(counted: true)
    }

    /// 跳过当前单词（不计入已完成数）
    func skipCurrentReview() {
        advanceReviewSession(counted: false)
    }

    /// 结束复习
    func endReview() {
        showingReviewMode = false
        currentReviewWord = nil
        reviewSessionWords = []
        reviewSessionIndex = 0
        isHardWordReviewSession = false
        cachedListeningChoices.removeAll()
        reloadData()
    }

    /// 朗读单词
    func speakWord(_ word: String) {
        speechService.speakWord(word)
    }

    /// 生词总数
    var totalVocabularyCount: Int {
        vocabulary.count
    }

    /// 已掌握生词数量
    var masteredVocabularyCount: Int {
        vocabulary.filter { $0.masteredLevel >= 4 }.count
    }

    /// 今日待复习数量
    var todayReviewCount: Int {
        todayReviewWords.count
    }

    /// 学习进度百分比
    var learningProgress: Double {
        if vocabulary.isEmpty { return 0 }
        return Double(masteredVocabularyCount) / Double(vocabulary.count)
    }

    /// 获取分类的生词数量（O(1) 读取缓存，不在渲染期查 SQLite）
    func vocabularyCountForCategory(_ category: VocabularyCategory) -> Int {
        if category.isAllCategory {
            return allVocabularyCount
        }
        return categoryCounts[category.id] ?? 0
    }

    private var allCategory: VocabularyCategory? {
        categories.first(where: \.isAllCategory) ?? categories.first
    }

    /// 获取生词统计信息
    var statistics: VocabularyStatistics {
        let mastered = vocabulary.filter { $0.masteredLevel >= 4 }.count
        let learning = vocabulary.filter { $0.masteredLevel > 0 && $0.masteredLevel < 4 }.count
        let new = vocabulary.filter { $0.masteredLevel == 0 }.count

        return VocabularyStatistics(
            total: vocabulary.count,
            mastered: mastered,
            learning: learning,
            new: new,
            reviewToday: todayReviewCount
        )
    }

    /// 后台异步 + 记忆化补全历史生词缺失释义，避免在 @MainActor 同步查词卡顿。
    private func scheduleBackfillVocabularyDefinitionsIfNeeded() {
        let pending = vocabulary.filter { item in
            guard !attemptedBackfillWordIds.contains(item.id) else { return false }
            let missingDef = item.definition?.isEmpty ?? true
            let missingPos = item.partOfSpeech?.isEmpty ?? true
            let missingGrouped = item.groupedDefinitions?.isEmpty ?? true
            let missingEn = item.englishDefinition?.isEmpty ?? true
            return missingDef || missingPos || missingGrouped || missingEn
        }
        guard !pending.isEmpty else { return }
        for item in pending {
            attemptedBackfillWordIds.insert(item.id)
        }

        let dictService = self.dictionaryService
        let dbManager = self.databaseManager
        backfillTask?.cancel()
        backfillTask = Task.detached(priority: .utility) { [weak self] in
            var updatedItems: [Vocabulary] = []
            for var item in pending {
                if Task.isCancelled { return }
                var changed = false

                if item.definition?.isEmpty ?? true,
                   let definition = dictService.getDefinition(for: item.word),
                   !definition.isEmpty {
                    item.definition = definition
                    changed = true
                }
                if item.partOfSpeech?.isEmpty ?? true,
                   let partOfSpeech = dictService.getPartOfSpeechFromDictionary(for: item.word) {
                    item.partOfSpeech = partOfSpeech
                    changed = true
                }
                if item.groupedDefinitions == nil || item.groupedDefinitions?.isEmpty == true {
                    let grouped = dictService.getGroupedDefinitions(for: item.word)
                    if !grouped.isEmpty {
                        item.groupedDefinitions = grouped.map { PosDefinitions(pos: $0.pos, definitions: $0.definitions) }
                        changed = true
                    }
                }
                if item.englishDefinition == nil || item.englishDefinition?.isEmpty == true {
                    if let englishDef = dictService.getEnglishDefinition(for: item.word) {
                        item.englishDefinition = englishDef
                        changed = true
                    }
                }
                if changed {
                    updatedItems.append(item)
                }
            }

            guard !updatedItems.isEmpty, !Task.isCancelled else { return }
            dbManager.updateVocabularyBatch(updatedItems, notify: false)

            let updatedMap = Dictionary(uniqueKeysWithValues: updatedItems.map { ($0.id, $0) })
            await MainActor.run { [weak self] in
                guard let self else { return }
                for idx in self.vocabulary.indices {
                    if let replacement = updatedMap[self.vocabulary[idx].id] {
                        self.vocabulary[idx] = replacement
                    }
                }
            }
        }
    }
}

/// 生词统计信息
struct VocabularyStatistics {
    var total: Int
    var mastered: Int
    var learning: Int
    var new: Int
    var reviewToday: Int

    var description: String {
        String(format: L("vocab.statsSummary"), total, mastered, learning, new, reviewToday)
    }
}
