//
//  ReviewModeCards.swift
//  LinguaDigestLite
//
//  P1-01: 语境完形/听音辨义/拼写自测三种复习卡片
//

import SwiftUI

// MARK: - 语境完形填空卡片

/// P1-01: 将 contextSnippet 中目标词挖空，结合上下文回忆单词
struct ClozeReviewCard: View {
    let word: Vocabulary
    let clozeText: String
    let showingAnswer: Bool
    let onReveal: () -> Void
    let onSpeak: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(L("review.mode.cloze"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.blue)

            Text(clozeText)
                .font(.body)
                .italic()
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onSpeak) {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.title)
                    .foregroundColor(.blue)
            }

            if showingAnswer {
                Divider()
                answerSection
            } else {
                Button(action: onReveal) {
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
    }

    private var answerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(word.word)
                .font(.system(size: 28, weight: .bold))
            if let phonetic = word.phonetic {
                Text(phonetic).font(.subheadline).foregroundColor(.secondary)
            }
            if let def = word.definition {
                Text(def).font(.body).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - 听音辨义卡片

/// P1-01: 隐藏拼写，仅播放发音 + 4 选 1 释义
struct ListeningReviewCard: View {
    let word: Vocabulary
    let choices: [String]
    let selectedChoice: String?
    let onSpeak: () -> Void
    let onSelect: (String) -> Void

    var body: some View {
        VStack(spacing: 20) {
            Text(L("review.mode.listening"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.blue)

            Button(action: onSpeak) {
                VStack(spacing: 8) {
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: 44))
                        .foregroundColor(.blue)
                    Text(L("review.tapToListen"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .buttonStyle(.plain)

            Divider()

            VStack(spacing: 10) {
                ForEach(choices, id: \.self) { choice in
                    Button {
                        onSelect(choice)
                    } label: {
                        HStack {
                            Text(choice)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let selected = selectedChoice {
                                Image(systemName: choice == (firstDefinition(word))
                                      ? "checkmark.circle.fill"
                                      : (selected == choice ? "xmark.circle.fill" : "circle"))
                                    .foregroundColor(choice == firstDefinition(word) ? .green : (selected == choice ? .red : .secondary))
                            }
                        }
                        .padding()
                        .background(backgroundColor(for: choice, selected: selectedChoice))
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedChoice != nil)
                }
            }
        }
    }

    private func backgroundColor(for choice: String, selected: String?) -> Color {
        guard let selected else { return Color(UIColor.secondarySystemBackground) }
        if choice == firstDefinition(word) { return Color.green.opacity(0.15) }
        if selected == choice { return Color.red.opacity(0.15) }
        return Color(UIColor.secondarySystemBackground)
    }

    private func firstDefinition(_ word: Vocabulary) -> String {
        if let def = word.definition, !def.isEmpty {
            return DictionaryService.shared.splitDefinitions(def).first ?? def
        }
        if let grouped = word.groupedDefinitions, let first = grouped.first, let def = first.definitions.first {
            return def
        }
        return DictionaryService.shared.getDefinition(for: word.word) ?? ""
    }
}

// MARK: - 拼写自测卡片

/// P1-01: 展示中文释义 + 音标 + 首字母提示，用户输入拼写实时校验
struct SpellingReviewCard: View {
    let word: Vocabulary
    let hint: String
    @Binding var input: String
    let onCheck: () -> Void
    let isCorrect: Bool?

    private var resolvedDefinition: String? {
        if let def = word.definition, !def.isEmpty { return def }
        if let first = word.groupedDefinitions?.first?.definitions.first, !first.isEmpty { return first }
        return DictionaryService.shared.getDefinition(for: word.word)
    }

    var body: some View {
        VStack(spacing: 18) {
            Text(L("review.mode.spelling"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.blue)

            if let def = resolvedDefinition {
                Text(def)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if UserSettings.shared.readingSettings.showPhonetic, let phonetic = word.phonetic, !phonetic.isEmpty {
                Text(phonetic)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            Text(String(format: L("review.spellingHint"), hint, word.word.count))
                .font(.caption)
                .foregroundColor(.secondary)

            TextField(L("review.spellingPlaceholder"), text: $input)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(onCheck)

            if let isCorrect {
                VStack(spacing: 6) {
                    Label(
                        isCorrect ? L("review.spellingCorrect") : L("review.spellingWrong"),
                        systemImage: isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill"
                    )
                    .foregroundColor(isCorrect ? .green : .red)

                    if !isCorrect {
                        Text(word.word)
                            .font(.title3.weight(.bold))
                            .foregroundColor(.primary)
                    }
                }
            }

            Button(action: onCheck) {
                Text(L("action.check"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(12)
            }
        }
    }
}
