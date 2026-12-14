//
//  ImportArticleURLSheet.swift
//  LinguaDigestLite
//
//  P1-04: 导入任意英文网页文章（输入 URL / 读剪贴板 → 抓正文 → 离线保存 → 立即阅读）
//

import SwiftUI

/// P1-04: 网页文章导入弹窗
struct ImportArticleURLSheet: View {
    @ObservedObject var articleViewModel: ArticleViewModel
    let onImported: (Article) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var urlString: String = ""
    @State private var isImporting = false

    var body: some View {
        NavigationStack {
            Form {
                Section(L("webImport.url")) {
                    TextField("https://example.com/article", text: $urlString)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                }

                Section {
                    Button {
                        if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                            urlString = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: {
                        Label(L("webImport.paste"), systemImage: "doc.on.clipboard")
                    }
                }

                Section {
                    Button {
                        Task {
                            await performImport()
                        }
                    } label: {
                        HStack {
                            Label(L("webImport.action"), systemImage: "arrow.down.doc")
                            Spacer()
                            if isImporting { ProgressView() }
                        }
                    }
                    .disabled(urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImporting)
                } footer: {
                    Text(L("webImport.hint"))
                }

                if let error = articleViewModel.errorMessage, !error.isEmpty {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle(L("webImport.title"))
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
        }
    }

    @MainActor
    private func performImport() async {
        isImporting = true
        defer { isImporting = false }
        guard let article = await articleViewModel.importArticleFromURL(urlString) else { return }
        dismiss()
        onImported(article)
    }
}
