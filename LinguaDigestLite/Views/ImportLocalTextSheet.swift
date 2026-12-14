//
//  ImportLocalTextSheet.swift
//  LinguaDigestLite
//
//  P3-01: 导入本地文本 / Markdown / 剪贴板内容为离线文章。
//  三种输入：手动粘贴、剪贴板一键填入、本地 .txt/.md 文件。
//

import SwiftUI
import UniformTypeIdentifiers

/// P3-01: 本地文本导入弹窗
struct ImportLocalTextSheet: View {
    @ObservedObject var articleViewModel: ArticleViewModel
    let onImported: (Article) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var titleText: String = ""
    @State private var sourceText: String = ""
    @State private var bodyText: String = ""
    @State private var showingFileImporter = false

    private var allowedFileTypes: [UTType] {
        [.plainText, UTType(filenameExtension: "md") ?? .plainText]
    }

    private var canSave: Bool {
        !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("localImport.titleField")) {
                    TextField(L("localImport.titlePlaceholder"), text: $titleText)
                }

                Section(L("localImport.sourceField")) {
                    TextField(L("localImport.sourcePlaceholder"), text: $sourceText)
                }

                Section(L("localImport.body")) {
                    TextEditor(text: $bodyText)
                        .frame(minHeight: 180)
                }

                Section {
                    Button {
                        if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                            bodyText = pasted
                            if titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                titleText = ArticleViewModel.inferImportedTitle(from: pasted)
                            }
                        }
                    } label: {
                        Label(L("localImport.paste"), systemImage: "doc.on.clipboard")
                    }

                    Button {
                        showingFileImporter = true
                    } label: {
                        Label(L("localImport.fromFile"), systemImage: "folder")
                    }
                }

                Section {
                    Button {
                        saveImportedArticle()
                    } label: {
                        Label(L("localImport.action"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(!canSave)
                } footer: {
                    Text(L("localImport.hint"))
                }

                if let error = articleViewModel.errorMessage, !error.isEmpty {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle(L("localImport.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.cancel")) { dismiss() }
                }
            }
            .onAppear {
                articleViewModel.errorMessage = nil
            }
            .onDisappear {
                articleViewModel.errorMessage = nil
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: allowedFileTypes,
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result: result)
            }
        }
    }

    // MARK: - Actions

    private func saveImportedArticle() {
        guard let article = articleViewModel.importLocalText(
            title: titleText,
            body: bodyText,
            source: sourceText
        ) else { return }
        dismiss()
        onImported(article)
    }

    private func handleFileImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8) else {
                    articleViewModel.errorMessage = L("error.localImport.encoding")
                    return
                }
                bodyText = text
                if titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    titleText = url.deletingPathExtension().lastPathComponent
                }
                articleViewModel.errorMessage = nil
            } catch {
                articleViewModel.errorMessage = String(
                    format: L("error.localImport.failed"), error.localizedDescription
                )
            }
        case .failure(let error):
            articleViewModel.errorMessage = String(
                format: L("error.localImport.failed"), error.localizedDescription
            )
        }
    }
}
