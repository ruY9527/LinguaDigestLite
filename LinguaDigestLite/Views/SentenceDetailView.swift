//
//  SentenceDetailView.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import SwiftUI

/// 句子详情/编辑 Sheet
struct SentenceDetailView: View {
    let sentence: SavedSentence
    @ObservedObject var sentenceViewModel: SentenceViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var editableTranslation: String
    @State private var editableNotes: String
    /// P1-09: 分类可编辑，本地维护选中集合
    @State private var selectedCategoryIds: Set<UUID>
    /// P2-04: 跟读练习弹窗
    @State private var showingShadowing = false

    init(sentence: SavedSentence, sentenceViewModel: SentenceViewModel) {
        self.sentence = sentence
        self.sentenceViewModel = sentenceViewModel
        self._editableTranslation = State(initialValue: sentence.translation ?? "")
        self._editableNotes = State(initialValue: sentence.notes ?? "")
        self._selectedCategoryIds = State(initialValue: Set(sentence.categoryIds))
    }

    var body: some View {
        NavigationStack {
            Form {
                // 原文
                Section(L("sheet.originalText")) {
                    Text(sentence.sentence)
                        .font(.body)
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    // P2-04: 跟读练习入口
                    Button {
                        showingShadowing = true
                    } label: {
                        HStack {
                            Image(systemName: "mic.circle")
                            Text(L("shadow.startPractice"))
                        }
                        .foregroundColor(.accentColor)
                    }
                }

                // 翻译
                Section(L("sentence.translation")) {
                    TextField(L("sentence.translationPlaceholder"), text: $editableTranslation, axis: .vertical)
                        .lineLimit(2...6)
                }

                // 备注
                Section(L("sentence.notes")) {
                    TextEditor(text: $editableNotes)
                        .frame(minHeight: 60)
                        .overlay(
                            Group {
                                if editableNotes.isEmpty {
                                    Text(L("sentence.notesPlaceholder"))
                                        .foregroundColor(.secondary)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 8)
                                        .allowsHitTesting(false)
                                }
                            },
                            alignment: .topLeading
                        )
                }

                // 来源信息
                Section(L("sentence.source")) {
                    if let title = sentence.articleTitle {
                        HStack {
                            Image(systemName: "doc.text")
                                .foregroundColor(.secondary)
                            Text(title)
                                .foregroundColor(.primary)
                        }
                    }

                    if let source = sentence.source {
                        HStack {
                            Image(systemName: "newspaper")
                                .foregroundColor(.secondary)
                            Text(source)
                                .foregroundColor(.secondary)
                        }
                    }

                    if sentence.articleId != nil {
                        Button {
                            sentenceViewModel.jumpToSource(for: sentence)
                            dismiss()
                        } label: {
                            HStack {
                                Image(systemName: "arrow.up.forward.app")
                                Text(L("sentence.jumpToSource"))
                            }
                            .foregroundColor(.blue)
                        }
                    }
                }

                // P1-09: 分类可多选编辑
                Section(L("section.addToCategory")) {
                    let selectable = sentenceViewModel.categories.filter { !$0.isAllCategory }
                    if selectable.isEmpty {
                        Text(L("empty.noCategory"))
                            .foregroundColor(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(selectable, id: \.id) { category in
                                    let isSelected = selectedCategoryIds.contains(category.id)
                                    Button {
                                        if isSelected {
                                            selectedCategoryIds.remove(category.id)
                                        } else {
                                            selectedCategoryIds.insert(category.id)
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: category.icon)
                                                .font(.caption2)
                                            Text(category.name)
                                                .font(.caption)
                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.caption2)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            isSelected ? Color(hex: category.color) : Color(hex: category.color).opacity(0.2)
                                        )
                                        .foregroundColor(isSelected ? .white : Color(hex: category.color))
                                        .cornerRadius(8)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                // 信息
                Section {
                    HStack {
                        Text(L("sentence.createdAt"))
                        Spacer()
                        Text(sentence.createdAt, style: .date)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle(L("nav.sentenceDetail"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.cancel")) {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("sentence.save")) {
                        var updated = sentence
                        updated.translation = editableTranslation.isEmpty ? nil : editableTranslation
                        updated.notes = editableNotes.isEmpty ? nil : editableNotes
                        // P1-09: 保存编辑后的分类
                        updated.categoryIds = Array(selectedCategoryIds)
                        sentenceViewModel.updateSentence(updated)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showingShadowing) {
            SentenceShadowingSheet(sentence: sentence.sentence)
        }
    }
}
