//
//  SentenceReviewView.swift
//  LinguaDigestLite
//
//  P1-01: 收藏句复习（英译中/中译英翻卡 + 朗读）
//

import SwiftUI

/// P1-01: 收藏句复习会话
struct SentenceReviewView: View {
    let sentences: [SavedSentence]
    let onSpeak: (String) -> Void
    let onExit: () -> Void

    @State private var index: Int = 0
    @State private var showingAnswer: Bool = false
    @State private var direction: SentenceReviewDirection = .enToZh

    private var total: Int { max(sentences.count, 1) }
    private var current: SavedSentence? {
        index < sentences.count ? sentences[index] : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                progressHeader

                ScrollView {
                    if let sentence = current {
                        card(for: sentence)
                    } else {
                        completionView
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                controls
            }
            .padding()
            .navigationTitle(L("review.mode.sentence"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("action.end")) { onExit() }
                }
            }
        }
    }

    private var progressHeader: some View {
        VStack(spacing: 8) {
            Text(String(format: L("review.progress"), min(index, sentences.count), total))
                .font(.headline)
            Picker(L("review.sentence.direction"), selection: $direction) {
                Text(L("review.sentence.enToZh")).tag(SentenceReviewDirection.enToZh)
                Text(L("review.sentence.zhToEn")).tag(SentenceReviewDirection.zhToEn)
            }
            .pickerStyle(.segmented)
            .onChange(of: direction) { _ in showingAnswer = false }
            ProgressView(value: Double(min(index, sentences.count)), total: Double(total))
        }
    }

    @ViewBuilder
    private func card(for sentence: SavedSentence) -> some View {
        VStack(spacing: 16) {
            let hasTranslation = !(sentence.translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let prompt = direction == .enToZh
                ? sentence.sentence
                : (hasTranslation ? (sentence.translation ?? "") : L("review.noDef"))
            let answer = direction == .enToZh
                ? (hasTranslation ? (sentence.translation ?? "") : L("review.noDef"))
                : sentence.sentence

            Text(prompt)
                .font(.title3)
                .frame(maxWidth: .infinity, alignment: .leading)

            if direction == .enToZh || showingAnswer {
                Button { onSpeak(sentence.sentence) } label: {
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.title)
                        .foregroundColor(.blue)
                }
            }

            Divider()

            if showingAnswer {
                Text(answer)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let notes = sentence.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Button {
                    showingAnswer = true
                } label: {
                    Text(L("action.showAnswer"))
                        .font(.headline)
                        .foregroundColor(.blue)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.blue.opacity(0.1))
                        .cornerRadius(12)
                }
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
    }

    private var completionView: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 60))
                .foregroundColor(.green)
            Text(L("review.allDone"))
                .font(.title2)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    @ViewBuilder
    private var controls: some View {
        if current != nil {
            HStack(spacing: 16) {
                Button {
                    index += 1
                    showingAnswer = false
                } label: {
                    Text(L("common.skip"))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    if let current {
                        StudyStatsStorage.shared.recordReview(vocabularyId: current.id, quality: 4)
                    }
                    index += 1
                    showingAnswer = false
                } label: {
                    Text(L("review.nextSentence"))
                        .font(.headline)
                }
                .disabled(!showingAnswer)
            }
        } else {
            Button(L("review.backToVocab")) { onExit() }
                .font(.headline)
        }
    }
}

/// P1-01: 句子复习翻卡方向
enum SentenceReviewDirection: String {
    case enToZh
    case zhToEn
}
