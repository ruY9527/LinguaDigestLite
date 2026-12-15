//
//  SentenceViewModel.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation
import Combine

/// 收藏句子管理 ViewModel
@MainActor
class SentenceViewModel: ObservableObject {
    @Published var sentences: [SavedSentence] = []
    @Published var categories: [VocabularyCategory] = []
    @Published var selectedCategory: VocabularyCategory?
    @Published var searchText: String = ""
    @Published var showingEditSheet: Bool = false
    @Published var currentEditSentence: SavedSentence?
    /// P0-04: 携带段落/字符偏移/高亮文本的原文导航目标
    @Published var navigationTarget: ArticleNavigationTarget?
    /// 缓存分类句数与总数，避免 SwiftUI body 渲染期反复查询 SQLite
    @Published private(set) var categoryCounts: [UUID: Int] = [:]
    @Published private(set) var totalSentenceCount: Int = 0

    private let databaseManager = DatabaseManager.shared
    private var cancellables = Set<AnyCancellable>()

    init() {
        observeSentenceChanges()
        loadCategories()
        loadSentences()
    }

    // MARK: - 数据加载

    func reloadData() {
        loadCategories()
        loadSentences()
        // P2-03: 收藏句变化后刷新 Widget 金句快照
        WidgetSnapshotService.shared.refresh()
    }

    func loadCategories() {
        categories = databaseManager.fetchAllCategories()
    }

    func loadSentences() {
        let allSentences = databaseManager.fetchAllSentences()
        totalSentenceCount = allSentences.count

        var counts: [UUID: Int] = [:]
        for sentence in allSentences {
            for cid in sentence.categoryIds {
                counts[cid, default: 0] += 1
            }
        }
        categoryCounts = counts

        if let categoryId = selectedCategory?.id {
            sentences = allSentences.filter { $0.belongs(to: categoryId) }
        } else {
            sentences = allSentences
        }
    }

    // MARK: - 分类选择

    func selectCategory(_ category: VocabularyCategory) {
        if category.isAllCategory {
            selectedCategory = nil
        } else {
            selectedCategory = category
        }
        loadSentences()
    }

    // MARK: - 句子操作（数据库写入后会广播 .sentenceDidChange 自动触发刷新，避免双刷）

    func deleteSentence(_ sentence: SavedSentence) {
        databaseManager.deleteSentence(sentence)
    }

    func updateSentence(_ sentence: SavedSentence) {
        databaseManager.updateSentence(sentence)
    }

    func updateNotes(for sentence: SavedSentence, notes: String) {
        var updated = sentence
        updated.notes = notes.isEmpty ? nil : notes
        databaseManager.updateSentence(updated)
    }

    func updateTranslation(for sentence: SavedSentence, translation: String) {
        var updated = sentence
        updated.translation = translation.isEmpty ? nil : translation
        databaseManager.updateSentence(updated)
    }

    // MARK: - 搜索和筛选

    var filteredSentences: [SavedSentence] {
        guard !searchText.isEmpty else { return sentences }
        let query = searchText.lowercased()
        return sentences.filter {
            $0.sentence.lowercased().contains(query) ||
            ($0.translation?.lowercased().contains(query) ?? false) ||
            ($0.notes?.lowercased().contains(query) ?? false) ||
            ($0.articleTitle?.lowercased().contains(query) ?? false)
        }
    }

    // MARK: - 统计

    func sentenceCount(for categoryId: UUID? = nil) -> Int {
        guard let categoryId else { return totalSentenceCount }
        return categoryCounts[categoryId] ?? 0
    }

    // MARK: - 跳转到原文

    /// P0-04: 跳转到原文并携带定位信息（段落/字符偏移/高亮原句）
    func jumpToSource(for sentence: SavedSentence) {
        guard let articleId = sentence.articleId else { return }
        navigationTarget = ArticleNavigationTarget(
            articleId: articleId,
            targetParagraphIndex: sentence.paragraphIndex,
            targetCharOffset: sentence.charOffset,
            highlightText: sentence.sentence
        )
    }

    // MARK: - 通知监听

    private func observeSentenceChanges() {
        NotificationCenter.default.publisher(for: .sentenceDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.loadSentences()
            }
            .store(in: &cancellables)
    }
}
