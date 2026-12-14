//
//  ExportLearningDataSheet.swift
//  LinguaDigestLite
//
//  P1-01: 学习数据导出界面
//

import SwiftUI

/// P1-01: 生词/收藏句导出面板
struct ExportLearningDataSheet: View {
    let vocabulary: [Vocabulary]
    var allVocabulary: [Vocabulary]? = nil
    let sentences: [SavedSentence]
    var currentCategoryName: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var scope: LearningExportScope = .allVocabulary
    @State private var format: LearningExportFormat = .ankiTSV
    @State private var showingShare = false
    @State private var exportedFileURL: URL?
    @State private var errorMessage: String?

    private var targetVocabulary: [Vocabulary] {
        switch scope {
        case .allVocabulary: return allVocabulary ?? vocabulary
        case .currentCategory: return vocabulary
        case .allSentences: return []
        }
    }

    private var estimatedCount: Int {
        switch scope {
        case .allVocabulary, .currentCategory: return targetVocabulary.count
        case .allSentences: return sentences.count
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("export.section.scope")) {
                    Picker(L("export.scope.label"), selection: $scope) {
                        ForEach(LearningExportScope.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .pickerStyle(.inline)

                    Text(String(format: L("export.estimatedCount"), estimatedCount))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section(L("export.section.format")) {
                    Picker(L("export.format.label"), selection: $format) {
                        ForEach(LearningExportFormat.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .pickerStyle(.inline)
                }

                Section {
                    Button {
                        performExport()
                    } label: {
                        HStack {
                            Image(systemName: "square.and.arrow.up")
                            Text(L("export.action.generate"))
                        }
                    }
                    .disabled(estimatedCount == 0)
                } footer: {
                    if estimatedCount == 0 {
                        Text(L("export.emptyHint"))
                    }
                }
            }
            .navigationTitle(L("export.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.done")) { dismiss() }
                }
            }
            .alert(L("export.error.title"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button(L("common.ok"), role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(isPresented: $showingShare, onDismiss: { dismiss() }) {
                if let url = exportedFileURL {
                    ShareLink(item: url) {
                        Label(L("export.action.share"), systemImage: "square.and.arrow.up")
                    }
                    .presentationDetents([.medium])
                }
            }
        }
    }

    private func performExport() {
        guard let url = LearningExportService.export(
            scope: scope,
            format: format,
            vocabulary: targetVocabulary,
            sentences: sentences,
            categoryName: currentCategoryName
        ) else {
            errorMessage = L("export.error.generate")
            return
        }
        exportedFileURL = url
        showingShare = true
    }
}
