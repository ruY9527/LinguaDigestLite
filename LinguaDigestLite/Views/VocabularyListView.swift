//
//  VocabularyListView.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import SwiftUI

/// 内容类型枚举
enum VocabularyContentType: String, CaseIterable {
    case words
    case sentences
}

/// 生词本列表视图
struct VocabularyListView: View {
    @ObservedObject var viewModel: VocabularyViewModel
    @ObservedObject var sentenceViewModel: SentenceViewModel
    @Binding var selectedTab: Int
    /// P0-04: 携带定位信息的原文导航目标
    @Binding var navigationTarget: ArticleNavigationTarget?

    @State private var searchText: String = ""
    @State private var showingAddCategory: Bool = false
    @State private var showingCategoryList: Bool = false
    @State private var selectedContentType: VocabularyContentType = .words
    /// P1-05: 左滑“移动”目标生词
    @State private var vocabularyToMove: Vocabulary?
    /// P1-01: 学习数据导出面板
    @State private var showingExportSheet: Bool = false
    /// P1-01: 收藏句复习会话
    @State private var showingSentenceReview: Bool = false
    /// P1-02: 学习统计看板
    @State private var showingStudyStats: Bool = false
    /// P1-01: 模式选择器选中后待启动的模式（在 picker 关闭后启动，避免取消误触发与 sheet 竞态）
    @State private var pendingReviewMode: ReviewMode? = nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // P1-05: 内容类型切换器始终可见，空态下也能切换到“句子”页
                contentTypePicker

