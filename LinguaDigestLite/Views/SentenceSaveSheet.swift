//
//  SentenceSaveSheet.swift
//  LinguaDigestLite
//
//  Extracted from ReaderView.swift
//

import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// 句子收藏弹窗
struct SentenceSaveSheet: View {
    @ObservedObject var viewModel: ReaderViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var editableTranslation: String = ""
    @State private var editableNotes: String = ""
    // P0-04: iOS 17.4+ 原生翻译请求；iOS 16 降级为网页翻译 + 剪贴板粘贴
    @State private var translationRequestID = 0
    @State private var isTranslating = false
    @State private var showingWebTranslationHint = false
    // P1-03: AI 语法解析（结果回填批注）
    @State private var aiAnalysisKind: AIAnalysisKind?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 可滚动内容区
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // 原文
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("sheet.originalText"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            Text(viewModel.pendingSentence)
                                .font(.body)
                                .foregroundColor(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(Color(UIColor.secondarySystemBackground))
                                .cornerRadius(10)
                        }

                        // 翻译
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L("sentence.translation"))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                Spacer()
                                // P0-04: 一键自动翻译填入译文框
                                if isTranslating {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Button {
                                        requestAutoTranslation()
                                    } label: {
                                        Label(L("action.autoTranslate"), systemImage: "sparkles")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            TextField(L("sentence.translationPlaceholder"), text: $editableTranslation, axis: .vertical)
                                .lineLimit(2...4)
                                .padding(10)
                                .background(Color(UIColor.tertiarySystemBackground))
                                .cornerRadius(10)
                        }

                        // 备注
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L("sentence.notes"))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                Spacer()
                                // P1-03: AI 语法解析结果填入批注（需已配置 API Key）
                                if AISettingsStore.shared.isConfigured {
                                    Button {
                                        aiAnalysisKind = .grammar(sentence: viewModel.pendingSentence, context: nil)
                                    } label: {
                                        Label(L("ai.action.toNotes"), systemImage: "sparkles")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            TextField(L("sentence.notesPlaceholder"), text: $editableNotes, axis: .vertical)
                                .lineLimit(1...3)
                                .padding(10)
                                .background(Color(UIColor.tertiarySystemBackground))
                                .cornerRadius(10)
                        }

                        // 分类
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("section.addToCategory"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(viewModel.selectableCategoriesForWord, id: \.id) { category in
                                        Button {
                                            viewModel.toggleCategorySelectionForSentence(category)
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: category.icon)
                                                    .font(.caption2)
                                                Text(category.name)
                                                    .font(.caption)
                                                if viewModel.isCategorySelectedForSentence(category) {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.caption2)
                                                }
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                viewModel.isCategorySelectedForSentence(category)
                                                    ? Color(hex: category.color)
                                                    : Color(hex: category.color).opacity(0.2)
                                            )
                                            .foregroundColor(
                                                viewModel.isCategorySelectedForSentence(category)
                                                    ? .white
                                                    : Color(hex: category.color)
                                            )
                                            .cornerRadius(8)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                }

                // 保存按钮（固定在底部）
                Button {
                    viewModel.confirmSaveSentence(
                        translation: editableTranslation.isEmpty ? nil : editableTranslation,
                        notes: editableNotes.isEmpty ? nil : editableNotes,
                        categoryIds: Array(viewModel.selectedCategoryIdsForSentence)
                    )
                    dismiss()
                } label: {
                    HStack {
                        Image(systemName: "bookmark.fill")
                        Text(L("sentence.save"))
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.blue)
                    .cornerRadius(12)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color(UIColor.systemBackground))
            }
            .navigationTitle(L("action.saveSentence"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.cancel")) {
                        viewModel.cancelSaveSentence()
                        dismiss()
                    }
                }
            }
            .onAppear {
                editableTranslation = viewModel.pendingTranslation ?? ""
            }
            .onDisappear {
                NotificationCenter.default.post(name: .clearTextSelection, object: nil)
            }
            // P0-04: iOS 17.4+ 原生翻译结果回填译文框（零尺寸桥接视图承载 translationTask）
            .overlay { nativeTranslationBridge }
            // P1-03: AI 语法解析结果回填批注
            .sheet(item: $aiAnalysisKind) { kind in
                AIAnalysisSheet(kind: kind, onCopyToNotes: { text in
                    editableNotes = text
                })
            }
            .alert(L("hint.webTranslationTitle"), isPresented: $showingWebTranslationHint) {
                Button(L("action.openWebTranslation")) {
                    TranslationService.shared.openGoogleTranslate(text: viewModel.pendingSentence)
                }
                Button(L("action.copyTranslationSource")) {
                    UIPasteboard.general.string = viewModel.pendingSentence
                }
                Button(L("common.cancel"), role: .cancel) {}
            } message: {
                Text(L("hint.webTranslationMessage"))
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// P0-04: iOS 18.0+ 桥接视图——用 translationTask 请求原生翻译并回填译文框；
    /// iOS 16–17 或无 Translation 框架时为空视图。
    @ViewBuilder
    private var nativeTranslationBridge: some View {
#if canImport(Translation)
        if #available(iOS 18.0, *) {
            NativeTranslationBridgeView(
                requestID: translationRequestID,
                sourceText: viewModel.pendingSentence,
                isTranslating: $isTranslating
            ) { translated in
                editableTranslation = translated
            }
            .frame(width: 0, height: 0)
        }
#endif
    }

    /// P0-04: 触发自动翻译。iOS 18.0+ 通过 translationTask 静默翻译回填译文框；
    /// iOS 16–17 降级为网页翻译 + 复制原文的提示。
    private func requestAutoTranslation() {
#if canImport(Translation)
        if #available(iOS 18.0, *) {
            translationRequestID += 1
            return
        }
#endif
        showingWebTranslationHint = true
    }
}

// MARK: - P0-04 原生翻译桥接视图（iOS 18.0+）

#if canImport(Translation)
@available(iOS 18.0, *)
private struct NativeTranslationBridgeView: View {
    let requestID: Int
    let sourceText: String
    @Binding var isTranslating: Bool
    let onResult: (String) -> Void

    @State private var configuration: TranslationSession.Configuration?

    var body: some View {
        EmptyView()
            .task(id: requestID) {
                guard requestID > 0, !sourceText.isEmpty else { return }
                if configuration == nil {
                    configuration = TranslationSession.Configuration()
                } else {
                    configuration?.invalidate()
                }
            }
            .translationTask(configuration) { session in
                guard !sourceText.isEmpty else { return }
                isTranslating = true
                do {
                    let response = try await session.translate(sourceText)
                    onResult(response.targetText)
                } catch {
                    // 翻译失败保留用户已填内容，不覆盖译文框
                }
                isTranslating = false
            }
    }
}
#endif
