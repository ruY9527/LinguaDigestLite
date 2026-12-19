//
//  ReviewView.swift
//  LinguaDigestLite
//
//  Extracted from VocabularyListView.swift
//

import SwiftUI

/// 复习视图
struct ReviewView: View {
    @ObservedObject var viewModel: VocabularyViewModel
    @ObservedObject private var userSettings = UserSettings.shared

    @State private var showingAnswer: Bool = false
    /// P1-01: 复习中切换模式的本地面板状态（与进入前选择器分开，避免同一 binding 冲突）
    @State private var showingModeSwitch: Bool = false
    /// P1-01: 多元复习模式的临时输入状态
    @State private var spellingInput: String = ""
    @State private var spellingWasCorrect: Bool?
    @State private var listeningSelection: String?
    /// P3-04: 多语境翻页索引
    @State private var contextPageIndex: Int = 0

    private var showPhonetic: Bool { userSettings.readingSettings.showPhonetic }

    /// P2-03: 数字键 1–6 对应 SM-2 评分 0–5（无修饰键，iPad 外接键盘/Mac 可用）
    private let qualityKeys: [KeyEquivalent] = ["1", "2", "3", "4", "5", "6"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // 进度指示（固定）
                progressHeader

                // P1-01: 模式切换按钮
                modeSwitchButton

                // P0-06: 卡片内容可滚动，避免长释义把评分按钮顶出屏幕
                ScrollView(.vertical, showsIndicators: true) {
                    modeAwareCard
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // 评分按钮（固定底部）
                ratingButtons
            }
            .padding()
            .navigationTitle(viewModel.isHardWordReviewSession ? L("nav.reviewHardWords") : L("nav.review"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        viewModel.endReview()
                    } label: {
                        Text(L("action.end"))
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        userSettings.autoSpeakOnReviewCard.toggle()
                    } label: {
                        Image(systemName: userSettings.autoSpeakOnReviewCard ? "speaker.wave.2.fill" : "speaker.slash")
                            .foregroundColor(userSettings.autoSpeakOnReviewCard ? .blue : .secondary)
                    }
                    .accessibilityLabel(L("review.autoSpeak"))
                }
            }
            .sheet(isPresented: $showingModeSwitch, onDismiss: {
                resetModeTransientState()
            }) {
                ReviewModePickerView(currentMode: viewModel.reviewMode) { mode in
                    let targetMode: ReviewMode = (mode == .sentence) ? .flashcard : mode
                    viewModel.reviewMode = targetMode
                    UserSettings.shared.lastReviewMode = targetMode
                    resetModeTransientState()
                    showingModeSwitch = false
                }
            }
            .onAppear {
                if userSettings.autoSpeakOnReviewCard, let word = viewModel.currentReviewWord {
                    viewModel.speakWord(word.word)
                }
            }
            .onChange(of: viewModel.currentReviewWord?.id) { _ in
                resetModeTransientState()
                if userSettings.autoSpeakOnReviewCard, let word = viewModel.currentReviewWord {
                    viewModel.speakWord(word.word)
                }
            }
        }
    }

    /// P1-01: 模式切换入口
    private var modeSwitchButton: some View {
        Button {
            showingModeSwitch = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: viewModel.reviewMode.icon)
                Text(viewModel.reviewMode.displayName)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .font(.caption)
            .foregroundColor(.blue)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.blue.opacity(0.1))
            .cornerRadius(16)
        }
        .buttonStyle(.plain)
    }

    /// P1-01: 根据模式分发卡片
    @ViewBuilder
    private var modeAwareCard: some View {
        switch viewModel.reviewMode {
        case .flashcard:
            wordCard
        case .cloze:
            clozeCard
        case .listening:
            listeningCard
        case .spelling:
            spellingCard
        case .sentence:
            wordCard // 句子复习由 SentenceReviewView 独立承载，此处保留兜底
        }
    }

    private func resetModeTransientState() {
        showingAnswer = false
        spellingInput = ""
        spellingWasCorrect = nil
        listeningSelection = nil
        contextPageIndex = 0
    }

    /// 进度头部
    private var progressHeader: some View {
        VStack(spacing: 8) {
            // P0-06: 绑定会话快照总数，且至少为 1，避免除零/value>total
            let total = max(viewModel.reviewSessionWords.count, 1)
            Text(String(format: L("review.progress"), viewModel.reviewCompletedCount, total))
                .font(.headline)

            ProgressView(value: Double(min(viewModel.reviewCompletedCount, total)), total: Double(total))
                .progressViewStyle(.linear)
        }
    }

    /// 单词卡片
    private var wordCard: some View {
        VStack(spacing: 16) {
            if let word = viewModel.currentReviewWord {
                // 单词（正面）- 可点击显示答案
                Button {
                    showingAnswer = true
                } label: {
                    Text(word.word)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.primary)
                }
                .buttonStyle(.plain)

                // 提示文字
                if !showingAnswer {
                    Text(L("review.tapToSeeDef"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                // 音标（受 showPhonetic 设置控制）
                if showPhonetic, let phonetic = word.phonetic {
                    Text(phonetic)
                        .font(.title3)
                        .foregroundColor(.secondary)
                }

                // 朗读按钮
                Button {
                    viewModel.speakWord(word.word)
                } label: {
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.title)
                        .foregroundColor(.blue)
                }

                Divider()
                    .padding(.vertical, 8)

                // 答案（背面）
                if showingAnswer {
                    VStack(alignment: .leading, spacing: 8) {
                        // 词性
                        if let pos = word.partOfSpeech, !pos.isEmpty {
                            Text(DictionaryService.displayNameForPartOfSpeech(pos))
                                .font(.subheadline)
                                .foregroundColor(Color(hex: DictionaryService.colorForPartOfSpeech(pos)))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.gray.opacity(0.15))
                                .cornerRadius(6)
                        }

                        // 释义 - 按词性分组展示
                        Text(L("section.definitionLabel"))
                            .font(.headline)

                        if let grouped = word.groupedDefinitions, !grouped.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(grouped.enumerated()), id: \.offset) { groupIndex, group in
                                    VStack(alignment: .leading, spacing: 6) {
                                        if groupIndex > 0 {
                                            Divider()
                                        }
                                        Text(DictionaryService.displayNameForPartOfSpeech(group.pos))
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(Color(hex: DictionaryService.colorForPartOfSpeech(group.pos)).opacity(0.15))
                                            .foregroundColor(Color(hex: DictionaryService.colorForPartOfSpeech(group.pos)))
                                            .cornerRadius(4)

                                        ForEach(Array(group.definitions.enumerated()), id: \.offset) { index, def in
                                            HStack(alignment: .top, spacing: 6) {
                                                Text("\(index + 1).")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundColor(.blue)
                                                    .frame(minWidth: 20, alignment: .trailing)
                                                Text(def)
                                                    .font(.body)
                                                    .foregroundColor(.primary)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                        } else if let savedDef = word.definition, !savedDef.isEmpty {
                            definitionListView(savedDef)
                        } else if let offlineDef = DictionaryService.shared.getDefinition(for: word.word) {
                            definitionListView(offlineDef)
                        } else {
                            Text(L("review.noDef"))
                                .font(.body)
                                .foregroundColor(.secondary)
                        }
                        // 英文释义
                        if let englishDef = word.englishDefinition, !englishDef.isEmpty {
                            let normalizedDef = englishDef.replacingOccurrences(of: "\\n", with: "\n")
                            Text(L("section.englishDefLabel"))
                                .font(.headline)
                            ScrollView(.vertical, showsIndicators: true) {
                                Text(normalizedDef)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 100)
                        }
                        // P3-04: 原文上下文（支持一词多语境切换）
                        let contexts = word.allContexts
                        if !contexts.isEmpty {
                            let safeIndex = min(contextPageIndex, contexts.count - 1)
                            let currentContext = contexts[safeIndex]
                            HStack {
                                Text(L("section.originalLabel"))
                                    .font(.headline)
                                Spacer()
                                if contexts.count > 1 {
                                    HStack(spacing: 10) {
                                        Button {
                                            contextPageIndex = (safeIndex - 1 + contexts.count) % contexts.count
                                        } label: {
                                            Image(systemName: "chevron.left.circle")
                                        }
                                        Text("\(safeIndex + 1)/\(contexts.count)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(.secondary)
                                        Button {
                                            contextPageIndex = (safeIndex + 1) % contexts.count
                                        } label: {
                                            Image(systemName: "chevron.right.circle")
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundColor(.blue)
                                }
                            }
                            Text(currentContext.sentence)
                                .font(.body)
                                .italic()
                                .foregroundColor(.secondary)
                            if let sourceTitle = currentContext.articleTitle, !sourceTitle.isEmpty {
                                Text("— \(sourceTitle)")
                                    .font(.caption)
                                    .foregroundColor(.secondary.opacity(0.8))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Button {
                        showingAnswer = true
                    } label: {
                        Text(L("action.showAnswer"))
                            .font(.headline)
                            .foregroundColor(.blue)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.blue.opacity(0.1))
                            .cornerRadius(12)
                    }
                    // P2-03: 空格翻卡（经典闪卡模式）
                    .keyboardShortcut(.space, modifiers: [])
                }
            } else {
                Text(L("review.completed"))
                    .font(.title)
                    .foregroundColor(.green)
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
    }

    // MARK: - P1-01 多元复习模式卡片

    private var clozeCard: some View {
        Group {
            if let word = viewModel.currentReviewWord {
                if let cloze = viewModel.clozeText(for: word) {
                    ClozeReviewCard(
                        word: word,
                        clozeText: cloze,
                        showingAnswer: showingAnswer,
                        onReveal: { showingAnswer = true },
                        onSpeak: { viewModel.speakWord(word.word) }
                    )
                } else {
                    // 无上下文自动回退闪卡
                    wordCard
                }
            } else {
                completedCard
            }
        }
    }

    private var listeningCard: some View {
        Group {
            if let word = viewModel.currentReviewWord {
                if let choices = viewModel.listeningChoices(for: word) {
                    ListeningReviewCard(
                        word: word,
                        choices: choices,
                        selectedChoice: listeningSelection,
                        onSpeak: { viewModel.speakWord(word.word) },
                        onSelect: { selection in
                            listeningSelection = selection
                            showingAnswer = true
                        }
                    )
                } else {
                    // 干扰项不足自动回退闪卡
                    wordCard
                }
            } else {
                completedCard
            }
        }
    }

    private var spellingCard: some View {
        Group {
            if let word = viewModel.currentReviewWord {
                SpellingReviewCard(
                    word: word,
                    hint: viewModel.spellingHint(for: word),
                    input: $spellingInput,
                    onCheck: {
                        spellingWasCorrect = viewModel.isSpellingCorrect(spellingInput, for: word)
                        showingAnswer = true
                    },
                    isCorrect: spellingWasCorrect
                )
            } else {
                completedCard
            }
        }
    }

    private var completedCard: some View {
        Text(L("review.completed"))
            .font(.title)
            .foregroundColor(.green)
            .frame(maxWidth: .infinity)
    }

    /// 评分按钮
    private var ratingButtons: some View {
        Group {
            if showingAnswer && viewModel.currentReviewWord != nil {
                VStack(spacing: 12) {
                    Text(L("review.ratePrompt"))
                        .font(.headline)

                    HStack(spacing: 8) {
                        ForEach(Array([0, 1, 2, 3, 4, 5].enumerated()), id: \.offset) { index, quality in
                            Button {
                                viewModel.completeCurrentReview(quality: quality)
                                showingAnswer = false
                            } label: {
                                VStack(spacing: 4) {
                                    Text("\(quality)")
                                        .font(.title3)
                                        .fontWeight(.bold)

                                    Text(ratingDescription(quality))
                                        .font(.caption)
                                        .lineLimit(1)
                                }
                                .frame(width: 50, height: 60)
                                .background(ratingColor(quality))
                                .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                            // P2-03: 数字键 1–6 对应 SM-2 评分 0–5
                            .keyboardShortcut(qualityKeys[index], modifiers: [])
                        }
                    }
                }
            } else if viewModel.currentReviewWord == nil {
                // P3-04: 本次复习战报卡片
                let summary = viewModel.sessionSummary
                VStack(spacing: 16) {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 52))
                        .foregroundColor(.orange)

                    Text(L("review.allDone"))
                        .font(.title2.bold())

                    if summary.totalReviewed > 0 {
                        HStack(spacing: 12) {
                            ReviewReportMetric(
                                title: L("review.report.count"),
                                value: "\(summary.totalReviewed)",
                                color: .blue
                            )
                            ReviewReportMetric(
                                title: L("review.report.accuracy"),
                                value: String(format: "%.0f%%", summary.accuracyRate * 100),
                                color: .green
                            )
                            ReviewReportMetric(
                                title: L("review.report.avgScore"),
                                value: String(format: "%.1f", summary.averageQuality),
                                color: .orange
                            )
                        }

                        if !summary.leveledUpWords.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(String(format: L("review.report.leveledUp"), summary.leveledUpWords.count))
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(summary.leveledUpWords, id: \.self) { word in
                                            Text(word)
                                                .font(.caption.weight(.medium))
                                                .foregroundColor(.green)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(Color.green.opacity(0.12))
                                                .cornerRadius(6)
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color(UIColor.secondarySystemBackground))
                            .cornerRadius(10)
                        }
                    }

                    Button {
                        viewModel.endReview()
                    } label: {
                        Text(L("action.backToVocab"))
                            .font(.headline)
                            .foregroundColor(.blue)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.blue.opacity(0.1))
                            .cornerRadius(12)
                    }
                }
            } else {
                // 跳过按钮
                Button {
                    viewModel.skipCurrentReview()
                    showingAnswer = false
                } label: {
                    Text(L("common.skip"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                // P2-03: 右方向键跳过当前词
                .keyboardShortcut(.rightArrow, modifiers: [])
            }
        }
    }

    /// 评分描述
    private func ratingDescription(_ quality: Int) -> String {
        switch quality {
        case 0: return L("rating.forget")
        case 1: return L("rating.familiar")
        case 2: return L("rating.barely")
        case 3: return L("rating.correct")
        case 4: return L("rating.easy")
        case 5: return L("rating.perfect")
        default: return ""
        }
    }

    /// 评分颜色
    private func ratingColor(_ quality: Int) -> Color {
        switch quality {
        case 0: return .red.opacity(0.2)
        case 1: return .red.opacity(0.3)
        case 2: return .orange.opacity(0.3)
        case 3: return .yellow.opacity(0.3)
        case 4: return .green.opacity(0.3)
        case 5: return .blue.opacity(0.3)
        default: return .gray.opacity(0.2)
        }
    }

    private func definitionListView(_ definition: String) -> some View {
        let items = DictionaryService.shared.splitDefinitions(definition)
        return Group {
            if items.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(index + 1).")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.blue)
                                .frame(minWidth: 20, alignment: .trailing)
                            Text(item)
                                .font(.body)
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                Text(definition)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// P3-04: 复习战报单项指标卡
private struct ReviewReportMetric: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.bold())
                .foregroundColor(color)
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(color.opacity(0.1))
        .cornerRadius(10)
    }
}