                Group {
                    if selectedContentType == .sentences {
                        sentenceContent
                    } else if viewModel.vocabulary.isEmpty && !(viewModel.selectedCategory?.isAllCategory ?? true) {
                        emptyCategoryView
                    } else if viewModel.vocabulary.isEmpty {
                        emptyStateView
                    } else {
                        vocabularyContent
                    }
                }
            }
            .navigationTitle(L("nav.vocabulary"))
            .searchable(text: $searchText, prompt: selectedContentType == .words ? L("search.vocabulary") : L("search.sentences"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                Menu {
                    ForEach(viewModel.categories, id: \.id) { category in
                        Button {
                            viewModel.selectCategory(category)
                            sentenceViewModel.selectCategory(category)
                        } label: {
                            HStack {
                                Image(systemName: category.icon)
                                    .foregroundColor(Color(hex: category.color))
                                Text(category.name)
                                Spacer()
                                if viewModel.selectedCategory?.id == category.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }

                    Divider()

                    // P1-05: 打通分类管理入口（新建/编辑/删除分类）
                    Button {
                        showingCategoryList = true
                    } label: {
                        Label(L("action.manageCategories"), systemImage: "folder.badge.gearshape")
                    }
                } label: {
                    HStack(spacing: 4) {
                        if let category = viewModel.selectedCategory {
                            Image(systemName: category.icon)
                                .foregroundColor(Color(hex: category.color))
                            Text(category.name)
                                .font(.headline)
                        }
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                }
            }

                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            showingAddCategory = true
                        } label: {
                            Image(systemName: "folder.badge.plus")
                        }

                        if selectedContentType == .words {
                            Button {
                                viewModel.presentReviewModePicker()
                            } label: {
                                Image(systemName: "brain.head.profile")
                            }
                            .disabled(viewModel.todayReviewWords.isEmpty && sentenceViewModel.sentences.isEmpty)
                        } else {
                            Button {
                                showingSentenceReview = true
                            } label: {
                                Image(systemName: "brain.head.profile")
                            }
                            .disabled(sentenceViewModel.sentences.isEmpty)
                        }

                        Button {
                            showingExportSheet = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }

                        // P1-02: 学习统计看板入口
                        Button {
                            showingStudyStats = true
                        } label: {
                            Image(systemName: "chart.bar.xaxis")
                        }
                    }
                }
            }
            .sheet(isPresented: $viewModel.showingReviewMode) {
                ReviewView(viewModel: viewModel)
            }
            // P1-01: 复习模式选择器（仅在用户明确选择模式后启动，取消不触发；.sentence 路由到 SentenceReviewView）
            .sheet(isPresented: $viewModel.showingReviewModePicker, onDismiss: {
                guard let mode = pendingReviewMode else { return }
                pendingReviewMode = nil
                if mode == .sentence {
                    showingSentenceReview = true
                } else {
                    viewModel.startReview(mode: mode)
                }
            }) {
                ReviewModePickerView(currentMode: viewModel.reviewMode) { mode in
                    pendingReviewMode = mode
                }
            }
            // P1-01: 学习数据导出（同时传递全量与当前分类数据，确保范围选择准确）
            .sheet(isPresented: $showingExportSheet) {
                ExportLearningDataSheet(
                    vocabulary: viewModel.vocabulary,
                    allVocabulary: DatabaseManager.shared.fetchAllVocabulary(),
                    sentences: DatabaseManager.shared.fetchAllSentences(),
                    currentCategoryName: viewModel.selectedCategory?.name
                )
            }
            // P1-01: 收藏句复习
            .sheet(isPresented: $showingSentenceReview) {
                SentenceReviewView(
                    sentences: sentenceViewModel.sentences,
                    onSpeak: { viewModel.speakWord($0) },
                    onExit: { showingSentenceReview = false }
                )
            }
            // P1-02: 学习统计看板
            .sheet(isPresented: $showingStudyStats) {
                StudyStatsView()
            }
            .sheet(isPresented: $showingAddCategory, onDismiss: {
                viewModel.loadCategories()
                sentenceViewModel.loadCategories()
            }) {
                AddCategoryView(viewModel: viewModel)
            }
            .sheet(isPresented: $showingCategoryList, onDismiss: {
                viewModel.loadCategories()
                sentenceViewModel.loadCategories()
            }) {
                CategoryListView(viewModel: viewModel)
            }
            .sheet(isPresented: $viewModel.showingFilteredList) {
                FilteredVocabularyListView(viewModel: viewModel, filterType: viewModel.filterType)
            }
            // P1-05: 生词移动到分类
            .sheet(item: $vocabularyToMove) { vocab in
                MoveVocabularySheet(viewModel: viewModel, vocabulary: vocab)
            }
            .sheet(isPresented: $sentenceViewModel.showingEditSheet) {
                if let sentence = sentenceViewModel.currentEditSentence {
                    SentenceDetailView(sentence: sentence, sentenceViewModel: sentenceViewModel)
                }
            }
            .onReceive(sentenceViewModel.$navigationTarget) { target in
                if let target {
                    navigationTarget = target
                    sentenceViewModel.navigationTarget = nil
                }
            }
            .onAppear {
                viewModel.reloadData()
                sentenceViewModel.reloadData()
            }
        }
    }

    /// 生词本内容
    private var vocabularyContent: some View {
        VStack(spacing: 0) {
            // 当前分类标题
            if let category = viewModel.selectedCategory {
                categoryHeaderView(category)
            }

            // 统计卡片
            statisticsCard

            // 生词列表
            vocabularyList
        }
    }

    /// 句子内容
    private var sentenceContent: some View {
        VStack(spacing: 0) {
            // 当前分类标题
            if let category = sentenceViewModel.selectedCategory {
                sentenceCategoryHeaderView(category)
            }

            // 句子统计卡片
            sentenceStatisticsCard

            // 句子列表
            sentenceList
        }
    }

    /// 内容类型切换器
    private var contentTypePicker: some View {
        Picker(L("nav.vocabulary"), selection: $selectedContentType) {
            Text(L("tab.words")).tag(VocabularyContentType.words)
            Text(L("tab.sentences")).tag(VocabularyContentType.sentences)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    /// 分类头部视图
    private func categoryHeaderView(_ category: VocabularyCategory) -> some View {
        HStack {
            Image(systemName: category.icon)
                .foregroundColor(Color(hex: category.color))

            Text(category.name)
                .font(.headline)

            if let description = category.description {
                Text("- \(description)")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            Spacer()

            Text(String(format: L("vocab.countSuffix"), viewModel.vocabulary.count))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(UIColor.secondarySystemBackground))
    }

    /// 统计卡片
    private var statisticsCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 20) {
                // P1-05: 统计数字可点击，打开对应筛选列表；口径与 ViewModel 完全一致
                StatItem(title: L("stat.total"), value: viewModel.totalVocabularyCount, color: .blue) {
                    viewModel.setFilterAndShowList(.all)
                }
                StatItem(title: L("stat.mastered"), value: viewModel.masteredVocabularyCount, color: .green) {
                    viewModel.setFilterAndShowList(.mastered)
                }
                StatItem(title: L("stat.learning"), value: viewModel.learningVocabularyCount, color: .orange) {
                    viewModel.setFilterAndShowList(.learning)
                }
                StatItem(title: L("stat.reviewDue"), value: viewModel.todayReviewCount, color: .red) {
                    viewModel.setFilterAndShowList(.reviewToday)
                }
            }

            // 进度条
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.gray.opacity(0.2))
                        .frame(height: 8)

                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.green)
                        .frame(width: geometry.size.width * viewModel.learningProgress, height: 8)
                }
            }
            .frame(height: 8)

            if viewModel.todayReviewCount > 0 || viewModel.hardWordCount > 0 {
                HStack(spacing: 10) {
                    if viewModel.todayReviewCount > 0 {
                        Button {
                            viewModel.startReview()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "brain.head.profile")
                                Text(String(format: L("action.startReview"), viewModel.todayReviewCount))
                                    .lineLimit(1)
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.blue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 10)
                            .background(Color.blue.opacity(0.1))
                            .cornerRadius(12)
                        }
                    }

                    if viewModel.hardWordCount > 0 {
                        Button {
                            viewModel.startHardWordReview()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "flame.fill")
                                Text(String(format: L("action.reviewHardWords"), viewModel.hardWordCount))
                                    .lineLimit(1)
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.orange)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 10)
                            .background(Color.orange.opacity(0.12))
                            .cornerRadius(12)
                        }
                    }
                }
            }

            // P3-04: 快速筛选与排序栏
            HStack(spacing: 8) {
                Picker("", selection: $viewModel.listFilter) {
                    ForEach(VocabularyListFilter.allCases, id: \.self) { filter in
                        Text(filter.displayName).tag(filter)
                    }
                }
                .pickerStyle(.segmented)

                Menu {
                    ForEach(VocabularySortOption.allCases, id: \.self) { option in
                        Button {
                            viewModel.sortOption = option
                        } label: {
                            if viewModel.sortOption == option {
                                Label(option.displayName, systemImage: "checkmark")
                            } else {
                                Text(option.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text(viewModel.sortOption.displayName)
                            .lineLimit(1)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundColor(.blue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(8)
                }
            }
        }
        .padding()
        .background(Color(UIColor.systemBackground))
    }

    /// 生词列表
    private var vocabularyList: some View {
        List {
            ForEach(filteredVocabulary, id: \.id) { vocab in
                VocabularyRowView(vocabulary: vocab, categories: getCategoriesForVocabulary(vocab)) {
                    viewModel.speakWord(vocab.word)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        viewModel.deleteVocabulary(vocab)
                    } label: {
                        Label(L("common.delete"), systemImage: "trash")
                    }
                }
                .swipeActions(edge: .leading) {
                    Button {
                        // P1-05: 弹出分类多选 Sheet，保存后更新 categoryIds
                        vocabularyToMove = vocab
                    } label: {
                        Label(L("action.move"), systemImage: "folder")
                    }
                    .tint(.blue)
                }
            }
        }
        .listStyle(.plain)
        .refreshable {
            viewModel.reloadData()
        }
    }

    /// 获取生词所属分类
    private func getCategoriesForVocabulary(_ vocab: Vocabulary) -> [VocabularyCategory] {
        let categoryIds = vocab.categoryIds.isEmpty ? (vocab.categoryId.map { [$0] } ?? []) : vocab.categoryIds
        return viewModel.categories.filter { categoryIds.contains($0.id) }
    }

    /// 筛选并排序后的生词列表
    private var filteredVocabulary: [Vocabulary] {
        var result = viewModel.vocabulary

        switch viewModel.listFilter {
        case .all:
            break
        case .unmastered:
            result = result.filter { $0.masteredLevel < 4 }
        case .hardWords:
            result = result.filter { $0.isHardWord }
        }

        if !searchText.isEmpty {
            let query = searchText.lowercased()
            result = result.filter { vocab in
                vocab.word.lowercased().contains(query) ||
                (vocab.definition?.lowercased().contains(query) ?? false)
            }
        }

        switch viewModel.sortOption {
        case .addedDesc:
            result.sort { $0.addedAt > $1.addedAt }
        case .nextReviewAsc:
            result.sort { ($0.nextReviewDate ?? .distantPast) < ($1.nextReviewDate ?? .distantPast) }
        case .masteryAsc:
            result.sort { $0.masteredLevel < $1.masteredLevel }
        case .alphabetical:
            result.sort { $0.word.localizedCaseInsensitiveCompare($1.word) == .orderedAscending }
        }

        return result
    }

    /// 空分类视图
    private var emptyCategoryView: some View {
        VStack(spacing: 16) {
            Image(systemName: "folder")
                .font(.system(size: 60))
                .foregroundColor(.gray)

            Text(L("empty.noVocabInCategory"))
                .font(.headline)
                .foregroundColor(.secondary)

            Text(L("empty.noVocabInCategoryHint"))
                .font(.subheadline)
                .foregroundColor(.secondary)

            Button {
                viewModel.showAllVocabulary()
            } label: {
                Text(L("action.showAllVocab"))
                    .font(.headline)
                    .foregroundColor(.blue)
                    .padding()
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 空状态视图
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "book")
                .font(.system(size: 60))
                .foregroundColor(.gray)

            Text(L("empty.noVocab"))
                .font(.headline)
                .foregroundColor(.secondary)

            Text(L("empty.noVocabHint"))
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 句子相关视图

    /// 句子分类头部
    private func sentenceCategoryHeaderView(_ category: VocabularyCategory) -> some View {
        HStack {
            Image(systemName: category.icon)
                .foregroundColor(Color(hex: category.color))
            Text(category.name)
                .font(.headline)
            if let description = category.description {
                Text("- \(description)")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text(String(format: L("sentence.countSuffix"), sentenceViewModel.sentenceCount(for: category.id)))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(UIColor.secondarySystemBackground))
    }

    /// 句子统计卡片
    private var sentenceStatisticsCard: some View {
        HStack(spacing: 20) {
            // P1-05: 第一项显示当前分类句子数，第二项显示全部句子总数（不再重复）
            StatItem(title: L("stat.sentences"), value: sentenceViewModel.sentences.count, color: .blue)
            StatItem(title: L("stat.total"), value: sentenceViewModel.totalSentenceCount, color: .green)
        }
        .padding()
        .background(Color(UIColor.systemBackground))
    }

    /// 句子列表
    private var sentenceList: some View {
        Group {
            if filteredSentences.isEmpty {
                sentenceEmptyStateView
            } else {
                List {
                    ForEach(filteredSentences, id: \.id) { sentence in
                        SentenceRowView(
                            sentence: sentence,
                            categories: getCategoriesForSentence(sentence),
                            onSpeak: {
                                SpeechService.shared.speak(sentence.sentence)
                            },
                            onJumpToSource: {
                                sentenceViewModel.jumpToSource(for: sentence)
                            }
                        )
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                sentenceViewModel.deleteSentence(sentence)
                            } label: {
                                Label(L("common.delete"), systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                sentenceViewModel.currentEditSentence = sentence
                                sentenceViewModel.showingEditSheet = true
                            } label: {
                                Label(L("common.edit"), systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    sentenceViewModel.reloadData()
                }
            }
        }
    }

    /// 筛选后的句子列表
    private var filteredSentences: [SavedSentence] {
        if searchText.isEmpty {
            return sentenceViewModel.sentences
        }
        let query = searchText.lowercased()
        return sentenceViewModel.sentences.filter {
            $0.sentence.lowercased().contains(query) ||
            ($0.translation?.lowercased().contains(query) ?? false) ||
            ($0.articleTitle?.lowercased().contains(query) ?? false)
        }
    }

    /// 获取句子所属分类
    private func getCategoriesForSentence(_ sentence: SavedSentence) -> [VocabularyCategory] {
        sentenceViewModel.categories.filter { sentence.categoryIds.contains($0.id) }
    }

    /// 句子空状态
    private var sentenceEmptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "bookmark")
                .font(.system(size: 60))
                .foregroundColor(.gray)

            Text(L("empty.noSentences"))
                .font(.headline)
                .foregroundColor(.secondary)

            Text(L("empty.noSentencesHint"))
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 篩選生词列表视图

/// 篩選生词列表视图
struct FilteredVocabularyListView: View {
    @ObservedObject var viewModel: VocabularyViewModel
    let filterType: VocabularyFilterType
    @Environment(\.dismiss) private var dismiss

    @State private var filteredVocabularies: [Vocabulary] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(filteredVocabularies, id: \.id) { vocabulary in
                    VocabularyRowView(
                        vocabulary: vocabulary,
                        categories: categoriesForVocabulary(vocabulary),
                        onSpeak: {
                            viewModel.speakWord(vocabulary.word)
                        }
                    )
                }
            }
            .navigationTitle(filterType.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.close")) {
                        dismiss()
                    }
                }
            }
            .onAppear {
                filteredVocabularies = viewModel.filteredVocabularyForType(filterType)
            }
        }
    }

    private func categoriesForVocabulary(_ vocabulary: Vocabulary) -> [VocabularyCategory] {
        let categoryIds = vocabulary.categoryIds.isEmpty ? (vocabulary.categoryId.map { [$0] } ?? []) : vocabulary.categoryIds
        return viewModel.categories.filter { categoryIds.contains($0.id) }
    }
}
