//
//  ArticleSummarySheet.swift
//  LinguaDigestLite
//
//  P3-02: AI 全文导读 & 核心生词提取（SQLite 本地缓存）
//

import SwiftUI

struct ArticleSummarySheet: View {
    let article: Article
    let content: String

    @State private var summary: ArticleAISummary?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var addedWords: Set<String> = []
    @State private var showingAISettings: Bool = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !AISettingsStore.shared.isConfigured && summary == nil {
                        unconfiguredGuide
                    } else if isLoading && summary == nil {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text(L("summary.generating"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 220)
                    } else if let errorMessage, summary == nil {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 40))
                                .foregroundColor(.orange)
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button(L("common.retry")) {
                                Task { await generateSummary(force: true) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, minHeight: 220)
                    } else if let summary {
                        summaryContent(summary)
                    }
                }
                .padding()
            }
            .navigationTitle(L("summary.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.close")) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if AISettingsStore.shared.isConfigured {
                        Button {
                            Task { await generateSummary(force: true) }
                        } label: {
                            if isLoading {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(isLoading)
                        .accessibilityLabel(L("summary.regenerate"))
                    }
                }
            }
            .sheet(isPresented: $showingAISettings, onDismiss: {
                if AISettingsStore.shared.isConfigured && summary == nil {
                    Task { await generateSummary(force: false) }
                }
            }) {
                AISettingsView()
            }
            .onAppear {
                loadCachedOrGenerate()
            }
        }
    }

    private var unconfiguredGuide: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 44))
                .foregroundColor(.blue)
            Text(L("summary.needAIKeyTitle"))
                .font(.headline)
            Text(L("summary.needAIKeyHint"))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button(L("summary.openAISettings")) {
                showingAISettings = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    @ViewBuilder
    private func summaryContent(_ data: ArticleAISummary) -> some View {
        // 摘要正文
        VStack(alignment: .leading, spacing: 8) {
            Label(L("summary.section.overview"), systemImage: "doc.plaintext")
                .font(.headline)
            Text(data.summaryText)
                .font(.body)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(14)

        // 文章脉络要点
        if !data.keyPoints.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("summary.section.keyPoints"), systemImage: "list.bullet.rectangle")
                    .font(.headline)
                ForEach(Array(data.keyPoints.enumerated()), id: \.offset) { idx, point in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(idx + 1).")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.blue)
                        Text(point)
                            .font(.subheadline)
                            .foregroundColor(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(UIColor.secondarySystemBackground))
            .cornerRadius(14)
        }

        // 高价值核心词汇
        if !data.keyWords.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label(L("summary.section.keyWords"), systemImage: "text.badge.star")
                    .font(.headline)
                ForEach(data.keyWords) { item in
                    let normalized = item.word.lowercased()
                    let isAdded = addedWords.contains(normalized)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center) {
                            Text(item.word)
                                .font(.headline)
                                .foregroundColor(.primary)
                            Spacer()
                            Button {
                                addKeyWordToVocabulary(item)
                            } label: {
                                Label(
                                    isAdded ? L("summary.wordAdded") : L("summary.addWord"),
                                    systemImage: isAdded ? "checkmark.circle.fill" : "plus.circle"
                                )
                                .font(.caption.weight(.medium))
                                .foregroundColor(isAdded ? .green : .blue)
                            }
                            .buttonStyle(.plain)
                            .disabled(isAdded)
                        }
                        Text(item.meaning)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        if let example = item.example, !example.isEmpty {
                            Text(example)
                                .font(.caption)
                                .italic()
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(10)
                    .background(Color(UIColor.tertiarySystemBackground))
                    .cornerRadius(10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(UIColor.secondarySystemBackground))
            .cornerRadius(14)
        }

        if let errorMessage {
            Text(errorMessage)
                .font(.caption)
                .foregroundColor(.orange)
        }
    }

    private func loadCachedOrGenerate() {
        let existingWords = Set(DatabaseManager.shared.fetchAllVocabulary().map { $0.word.lowercased() })
        addedWords = existingWords

        if let cached = DatabaseManager.shared.fetchArticleSummary(articleId: article.id) {
            summary = cached
            return
        }

        if AISettingsStore.shared.isConfigured {
            Task { await generateSummary(force: false) }
        }
    }

    private func generateSummary(force: Bool) async {
        guard !content.isEmpty else { return }
        if !force, let cached = DatabaseManager.shared.fetchArticleSummary(articleId: article.id) {
            summary = cached
            return
        }

        isLoading = true
        errorMessage = nil
        do {
            let generated = try await AIService.shared.generateStructuredSummary(
                articleId: article.id,
                title: article.title,
                content: content
            )
            DatabaseManager.shared.saveArticleSummary(generated)
            summary = generated
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func addKeyWordToVocabulary(_ item: ArticleKeyWord) {
        let dict = DictionaryService.shared
        let entry = dict.getEntryDetail(for: item.word)
        let grouped = dict.getGroupedDefinitions(for: item.word)
        let vocab = Vocabulary(
            word: item.word,
            definition: entry?.definition ?? dict.getDefinition(for: item.word) ?? item.meaning,
            phonetic: entry?.phoneticUS ?? entry?.phoneticUK,
            partOfSpeech: entry?.partOfSpeech ?? dict.getPartOfSpeechFromDictionary(for: item.word),
            articleId: article.id,
            contextSnippet: item.example,
            groupedDefinitions: grouped.isEmpty ? nil : grouped.map { PosDefinitions(pos: $0.pos, definitions: $0.definitions) },
            englishDefinition: entry?.englishDefinition ?? dict.getEnglishDefinition(for: item.word)
        )
        DatabaseManager.shared.addVocabulary(vocab)
        addedWords.insert(item.word.lowercased())
    }
}
