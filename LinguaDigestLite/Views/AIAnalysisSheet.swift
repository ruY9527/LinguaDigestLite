//
//  AIAnalysisSheet.swift
//  LinguaDigestLite
//
//  P1-03: AI 深度精读结果展示（流式渲染 + 复制到收藏句批注）
//

import SwiftUI

/// P1-03: AI 分析类型
enum AIAnalysisKind: Identifiable {
    case grammar(sentence: String, context: String?)
    case word(word: String, sentence: String)
    case summary(title: String, content: String)

    var id: String {
        switch self {
        case .grammar(let sentence, let context):
            return "grammar-\(sentence.hashValue)-\(context?.hashValue ?? 0)"
        case .word(let word, let sentence):
            return "word-\(word)-\(sentence.hashValue)"
        case .summary(let title, let content):
            return "summary-\(title.hashValue)-\(content.count)"
        }
    }

    var title: String {
        switch self {
        case .grammar: return L("ai.kind.grammar")
        case .word: return L("ai.kind.word")
        case .summary: return L("ai.kind.summary")
        }
    }
}

/// P1-03: AI 分析结果 Sheet
struct AIAnalysisSheet: View {
    let kind: AIAnalysisKind
    var onCopyToNotes: ((String) -> Void)? = nil

    @ObservedObject private var ai = AIService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var didStart = false
    @State private var analysisTask: Task<Void, Never>?

    private var resultText: String {
        ai.streamedText
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if let err = ai.errorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle).foregroundColor(.orange)
                        Text(err).multilineTextAlignment(.center).foregroundColor(.secondary)
                        Button(L("common.retry")) { startAnalysis() }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding()
                } else if resultText.isEmpty && ai.isStreaming {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(L("ai.analyzing")).foregroundColor(.secondary)
                    }
                } else if resultText.isEmpty {
                    Text(L("ai.empty")).foregroundColor(.secondary)
                } else {
                    ScrollView {
                        Text(resultText)
                            .font(.body)
                            .textSelection(.enabled)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.done")) {
                        ai.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack {
                        if ai.isStreaming {
                            Button {
                                ai.cancel()
                            } label: {
                                Image(systemName: "stop.circle")
                            }
                        }
                        Button {
                            UIPasteboard.general.string = resultText
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .disabled(resultText.isEmpty)
                        if let onCopyToNotes {
                            Button {
                                onCopyToNotes(resultText)
                                dismiss()
                            } label: {
                                Image(systemName: "note.text.badge.plus")
                            }
                            .disabled(resultText.isEmpty)
                        }
                    }
                }
            }
            .onAppear {
                if !didStart {
                    didStart = true
                    startAnalysis()
                }
            }
            .onDisappear {
                analysisTask?.cancel()
                ai.cancel()
            }
        }
    }

    private func startAnalysis() {
        analysisTask?.cancel()
        ai.cancel()
        analysisTask = Task {
            switch kind {
            case .grammar(let sentence, let context):
                _ = await ai.analyzeGrammar(sentence: sentence, context: context)
            case .word(let word, let sentence):
                _ = await ai.explainWordInContext(word: word, sentence: sentence)
            case .summary(let title, let content):
                _ = await ai.summarizeArticle(title: title, content: content)
            }
        }
    }
}
